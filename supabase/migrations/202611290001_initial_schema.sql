-- Turma em Jogo — schema inicial. Execute em projeto Supabase novo.
create extension if not exists pgcrypto with schema extensions;
create type public.point_kind as enum ('ganho','desconto','ajuste','resgate');
create type public.redemption_status as enum ('solicitado','aprovado','entregue','cancelado');

create table public.teachers (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default 'Professora', created_at timestamptz not null default now()
);
create table public.classes (
  id uuid primary key default gen_random_uuid(), teacher_id uuid not null references public.teachers(id) on delete cascade,
  name text not null, period_label text, ranking_enabled boolean not null default true,
  ranking_full_names boolean not null default false, created_at timestamptz not null default now(), archived_at timestamptz,
  unique (teacher_id,name)
);
create table public.students (
  id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classes(id) on delete cascade,
  display_name text not null, avatar text not null default '⭐', qr_token uuid not null default gen_random_uuid() unique,
  auth_user_id uuid unique references auth.users(id) on delete set null,
  archived_at timestamptz, created_at timestamptz not null default now()
);
create table public.student_credentials (
  student_id uuid primary key references public.students(id) on delete cascade,
  pin_hash text not null, failed_attempts integer not null default 0 check(failed_attempts between 0 and 5),
  locked_until timestamptz, updated_at timestamptz not null default now()
);
create table public.point_rules (
  id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classes(id) on delete cascade,
  label text not null, points integer not null check(points <> 0), active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.point_transactions (
  id uuid primary key default gen_random_uuid(), student_id uuid not null references public.students(id),
  class_id uuid not null references public.classes(id), teacher_id uuid references public.teachers(id),
  amount integer not null check(amount <> 0), kind public.point_kind not null, reason text not null,
  is_private boolean not null default false, correction_of uuid references public.point_transactions(id),
  created_at timestamptz not null default now(), created_by uuid references auth.users(id)
);
create index point_transactions_student_date on public.point_transactions(student_id,created_at desc);
create table public.activities (
  id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classes(id) on delete cascade,
  title text not null, points integer not null default 0 check(points>=0), active boolean not null default true,
  created_at timestamptz not null default now()
);
create table public.checkins (
  id uuid primary key default gen_random_uuid(), student_id uuid not null references public.students(id),
  class_id uuid not null references public.classes(id), activity_id uuid references public.activities(id) on delete set null,
  teacher_id uuid not null references public.teachers(id), status text not null default 'confirmado' check(status in ('confirmado','corrigido')),
  transaction_id uuid references public.point_transactions(id), created_at timestamptz not null default now()
);
create table public.rewards (
  id uuid primary key default gen_random_uuid(), class_id uuid not null references public.classes(id) on delete cascade,
  name text not null, description text not null default '', image_path text, price integer not null check(price>0),
  stock integer check(stock is null or stock>=0), active boolean not null default true, created_at timestamptz not null default now()
);
create table public.redemptions (
  id uuid primary key default gen_random_uuid(), student_id uuid not null references public.students(id),
  reward_id uuid not null references public.rewards(id), class_id uuid not null references public.classes(id),
  status public.redemption_status not null default 'solicitado', points_charged integer,
  requested_at timestamptz not null default now(), delivered_at timestamptz, delivered_by uuid references auth.users(id),
  transaction_id uuid references public.point_transactions(id), unique(student_id,reward_id,status) deferrable initially deferred
);

create function public.is_teacher_of(target_class uuid) returns boolean language sql stable security definer set search_path=public as $$
 select exists(select 1 from public.classes c where c.id=target_class and c.teacher_id=auth.uid() and c.archived_at is null)
$$;
create function public.current_student_id() returns uuid language sql stable security definer set search_path=public as $$
 select s.id from public.students s where s.auth_user_id=auth.uid() and s.archived_at is null limit 1
$$;
create function public.student_balance(target_student uuid) returns integer language sql stable security invoker set search_path=public as $$
 select coalesce(sum(amount),0)::integer from public.point_transactions where student_id=target_student
$$;
create function public.add_point_transaction(p_student uuid,p_amount integer,p_reason text,p_kind public.point_kind default 'ganho',p_private boolean default false,p_correction_of uuid default null)
returns public.point_transactions language plpgsql security definer set search_path=public as $$
declare s public.students; c public.classes; result public.point_transactions; current_total integer;
begin
 if auth.uid() is null then raise exception 'Autenticação necessária'; end if;
 select * into s from public.students where id=p_student and archived_at is null;
 if not found then raise exception 'Aluno não encontrado'; end if;
 select * into c from public.classes where id=s.class_id and teacher_id=auth.uid() and archived_at is null;
 if not found then raise exception 'Sem permissão para esta turma'; end if;
 if p_amount=0 or length(trim(p_reason))<2 then raise exception 'Quantidade e motivo obrigatórios'; end if;
 if p_kind='desconto' and p_amount>0 or p_kind in ('ganho','ajuste') and p_amount<0 then raise exception 'Tipo e sinal incompatíveis'; end if;
 select coalesce(sum(amount),0)::integer into current_total from public.point_transactions where student_id=p_student;
 if current_total+p_amount<0 then raise exception 'Saldo insuficiente'; end if;
 insert into public.point_transactions(student_id,class_id,teacher_id,amount,kind,reason,is_private,correction_of,created_by)
 values(p_student,s.class_id,auth.uid(),p_amount,p_kind,p_reason,p_private,p_correction_of,auth.uid()) returning * into result;
 return result;
end $$;
revoke all on function public.add_point_transaction(uuid,integer,text,public.point_kind,boolean,uuid) from public, anon;
grant execute on function public.add_point_transaction(uuid,integer,text,public.point_kind,boolean,uuid) to authenticated;

alter table public.teachers enable row level security; alter table public.classes enable row level security;
alter table public.students enable row level security; alter table public.student_credentials enable row level security;
alter table public.point_rules enable row level security; alter table public.point_transactions enable row level security;
alter table public.activities enable row level security; alter table public.checkins enable row level security;
alter table public.rewards enable row level security; alter table public.redemptions enable row level security;
create policy teacher_self on public.teachers for all using(id=auth.uid()) with check(id=auth.uid());
create policy classes_owner on public.classes for all using(teacher_id=auth.uid()) with check(teacher_id=auth.uid());
create policy students_teacher_or_self_select on public.students for select using(public.is_teacher_of(class_id) or auth_user_id=auth.uid());
create policy students_teacher_write on public.students for all using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
create policy credentials_teacher_only on public.student_credentials for all using(exists(select 1 from public.students s where s.id=student_id and public.is_teacher_of(s.class_id))) with check(exists(select 1 from public.students s where s.id=student_id and public.is_teacher_of(s.class_id)));
create policy rules_owner on public.point_rules for all using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
create policy transactions_visible on public.point_transactions for select using(public.is_teacher_of(class_id) or (student_id=public.current_student_id() and not is_private));
create policy activities_owner on public.activities for all using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
create policy checkins_visible on public.checkins for select using(public.is_teacher_of(class_id) or student_id=public.current_student_id());
create policy checkins_teacher_insert on public.checkins for insert with check(public.is_teacher_of(class_id) and teacher_id=auth.uid());
create policy rewards_visible on public.rewards for select using(public.is_teacher_of(class_id) or (active and exists(select 1 from public.students s where s.id=public.current_student_id() and s.class_id=public.rewards.class_id)));
create policy rewards_teacher_write on public.rewards for all using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
create policy redemptions_visible on public.redemptions for select using(public.is_teacher_of(class_id) or student_id=public.current_student_id());
create policy redemptions_teacher_write on public.redemptions for all using(public.is_teacher_of(class_id)) with check(public.is_teacher_of(class_id));
-- Negar escrita direta do cliente em livro-razão e credenciais. Lançamentos via RPC auditável.
revoke insert,update,delete on public.point_transactions from authenticated,anon;
revoke all on public.student_credentials from authenticated,anon;
revoke insert,update,delete on public.redemptions from authenticated,anon;
