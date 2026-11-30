-- PINs are hashed in Postgres. Anonymous users receive access only after PIN validation.
create function public.enroll_student_pin(p_student uuid,p_pin text) returns void language plpgsql security definer set search_path=public,extensions as $$
declare s public.students;
begin
 if auth.uid() is null or length(p_pin)<4 or length(p_pin)>8 or p_pin !~ '^[0-9]+$' then raise exception 'PIN inválido'; end if;
 select * into s from public.students where id=p_student;
 if not found or not public.is_teacher_of(s.class_id) then raise exception 'Sem permissão'; end if;
 insert into public.student_credentials(student_id,pin_hash) values(p_student,extensions.crypt(p_pin,extensions.gen_salt('bf')))
 on conflict(student_id) do update set pin_hash=excluded.pin_hash,failed_attempts=0,locked_until=null,updated_at=now();
end $$;
revoke all on function public.enroll_student_pin(uuid,text) from public,anon;
grant execute on function public.enroll_student_pin(uuid,text) to authenticated;

create function public.student_pin_login(p_qr_token uuid,p_pin text) returns uuid language plpgsql security definer set search_path=public,extensions as $$
declare s public.students; credential public.student_credentials; caller uuid:=auth.uid();
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or length(p_pin)<4 or length(p_pin)>8 or p_pin !~ '^[0-9]+$' then raise exception 'Credenciais inválidas'; end if;
 select * into s from public.students where qr_token=p_qr_token and archived_at is null;
 if not found then raise exception 'Credenciais inválidas'; end if;
 select * into credential from public.student_credentials where student_id=s.id for update;
 if not found then raise exception 'Acesso ainda não configurado'; end if;
 if credential.locked_until>now() then raise exception 'Muitas tentativas. Tente novamente mais tarde'; end if;
 if extensions.crypt(p_pin,credential.pin_hash)<>credential.pin_hash then
   update public.student_credentials set failed_attempts=least(failed_attempts+1,5),locked_until=case when failed_attempts>=4 then now()+interval '15 minutes' else null end,updated_at=now() where student_id=s.id;
   return null;
 end if;
 if s.auth_user_id is not null and s.auth_user_id<>caller then raise exception 'Acesso vinculado a outro dispositivo. Peça ajuda à professora'; end if;
 update public.students set auth_user_id=caller where id=s.id;
 update public.student_credentials set failed_attempts=0,locked_until=null,updated_at=now() where student_id=s.id;
 return s.id;
end $$;
revoke all on function public.student_pin_login(uuid,text) from public,anon,authenticated;
grant execute on function public.student_pin_login(uuid,text) to authenticated;

create function public.request_redemption(p_reward uuid) returns public.redemptions language plpgsql security definer set search_path=public as $$
declare sid uuid:=public.current_student_id(); r public.rewards; s public.students; balance integer; result public.redemptions;
begin
 if sid is null then raise exception 'Sessão de aluno necessária'; end if;
 select * into r from public.rewards where id=p_reward and active for update;
 if not found then raise exception 'Recompensa indisponível'; end if;
 select * into s from public.students where id=sid;
 if s.class_id<>r.class_id then raise exception 'Recompensa de outra turma'; end if;
 if r.stock is not null and r.stock-(select count(*) from public.redemptions where reward_id=r.id and status in ('solicitado','aprovado'))<1 then raise exception 'Sem estoque'; end if;
 select coalesce(sum(amount),0)::integer into balance from public.point_transactions where student_id=sid;
 if balance<r.price then raise exception 'Saldo insuficiente'; end if;
 if exists(select 1 from public.redemptions where student_id=sid and reward_id=p_reward and status in ('solicitado','aprovado')) then raise exception 'Você já pediu esta recompensa'; end if;
 insert into public.redemptions(student_id,reward_id,class_id,status) values(sid,p_reward,r.class_id,'solicitado') returning * into result;
 return result;
end $$;
create function public.deliver_redemption(p_redemption uuid) returns public.redemptions language plpgsql security definer set search_path=public as $$
declare d public.redemptions; r public.rewards; current_total integer; result public.redemptions;
begin
 select * into d from public.redemptions where id=p_redemption for update;
 if not found or not public.is_teacher_of(d.class_id) then raise exception 'Pedido não encontrado'; end if;
 if d.status not in ('solicitado','aprovado') then raise exception 'Este pedido já foi finalizado'; end if;
 select * into r from public.rewards where id=d.reward_id for update;
 if r.stock is not null and r.stock<1 then raise exception 'Sem estoque'; end if;
 select coalesce(sum(amount),0)::integer into current_total from public.point_transactions where student_id=d.student_id;
 if current_total<r.price then raise exception 'Saldo insuficiente no momento da entrega'; end if;
 insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,created_by)
 values(d.student_id,d.class_id,auth.uid(),-r.price,'resgate','Resgate entregue: '||r.name,true,auth.uid()) returning id into d.transaction_id;
 if r.stock is not null then update public.rewards set stock=stock-1 where id=r.id; end if;
 update public.redemptions set status='entregue',points_charged=r.price,delivered_at=now(),delivered_by=auth.uid(),transaction_id=d.transaction_id where id=d.id returning * into result;
 return result;
end $$;
create function public.record_checkin(p_qr_token uuid,p_activity uuid) returns public.checkins language plpgsql security definer set search_path=public as $$
declare s public.students; a public.activities; tx public.point_transactions; result public.checkins;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária'; end if;
 select * into s from public.students where qr_token=p_qr_token and archived_at is null;
 select * into a from public.activities where id=p_activity and active;
 if not found or s.id is null or s.class_id<>a.class_id then raise exception 'QR ou atividade inválidos'; end if;
 if not public.is_teacher_of(s.class_id) then raise exception 'Sem permissão para esta turma'; end if;
 if a.points>0 then
  insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,created_by)
  values(s.id,s.class_id,auth.uid(),a.points,'ganho','Visto: '||a.title,false,auth.uid()) returning * into tx;
 end if;
 insert into public.checkins(student_id,class_id,activity_id,teacher_id,transaction_id)
 values(s.id,s.class_id,a.id,auth.uid(),tx.id) returning * into result;
 return result;
end $$;
revoke all on function public.record_checkin(uuid,uuid) from public,anon;
grant execute on function public.record_checkin(uuid,uuid) to authenticated;
revoke all on function public.request_redemption(uuid) from public,anon,authenticated;
grant execute on function public.request_redemption(uuid) to authenticated;
revoke all on function public.deliver_redemption(uuid) from public,anon;
grant execute on function public.deliver_redemption(uuid) to authenticated;
