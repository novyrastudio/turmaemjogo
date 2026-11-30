-- Corrida Maluca: readings, private evidence, reviews, points and progress.
create table public.reading_challenges(
 id uuid primary key default gen_random_uuid(), teacher_id uuid not null references public.teachers(id), class_id uuid not null references public.classes(id) on delete cascade,
 name text not null check(length(trim(name)) between 2 and 100), description text not null default '', starts_on date not null, ends_on date not null,
 points_per_read integer not null default 10 check(points_per_read between 1 and 1000), stages integer not null default 5 check(stages between 1 and 50),
 reads_per_stage integer not null default 1 check(reads_per_stage between 1 and 100), rules text not null default '', status text not null default 'active' check(status in('active','closed')),
 collective_view boolean not null default false, created_at timestamptz not null default now(), check(ends_on>=starts_on), unique(id,class_id)
);
create table public.reading_participants(
 challenge_id uuid not null references public.reading_challenges(id) on delete cascade, student_id uuid not null references public.students(id) on delete cascade,
 approved_reads integer not null default 0 check(approved_reads>=0), current_stage integer not null default 0 check(current_stage>=0), vehicle_key text not null default 'sun-cart' check(vehicle_key in('sun-cart','star-rocket','book-friend')), joined_at timestamptz not null default now(),
 primary key(challenge_id,student_id)
);
create table public.reading_entries(
 id uuid primary key default gen_random_uuid(), student_id uuid not null references public.students(id) on delete cascade,
 class_id uuid not null references public.classes(id) on delete cascade, challenge_id uuid, title text not null check(length(trim(title)) between 1 and 160),
 author text check(author is null or length(author)<=120), completed_on date not null, status text not null default 'draft' check(status in('draft','submitted','in_review','approved','needs_adjustment')),
 points_awarded integer not null default 0 check(points_awarded>=0), submitted_at timestamptz, created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
 constraint reading_entry_challenge_class_fk foreign key(challenge_id,class_id) references public.reading_challenges(id,class_id)
);
create table public.reading_versions(
 id uuid primary key default gen_random_uuid(), entry_id uuid not null references public.reading_entries(id) on delete cascade,
 version_no integer not null check(version_no>0), summary text not null check(length(trim(summary)) between 1 and 700), image_path text,
 status text not null check(status in('draft','submitted')), created_at timestamptz not null default now(), unique(entry_id,version_no)
);
create table public.reading_evaluations(
 id uuid primary key default gen_random_uuid(), entry_id uuid not null references public.reading_entries(id) on delete cascade,
 teacher_id uuid not null references public.teachers(id), version_id uuid not null references public.reading_versions(id), outcome text not null check(outcome in('approved','needs_adjustment')),
 student_message text not null default '', private_note text not null default '', points integer not null default 0 check(points between 0 and 1000), created_at timestamptz not null default now()
);
create table public.reading_achievements(
 id uuid primary key default gen_random_uuid(), challenge_id uuid not null references public.reading_challenges(id) on delete cascade,
 student_id uuid not null references public.students(id) on delete cascade, achievement_key text not null, label text not null, created_at timestamptz not null default now(), unique(challenge_id,student_id,achievement_key)
);
create index reading_entries_class_status on public.reading_entries(class_id,status,submitted_at desc);
create index reading_entries_student on public.reading_entries(student_id,created_at desc);
create index reading_versions_entry on public.reading_versions(entry_id,version_no desc);

drop function if exists public.student_own_movements();
create function public.student_own_movements() returns table(amount integer,kind public.point_kind,created_at timestamptz,is_reading boolean)
language sql stable security definer set search_path=public as $$
 select t.amount,t.kind,t.created_at,(t.reason like 'Leitura aprovada:%') from public.point_transactions t where t.student_id=public.current_student_id() order by t.created_at desc
$$;
revoke all on function public.student_own_movements() from public,anon;
grant execute on function public.student_own_movements() to authenticated;

