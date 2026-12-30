create extension if not exists pgcrypto;

create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  display_name text not null default '学习者',
  streak_count integer not null default 0,
  last_study_date date,
  created_at timestamptz not null default now()
);
create table if not exists public.classrooms (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(name) between 2 and 40),
  invite_code text not null unique,
  created_by uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz not null default now()
);
create table if not exists public.classroom_members (
  classroom_id uuid not null references public.classrooms(id) on delete cascade,
  user_id uuid not null references public.profiles(id) on delete cascade,
  role text not null default 'student' check (role in ('teacher','student')),
  joined_at timestamptz not null default now(),
  primary key (classroom_id,user_id)
);
create table if not exists public.study_events (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles(id) on delete cascade,
  points integer not null default 1 check (points between 1 and 5),
  minutes integer not null default 2 check (minutes between 1 and 10),
  created_at timestamptz not null default now()
);
create index if not exists study_events_user_created_idx on public.study_events(user_id,created_at desc);

create or replace function public.is_classroom_member(target_classroom uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from classroom_members where classroom_id=target_classroom and user_id=auth.uid()); $$;
create or replace function public.is_classroom_teacher(target_classroom uuid)
returns boolean language sql stable security definer set search_path=public
as $$ select exists(select 1 from classroom_members where classroom_id=target_classroom and user_id=auth.uid() and role='teacher'); $$;

create or replace function public.create_classroom(classroom_name text)
returns table(id uuid,name text,invite_code text) language plpgsql security definer set search_path=public
as $$
declare new_id uuid; new_code text;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  if char_length(trim(classroom_name))<2 or char_length(trim(classroom_name))>40 then raise exception 'Group name must be 2–40 characters'; end if;
  insert into profiles(id,display_name) values(auth.uid(),coalesce(nullif((select raw_user_meta_data->>'display_name' from auth.users where id=auth.uid()),''),'学习者')) on conflict(id) do nothing;
  loop
    new_code:=upper(substr(encode(gen_random_bytes(5),'hex'),1,6));
    exit when not exists(select 1 from classrooms c where c.invite_code=new_code);
  end loop;
  insert into classrooms(name,invite_code,created_by) values(trim(classroom_name),new_code,auth.uid()) returning classrooms.id into new_id;
  insert into classroom_members(classroom_id,user_id,role) values(new_id,auth.uid(),'teacher');
  return query select c.id,c.name,c.invite_code from classrooms c where c.id=new_id;
end;
$$;

create or replace function public.join_classroom(code text)
returns table(id uuid,name text,invite_code text) language plpgsql security definer set search_path=public
as $$
declare found_id uuid;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  select c.id into found_id from classrooms c where c.invite_code=upper(trim(code));
  if found_id is null then raise exception 'Invite code not found'; end if;
  insert into classroom_members(classroom_id,user_id,role) values(found_id,auth.uid(),'student') on conflict do nothing;
  return query select c.id,c.name,c.invite_code from classrooms c where c.id=found_id;
end;
$$;

create or replace function public.record_study(points_to_add integer default 1,minutes_to_add integer default 2)
returns table(streak_count integer) language plpgsql security definer set search_path=public
as $$
declare old_date date; today_utc date:=(now() at time zone 'utc')::date; new_streak integer;
begin
  if auth.uid() is null then raise exception 'Sign in required'; end if;
  if points_to_add<1 or points_to_add>5 or minutes_to_add<1 or minutes_to_add>10 then raise exception 'Invalid study event'; end if;
  insert into profiles(id,display_name) values(auth.uid(),coalesce(nullif((select raw_user_meta_data->>'display_name' from auth.users where id=auth.uid()),''),'学习者')) on conflict(id) do nothing;
  select p.last_study_date,p.streak_count into old_date,new_streak from profiles p where p.id=auth.uid() for update;
  if old_date is distinct from today_utc then
    if old_date=today_utc-1 then new_streak:=new_streak+1; else new_streak:=1; end if;
    update profiles set last_study_date=today_utc,streak_count=new_streak where id=auth.uid();
  end if;
  insert into study_events(user_id,points,minutes) values(auth.uid(),points_to_add,minutes_to_add);
  return query select new_streak;
