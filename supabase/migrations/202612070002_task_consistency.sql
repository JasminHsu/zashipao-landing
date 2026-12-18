begin;
create or replace function public.move_booking_task(p_source uuid,p_target uuid,p_task_id bigint)
returns void language plpgsql security definer set search_path='' as $$
declare u uuid := auth.uid(); n integer;
begin
 if u is null then raise exception 'AUTH_REQUIRED'; end if;
 if p_source = p_target then raise exception 'INVALID_DESTINATION'; end if;
 perform s.id from public.sessions s where s.id in (select session_id from public.bookings where id in (p_source,p_target) and user_id=u) order by s.id for update;
 perform id from public.bookings where id in (p_source,p_target) and user_id=u order by id for update;
 select count(*) into n from public.bookings where id in (p_source,p_target) and user_id=u;
 if n <> 2 then raise exception 'BOOKING_NOT_FOUND'; end if;
 if exists(select 1 from public.bookings b join public.sessions s on s.id=b.session_id where b.id in (p_source,p_target) and s.starts_at <= clock_timestamp()) then raise exception 'SESSION_STARTED'; end if;
 perform id from public.tasks where user_id=u and id=p_task_id and not completed and not archived for update;
 if not found then raise exception 'INVALID_TASKS'; end if;
 if not exists(select 1 from public.booking_tasks where booking_id=p_source and user_id=u and task_id=p_task_id) then raise exception 'SOURCE_CHANGED'; end if;
 insert into public.booking_tasks(booking_id,user_id,task_id) values(p_target,u,p_task_id) on conflict do nothing;
 delete from public.booking_tasks where booking_id=p_source and user_id=u and task_id=p_task_id;
end;
$$;
revoke all on function public.move_booking_task(uuid,uuid,bigint) from public,anon;
grant execute on function public.move_booking_task(uuid,uuid,bigint) to authenticated;
create or replace function public.sync_recurring_task_titles() returns trigger
language plpgsql security definer set search_path='' as $$
begin
 update public.tasks set title=new.title where user_id=new.user_id and recurring_goal_id=new.id;
 return new;
end;
$$;
create trigger sync_recurring_task_titles after update of title on public.recurring_goals
for each row when(old.title is distinct from new.title) execute function public.sync_recurring_task_titles();
revoke all on function public.sync_recurring_task_titles() from public,anon,authenticated;
update public.tasks t set title=g.title from public.recurring_goals g where t.recurring_goal_id=g.id and t.user_id=g.user_id and t.title is distinct from g.title;
-- Completed legacy archives belong in date history. Skipped occurrences stay skipped.
update public.tasks set archived=false where completed and archived and (recurring_goal_id is not null or weekly_goal_id is not null);
commit;
