-- Learning library, assessments, private answer keys, idempotent points and race progress.
-- Incremental only: the four migrations already applied are left unchanged.

create table public.learning_activities (
 id uuid primary key default gen_random_uuid(),
 class_id uuid not null references public.classes(id) on delete cascade,
 teacher_id uuid not null references public.teachers(id) on delete cascade,
 kind text not null check(kind in ('lesson','quiz','math')),
 title text not null check(length(trim(title)) between 2 and 140),
 description text not null default '',
 subject text not null check(length(trim(subject)) between 2 and 60),
 topic text not null default '',
 youtube_video_id text check(youtube_video_id is null or youtube_video_id ~ '^[A-Za-z0-9_-]{11}$'),
 cover_url text check(cover_url is null or cover_url ~ '^https://'),
 math_category text check(math_category is null or math_category in ('addition','subtraction','multiplication','division','comparison','sequences','word_problems','logic','geometry','fractions')),
 grade_band text not null default 'personalizado',
 difficulty text not null default 'mixed' check(difficulty in ('easy','medium','hard','mixed')),
 time_limit_seconds integer check(time_limit_seconds is null or time_limit_seconds between 30 and 7200),
 attempts_allowed integer not null default 1 check(attempts_allowed between 1 and 20),
 passing_percent integer not null default 60 check(passing_percent between 0 and 100),
 points_on_complete integer not null default 0 check(points_on_complete between 0 and 1000),
 race_steps integer not null default 1 check(race_steps between 0 and 100),
 show_results boolean not null default true,
 status text not null default 'draft' check(status in ('draft','published')),
 published_at timestamptz,
 due_at timestamptz,
 created_at timestamptz not null default now(),
 updated_at timestamptz not null default now(),
 unique(id,class_id),
 check(due_at is null or published_at is null or due_at >= published_at),
 check((kind='lesson' and youtube_video_id is not null) or (kind<>'lesson' and youtube_video_id is null))
);

create table public.learning_questions (
 id uuid primary key default gen_random_uuid(),
 activity_id uuid not null references public.learning_activities(id) on delete cascade,
 class_id uuid not null references public.classes(id) on delete cascade,
 question_order integer not null check(question_order between 1 and 100),
 prompt text not null check(length(trim(prompt)) between 2 and 1200),
 question_type text not null check(question_type in ('multiple_choice','true_false','numeric','reasoning')),
 options jsonb not null default '[]'::jsonb check(jsonb_typeof(options)='array'),
 image_url text check(image_url is null or image_url ~ '^https://'),
 points integer not null default 1 check(points between 1 and 100),
 created_at timestamptz not null default now(),
 unique(activity_id,question_order),
 unique(id,activity_id),
 foreign key(activity_id,class_id) references public.learning_activities(id,class_id) on delete cascade,
 check((question_type='multiple_choice' and jsonb_array_length(options)>=2) or question_type<>'multiple_choice')
);

-- Correct answers and explanations are stored separately from the student-readable questions.
create table public.learning_answer_keys (
 question_id uuid primary key,
 activity_id uuid not null references public.learning_activities(id) on delete cascade,
 correct_answer jsonb not null,
 explanation text not null default '',
 foreign key(question_id,activity_id) references public.learning_questions(id,activity_id) on delete cascade
);

create table public.learning_attempts (
 id uuid primary key default gen_random_uuid(),
 activity_id uuid not null references public.learning_activities(id) on delete cascade,
 class_id uuid not null references public.classes(id) on delete cascade,
 student_id uuid not null references public.students(id) on delete cascade,
 attempt_no integer not null check(attempt_no between 1 and 20),
 correct_count integer not null check(correct_count>=0),
 total_questions integer not null check(total_questions>0),
 earned_points integer not null check(earned_points>=0),
 total_points integer not null check(total_points>0),
 points_awarded integer not null default 0 check(points_awarded>=0),
 started_at timestamptz not null default now(),
 completed_at timestamptz,
 unique(student_id,activity_id,attempt_no),
 unique(id,activity_id,student_id),
 foreign key(activity_id,class_id) references public.learning_activities(id,class_id) on delete cascade
);

