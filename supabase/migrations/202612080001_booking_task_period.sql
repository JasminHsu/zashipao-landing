begin;
create or replace function public.check_booking_task_period() returns trigger
language plpgsql security definer set search_path = '' as $$
declare period_start date; period_end date; zone text; session_day date;
begin
 select t.period_start,t.period_end,g.time_zone into period_start,period_end,zone
 from public.tasks t join public.recurring_goals g on g.id=t.recurring_goal_id and g.user_id=t.user_id
 where t.user_id=new.user_id and t.id=new.task_id;
 if not found then return new; end if;
 select (s.starts_at at time zone zone)::date into session_day
 from public.bookings b join public.sessions s on s.id=b.session_id
 where b.id=new.booking_id and b.user_id=new.user_id;
 if session_day is null or period_start is null or period_end is null or session_day < period_start or session_day > period_end then
   raise exception 'TASK_OUTSIDE_PERIOD';
 end if;
 return new;
end;
$$;
create trigger check_booking_task_period before insert or update on public.booking_tasks
for each row execute function public.check_booking_task_period();
revoke all on function public.check_booking_task_period() from public,anon,authenticated;
commit;
