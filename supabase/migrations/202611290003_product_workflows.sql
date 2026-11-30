-- Functional setup and student-safe views. Forward-only: preserves earlier migration history.
alter table public.classes add column if not exists year_label text;
alter table public.classes add column if not exists description text;
alter table public.students add column if not exists access_code text;
create unique index if not exists students_access_code_unique on public.students(access_code) where access_code is not null;
create table if not exists public.student_sessions(auth_user_id uuid primary key references auth.users(id) on delete cascade,student_id uuid not null references public.students(id) on delete cascade,created_at timestamptz not null default now());
alter table public.student_sessions enable row level security;
revoke all on public.student_sessions from public,anon,authenticated;
create or replace function public.current_student_id() returns uuid language sql stable security definer set search_path=public as $$
 select student_id from public.student_sessions where auth_user_id=auth.uid() limit 1
$$;
drop policy if exists students_teacher_or_self_select on public.students;
create policy students_teacher_or_self_select on public.students for select using(public.is_teacher_of(class_id) or id=public.current_student_id());
drop policy if exists transactions_visible on public.point_transactions;
create policy transactions_teacher_only on public.point_transactions for select using(public.is_teacher_of(class_id));

drop trigger if exists on_auth_user_created_teacher on auth.users;
drop function if exists public.create_teacher_profile();
create table if not exists public.teacher_bootstrap(singleton boolean primary key default true check(singleton),email text not null,status text not null check(status in ('pending','complete')),created_at timestamptz not null default now());
alter table public.teacher_bootstrap enable row level security;
revoke all on public.teacher_bootstrap from public,anon,authenticated;
create function public.reserve_teacher_bootstrap(p_email text) returns boolean language plpgsql security definer set search_path=public as $$
declare reserved boolean:=false;
begin
 if auth.role()<>'service_role' then raise exception 'Sem permissão'; end if;
 if exists(select 1 from public.teachers) then return false; end if;
 insert into public.teacher_bootstrap(singleton,email,status) values(true,lower(trim(p_email)),'pending')
 on conflict(singleton) do update set email=excluded.email where teacher_bootstrap.status='pending' and teacher_bootstrap.email=excluded.email
 returning true into reserved;
 return coalesce(reserved,false);
end $$;
revoke all on function public.reserve_teacher_bootstrap(text) from public,anon,authenticated;
grant execute on function public.reserve_teacher_bootstrap(text) to service_role;

create or replace function public.seed_class_defaults() returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into public.point_rules(class_id,label,points) values
  (new.id,'Fez a atividade',5),(new.id,'Participou da aula',2),(new.id,'Ajudou um colega',3),
  (new.id,'Manteve a organização',3),(new.id,'Respeitou os combinados',3),(new.id,'Concluiu uma tarefa',5),
  (new.id,'Não realizou uma atividade',-2),(new.id,'Não respeitou um combinado',-2);
 insert into public.activities(class_id,title,points) values(new.id,'Atividade concluída',5),(new.id,'Leitura de hoje',3),(new.id,'Material organizado',2);
 return new;
end $$;
drop trigger if exists classes_seed_defaults on public.classes;
create trigger classes_seed_defaults after insert on public.classes for each row execute function public.seed_class_defaults();

create or replace function public.add_point_transaction(p_student uuid,p_amount integer,p_reason text,p_kind public.point_kind default 'ganho',p_private boolean default false,p_correction_of uuid default null)
returns public.point_transactions language plpgsql security definer set search_path=public as $$
declare s public.students; result public.point_transactions; current_total integer;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Autenticação de professora necessária'; end if;
 select * into s from public.students where id=p_student and archived_at is null for update;
 if not found or not public.is_teacher_of(s.class_id) then raise exception 'Aluno não encontrado'; end if;
 if p_amount=0 or length(trim(p_reason))<2 then raise exception 'Quantidade e motivo obrigatórios'; end if;
 if p_kind='desconto' and p_amount>0 or p_kind='ganho' and p_amount<0 or p_kind='resgate' and p_amount>0 then raise exception 'Tipo e sinal incompatíveis'; end if;
 select coalesce(sum(amount),0)::integer into current_total from public.point_transactions where student_id=p_student;
 if current_total+p_amount<0 then raise exception 'Saldo insuficiente'; end if;
 insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,correction_of,created_by)
 values(p_student,s.class_id,auth.uid(),p_amount,p_kind,p_reason,p_private,p_correction_of,auth.uid()) returning * into result;
 return result;
end $$;

create or replace function public.enroll_student_pin(p_student uuid,p_pin text) returns void language plpgsql security definer set search_path=public,extensions as $$
declare s public.students;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or length(p_pin)<4 or length(p_pin)>8 or p_pin !~ '^[0-9]+$' then raise exception 'PIN inválido'; end if;
 select * into s from public.students where id=p_student and archived_at is null;
 if not found or not public.is_teacher_of(s.class_id) then raise exception 'Sem permissão'; end if;
 insert into public.student_credentials(student_id,pin_hash) values(p_student,extensions.crypt(p_pin,extensions.gen_salt('bf')))
 on conflict(student_id) do update set pin_hash=excluded.pin_hash,failed_attempts=0,locked_until=null,updated_at=now();