create table public.learning_responses (
 attempt_id uuid not null references public.learning_attempts(id) on delete cascade,
 activity_id uuid not null references public.learning_activities(id) on delete cascade,
 student_id uuid not null references public.students(id) on delete cascade,
 question_id uuid not null references public.learning_questions(id) on delete cascade,
 answer jsonb not null,
 is_correct boolean not null,
 earned_points integer not null check(earned_points>=0),
 primary key(attempt_id,question_id),
 foreign key(attempt_id,activity_id,student_id) references public.learning_attempts(id,activity_id,student_id) on delete cascade,
 foreign key(question_id,activity_id) references public.learning_questions(id,activity_id) on delete cascade
);

create table public.learning_completions (
 activity_id uuid not null references public.learning_activities(id) on delete cascade,
 class_id uuid not null references public.classes(id) on delete cascade,
 student_id uuid not null references public.students(id) on delete cascade,
 attempt_id uuid references public.learning_attempts(id) on delete set null,
 points_awarded integer not null default 0 check(points_awarded>=0),
 race_steps_awarded integer not null default 0 check(race_steps_awarded>=0),
 completed_at timestamptz not null default now(),
 primary key(activity_id,student_id),
 foreign key(activity_id,class_id) references public.learning_activities(id,class_id) on delete cascade
);

create index learning_activities_class_status on public.learning_activities(class_id,status,kind,created_at desc);
create index learning_questions_activity_position on public.learning_questions(activity_id,question_order);
create index learning_attempts_activity_class on public.learning_attempts(activity_id,class_id,completed_at desc);
create index learning_attempts_student on public.learning_attempts(student_id,completed_at desc);
create index learning_responses_question on public.learning_responses(question_id,is_correct);

alter table public.learning_activities enable row level security;
alter table public.learning_questions enable row level security;
alter table public.learning_answer_keys enable row level security;
alter table public.learning_attempts enable row level security;
alter table public.learning_responses enable row level security;
alter table public.learning_completions enable row level security;

create policy learning_activities_teacher_all on public.learning_activities for all to authenticated
 using(teacher_id=auth.uid() and public.is_teacher_of(class_id))
 with check(teacher_id=auth.uid() and public.is_teacher_of(class_id));
create policy learning_activities_student_read on public.learning_activities for select to authenticated
 using(status='published' and published_at<=now() and (due_at is null or due_at>=now()) and exists(select 1 from public.students s where s.id=public.current_student_id() and s.class_id=learning_activities.class_id and s.archived_at is null));

create policy learning_questions_teacher_all on public.learning_questions for all to authenticated
 using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
create policy learning_questions_student_read on public.learning_questions for select to authenticated
 using(exists(select 1 from public.learning_activities a where a.id=activity_id and a.class_id=learning_questions.class_id and a.status='published' and a.published_at<=now() and (a.due_at is null or a.due_at>=now()) and exists(select 1 from public.students s where s.id=public.current_student_id() and s.class_id=learning_questions.class_id and s.archived_at is null)));

create policy learning_answer_keys_teacher_all on public.learning_answer_keys for all to authenticated
 using(exists(select 1 from public.learning_activities a where a.id=activity_id and public.is_teacher_of(a.class_id)))
 with check(exists(select 1 from public.learning_activities a where a.id=activity_id and public.is_teacher_of(a.class_id)));
create policy learning_attempts_teacher_read on public.learning_attempts for select to authenticated using(public.is_teacher_of(class_id));
create policy learning_responses_teacher_read on public.learning_responses for select to authenticated using(exists(select 1 from public.learning_attempts t where t.id=attempt_id and public.is_teacher_of(t.class_id)));
create policy learning_completions_teacher_read on public.learning_completions for select to authenticated using(public.is_teacher_of(class_id));

grant select,insert,update,delete on public.learning_activities,public.learning_questions,public.learning_answer_keys to authenticated;
grant select on public.learning_attempts,public.learning_responses,public.learning_completions to authenticated;
revoke insert,update,delete on public.learning_attempts,public.learning_responses,public.learning_completions from public,anon,authenticated;