end;
$$;

create or replace function public.get_class_leaderboard(target_classroom uuid)
returns table(user_id uuid,display_name text,points bigint,role text) language plpgsql stable security definer set search_path=public
as $$
begin
  if auth.uid() is null or not public.is_classroom_member(target_classroom) then raise exception 'Classroom membership required'; end if;
  return query select p.id,p.display_name,coalesce(sum(e.points),0)::bigint,m.role
    from classroom_members m join profiles p on p.id=m.user_id
    left join study_events e on e.user_id=m.user_id and e.created_at>=date_trunc('week',now())
    where m.classroom_id=target_classroom group by p.id,p.display_name,m.role
    order by coalesce(sum(e.points),0) desc,p.display_name;
end;
$$;
create or replace function public.get_class_members(target_classroom uuid)
returns table(user_id uuid,display_name text,role text,joined_at timestamptz) language plpgsql stable security definer set search_path=public
as $$
begin
  if auth.uid() is null or not public.is_classroom_teacher(target_classroom) then raise exception 'Teacher permission required'; end if;
  return query select m.user_id,p.display_name,m.role,m.joined_at from classroom_members m join profiles p on p.id=m.user_id where m.classroom_id=target_classroom order by m.role,m.joined_at;
end;
$$;
create or replace function public.remove_classroom_member(target_classroom uuid,target_user uuid)
returns void language plpgsql security definer set search_path=public
as $$
begin
  if auth.uid() is null or not public.is_classroom_teacher(target_classroom) then raise exception 'Teacher permission required'; end if;
  if target_user=auth.uid() then raise exception 'Teachers cannot remove themselves'; end if;
  delete from classroom_members where classroom_id=target_classroom and user_id=target_user and role='student';
end;
$$;

alter table public.profiles enable row level security;
alter table public.classrooms enable row level security;
alter table public.classroom_members enable row level security;
alter table public.study_events enable row level security;
drop policy if exists profiles_read_self_or_classmate on public.profiles;
create policy profiles_read_self_or_classmate on public.profiles for select to authenticated using (
  id=auth.uid() or exists(select 1 from classroom_members a join classroom_members b using(classroom_id) where a.user_id=auth.uid() and b.user_id=profiles.id)
);
drop policy if exists profiles_update_self on public.profiles;
create policy profiles_update_self on public.profiles for update to authenticated using(id=auth.uid()) with check(id=auth.uid());
drop policy if exists classrooms_read_members on public.classrooms;
create policy classrooms_read_members on public.classrooms for select to authenticated using(public.is_classroom_member(id));
drop policy if exists members_read_classmates on public.classroom_members;
create policy members_read_classmates on public.classroom_members for select to authenticated using(public.is_classroom_member(classroom_id));
drop policy if exists events_read_self on public.study_events;
create policy events_read_self on public.study_events for select to authenticated using(user_id=auth.uid());
revoke all on function public.create_classroom(text) from public;
revoke all on function public.join_classroom(text) from public;
revoke all on function public.record_study(integer,integer) from public;
revoke all on function public.get_class_leaderboard(uuid) from public;
revoke all on function public.get_class_members(uuid) from public;
revoke all on function public.remove_classroom_member(uuid,uuid) from public;
grant execute on function public.create_classroom(text) to authenticated;
grant execute on function public.join_classroom(text) to authenticated;
grant execute on function public.record_study(integer,integer) to authenticated;
grant execute on function public.get_class_leaderboard(uuid) to authenticated;
grant execute on function public.get_class_members(uuid) to authenticated;
grant execute on function public.remove_classroom_member(uuid,uuid) to authenticated;
grant select on public.profiles,public.classrooms,public.classroom_members,public.study_events to authenticated;
grant update(display_name) on public.profiles to authenticated;