alter table public.reading_challenges enable row level security;
alter table public.reading_participants enable row level security;
alter table public.reading_entries enable row level security;
alter table public.reading_versions enable row level security;
alter table public.reading_evaluations enable row level security;
alter table public.reading_achievements enable row level security;
create function public.student_joins_reading_challenge(target_challenge uuid) returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.reading_participants rp where rp.challenge_id=target_challenge and rp.student_id=public.current_student_id())
$$;
revoke all on function public.student_joins_reading_challenge(uuid) from public,anon;
grant execute on function public.student_joins_reading_challenge(uuid) to authenticated;
create policy reading_challenges_read on public.reading_challenges for select using(public.is_teacher_of(class_id) or public.student_joins_reading_challenge(id));
create policy reading_challenges_teacher_write on public.reading_challenges for all using(teacher_id=auth.uid() and public.is_teacher_of(class_id)) with check(teacher_id=auth.uid() and public.is_teacher_of(class_id));
create policy reading_participants_read on public.reading_participants for select using(student_id=public.current_student_id() or exists(select 1 from public.reading_challenges c where c.id=challenge_id and public.is_teacher_of(c.class_id)));
create policy reading_entries_read on public.reading_entries for select using(student_id=public.current_student_id() or public.is_teacher_of(class_id));
create policy reading_versions_read on public.reading_versions for select using(exists(select 1 from public.reading_entries e where e.id=entry_id and (e.student_id=public.current_student_id() or public.is_teacher_of(e.class_id))));
create policy reading_evaluations_read on public.reading_evaluations for select using(exists(select 1 from public.reading_entries e where e.id=entry_id and (e.student_id=public.current_student_id() or public.is_teacher_of(e.class_id))));
create policy reading_achievements_read on public.reading_achievements for select using(student_id=public.current_student_id() or exists(select 1 from public.reading_challenges c where c.id=challenge_id and public.is_teacher_of(c.class_id)));
grant select on public.reading_challenges,public.reading_participants,public.reading_entries,public.reading_versions,public.reading_achievements to authenticated;
grant insert,update,delete on public.reading_challenges to authenticated;
-- Student reads can see the feedback and points, but cannot select the teacher's private note.
revoke all on public.reading_evaluations from anon,authenticated;
grant select(id,entry_id,teacher_id,version_id,outcome,student_message,points,created_at) on public.reading_evaluations to authenticated;

create function public.enroll_reading_challenge() returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into public.reading_participants(challenge_id,student_id) select new.id,s.id from public.students s where s.class_id=new.class_id and s.archived_at is null on conflict do nothing;
 return new;
end $$;
create trigger reading_challenge_enroll after insert on public.reading_challenges for each row execute function public.enroll_reading_challenge();
create function public.enroll_student_in_reading_challenges() returns trigger language plpgsql security definer set search_path=public as $$
begin
 insert into public.reading_participants(challenge_id,student_id) select c.id,new.id from public.reading_challenges c where c.class_id=new.class_id and c.status='active' and current_date between c.starts_on and c.ends_on on conflict do nothing;
 return new;
end $$;
create trigger student_reading_challenge_enroll after insert on public.students for each row execute function public.enroll_student_in_reading_challenges();

create or replace function public.save_reading_submission(p_title text,p_author text,p_completed_on date,p_summary text,p_image_path text,p_status text,p_challenge uuid default null,p_entry uuid default null)
returns uuid language plpgsql security definer set search_path=public as $$
declare sid uuid:=public.current_student_id(); e public.reading_entries; ver integer; target_class uuid;
begin
 if sid is null then raise exception 'Sessão de estudante necessária'; end if;
 if length(trim(coalesce(p_title,''))) not between 1 and 160 or length(trim(coalesce(p_summary,''))) not between 1 and 700 then raise exception 'Preencha o título e um resumo curto'; end if;
 if p_status not in('draft','submitted') then raise exception 'Status inválido'; end if;
 if p_completed_on is null or p_completed_on>current_date then raise exception 'A data de conclusão não pode ser futura'; end if;
 select class_id into target_class from public.students where id=sid and archived_at is null;
 if target_class is null then raise exception 'Estudante indisponível'; end if;
 if p_image_path is not null and (split_part(p_image_path,'/',1)<>sid::text or p_image_path !~* '\.(jpg|jpeg|png|webp)$') then raise exception 'Arquivo de imagem inválido'; end if;
 if p_challenge is not null and not exists(select 1 from public.reading_challenges c join public.reading_participants rp on rp.challenge_id=c.id and rp.student_id=sid where c.id=p_challenge and c.class_id=target_class and c.status='active' and current_date between c.starts_on and c.ends_on) then raise exception 'Desafio não está aberto para sua turma'; end if;
 if p_entry is null then
   insert into public.reading_entries(student_id,class_id,challenge_id,title,author,completed_on,status,submitted_at) values(sid,target_class,p_challenge,trim(p_title),nullif(trim(coalesce(p_author,'')),''),p_completed_on,p_status,case when p_status='submitted' then now() end) returning * into e;
   ver:=1;
 else
   select * into e from public.reading_entries where id=p_entry and student_id=sid for update;
   if not found or e.status not in('draft','needs_adjustment') then raise exception 'Esta leitura não pode ser editada; envie uma revisão ou crie outra leitura'; end if;
   if e.status='needs_adjustment' and p_status<>'submitted' then raise exception 'Envie a revisão para a professora analisar'; end if;
   if p_status='submitted' and e.status='needs_adjustment' then
     update public.reading_entries set title=trim(p_title),author=nullif(trim(coalesce(p_author,'')),''),completed_on=p_completed_on,status='submitted',submitted_at=now(),updated_at=now() where id=e.id returning * into e;
   else update public.reading_entries set title=trim(p_title),author=nullif(trim(coalesce(p_author,'')),''),completed_on=p_completed_on,updated_at=now() where id=e.id returning * into e; end if;
   select coalesce(max(version_no),0)+1 into ver from public.reading_versions where entry_id=e.id;
 end if;
 insert into public.reading_versions(entry_id,version_no,summary,image_path,status) values(e.id,ver,trim(p_summary),p_image_path,p_status);
 if p_status='submitted' then update public.reading_entries set status='submitted',submitted_at=now(),updated_at=now() where id=e.id; end if;
 return e.id;
