begin;

alter table public.recurring_goals add column pending_rule jsonb;
alter table public.tasks add column skipped_at timestamptz;
-- Earlier clients used archive as a tombstone for skipped occurrences.
update public.tasks set skipped_at = clock_timestamp()
where recurring_goal_id is not null and archived and not completed;

create function public.track_recurring_skip() returns trigger
language plpgsql set search_path = '' as $$
begin
  if new.recurring_goal_id is not null then
    if new.archived and not new.completed then
      new.skipped_at := coalesce(new.skipped_at, clock_timestamp());
    else
      new.skipped_at := null;
    end if;
  end if;
  return new;
end;
$$;
create trigger track_recurring_skip before insert or update on public.tasks
for each row execute function public.track_recurring_skip();

create function public.detach_skipped_task() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.skipped_at is not null and old.skipped_at is null then
    delete from public.booking_tasks bt using public.bookings b, public.sessions s
    where bt.user_id = new.user_id and bt.task_id = new.id and b.id = bt.booking_id
      and s.id = b.session_id and s.starts_at > clock_timestamp();
  end if;
  return new;
end;
$$;
create trigger detach_skipped_task after update on public.tasks
for each row execute function public.detach_skipped_task();

create function public.manage_recurring_goal(
  p_goal_id uuid, p_title text, p_cadence_unit text, p_interval_count integer,
  p_target_count integer, p_ends_on date, p_active boolean
) returns date
language plpgsql security definer set search_path = '' as $$
declare
  g public.recurring_goals%rowtype;
  today date;
  effective date;
  boundary date;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 20261129));
  select * into g from public.recurring_goals where id = p_goal_id and user_id = auth.uid() for update;
  if not found then raise exception 'GOAL_NOT_FOUND'; end if;
  if length(trim(p_title)) not between 1 and 200 or p_cadence_unit not in ('day','week','month')
    or p_interval_count is null or p_interval_count < 1 or p_target_count is null or p_target_count not between 1 and 100
    or p_active is null then raise exception 'INVALID_RULE'; end if;
  today := (clock_timestamp() at time zone g.time_zone)::date;
  if p_ends_on is not null and p_ends_on < greatest(today, g.starts_on) then raise exception 'INVALID_END_DATE'; end if;
  if (g.cadence_unit, g.interval_count, g.target_count) is distinct from (p_cadence_unit, p_interval_count, p_target_count) then
    select period_end into boundary from public.recurring_period_for(g.cadence_unit,g.interval_count,g.starts_on,today);
    -- Never rewrite already materialized periods, including scheduled future work.
    select greatest(today, g.starts_on, coalesce(boundary + 1,today), coalesce(max(period_end) + 1,today)) into effective
      from public.tasks where user_id = auth.uid() and recurring_goal_id = g.id;
    if p_ends_on is not null and p_ends_on < effective then raise exception 'END_BEFORE_NEW_RULE'; end if;
  end if;
  update public.recurring_goals set title = trim(p_title), ends_on = p_ends_on,
    active = p_active, stopped_at = case when p_active then null else clock_timestamp() end, paused_at = null,
    pending_rule = case when effective is null then null else jsonb_build_object(
      'effective_on',effective,'cadence_unit',p_cadence_unit,'interval_count',p_interval_count,'target_count',p_target_count) end
  where id = g.id;
  return effective;
end;
$$;

create or replace function public.ensure_recurring_tasks(p_date date) returns integer
language plpgsql security definer set search_path = '' as $$
declare
  g public.recurring_goals%rowtype;
  period record;
  today date;
  inserted integer;
  total integer := 0;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text, 20261129));
  for g in select * from public.recurring_goals where user_id = auth.uid() and active and stopped_at is null order by id for update loop
    today := (clock_timestamp() at time zone g.time_zone)::date;
    -- Reading history or a future date must never materialize occurrences.
    if p_date is not null and p_date <> today then continue; end if;
    if g.pending_rule is not null and (g.pending_rule->>'effective_on')::date <= today then
      update public.recurring_goals set
        starts_on = (g.pending_rule->>'effective_on')::date,
        cadence_unit = g.pending_rule->>'cadence_unit',
        interval_count = (g.pending_rule->>'interval_count')::integer,
        target_count = (g.pending_rule->>'target_count')::integer,
        pending_rule = null where id = g.id returning * into g;
    end if;
    if today < g.starts_on or (g.ends_on is not null and today > g.ends_on) then continue; end if;
    select * into period from public.recurring_period_for(g.cadence_unit,g.interval_count,g.starts_on,today);
    if not found then continue; end if;
    if exists(select 1 from public.tasks where user_id = auth.uid() and recurring_goal_id = g.id
      and period_start <= period.period_end and period_end >= period.period_start) then continue; end if;
    insert into public.tasks(user_id,id,title,deadline,first_noticed,recurring_goal_id,period_start,period_end,occurrence_number)
    select auth.uid(),nextval('public.weekly_task_ids'),g.title,least(period.period_end,coalesce(g.ends_on,period.period_end)),
      today,g.id,period.period_start,least(period.period_end,coalesce(g.ends_on,period.period_end)),n
    from generate_series(1,g.target_count) n;
    get diagnostics inserted = row_count;
    total := total + inserted;
  end loop;
  return total;
end;
$$;

-- Batch completion is atomic, using the existing completion behavior/triggers.
create function public.set_task_completions(p_task_ids bigint[], p_completed boolean) returns void
language plpgsql security definer set search_path = '' as $$
declare task_id bigint;
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_completed is null or coalesce(cardinality(p_task_ids),0) = 0 then raise exception 'INVALID_TASKS'; end if;
  perform id from public.tasks where user_id = auth.uid() and id = any(p_task_ids) order by id for update;
  if (select count(*) from public.tasks where user_id = auth.uid() and id = any(p_task_ids) and not archived)
    <> (select count(distinct x) from unnest(p_task_ids) x) then raise exception 'INVALID_TASKS'; end if;
  for task_id in select distinct x from unnest(p_task_ids) x loop
    perform public.set_task_completion(task_id, p_completed);
  end loop;
end;
$$;
revoke all on function public.manage_recurring_goal(uuid,text,text,integer,integer,date,boolean) from public,anon;
revoke all on function public.set_task_completions(bigint[],boolean) from public,anon;
grant execute on function public.manage_recurring_goal(uuid,text,text,integer,integer,date,boolean) to authenticated;
grant execute on function public.set_task_completions(bigint[],boolean) to authenticated;
commit;