create function public.create_learning_activity(p_payload jsonb,p_questions jsonb default '[]'::jsonb) returns uuid language plpgsql security definer set search_path=public as $$
declare a public.learning_activities; q jsonb; new_question uuid; new_id uuid;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' then raise exception 'Autenticação de professora necessária'; end if;
 if jsonb_typeof(p_payload)<>'object' or jsonb_typeof(p_questions)<>'array' or jsonb_array_length(p_questions)>50 then raise exception 'Conteúdo inválido'; end if;
 if coalesce(p_payload->>'kind','') not in('lesson','quiz','math') then raise exception 'Tipo de atividade inválido'; end if;
 if p_payload->>'kind'='lesson' and coalesce(p_payload->>'youtube_video_id','') !~ '^[A-Za-z0-9_-]{11}$' then raise exception 'Vídeo do YouTube inválido'; end if;
 if p_payload->>'kind'<>'lesson' and p_payload->>'status'='published' and jsonb_array_length(p_questions)=0 then raise exception 'Adicione perguntas antes de publicar'; end if;
 if not public.is_teacher_of((p_payload->>'class_id')::uuid) then raise exception 'Turma não encontrada ou sem permissão'; end if;
 insert into public.learning_activities(class_id,teacher_id,kind,title,description,subject,topic,youtube_video_id,cover_url,math_category,grade_band,difficulty,time_limit_seconds,attempts_allowed,passing_percent,points_on_complete,race_steps,show_results,status,published_at,due_at)
 values((p_payload->>'class_id')::uuid,auth.uid(),p_payload->>'kind',trim(p_payload->>'title'),coalesce(p_payload->>'description',''),trim(p_payload->>'subject'),coalesce(p_payload->>'topic',''),nullif(p_payload->>'youtube_video_id',''),nullif(p_payload->>'cover_url',''),nullif(p_payload->>'math_category',''),coalesce(p_payload->>'grade_band','personalizado'),coalesce(p_payload->>'difficulty','mixed'),nullif(p_payload->>'time_limit_seconds','')::integer,coalesce((p_payload->>'attempts_allowed')::integer,1),coalesce((p_payload->>'passing_percent')::integer,60),coalesce((p_payload->>'points_on_complete')::integer,0),coalesce((p_payload->>'race_steps')::integer,1),coalesce((p_payload->>'show_results')::boolean,true),coalesce(p_payload->>'status','draft'),case when p_payload->>'status'='published' then coalesce(nullif(p_payload->>'published_at','')::timestamptz,now()) else null end,nullif(p_payload->>'due_at','')::timestamptz)
 returning * into a;
 for q in select value from jsonb_array_elements(p_questions) loop
  if jsonb_typeof(q->'correct_answer')<>'object' or q->'correct_answer'='null'::jsonb then raise exception 'Defina a resposta correta de cada questão'; end if;
  if q->>'question_type'='multiple_choice' and not coalesce(q->'options' @> jsonb_build_array(q->'correct_answer'->>'value'),false) then raise exception 'A resposta correta deve corresponder a uma alternativa'; end if;
  if q->>'question_type'='true_false' and coalesce(q->'correct_answer'->>'value','') not in('true','false') then raise exception 'Escolha verdadeiro ou falso como resposta correta'; end if;
  if q->>'question_type'='numeric' and coalesce(q->'correct_answer'->>'value','') !~ '^-?[0-9]+(\.[0-9]+)?$' then raise exception 'A resposta numérica está inválida'; end if;
  insert into public.learning_questions(activity_id,class_id,question_order,prompt,question_type,options,image_url,points)
  values(a.id,a.class_id,(q->>'question_order')::integer,trim(q->>'prompt'),q->>'question_type',coalesce(q->'options','[]'::jsonb),nullif(q->>'image_url',''),coalesce((q->>'points')::integer,1)) returning id into new_question;
  insert into public.learning_answer_keys(question_id,activity_id,correct_answer,explanation)
  values(new_question,a.id,q->'correct_answer',coalesce(q->>'explanation',''));
 end loop;
 return a.id;
end $$;
revoke all on function public.create_learning_activity(jsonb,jsonb) from public,anon;
grant execute on function public.create_learning_activity(jsonb,jsonb) to authenticated;