end $$;
revoke all on function public.save_reading_submission(text,text,date,text,text,text,uuid,uuid) from public,anon;
grant execute on function public.save_reading_submission(text,text,date,text,text,text,uuid,uuid) to authenticated;

create function public.review_reading_submission(p_entry uuid,p_outcome text,p_points integer,p_message text,p_private_note text default '') returns void language plpgsql security definer set search_path=public as $$
declare e public.reading_entries; c public.reading_challenges; v public.reading_versions; new_stage integer; read_count integer;
begin
 if p_outcome not in('approved','needs_adjustment') or p_points not between 1 and 1000 then raise exception 'Avaliação inválida'; end if;
 select * into e from public.reading_entries where id=p_entry for update;
 if not found or not public.is_teacher_of(e.class_id) then raise exception 'Sem permissão para avaliar esta leitura'; end if;
 if e.status not in('submitted','in_review') then raise exception 'Esta leitura já foi avaliada ou não foi enviada'; end if;
 select * into v from public.reading_versions where entry_id=e.id order by version_no desc limit 1;
 if v.id is null or v.status<>'submitted' then raise exception 'Envio atual inválido'; end if;
 select * into c from public.reading_challenges where id=e.challenge_id;
 if p_outcome='approved' then
   if e.status='approved' then raise exception 'Leitura já aprovada'; end if;
   update public.reading_entries set status='approved',points_awarded=p_points,updated_at=now() where id=e.id;
   if p_points>0 then perform public.add_point_transaction(e.student_id,p_points,'Leitura aprovada: '||e.title,'ganho',true,null); end if;
   if c.id is not null then
     insert into public.reading_participants(challenge_id,student_id) values(c.id,e.student_id) on conflict do nothing;
     update public.reading_participants set approved_reads=approved_reads+1,current_stage=least(c.stages,floor((approved_reads+1)::numeric/c.reads_per_stage)::integer) where challenge_id=c.id and student_id=e.student_id returning approved_reads,current_stage into read_count,new_stage;
     if new_stage>0 then insert into public.reading_achievements(challenge_id,student_id,achievement_key,label) values(c.id,e.student_id,'checkpoint-'||new_stage,'Checkpoint '||new_stage||' alcançado!') on conflict do nothing; end if;
   end if;
 else update public.reading_entries set status='needs_adjustment',updated_at=now() where id=e.id; end if;
 insert into public.reading_evaluations(entry_id,teacher_id,version_id,outcome,student_message,private_note,points) values(e.id,auth.uid(),v.id,p_outcome,left(coalesce(p_message,''),500),left(coalesce(p_private_note,''),1000),case when p_outcome='approved' then p_points else 0 end);
end $$;
revoke all on function public.review_reading_submission(uuid,text,integer,text,text) from public,anon;
grant execute on function public.review_reading_submission(uuid,text,integer,text,text) to authenticated;
create function public.start_reading_review(p_entry uuid) returns void language plpgsql security definer set search_path=public as $$
declare e public.reading_entries;
begin
 select * into e from public.reading_entries where id=p_entry for update;
 if not found or not public.is_teacher_of(e.class_id) then raise exception 'Leitura não encontrada ou sem permissão'; end if;
 if e.status='submitted' then update public.reading_entries set status='in_review',updated_at=now() where id=e.id; end if;