end $$;

create function public.student_access_login(p_access_code text,p_pin text) returns uuid language plpgsql security definer set search_path=public,extensions as $$
declare s public.students; credential public.student_credentials; caller uuid:=auth.uid();
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or length(p_pin)<4 or length(p_pin)>8 or p_pin !~ '^[0-9]+$' then raise exception 'Código ou PIN inválido'; end if;
 select * into s from public.students where upper(access_code)=upper(trim(p_access_code)) and archived_at is null;
 if not found then raise exception 'Código ou PIN inválido'; end if;
 select * into credential from public.student_credentials where student_id=s.id for update;
 if not found then raise exception 'A professora ainda não configurou o acesso'; end if;
 if credential.locked_until>now() then raise exception 'Muitas tentativas. Aguarde 15 minutos'; end if;
 if extensions.crypt(p_pin,credential.pin_hash)<>credential.pin_hash then
   update public.student_credentials set failed_attempts=least(failed_attempts+1,5),locked_until=case when failed_attempts>=4 then now()+interval '15 minutes' else null end,updated_at=now() where student_id=s.id;
   return null;
 end if;
 insert into public.student_sessions(auth_user_id,student_id) values(caller,s.id) on conflict(auth_user_id) do update set student_id=excluded.student_id,created_at=now();
 update public.student_credentials set failed_attempts=0,locked_until=null,updated_at=now() where student_id=s.id;
 return s.id;
end $$;
revoke all on function public.student_access_login(text,text) from public,anon,authenticated;
grant execute on function public.student_access_login(text,text) to authenticated;
revoke all on function public.student_pin_login(uuid,text) from public,anon,authenticated;
create function public.student_qr_login(p_qr_token uuid,p_pin text) returns uuid language plpgsql security definer set search_path=public,extensions as $$
declare s public.students; credential public.student_credentials; caller uuid:=auth.uid();
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or length(p_pin)<4 or length(p_pin)>8 or p_pin !~ '^[0-9]+$' then raise exception 'QR ou PIN inválido'; end if;
 select * into s from public.students where qr_token=p_qr_token and archived_at is null;
 if not found then raise exception 'QR ou PIN inválido'; end if;
 select * into credential from public.student_credentials where student_id=s.id for update;
 if not found then raise exception 'A professora ainda não configurou o acesso'; end if;
 if credential.locked_until>now() then raise exception 'Muitas tentativas. Aguarde 15 minutos'; end if;
 if extensions.crypt(p_pin,credential.pin_hash)<>credential.pin_hash then
  update public.student_credentials set failed_attempts=least(failed_attempts+1,5),locked_until=case when failed_attempts>=4 then now()+interval '15 minutes' else null end,updated_at=now() where student_id=s.id; return null;
 end if;
 insert into public.student_sessions(auth_user_id,student_id) values(caller,s.id) on conflict(auth_user_id) do update set student_id=excluded.student_id,created_at=now();
 update public.student_credentials set failed_attempts=0,locked_until=null,updated_at=now() where student_id=s.id;
 return s.id;
end $$;
revoke all on function public.student_qr_login(uuid,text) from public,anon,authenticated;
grant execute on function public.student_qr_login(uuid,text) to authenticated;
revoke insert on public.checkins from public,anon,authenticated;

create function public.student_current_profile() returns table(id uuid,class_id uuid,display_name text,avatar text,created_at timestamptz)
language sql stable security definer set search_path=public as $$
 select s.id,s.class_id,s.display_name,s.avatar,s.created_at from public.students s where s.id=public.current_student_id() and s.archived_at is null limit 1
$$;
create function public.student_own_movements() returns table(amount integer,kind public.point_kind,created_at timestamptz)
language sql stable security definer set search_path=public as $$
 select t.amount,t.kind,t.created_at from public.point_transactions t where t.student_id=public.current_student_id() order by t.created_at desc
$$;
create function public.student_own_totals() returns table(balance integer,earned integer,deducted integer)
language sql stable security definer set search_path=public as $$
 select coalesce(sum(t.amount),0)::integer,coalesce(sum(t.amount) filter(where t.amount>0),0)::integer,coalesce(abs(sum(t.amount) filter(where t.amount<0)),0)::integer
 from public.point_transactions t where t.student_id=public.current_student_id()
$$;
create function public.student_class_ranking() returns table(student_id uuid,display_name text,avatar text,balance integer,rank_position bigint)
language sql stable security definer set search_path=public as $$
 with me as (select class_id from public.students where id=public.current_student_id()), ranked as (
  select s.id,s.display_name,s.avatar,coalesce(sum(t.amount),0)::integer as balance,
   row_number() over(order by coalesce(sum(t.amount),0) desc,s.display_name) as rank_position
  from public.students s join me on me.class_id=s.class_id
  left join public.point_transactions t on t.student_id=s.id
  where s.archived_at is null group by s.id
 ), setting as (select ranking_enabled,ranking_full_names from public.classes c join me on c.id=me.class_id)
 select r.id,case when setting.ranking_full_names then r.display_name else split_part(r.display_name,' ',1) end,r.avatar,r.balance,r.rank_position
 from ranked r cross join setting where setting.ranking_enabled and r.rank_position<=3 order by r.rank_position