create function public.start_learning_attempt(p_activity uuid) returns table(attempt_id uuid,attempt_no integer,started_at timestamptz,deadline_at timestamptz) language plpgsql security definer set search_path=public as $$
declare s public.students; a public.learning_activities; next_attempt integer; q_count integer; max_points integer; existing public.learning_attempts;
begin
 select * into s from public.students where id=public.current_student_id() and archived_at is null;
 if not found then raise exception 'Sessão de aluno necessária'; end if;
 perform pg_advisory_xact_lock(hashtextextended(s.id::text||p_activity::text,0));
 select * into a from public.learning_activities where id=p_activity and kind in('quiz','math') and class_id=s.class_id and status='published' and published_at<=now() and (due_at is null or due_at>=now());
 if not found then raise exception 'Atividade não encontrada ou prazo encerrado'; end if;
 select * into existing from public.learning_attempts t where t.activity_id=a.id and t.student_id=s.id and t.completed_at is null order by t.started_at desc limit 1 for update;
 if found then
  if a.time_limit_seconds is null or now()<=existing.started_at+make_interval(secs=>a.time_limit_seconds) then return query select existing.id,existing.attempt_no,existing.started_at,case when a.time_limit_seconds is null then null else existing.started_at+make_interval(secs=>a.time_limit_seconds) end; return; end if;
  update public.learning_attempts set completed_at=now() where id=existing.id;
 end if;
 select count(*)+1 into next_attempt from public.learning_attempts where activity_id=a.id and student_id=s.id;
 if next_attempt>a.attempts_allowed then raise exception 'Você já usou as tentativas permitidas'; end if;
 select count(*),coalesce(sum(points),0) into q_count,max_points from public.learning_questions where activity_id=a.id;
 if q_count=0 then raise exception 'Esta atividade ainda não tem perguntas'; end if;
 insert into public.learning_attempts(activity_id,class_id,student_id,attempt_no,correct_count,total_questions,earned_points,total_points)
 values(a.id,a.class_id,s.id,next_attempt,0,q_count,0,greatest(max_points,1)) returning * into existing;
 return query select existing.id,existing.attempt_no,existing.started_at,case when a.time_limit_seconds is null then null else existing.started_at+make_interval(secs=>a.time_limit_seconds) end;
end $$;
revoke all on function public.start_learning_attempt(uuid) from public,anon;
grant execute on function public.start_learning_attempt(uuid) to authenticated;

create function public.set_learning_activity_status(p_activity uuid,p_status text) returns void language plpgsql security definer set search_path=public as $$
declare a public.learning_activities;
begin
 if p_status not in('draft','published') then raise exception 'Status inválido'; end if;
 select * into a from public.learning_activities where id=p_activity and teacher_id=auth.uid() and public.is_teacher_of(class_id) for update;
 if not found then raise exception 'Conteúdo não encontrado ou sem permissão'; end if;
 if p_status='published' and a.kind<>'lesson' and not exists(select 1 from public.learning_questions where activity_id=a.id) then raise exception 'Adicione pelo menos uma pergunta antes de publicar'; end if;
 update public.learning_activities set status=p_status,published_at=case when p_status='published' then coalesce(published_at,now()) else null end,updated_at=now() where id=a.id;
end $$;
revoke all on function public.set_learning_activity_status(uuid,text) from public,anon;
grant execute on function public.set_learning_activity_status(uuid,text) to authenticated;

-- Tighten the existing BCrypt PIN flow. PIN plaintext only travels during enrollment/login and is never returned by the database.
create or replace function public.enroll_student_pin(p_student uuid,p_pin text) returns void language plpgsql security definer set search_path=public,extensions as $$
declare s public.students;
begin
 if auth.uid() is null or coalesce(auth.jwt()->>'is_anonymous','false')='true' or coalesce(p_pin,'') !~ '^[0-9]{6}$' then raise exception 'PIN inválido: informe exatamente seis números'; end if;
 select * into s from public.students where id=p_student and archived_at is null;
 if not found or not public.is_teacher_of(s.class_id) then raise exception 'Sem permissão'; end if;
 insert into public.student_credentials(student_id,pin_hash) values(p_student,extensions.crypt(p_pin,extensions.gen_salt('bf')))
 on conflict(student_id) do update set pin_hash=excluded.pin_hash,failed_attempts=0,locked_until=null,updated_at=now();