end $$;
revoke all on function public.start_reading_review(uuid) from public,anon;
grant execute on function public.start_reading_review(uuid) to authenticated;
create function public.delete_reading_entry(p_entry uuid) returns void language plpgsql security definer set search_path=public as $$
declare e public.reading_entries;
begin
 select * into e from public.reading_entries where id=p_entry for update;
 if not found or not public.is_teacher_of(e.class_id) then raise exception 'Leitura não encontrada ou sem permissão'; end if;
 delete from public.reading_entries where id=e.id;
end $$;
revoke all on function public.delete_reading_entry(uuid) from public,anon;
grant execute on function public.delete_reading_entry(uuid) to authenticated;

drop function if exists public.student_reading_progress();
create function public.student_reading_progress() returns table(challenge_id uuid,challenge_name text,description text,starts_on date,ends_on date,stages integer,reads_per_stage integer,approved_reads integer,current_stage integer,points_earned integer,collective_view boolean,vehicle_key text,achievements jsonb)
language sql stable security definer set search_path=public as $$
 select c.id,c.name,c.description,c.starts_on,c.ends_on,c.stages,c.reads_per_stage,rp.approved_reads,rp.current_stage,
 coalesce((select sum(e.points_awarded)::integer from public.reading_entries e where e.student_id=rp.student_id and e.challenge_id=c.id and e.status='approved'),0),c.collective_view,
 rp.vehicle_key,
 coalesce((select jsonb_agg(jsonb_build_object('label',a.label,'created_at',a.created_at) order by a.created_at) from public.reading_achievements a where a.challenge_id=c.id and a.student_id=rp.student_id),'[]'::jsonb)
 from public.reading_participants rp join public.reading_challenges c on c.id=rp.challenge_id where rp.student_id=public.current_student_id() order by c.created_at desc
$$;
revoke all on function public.student_reading_progress() from public,anon;
grant execute on function public.student_reading_progress() to authenticated;
create function public.set_reading_vehicle(p_challenge uuid,p_vehicle text) returns void language plpgsql security definer set search_path=public as $$
begin
 if p_vehicle not in('sun-cart','star-rocket','book-friend') then raise exception 'Personagem inválido'; end if;
 update public.reading_participants set vehicle_key=p_vehicle where challenge_id=p_challenge and student_id=public.current_student_id();
 if not found then raise exception 'Desafio não encontrado para este aluno'; end if;
end $$;
revoke all on function public.set_reading_vehicle(uuid,text) from public,anon;
grant execute on function public.set_reading_vehicle(uuid,text) to authenticated;
create function public.student_reading_collective(p_challenge uuid) returns table(participant_count integer,approved_readings integer,steps_unlocked integer,total_steps integer)
language plpgsql stable security definer set search_path=public as $$
begin
 if not public.student_joins_reading_challenge(p_challenge) or not exists(select 1 from public.reading_challenges c where c.id=p_challenge and c.collective_view) then raise exception 'Visão coletiva indisponível'; end if;
 return query select count(*)::integer,coalesce(sum(rp.approved_reads),0)::integer,coalesce(sum(rp.current_stage),0)::integer,(count(*)*c.stages)::integer from public.reading_participants rp join public.reading_challenges c on c.id=rp.challenge_id where rp.challenge_id=p_challenge group by c.stages;
end $$;
revoke all on function public.student_reading_collective(uuid) from public,anon;
grant execute on function public.student_reading_collective(uuid) to authenticated;

-- Private evidence storage; paths start with the owning student UUID.
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types) values('book-readings','book-readings',false,5242880,array['image/jpeg','image/png','image/webp']) on conflict(id) do update set public=false,file_size_limit=5242880,allowed_mime_types=array['image/jpeg','image/png','image/webp'];
create policy reading_images_read_scoped on storage.objects for select to authenticated using(bucket_id='book-readings' and exists(select 1 from public.reading_versions v join public.reading_entries e on e.id=v.entry_id where v.image_path=name and (e.student_id=public.current_student_id() or public.is_teacher_of(e.class_id))));
create policy reading_images_delete_teacher on storage.objects for delete to authenticated using(bucket_id='book-readings' and exists(select 1 from public.reading_versions v join public.reading_entries e on e.id=v.entry_id where v.image_path=name and public.is_teacher_of(e.class_id)));