$$;
create function public.teacher_class_balances(p_class uuid) returns table(student_id uuid,balance integer,earned integer,deducted integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or not public.is_teacher_of(p_class) then raise exception 'Sem permissão para esta turma'; end if;
 return query select s.id,coalesce(sum(t.amount),0)::integer,coalesce(sum(t.amount) filter(where t.amount>0),0)::integer,coalesce(abs(sum(t.amount) filter(where t.amount<0)),0)::integer
 from public.students s left join public.point_transactions t on t.student_id=s.id where s.class_id=p_class and s.archived_at is null group by s.id;
end $$;
revoke all on function public.student_current_profile() from public,anon;
revoke all on function public.student_own_movements() from public,anon;
revoke all on function public.student_own_totals() from public,anon;
revoke all on function public.student_class_ranking() from public,anon;
grant execute on function public.student_current_profile() to authenticated;
grant execute on function public.student_own_movements() to authenticated;
grant execute on function public.student_own_totals() to authenticated;
grant execute on function public.student_class_ranking() to authenticated;
revoke all on function public.teacher_class_balances(uuid) from public,anon;
grant execute on function public.teacher_class_balances(uuid) to authenticated;

create function public.add_points_bulk(p_students uuid[],p_amount integer,p_reason text,p_kind public.point_kind default 'ganho',p_private boolean default false)
returns setof public.point_transactions language plpgsql security definer set search_path=public as $$
declare sid uuid; result public.point_transactions; first_class uuid;
begin
 if cardinality(p_students) is null or cardinality(p_students)=0 or cardinality(p_students)>100 then raise exception 'Selecione entre 1 e 100 alunos'; end if;
 if (select count(distinct x) from unnest(p_students) as u(x))<>cardinality(p_students) then raise exception 'A lista contém alunos repetidos'; end if;
 foreach sid in array p_students loop
  select class_id into first_class from public.students where id=sid and archived_at is null;
  if first_class is null or not public.is_teacher_of(first_class) then raise exception 'Aluno fora das suas turmas'; end if;
  if exists(select 1 from public.students s where s.id=any(p_students) and s.class_id<>first_class) then raise exception 'Os alunos precisam ser da mesma turma'; end if;
  select * into result from public.add_point_transaction(sid,p_amount,p_reason,p_kind,p_private,null);
  return next result;
 end loop;
end $$;
revoke all on function public.add_points_bulk(uuid[],integer,text,public.point_kind,boolean) from public,anon;
grant execute on function public.add_points_bulk(uuid[],integer,text,public.point_kind,boolean) to authenticated;

create function public.approve_redemption(p_redemption uuid) returns public.redemptions language plpgsql security definer set search_path=public as $$
declare d public.redemptions; result public.redemptions;
begin
 select * into d from public.redemptions where id=p_redemption for update;
 if not found or not public.is_teacher_of(d.class_id) then raise exception 'Pedido não encontrado'; end if;
 if d.status<>'solicitado' then raise exception 'Pedido não está aguardando aprovação'; end if;
 update public.redemptions set status='aprovado' where id=d.id returning * into result;
 return result;
end $$;
revoke all on function public.approve_redemption(uuid) from public,anon;
grant execute on function public.approve_redemption(uuid) to authenticated;

create or replace function public.deliver_redemption(p_redemption uuid) returns public.redemptions language plpgsql security definer set search_path=public as $$
declare d public.redemptions; r public.rewards; s public.students; current_total integer; result public.redemptions;
begin
 select * into d from public.redemptions where id=p_redemption for update;
 if not found or not public.is_teacher_of(d.class_id) then raise exception 'Pedido não encontrado'; end if;
 if d.status<>'aprovado' then raise exception 'Aprove o pedido antes de entregar'; end if;
 select * into r from public.rewards where id=d.reward_id for update;
 if r.stock is not null and r.stock<1 then raise exception 'Sem estoque'; end if;
 select * into s from public.students where id=d.student_id and archived_at is null for update;
 if not found then raise exception 'Aluno arquivado ou não encontrado'; end if;
 select coalesce(sum(amount),0)::integer into current_total from public.point_transactions where student_id=d.student_id;
 if current_total<r.price then raise exception 'Saldo insuficiente no momento da entrega'; end if;
 insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,created_by)
 values(d.student_id,d.class_id,auth.uid(),-r.price,'resgate','Resgate entregue: '||r.name,true,auth.uid()) returning id into d.transaction_id;
 if r.stock is not null then update public.rewards set stock=stock-1 where id=r.id; end if;
 update public.redemptions set status='entregue',points_charged=r.price,delivered_at=now(),delivered_by=auth.uid(),transaction_id=d.transaction_id where id=d.id returning * into result;
 return result;
end $$;