end $$;
revoke all on function public.enroll_student_pin(uuid,text) from public,anon;
grant execute on function public.enroll_student_pin(uuid,text) to authenticated;

create or replace function public.student_access_login(p_access_code text,p_pin text) returns uuid language plpgsql security definer set search_path=public,extensions as $$
declare s public.students; credential public.student_credentials; caller uuid:=auth.uid();
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or coalesce(p_pin,'') !~ '^[0-9]{6}$' then raise exception 'Código ou PIN inválido'; end if;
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
revoke all on function public.student_access_login(text,text) from public,anon;
grant execute on function public.student_access_login(text,text) to authenticated;

create or replace function public.student_qr_login(p_qr_token uuid,p_pin text) returns uuid language plpgsql security definer set search_path=public,extensions as $$
declare s public.students; credential public.student_credentials; caller uuid:=auth.uid();
begin
 if caller is null or coalesce(auth.jwt()->>'is_anonymous','false')<>'true' or coalesce(p_pin,'') !~ '^[0-9]{6}$' then raise exception 'QR ou PIN inválido'; end if;
 select * into s from public.students where qr_token=p_qr_token and archived_at is null;
 if not found then raise exception 'QR ou PIN inválido'; end if;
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
revoke all on function public.student_qr_login(uuid,text) from public,anon;
grant execute on function public.student_qr_login(uuid,text) to authenticated;

-- A video is considered complete only after the authenticated student asks to mark it done.
create or replace function public.complete_learning_lesson(p_activity uuid) returns integer language plpgsql security definer set search_path=public as $$
declare s_id uuid:=public.current_student_id(); a public.learning_activities; already_done boolean; award integer:=0;
begin
 if s_id is null then raise exception 'Sessão de aluno necessária'; end if;
 select * into a from public.learning_activities where id=p_activity and kind='lesson' and status='published' and published_at<=now() and (due_at is null or due_at>=now()) and exists(select 1 from public.students s where s.id=s_id and s.class_id=public.learning_activities.class_id and s.archived_at is null) for update;
 if not found then raise exception 'Aula não encontrada ou indisponível'; end if;
 perform pg_advisory_xact_lock(hashtextextended(s_id::text||a.id::text,0));
 select exists(select 1 from public.learning_completions where activity_id=a.id and student_id=s_id) into already_done;
 if already_done then return 0; end if;
 award:=a.points_on_complete;
 insert into public.learning_completions(activity_id,class_id,student_id,points_awarded,race_steps_awarded) values(a.id,a.class_id,s_id,award,a.race_steps);
 if award>0 then
  insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,created_by)
  values(s_id,a.class_id,a.teacher_id,award,'ganho','Aula concluída: '||a.title,true,a.teacher_id);
 end if;
 return award;
end $$;
revoke all on function public.complete_learning_lesson(uuid) from public,anon;
grant execute on function public.complete_learning_lesson(uuid) to authenticated;

