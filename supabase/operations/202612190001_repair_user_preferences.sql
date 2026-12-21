-- Historical one-time production repair applied on 2026-12-19.
-- Do not rerun. The resulting schema is captured by the active baseline.

begin;

create table if not exists public.user_preferences (
  user_id uuid primary key default auth.uid() references auth.users(id) on delete cascade,
  time_zone text,
  updated_at timestamptz not null default now()
);

alter table public.user_preferences enable row level security;
revoke all on public.user_preferences from public, anon, authenticated;
grant select, insert, update on public.user_preferences to authenticated;

drop policy if exists "Own preferences" on public.user_preferences;
create policy "Own preferences" on public.user_preferences
  for all to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create or replace function public.validate_user_time_zone()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.time_zone is not null and (
    (new.time_zone <> 'UTC' and position('/' in new.time_zone) = 0)
    or new.time_zone like 'posix/%'
    or new.time_zone like 'right/%'
    or not exists (
      select 1
      from pg_catalog.pg_timezone_names
      where name = new.time_zone
    )
  ) then
    raise exception 'INVALID_TIME_ZONE' using errcode = '22023';
  end if;

  new.updated_at := now();
  return new;
end;
$$;

revoke all on function public.validate_user_time_zone() from public, anon, authenticated;

drop trigger if exists validate_user_time_zone on public.user_preferences;
create trigger validate_user_time_zone
before insert or update on public.user_preferences
for each row execute function public.validate_user_time_zone();

insert into public.user_preferences (user_id, time_zone)
select
  users.id,
  users.raw_user_meta_data ->> 'time_zone'
from auth.users
where users.raw_user_meta_data ->> 'time_zone' is not null
  and (
    users.raw_user_meta_data ->> 'time_zone' = 'UTC'
    or position('/' in users.raw_user_meta_data ->> 'time_zone') > 0
  )
  and users.raw_user_meta_data ->> 'time_zone' not like 'posix/%'
  and users.raw_user_meta_data ->> 'time_zone' not like 'right/%'
  and exists (
    select 1
    from pg_catalog.pg_timezone_names
    where name = users.raw_user_meta_data ->> 'time_zone'
  )
on conflict (user_id) do update
set time_zone = excluded.time_zone
where public.user_preferences.time_zone is null;

commit;