create or replace function public.submit_learning_attempt(p_activity uuid,p_attempt uuid,p_answers jsonb) returns table(attempt_id uuid,correct_count integer,total_questions integer,earned_points integer,total_points integer,points_awarded integer,show_results boolean) language plpgsql security definer set search_path=public as $$
declare s public.students; a public.learning_activities; t public.learning_attempts; q record; answer jsonb; correct boolean; new_attempt uuid; c_count integer:=0; q_count integer:=0; e_points integer:=0; max_points integer:=0; award integer:=0; pass_now boolean; first_completion boolean:=false;
begin
 select * into s from public.students where id=public.current_student_id() and archived_at is null;
 if not found then raise exception 'Sessão de aluno necessária'; end if;
 if jsonb_typeof(p_answers)<>'object' then raise exception 'Respostas inválidas'; end if;
 perform pg_advisory_xact_lock(hashtextextended(s.id::text||p_activity::text,0));
 select * into a from public.learning_activities where id=p_activity and kind in('quiz','math') and class_id=s.class_id and status='published' and published_at<=now() and (due_at is null or due_at>=now()) for update;
 if not found then raise exception 'Atividade não encontrada ou prazo encerrado'; end if;
 select * into t from public.learning_attempts where id=p_attempt and activity_id=a.id and student_id=s.id for update;
 if not found or t.completed_at is not null then raise exception 'Tentativa inválida ou já concluída'; end if;
 if a.time_limit_seconds is not null and now()>t.started_at+make_interval(secs=>a.time_limit_seconds)+interval '5 seconds' then raise exception 'O tempo desta tentativa terminou'; end if;
 q_count:=t.total_questions; max_points:=t.total_points; new_attempt:=t.id;
 for q in select lq.id,lq.question_type,lq.points,ak.correct_answer,ak.explanation from public.learning_questions lq join public.learning_answer_keys ak on ak.question_id=lq.id where lq.activity_id=a.id order by lq.question_order loop
  answer:=p_answers->q.id::text;
  correct:=case
   when answer is null then false
   when q.question_type='numeric' then case when coalesce(answer->>'value',answer#>>'{}','') ~ '^-?[0-9]+(\.[0-9]+)?$' then (coalesce(answer->>'value',answer#>>'{}'))::numeric=(coalesce(q.correct_answer->>'value',q.correct_answer#>>'{}'))::numeric else false end
   when q.question_type='true_false' then answer=q.correct_answer
   when q.question_type='multiple_choice' then answer->>'value'=q.correct_answer->>'value'
   else lower(trim(coalesce(answer->>'value',answer#>>'{}','')))=lower(trim(coalesce(q.correct_answer->>'value',q.correct_answer#>>'{}','')))
  end;
  if correct then c_count:=c_count+1; e_points:=e_points+q.points; end if;
  insert into public.learning_responses(attempt_id,activity_id,student_id,question_id,answer,is_correct,earned_points) values(new_attempt,a.id,s.id,q.id,coalesce(answer,'null'::jsonb),correct,case when correct then q.points else 0 end);
 end loop;
 pass_now:=e_points*100/greatest(max_points,1)>=a.passing_percent;
 update public.learning_attempts set correct_count=c_count,earned_points=e_points,completed_at=now() where id=t.id;
 if pass_now and a.points_on_complete>0 then
  insert into public.learning_completions(activity_id,class_id,student_id,attempt_id,points_awarded,race_steps_awarded) values(a.id,a.class_id,s.id,new_attempt,a.points_on_complete,a.race_steps) on conflict do nothing returning true into first_completion;
  if coalesce(first_completion,false) then
   award:=a.points_on_complete;
   insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,created_by)
   values(s.id,a.class_id,a.teacher_id,award,'ganho','Atividade concluída: '||a.title,true,a.teacher_id);
  end if;
 elsif pass_now then
  insert into public.learning_completions(activity_id,class_id,student_id,attempt_id,points_awarded,race_steps_awarded) values(a.id,a.class_id,s.id,new_attempt,0,a.race_steps) on conflict do nothing;
 end if;
 return query select new_attempt,case when a.show_results then c_count else null end, q_count,case when a.show_results then e_points else null end,greatest(max_points,1),award,a.show_results;
end $$;
revoke all on function public.submit_learning_attempt(uuid,uuid,jsonb) from public,anon;
grant execute on function public.submit_learning_attempt(uuid,uuid,jsonb) to authenticated;

create or replace function public.student_learning_attempts(p_activity uuid default null) returns table(attempt_id uuid,activity_id uuid,title text,kind text,attempt_no integer,correct_count integer,total_questions integer,earned_points integer,total_points integer,completed_at timestamptz,show_results boolean) language sql stable security definer set search_path=public as $$
 select t.id,t.activity_id,a.title,a.kind,t.attempt_no,case when a.show_results then t.correct_count else null end,t.total_questions,case when a.show_results then t.earned_points else null end,t.total_points,t.completed_at,a.show_results
 from public.learning_attempts t join public.learning_activities a on a.id=t.activity_id where t.student_id=public.current_student_id() and exists(select 1 from public.students s where s.id=t.student_id and s.archived_at is null) and t.completed_at is not null and (p_activity is null or t.activity_id=p_activity) order by t.completed_at desc
$$;
revoke all on function public.student_learning_attempts(uuid) from public,anon;
grant execute on function public.student_learning_attempts(uuid) to authenticated;

create function public.student_learning_attempt_feedback(p_attempt uuid) returns table(question_id uuid,is_correct boolean,correct_answer jsonb,explanation text) language plpgsql stable security definer set search_path=public as $$
begin
 if not exists(select 1 from public.learning_attempts t join public.learning_activities a on a.id=t.activity_id join public.students s on s.id=t.student_id where t.id=p_attempt and t.student_id=public.current_student_id() and t.completed_at is not null and s.archived_at is null and a.show_results) then raise exception 'Resultado indisponível'; end if;
 return query select r.question_id,r.is_correct,k.correct_answer,k.explanation from public.learning_responses r join public.learning_answer_keys k on k.question_id=r.question_id and k.activity_id=r.activity_id where r.attempt_id=p_attempt order by r.question_id;
end $$;
revoke all on function public.student_learning_attempt_feedback(uuid) from public,anon;
grant execute on function public.student_learning_attempt_feedback(uuid) to authenticated;

alter table public.students add column if not exists race_vehicle text not null default 'sun-cart' check(race_vehicle in('sun-cart','star-rocket','book-friend'));
alter table public.students add column if not exists race_color text not null default 'coral' check(race_color in('coral','turquoise','sunshine','leaf','berry','sky'));
alter table public.students add column if not exists race_accessory text not null default 'star' check(race_accessory in('star','flag','book','flower','none'));

create or replace function public.student_learning_race_progress() returns table(steps integer,medals integer,first_name text,avatar text,vehicle text,color text,accessory text,rank_position integer) language plpgsql stable security definer set search_path=public as $$
declare mine public.students;
begin
 select * into mine from public.students where id=public.current_student_id() and archived_at is null;
 if not found then return; end if;
 return query with progress as (
  select s.id,s.display_name,s.avatar,coalesce(s.race_vehicle,'sun-cart') as vehicle,coalesce(s.race_color,'coral') as color,coalesce(s.race_accessory,'star') as accessory,
  (coalesce((select sum(c.race_steps_awarded) from public.learning_completions c where c.student_id=s.id),0)+coalesce((select sum(rp.current_stage) from public.reading_participants rp where rp.student_id=s.id),0))::integer as steps
  from public.students s where s.class_id=mine.class_id and s.archived_at is null
 ), ranked as (select p.*,row_number() over(order by p.steps desc,p.display_name) as pos from progress p where p.steps>0)
 select mine_steps.steps,((mine_steps.steps/5))::integer,mine_steps.display_name, mine_steps.avatar,mine_steps.vehicle,mine_steps.color,mine_steps.accessory,coalesce(mine_rank.pos,0)::integer
 from progress mine_steps left join ranked mine_rank on mine_rank.id=mine_steps.id where mine_steps.id=mine.id
 union all
 select r.steps,(r.steps/5)::integer,split_part(r.display_name,' ',1),r.avatar,r.vehicle,r.color,r.accessory,r.pos::integer from ranked r where r.pos<=3 and r.id<>mine.id order by 8;
end $$;
revoke all on function public.student_learning_race_progress() from public,anon;
grant execute on function public.student_learning_race_progress() to authenticated;

create or replace function public.set_student_race_style(p_vehicle text,p_color text,p_accessory text) returns void language plpgsql security definer set search_path=public as $$
begin
 if p_vehicle not in('sun-cart','star-rocket','book-friend') or p_color not in('coral','turquoise','sunshine','leaf','berry','sky') or p_accessory not in('star','flag','book','flower','none') then raise exception 'Personalização inválida'; end if;
 update public.students set race_vehicle=p_vehicle,race_color=p_color,race_accessory=p_accessory where id=public.current_student_id() and archived_at is null;
 if not found then raise exception 'Perfil do aluno não encontrado'; end if;
end $$;
revoke all on function public.set_student_race_style(text,text,text) from public,anon;
grant execute on function public.set_student_race_style(text,text,text) to authenticated;
