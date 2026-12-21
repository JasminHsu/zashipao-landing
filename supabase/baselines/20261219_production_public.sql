


SET statement_timeout = 0;
SET lock_timeout = 0;
SET idle_in_transaction_session_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SELECT pg_catalog.set_config('search_path', '', false);
SET check_function_bodies = false;
SET xmloption = content;
SET client_min_messages = warning;
SET row_security = off;


CREATE SCHEMA IF NOT EXISTS "public";


ALTER SCHEMA "public" OWNER TO "pg_database_owner";


COMMENT ON SCHEMA "public" IS 'standard public schema';



CREATE OR REPLACE FUNCTION "public"."book_session"("p_session_id" "uuid", "p_task_ids" bigint[]) RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_booking uuid;
  v_ids bigint[];
  v_count integer;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  -- 同一帳號的預約與取消依序執行，防止跨場次並發檢查同時通過。
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 20261018));
  select * into v_session from public.sessions where id = p_session_id for update;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  if not v_session.is_published or v_session.ends_at <= clock_timestamp() then
    raise exception 'SESSION_CLOSED';
  end if;
  if exists (select 1 from public.bookings where user_id = v_user and session_id = p_session_id) then
    raise exception 'ALREADY_BOOKED';
  end if;
  -- 半開區間 [start,end)：前一場結束當下可以接下一場。
  if exists (
    select 1 from public.bookings b join public.sessions s on s.id = b.session_id
    where b.user_id = v_user
      and s.starts_at < v_session.ends_at
      and s.ends_at > v_session.starts_at
  ) then raise exception 'BOOKING_TIME_CONFLICT'; end if;
  if (select count(*) from public.bookings where session_id = p_session_id) >= v_session.capacity then
    raise exception 'SESSION_FULL';
  end if;
  select array_agg(distinct item) into v_ids from unnest(p_task_ids) as item where item is not null;
  
  -- 鎖定所選待辦，避免檢查後被其他操作刪除或改變狀態。
  perform id from public.tasks where user_id = v_user and id = any(v_ids) order by id for update;
  select count(*) into v_count from public.tasks
    where user_id = v_user and id = any(v_ids) and not completed and not archived;
  if v_count <> cardinality(v_ids) then raise exception 'INVALID_TASKS'; end if;
  insert into public.bookings(user_id, session_id) values (v_user, p_session_id) returning id into v_booking;
  insert into public.booking_tasks(booking_id, user_id, task_id)
    select v_booking, v_user, item from unnest(v_ids) as item;
  insert into public.booking_events(action, booking_id, user_id, session_id, session_title, starts_at, ends_at)
    values ('booked', v_booking, v_user, v_session.id, v_session.title, v_session.starts_at, v_session.ends_at);
  return v_booking;
end;
$$;


ALTER FUNCTION "public"."book_session"("p_session_id" "uuid", "p_task_ids" bigint[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."cancel_booking"("p_booking_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session_id uuid;
  v_session public.sessions%rowtype;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  -- 同一帳號的預約與取消依序執行，防止跨場次並發檢查同時通過。
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text, 20261018));
  select session_id into v_session_id from public.bookings where id = p_booking_id and user_id = v_user;
  if not found then raise exception 'BOOKING_NOT_FOUND'; end if;
  select * into v_session from public.sessions where id = v_session_id for update;
  if v_session.creator_id = v_user then raise exception 'CREATOR_MANAGEMENT_REQUIRED'; end if; if v_session.starts_at <= clock_timestamp() then raise exception 'SESSION_STARTED'; end if;
  delete from public.bookings where id = p_booking_id and user_id = v_user;
  if not found then raise exception 'BOOKING_NOT_FOUND'; end if;
  insert into public.booking_events(action, booking_id, user_id, session_id, session_title, starts_at, ends_at)
    values ('cancelled', p_booking_id, v_user, v_session.id, v_session.title, v_session.starts_at, v_session.ends_at);
end;
$$;


ALTER FUNCTION "public"."cancel_booking"("p_booking_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."check_booking_task_period"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare period_start date; period_end date; zone text; session_day date;
begin
 select t.period_start,t.period_end,g.time_zone into period_start,period_end,zone
 from public.tasks t join public.recurring_goals g on g.id=t.recurring_goal_id and g.user_id=t.user_id
 where t.user_id=new.user_id and t.id=new.task_id;
 if not found then return new; end if;
 select (s.starts_at at time zone zone)::date into session_day
 from public.bookings b join public.sessions s on s.id=b.session_id
 where b.id=new.booking_id and b.user_id=new.user_id;
 if session_day is null or period_start is null or period_end is null or session_day < period_start then
   raise exception 'TASK_OUTSIDE_PERIOD';
 end if;
 return new;
end;
$$;


ALTER FUNCTION "public"."check_booking_task_period"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."claim_hosting_email"("p_template" "jsonb") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v public.hosting_notification_outbox%rowtype; v_email text; v_lease uuid := gen_random_uuid();
begin
  if not exists(select 1 from public.attendance_release_gate where id and validated) then return null; end if;
  -- Never automatically resend after the provider's 24-hour idempotency window.
  update public.hosting_notification_outbox set needs_review=true,last_error='RETRY_WINDOW_EXPIRED'
    where sent_at is null and not needs_review and first_attempt_at < now()-interval '23 hours';
  select o.* into v from public.hosting_notification_outbox o
    join public.hosting_eligibility e on e.user_id=o.user_id
    where o.sent_at is null and not o.needs_review and o.next_attempt_at<=now()
      and (o.lease_until is null or o.lease_until<now())
    order by o.created_at limit 1 for update of o skip locked;
  if not found then return null; end if;
  select email into v_email from auth.users where id=v.user_id and email_confirmed_at is not null;
  if v_email is null or (v.payload is not null and v.payload->>'to' is distinct from v_email) then
    update public.hosting_notification_outbox set needs_review=true,last_error='RECIPIENT_REVIEW' where user_id=v.user_id;
    return null;
  end if;
  if v.attempts>=8 then
    update public.hosting_notification_outbox set needs_review=true,last_error='RETRY_LIMIT' where user_id=v.user_id;
    return null;
  end if;
  update public.hosting_notification_outbox set
    payload=coalesce(payload,jsonb_build_object('from',p_template->>'from','to',v_email,
      'subject',p_template->>'subject','text',p_template->>'text')),
    first_attempt_at=coalesce(first_attempt_at,now()),attempts=attempts+1,
    lease_id=v_lease,lease_until=now()+interval '2 minutes'
    where user_id=v.user_id returning * into v;
  return jsonb_build_object('user_id',v.user_id,'delivery_id',v.delivery_id,'lease_id',v_lease,'payload',v.payload);
end;
$$;


ALTER FUNCTION "public"."claim_hosting_email"("p_template" "jsonb") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_guided_session"("p_kind" "text", "p_starts_at" timestamp with time zone, "p_task_ids" bigint[], "p_title" "text" DEFAULT ''::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_id uuid;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text,1123));
  if not exists(select 1 from public.hosting_eligibility where user_id=v_user) then raise exception 'HOSTING_LOCKED'; end if;
  if (select count(*) from public.sessions where creator_id=v_user and is_published and ends_at>clock_timestamp()) >= 3 then raise exception 'HOSTING_LIMIT'; end if;
  if p_kind is null or p_kind not in ('quiet','hosted') then raise exception 'INVALID_ROOM_KIND'; end if;
  if p_starts_at is null or p_starts_at <= clock_timestamp() or p_starts_at > clock_timestamp()+interval '12 weeks' then raise exception 'INVALID_START'; end if;
  if length(coalesce(p_title,'')) > 80 then raise exception 'TITLE_TOO_LONG'; end if;
  if exists(select 1 from public.bookings b join public.sessions s on s.id=b.session_id where b.user_id=v_user
    and s.starts_at < p_starts_at+interval '55 minutes' and s.ends_at > p_starts_at) then raise exception 'BOOKING_TIME_CONFLICT'; end if;

  insert into public.sessions(title,starts_at,ends_at,capacity,is_published,room_kind,creator_id,host_id,guidance_version)
    values(coalesce(nullif(btrim(p_title),''),'雜事房'),p_starts_at,p_starts_at+interval '55 minutes',5,true,p_kind,v_user,
      case when p_kind='hosted' then v_user else null end,1) returning id into v_id;

  perform public.book_session(v_id,p_task_ids);
  return v_id;
end;
$$;


ALTER FUNCTION "public"."create_guided_session"("p_kind" "text", "p_starts_at" timestamp with time zone, "p_task_ids" bigint[], "p_title" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."create_recurring_goal"("p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date" DEFAULT NULL::"date", "p_time_zone" "text" DEFAULT 'UTC'::"text") RETURNS "uuid"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_id uuid;
  v_today date;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  insert into public.recurring_goals(
    user_id, title, cadence_unit, interval_count, target_count, starts_on, ends_on, time_zone
  ) values (
    v_user, p_title, p_cadence_unit, p_interval_count, p_target_count, p_starts_on, p_ends_on, p_time_zone
  ) returning id, (clock_timestamp() at time zone time_zone)::date into v_id, v_today;
  if p_starts_on <= v_today and (p_ends_on is null or v_today <= p_ends_on) then
    perform public.ensure_recurring_tasks(v_today);
  end if;
  return v_id;
end;
$$;


ALTER FUNCTION "public"."create_recurring_goal"("p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."delete_recurring_goal"("p_goal_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;

  perform 1 from public.recurring_goals
    where id = p_goal_id and user_id = v_user
    for update;
  if not found then raise exception 'GOAL_NOT_FOUND'; end if;

  delete from public.tasks
    where user_id = v_user and recurring_goal_id = p_goal_id;
  delete from public.recurring_goals
    where id = p_goal_id and user_id = v_user;
end;
$$;


ALTER FUNCTION "public"."delete_recurring_goal"("p_goal_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."detach_skipped_task"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$ begin
 if new.skipped_at is not null and old.skipped_at is null then
 delete from public.booking_tasks bt using public.bookings b,public.sessions s where bt.user_id=new.user_id and bt.task_id=new.id and b.id=bt.booking_id and s.id=b.session_id and s.starts_at>clock_timestamp();
 end if; return new; end; $$;


ALTER FUNCTION "public"."detach_skipped_task"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ensure_recurring_tasks"("p_date" "date") RETURNS integer
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare g public.recurring_goals%rowtype; period record; today date; inserted integer; total integer:=0;
begin
 if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text,20261129));
 for g in select * from public.recurring_goals where user_id=auth.uid() and active and stopped_at is null order by id for update loop
 today:=(clock_timestamp() at time zone g.time_zone)::date;
 if p_date is not null and p_date<>today then continue; end if;
 if g.pending_rule is not null and (g.pending_rule->>'effective_on')::date<=today then
 update public.recurring_goals set starts_on=(g.pending_rule->>'effective_on')::date,cadence_unit=g.pending_rule->>'cadence_unit',interval_count=(g.pending_rule->>'interval_count')::integer,target_count=(g.pending_rule->>'target_count')::integer,pending_rule=null where id=g.id returning * into g;
 end if;
 if today<g.starts_on or (g.ends_on is not null and today>g.ends_on) then continue; end if;
 select * into period from public.recurring_period_for(g.cadence_unit,g.interval_count,g.starts_on,today);
 if not found then continue; end if;
 if exists(select 1 from public.tasks where user_id=auth.uid() and recurring_goal_id=g.id and period_start<=period.period_end and period_end>=period.period_start) then continue; end if;
 insert into public.tasks(user_id,id,title,deadline,first_noticed,recurring_goal_id,period_start,period_end,occurrence_number)
 select auth.uid(),nextval('public.weekly_task_ids'),g.title,least(period.period_end,coalesce(g.ends_on,period.period_end)),today,g.id,period.period_start,least(period.period_end,coalesce(g.ends_on,period.period_end)),n from generate_series(1,g.target_count) n;
 get diagnostics inserted=row_count; total:=total+inserted;
 end loop; return total;
end; $$;


ALTER FUNCTION "public"."ensure_recurring_tasks"("p_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."ensure_weekly_tasks"("p_week" "date") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_current date;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  v_current := date_trunc('week', clock_timestamp() at time zone 'Asia/Taipei')::date;
  if p_week is null or p_week not in (v_current, v_current + 7) then raise exception 'INVALID_WEEK'; end if;
  perform public.ensure_recurring_tasks(p_week);
end;
$$;


ALTER FUNCTION "public"."ensure_weekly_tasks"("p_week" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."finish_hosting_email"("p_user_id" "uuid", "p_lease_id" "uuid", "p_message_id" "text", "p_error" "text", "p_permanent" boolean) RETURNS boolean
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.hosting_notification_outbox set
    sent_at=case when p_message_id is not null then now() else sent_at end,
    provider_message_id=coalesce(p_message_id,provider_message_id),
    last_error=left(p_error,100),needs_review=coalesce(p_permanent,false),
    next_attempt_at=now()+make_interval(secs=>least(3600,60*power(2,attempts)::integer)),
    lease_id=null,lease_until=null
    where user_id=p_user_id and lease_id=p_lease_id and sent_at is null;
  return found;
end;
$$;


ALTER FUNCTION "public"."finish_hosting_email"("p_user_id" "uuid", "p_lease_id" "uuid", "p_message_id" "text", "p_error" "text", "p_permanent" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."finish_my_session"("p_session_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_result public.session_results%rowtype;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  -- 與房間更新採同樣順序鎖定：場次、待辦、成果。
  select * into v_session from public.sessions where id = p_session_id for update;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  if not exists (select 1 from public.bookings where session_id = p_session_id and user_id = v_user) then
    raise exception 'BOOKING_REQUIRED';
  end if;
  if clock_timestamp() < v_session.starts_at then raise exception 'SESSION_NOT_STARTED'; end if;
  perform t.id from public.tasks t join public.booking_tasks bt on bt.user_id=t.user_id and bt.task_id=t.id
    join public.bookings b on b.id=bt.booking_id
    where b.session_id=p_session_id and b.user_id=v_user order by t.id for update of t;
  select * into v_result from public.session_results where session_id=p_session_id and user_id=v_user for update;
  if not found then raise exception 'RESULT_UNAVAILABLE'; end if;
  if v_result.finished_at is null and clock_timestamp() < v_result.ends_at then
    update public.session_results set finished_at=clock_timestamp() where booking_id=v_result.booking_id;
  end if;
  delete from public.room_presence where session_id=p_session_id and user_id=v_user;
  return public.get_session_result(p_session_id);
end;
$$;


ALTER FUNCTION "public"."finish_my_session"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_hosting_status"() RETURNS "jsonb"
    LANGUAGE "plpgsql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  return jsonb_build_object(
    'eligible',exists(select 1 from public.hosting_eligibility where user_id=auth.uid()),
    'qualifying_sessions',(select count(*) from public.reconciled_attendance where user_id=auth.uid() and verified_seconds>=2400),
    'pending_sessions',(select count(*) from public.reconciled_attendance where user_id=auth.uid() and pending_connections>0));
end;
$$;


ALTER FUNCTION "public"."get_hosting_status"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_session_result"("p_session_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_result public.session_results%rowtype;
  v_tasks jsonb;
  v_completed integer;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if not exists (select 1 from public.bookings where session_id = p_session_id and user_id = v_user) then
    raise exception 'BOOKING_REQUIRED';
  end if;
  select * into v_result from public.session_results where session_id = p_session_id and user_id = v_user;
  if not found then raise exception 'RESULT_UNAVAILABLE'; end if;
  if v_result.finished_at is null and clock_timestamp() < v_result.ends_at then raise exception 'SESSION_NOT_ENDED'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', task_id, 'title', title, 'completed', completed) order by task_id), '[]'::jsonb),
    count(*) filter (where completed) into v_tasks, v_completed
    from public.session_result_tasks where booking_id = v_result.booking_id;
  return jsonb_build_object('session_id', v_result.session_id, 'title', v_result.title,
    'starts_at', v_result.starts_at, 'ends_at', v_result.ends_at, 'tracking_started_at', v_result.tracking_started_at, 'finished_at', v_result.finished_at,
    'tasks', v_tasks, 'total_count', jsonb_array_length(v_tasks), 'completed_count', v_completed);
end;
$$;


ALTER FUNCTION "public"."get_session_result"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_session_room"("p_session_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_base jsonb; v_metadata jsonb;
begin
  v_base := public.get_session_room_before_guidance(p_session_id);
  select jsonb_build_object('room_kind',s.room_kind,'guidance_version',s.guidance_version,'host_id',s.host_id,
    'host_fallback_reason',s.host_fallback_reason,
    'host_name',coalesce(nullif(left(btrim(u.raw_user_meta_data->>'nickname'),24),''),'夥伴'))
    into v_metadata from public.sessions s left join auth.users u on u.id=s.host_id where s.id=p_session_id;
  return v_base || v_metadata;
end;
$$;


ALTER FUNCTION "public"."get_session_room"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_session_room_before_guidance"("p_session_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_booking uuid;
  v_now timestamptz := clock_timestamp();
  v_tasks jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into v_session from public.sessions where id = p_session_id;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  select id into v_booking from public.bookings where user_id = v_user and session_id = p_session_id;
  if not found then raise exception 'BOOKING_REQUIRED'; end if;
  if not v_session.is_published then raise exception 'SESSION_CLOSED'; end if;
  if v_now < v_session.starts_at then raise exception 'SESSION_NOT_STARTED'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'completed', t.completed) order by t.id), '[]'::jsonb)
    into v_tasks from public.booking_tasks bt join public.tasks t on t.user_id = bt.user_id and t.id = bt.task_id
    where bt.booking_id = v_booking and bt.user_id = v_user;
  return jsonb_build_object('display_name', public.my_session_display_name(p_session_id), 'id', v_session.id, 'title', v_session.title, 'starts_at', v_session.starts_at,
    'finished_at', (select finished_at from public.session_results where booking_id = v_booking), 'ends_at', v_session.ends_at, 'server_time', v_now, 'tasks', v_tasks);
end;
$$;


ALTER FUNCTION "public"."get_session_room_before_guidance"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."get_waiting_session"("p_session_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_booking uuid;
  v_now timestamptz := clock_timestamp();
  v_tasks jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into v_session from public.sessions where id = p_session_id;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  select id into v_booking from public.bookings where session_id = p_session_id and user_id = v_user;
  if not found then raise exception 'BOOKING_REQUIRED'; end if;
  if exists (select 1 from public.session_results where booking_id = v_booking and finished_at is not null) then raise exception 'PARTICIPATION_ENDED'; end if;
  if not v_session.is_published then raise exception 'SESSION_CLOSED'; end if;
  if v_now < v_session.starts_at - interval '5 minutes' then raise exception 'WAITING_NOT_OPEN'; end if;
  if v_now >= v_session.ends_at then raise exception 'SESSION_ENDED'; end if;
  select coalesce(jsonb_agg(jsonb_build_object('id', t.id, 'title', t.title, 'completed', t.completed) order by t.id), '[]'::jsonb)
    into v_tasks from public.booking_tasks bt join public.tasks t on t.user_id = bt.user_id and t.id = bt.task_id
    where bt.booking_id = v_booking and bt.user_id = v_user;
  return jsonb_build_object('id', v_session.id, 'title', v_session.title,
    'starts_at', v_session.starts_at, 'ends_at', v_session.ends_at,
    'server_time', v_now, 'tasks', v_tasks);
end;
$$;


ALTER FUNCTION "public"."get_waiting_session"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."handle_host_booking_removed"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  -- Existing cancellation locks the session. Other participants and their tasks stay intact.
  update public.sessions set host_id=null, room_kind='quiet', host_fallback_reason='booking_cancelled'
    where id=old.session_id and host_id=old.user_id and guidance_version=1 and ends_at>clock_timestamp();
  return old;
end;
$$;


ALTER FUNCTION "public"."handle_host_booking_removed"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."leave_room_presence"("p_session_id" "uuid", "p_tab_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  delete from public.room_presence where session_id = p_session_id and user_id = auth.uid() and tab_id = p_tab_id;
end;
$$;


ALTER FUNCTION "public"."leave_room_presence"("p_session_id" "uuid", "p_tab_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_available_sessions"() RETURNS TABLE("id" "uuid", "title" "text", "starts_at" timestamp with time zone, "ends_at" timestamp with time zone, "capacity" integer, "booked_count" bigint)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select s.id, s.title, s.starts_at, s.ends_at, s.capacity, count(b.id)
  from public.sessions s left join public.bookings b on b.session_id = s.id
  where s.is_published and s.ends_at > now()
  group by s.id order by s.starts_at;
$$;


ALTER FUNCTION "public"."list_available_sessions"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."list_guided_sessions"() RETURNS TABLE("id" "uuid", "title" "text", "starts_at" timestamp with time zone, "ends_at" timestamp with time zone, "capacity" integer, "booked_count" bigint, "room_kind" "text", "guidance_version" integer, "host_name" "text")
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select a.id,a.title,a.starts_at,a.ends_at,a.capacity,a.booked_count,s.room_kind,s.guidance_version,
    case when s.host_id is not null then coalesce(nullif(left(btrim(u.raw_user_meta_data->>'nickname'),24),''),'夥伴') else null end
  from public.list_available_sessions() a join public.sessions s on s.id=a.id
  left join auth.users u on u.id=s.host_id order by a.starts_at;
$$;


ALTER FUNCTION "public"."list_guided_sessions"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."manage_created_session"("p_session_id" "uuid", "p_action" "text", "p_expected_others" integer, "p_starts_at" timestamp with time zone DEFAULT NULL::timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  s public.sessions%rowtype;
  others integer;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text,1123));
  perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(v_user::text,20261018));
  select * into s from public.sessions where id=p_session_id for update;
  if not found or s.creator_id is distinct from v_user then raise exception 'NOT_CREATOR'; end if;
  if not s.is_published or s.ends_at<=clock_timestamp() then raise exception 'SESSION_ENDED'; end if;
  if not exists(select 1 from public.bookings where session_id=s.id and user_id=v_user) then raise exception 'BOOKING_NOT_FOUND'; end if;
  select count(*) into others from public.bookings where session_id=s.id and user_id<>v_user;
  if p_expected_others is distinct from others then raise exception 'PARTICIPANTS_CHANGED'; end if;
  if p_action='reschedule' then
    if s.starts_at<=clock_timestamp() then raise exception 'SESSION_STARTED'; end if;
    if others>0 then raise exception 'HAS_PARTICIPANTS'; end if;
    if p_starts_at is null or p_starts_at<=clock_timestamp() or p_starts_at>clock_timestamp()+interval '12 weeks' then raise exception 'INVALID_START'; end if;
    if exists(select 1 from public.bookings b join public.sessions x on x.id=b.session_id where b.user_id=v_user and x.id<>s.id
      and x.starts_at<p_starts_at+(s.ends_at-s.starts_at) and x.ends_at>p_starts_at) then raise exception 'BOOKING_TIME_CONFLICT'; end if;
    update public.sessions set starts_at=p_starts_at,ends_at=p_starts_at+(s.ends_at-s.starts_at) where id=s.id;
  elsif p_action='exit' then
    -- Keep the session record for audit; unpublish only an unstarted, empty room.
    if others=0 and s.starts_at>clock_timestamp() then
      update public.sessions set is_published=false where id=s.id;
    end if;
    delete from public.bookings where session_id=s.id and user_id=v_user;
    -- The existing host_booking_removed trigger converts hosted rooms to quiet.
  else raise exception 'INVALID_ACTION';
  end if;
end;
$$;


ALTER FUNCTION "public"."manage_created_session"("p_session_id" "uuid", "p_action" "text", "p_expected_others" integer, "p_starts_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."manage_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_active" boolean) RETURNS "date"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare g public.recurring_goals%rowtype; today date; effective date; boundary date;
begin
 if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
 perform pg_catalog.pg_advisory_xact_lock(pg_catalog.hashtextextended(auth.uid()::text,20261129));
 select * into g from public.recurring_goals where id=p_goal_id and user_id=auth.uid() for update;
 if not found then raise exception 'GOAL_NOT_FOUND'; end if;
 if length(trim(p_title)) not between 1 and 200 or p_cadence_unit not in ('day','week','month') or p_interval_count is null or p_interval_count<1 or p_target_count is null or p_target_count not between 1 and 100 or p_active is null then raise exception 'INVALID_RULE'; end if;
 today:=(clock_timestamp() at time zone g.time_zone)::date;
 if p_ends_on is not null and p_ends_on<greatest(today,g.starts_on) then raise exception 'INVALID_END_DATE'; end if;
 if (g.cadence_unit,g.interval_count,g.target_count) is distinct from (p_cadence_unit,p_interval_count,p_target_count) then
 select period_end into boundary from public.recurring_period_for(g.cadence_unit,g.interval_count,g.starts_on,today);
 select greatest(today,g.starts_on,coalesce(boundary+1,today),coalesce(max(period_end)+1,today)) into effective from public.tasks where user_id=auth.uid() and recurring_goal_id=g.id;
 if p_ends_on is not null and p_ends_on<effective then raise exception 'END_BEFORE_NEW_RULE'; end if;
 end if;
 update public.recurring_goals set title=trim(p_title),ends_on=p_ends_on,active=p_active,stopped_at=case when p_active then null else clock_timestamp() end,paused_at=null,pending_rule=case when effective is null then null else jsonb_build_object('effective_on',effective,'cadence_unit',p_cadence_unit,'interval_count',p_interval_count,'target_count',p_target_count) end where id=g.id;
 return effective;
end; $$;


ALTER FUNCTION "public"."manage_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_active" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."move_booking_task"("p_source" "uuid", "p_target" "uuid", "p_task_id" bigint) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."move_booking_task"("p_source" "uuid", "p_target" "uuid", "p_task_id" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."my_session_counts"() RETURNS TABLE("session_id" "uuid", "booked_count" bigint, "capacity" integer)
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select s.id, (select count(*) from public.bookings b where b.session_id=s.id), s.capacity
  from public.sessions s
  where exists(select 1 from public.bookings mine where mine.session_id=s.id and mine.user_id=auth.uid());
$$;


ALTER FUNCTION "public"."my_session_counts"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."my_session_display_name"("p_session_id" "uuid") RETURNS "text"
    LANGUAGE "sql" STABLE SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
  select coalesce(nullif(left(btrim(u.raw_user_meta_data ->> 'nickname'), 24), ''), '夥伴 ' || b.position)
  from (select user_id, row_number() over (order by created_at, id) as position
    from public.bookings where session_id = p_session_id) b
  join auth.users u on u.id = b.user_id
  where b.user_id = auth.uid();
$$;


ALTER FUNCTION "public"."my_session_display_name"("p_session_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."normalize_missing_session_host"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if old.host_id is not null and new.host_id is null and new.room_kind = 'hosted' then
    new.room_kind := 'quiet';
    new.host_fallback_reason := coalesce(new.host_fallback_reason,'account_removed');
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."normalize_missing_session_host"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."purge_expired_room_messages"() RETURNS "void"
    LANGUAGE "sql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
delete from public.room_messages m using public.sessions s where m.session_id=s.id and s.ends_at<=now();
$$;


ALTER FUNCTION "public"."purge_expired_room_messages"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."record_attendance_event"("p_event_id" "text", "p_event_type" "text", "p_session_id" "uuid", "p_user_id" "uuid", "p_room_sid" "text", "p_participant_sid" "text", "p_occurred_at" timestamp with time zone) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_start timestamptz; v_end timestamptz;
  v_seconds double precision; v_pending integer; v_count integer;
begin
  if p_event_id is null or length(p_event_id) not between 1 and 256
    or p_event_type is null or p_event_type not in ('participant_joined','participant_left')
    or p_room_sid is null or length(p_room_sid) not between 1 and 256
    or p_participant_sid is null or length(p_participant_sid) not between 1 and 256
    or p_user_id is null or p_session_id is null or p_occurred_at is null
    or not isfinite(p_occurred_at) or p_occurred_at > clock_timestamp()+interval '5 minutes'
  then raise exception 'INVALID_ATTENDANCE_EVENT'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text,1123));
  -- Deleted accounts/bookings are not resurrected by delayed webhook delivery.
  select s.starts_at,s.ends_at into v_start,v_end from public.sessions s
    join public.bookings b on b.session_id=s.id
    where s.id=p_session_id and b.user_id=p_user_id;
  if not found then return; end if;
  insert into public.attendance_events(event_id,event_type,user_id,session_id,room_sid,participant_sid,occurred_at)
    values(p_event_id,p_event_type,p_user_id,p_session_id,p_room_sid,p_participant_sid,p_occurred_at)
    on conflict do nothing;
  -- Repeated transport delivery is idempotent; contradictory events cannot change credit.
  if not exists(select 1 from public.attendance_events where event_id=p_event_id and event_type=p_event_type
    and user_id=p_user_id and session_id=p_session_id and room_sid=p_room_sid
    and participant_sid=p_participant_sid and occurred_at=p_occurred_at) then
    raise exception 'ATTENDANCE_EVENT_CONFLICT';
  end if;
  with pairs as (
    select room_sid,participant_sid,
      min(occurred_at) filter(where event_type='participant_joined') as joined,
      min(occurred_at) filter(where event_type='participant_left') as departed
    from public.attendance_events where user_id=p_user_id and session_id=p_session_id
    group by room_sid,participant_sid
  ), intervals as (
    select tstzrange(greatest(joined,v_start),least(departed,v_end),'[)') as span
    from pairs where joined is not null and departed is not null
      and greatest(joined,v_start)<least(departed,v_end)
  ), merged as (
    select range_agg(span) as spans from intervals
  )
  select coalesce((select sum(extract(epoch from upper(span)-lower(span)))
    from merged cross join lateral unnest(spans) as span),0),
    (select count(*) from pairs where joined is null or departed is null or departed<joined)
    into v_seconds,v_pending;
  insert into public.reconciled_attendance(user_id,session_id,verified_seconds,pending_connections)
    values(p_user_id,p_session_id,v_seconds,v_pending)
    on conflict(user_id,session_id) do update set verified_seconds=excluded.verified_seconds,
      pending_connections=excluded.pending_connections,updated_at=clock_timestamp();
  select count(*) into v_count from public.reconciled_attendance
    where user_id=p_user_id and verified_seconds>=2400;
  if v_count>=5 and exists(select 1 from public.attendance_release_gate where id and validated) then
    insert into public.hosting_eligibility(user_id) values(p_user_id) on conflict do nothing;
    insert into public.hosting_notification_outbox(user_id) values(p_user_id) on conflict do nothing;
  end if;
end;
$$;


ALTER FUNCTION "public"."record_attendance_event"("p_event_id" "text", "p_event_type" "text", "p_session_id" "uuid", "p_user_id" "uuid", "p_room_sid" "text", "p_participant_sid" "text", "p_occurred_at" timestamp with time zone) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."record_verified_attendance"("p_user_id" "uuid", "p_session_id" "uuid", "p_participant_sid" "text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  raise exception 'ATTENDANCE_WEBHOOK_REQUIRED';
end;
$$;


ALTER FUNCTION "public"."record_verified_attendance"("p_user_id" "uuid", "p_session_id" "uuid", "p_participant_sid" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."recurring_period_for"("p_cadence_unit" "text", "p_interval_count" integer, "p_starts_on" "date", "p_date" "date") RETURNS TABLE("period_start" "date", "period_end" "date")
    LANGUAGE "plpgsql" IMMUTABLE
    SET "search_path" TO ''
    AS $$
declare
  v_anchor date;
  v_bucket integer;
  v_months integer;
begin
  if p_date is null or p_starts_on is null or p_interval_count is null or p_interval_count <= 0 then
    raise exception 'INVALID_PERIOD';
  end if;
  if p_date < p_starts_on then return; end if;

  if p_cadence_unit = 'day' then
    v_bucket := ((p_date - p_starts_on) / p_interval_count);
    period_start := p_starts_on + (v_bucket * p_interval_count);
    period_end := period_start + p_interval_count - 1;
  elsif p_cadence_unit = 'week' then
    v_bucket := ((p_date - p_starts_on) / (7 * p_interval_count));
    period_start := p_starts_on + (v_bucket * 7 * p_interval_count);
    period_end := period_start + (7 * p_interval_count) - 1;
  elsif p_cadence_unit = 'month' then
    v_months := (extract(year from p_date)::integer - extract(year from p_starts_on)::integer) * 12
      + extract(month from p_date)::integer - extract(month from p_starts_on)::integer;
    v_bucket := v_months / p_interval_count;
    v_anchor := (p_starts_on + make_interval(months => v_bucket * p_interval_count))::date;
    if v_anchor > p_date then
      v_bucket := v_bucket - 1;
      v_anchor := (p_starts_on + make_interval(months => v_bucket * p_interval_count))::date;
    end if;
    period_start := v_anchor;
    period_end := (
      p_starts_on + make_interval(months => (v_bucket + 1) * p_interval_count) - interval '1 day'
    )::date;
  else
    raise exception 'INVALID_CADENCE';
  end if;
  return next;
end;
$$;


ALTER FUNCTION "public"."recurring_period_for"("p_cadence_unit" "text", "p_interval_count" integer, "p_starts_on" "date", "p_date" "date") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."rls_auto_enable"() RETURNS "event_trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO 'pg_catalog'
    AS $$
DECLARE
  cmd record;
  tbl name;
BEGIN
  FOR cmd IN
    SELECT *
    FROM pg_event_trigger_ddl_commands()
    WHERE command_tag IN ('CREATE TABLE', 'CREATE TABLE AS', 'SELECT INTO')
      AND object_type IN ('table','partitioned table')
  LOOP
     IF cmd.schema_name IS NOT NULL AND cmd.schema_name IN ('public') AND cmd.schema_name NOT IN ('pg_catalog','information_schema') AND cmd.schema_name NOT LIKE 'pg_toast%' AND cmd.schema_name NOT LIKE 'pg_temp%' THEN
      BEGIN
        SELECT c.relname INTO tbl FROM pg_catalog.pg_class c WHERE c.oid = cmd.objid;
        EXECUTE format('alter table if exists %I.%I enable row level security', cmd.schema_name, tbl);
        RAISE LOG 'rls_auto_enable: enabled RLS on %', cmd.object_identity;
      EXCEPTION
        WHEN OTHERS THEN
          RAISE LOG 'rls_auto_enable: failed to enable RLS on %', cmd.object_identity;
      END;
     ELSE
        RAISE LOG 'rls_auto_enable: skip % (either system schema or not in enforced list: %.)', cmd.object_identity, cmd.schema_name;
     END IF;
  END LOOP;
END;
$$;


ALTER FUNCTION "public"."rls_auto_enable"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."room_chat"("p_session_id" "uuid", "p_id" "uuid" DEFAULT NULL::"uuid", "p_body" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_user uuid := auth.uid(); v_name text; v_existing public.room_messages; v_messages jsonb;
begin
perform public.get_session_room(p_session_id);
if exists(select 1 from public.sessions where id=p_session_id and ends_at<=clock_timestamp()) then raise exception 'SESSION_ENDED'; end if;
if p_body is not null then
if p_id is null or char_length(btrim(p_body)) not between 1 and 500 then raise exception 'INVALID_MESSAGE'; end if;
perform pg_advisory_xact_lock(hashtextextended(v_user::text,731));
select * into v_existing from public.room_messages where id=p_id;
if found then
if v_existing.user_id<>v_user or v_existing.session_id<>p_session_id or v_existing.body<>btrim(p_body) then raise exception 'INVALID_MESSAGE'; end if;
else
if (select count(*) from public.room_messages where user_id=v_user and created_at>clock_timestamp()-interval '10 seconds')>=10 then raise exception 'CHAT_RATE_LIMIT'; end if;
select left(coalesce(nullif(btrim(raw_user_meta_data->>'nickname'),''),nullif(btrim(raw_user_meta_data->>'full_name'),''),nullif(btrim(raw_user_meta_data->>'name'),''),'夥伴'),80) into v_name from auth.users where id=v_user;
insert into public.room_messages(id,session_id,user_id,name,body) values(p_id,p_session_id,v_user,coalesce(v_name,'夥伴'),btrim(p_body));
end if;
end if;
select coalesce(jsonb_agg(jsonb_build_object('id',id,'name',name,'text',body,'own',user_id=v_user) order by created_at,id),'[]'::jsonb) into v_messages from public.room_messages where session_id=p_session_id;
return v_messages;
end;
$$;


ALTER FUNCTION "public"."room_chat"("p_session_id" "uuid", "p_id" "uuid", "p_body" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."room_presence_heartbeat"("p_session_id" "uuid", "p_tab_id" "uuid") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_members jsonb;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_tab_id is null then raise exception 'INVALID_TAB'; end if;
  select * into v_session from public.sessions where id = p_session_id for update;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  if not v_session.is_published or clock_timestamp() < v_session.starts_at - interval '5 minutes'
    or clock_timestamp() >= v_session.ends_at then raise exception 'PRESENCE_CLOSED'; end if;
  if not exists(select 1 from public.bookings where session_id = p_session_id and user_id = v_user) then
    raise exception 'BOOKING_REQUIRED';
  end if;
  if exists (select 1 from public.session_results where session_id=p_session_id and user_id=v_user and finished_at is not null) then raise exception 'PARTICIPATION_ENDED'; end if;
  delete from public.room_presence where session_id = p_session_id and last_seen < clock_timestamp() - interval '60 seconds';
  insert into public.room_presence(session_id, user_id, tab_id, last_seen)
    values(p_session_id, v_user, p_tab_id, clock_timestamp())
    on conflict(session_id,user_id,tab_id) do update set last_seen = excluded.last_seen;
  -- 僅回傳場內代號，不洩露 Email、待辦或其他個人資料。
  select coalesce(jsonb_agg(jsonb_build_object(
    'member_id', member_id, 'label', coalesce(nullif(left(btrim(nickname), 24), ''), '夥伴 ' || position), 'is_self', user_id = v_user
  ) order by position), '[]'::jsonb) into v_members
  from (
    select b.id as member_id, b.user_id, u.raw_user_meta_data ->> 'nickname' as nickname,
      row_number() over (order by b.created_at, b.id) as position,
      exists(select 1 from public.room_presence p where p.session_id = b.session_id and p.user_id = b.user_id
        and p.last_seen > clock_timestamp() - interval '60 seconds') as online
    from public.bookings b join auth.users u on u.id = b.user_id where b.session_id = p_session_id
  ) members where online;
  return jsonb_build_object('members', v_members, 'capacity', v_session.capacity);
end;
$$;


ALTER FUNCTION "public"."room_presence_heartbeat"("p_session_id" "uuid", "p_tab_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."session_reflection"("p_session_id" "uuid", "p_progress" "text" DEFAULT NULL::"text", "p_next_step" "text" DEFAULT NULL::"text") RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_booking uuid; v_result jsonb; v_task bigint; v_next text := trim(coalesce(p_next_step,''));
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  if not exists (select 1 from public.bookings where session_id=p_session_id and user_id=auth.uid()) then raise exception 'BOOKING_REQUIRED'; end if;
  if exists (select 1 from public.sessions where id=p_session_id and starts_at>clock_timestamp()) then raise exception 'SESSION_NOT_STARTED'; end if;
  select booking_id into strict v_booking from public.session_results where session_id=p_session_id and user_id=auth.uid() for update;
  if p_progress is not null or p_next_step is not null then
    if (p_progress is not null and p_progress not in ('done','partial','pause')) or char_length(v_next)>500 then raise exception 'INVALID_REFLECTION'; end if;
    select next_task_id into v_task from public.session_reflections where booking_id=v_booking;
    if v_next <> '' then
      if v_task is not null then
        update public.tasks set title=v_next where user_id=auth.uid() and id=v_task;
        if not found then v_task := null; end if;
      end if;
      if v_task is null then
        loop
          v_task := floor(extract(epoch from clock_timestamp())*1000000)::bigint;
          insert into public.tasks(user_id,id,title) values(auth.uid(),v_task,v_next) on conflict(user_id,id) do nothing;
          exit when found;
        end loop;
      end if;
    end if;
    insert into public.session_reflections(booking_id,user_id,progress,next_step,next_task_id)
    values(v_booking,auth.uid(),p_progress,v_next,v_task)
    on conflict(booking_id) do update set progress=excluded.progress,next_step=excluded.next_step,next_task_id=excluded.next_task_id,updated_at=now();
  end if;
  select jsonb_build_object('progress',progress,'next_step',next_step,'next_task_id',next_task_id) into v_result from public.session_reflections where booking_id=v_booking and user_id=auth.uid();
  return v_result;
end;
$$;


ALTER FUNCTION "public"."session_reflection"("p_session_id" "uuid", "p_progress" "text", "p_next_step" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."session_review_tasks"("p_session_id" "uuid", "p_complete_task" bigint DEFAULT NULL::bigint) RETURNS "jsonb"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare r public.session_results%rowtype; result jsonb;
begin
 if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
 select * into r from public.session_results where session_id=p_session_id and user_id=auth.uid() for update;
 if not found then raise exception 'BOOKING_REQUIRED'; end if;
 if r.starts_at>clock_timestamp() then raise exception 'SESSION_NOT_STARTED'; end if;
 if p_complete_task is not null then
  if not exists(select 1 from public.session_result_tasks where booking_id=r.booking_id and task_id=p_complete_task) then raise exception 'INVALID_TASKS'; end if;
  -- Explicit correction by this participant; never rewrite other historical sessions.
  update public.tasks set completed=true where user_id=auth.uid() and id=p_complete_task;
  update public.session_result_tasks set completed=true where booking_id=r.booking_id and task_id=p_complete_task;
 end if;
 select coalesce(jsonb_agg(jsonb_build_object('id',task_id,'title',title,'completed',completed) order by task_id),'[]'::jsonb) into result from public.session_result_tasks where booking_id=r.booking_id;
 return jsonb_build_object('title',r.title,'starts_at',r.starts_at,'ends_at',r.ends_at,'ongoing',r.ends_at>clock_timestamp(),'tasks',result);
end; $$;


ALTER FUNCTION "public"."session_review_tasks"("p_session_id" "uuid", "p_complete_task" bigint) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_room_task_completed"("p_session_id" "uuid", "p_task_id" bigint, "p_completed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session public.sessions%rowtype;
  v_booking uuid;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_completed is null then raise exception 'INVALID_STATE'; end if;
  select * into v_session from public.sessions where id = p_session_id for update;
  if not found then raise exception 'SESSION_NOT_FOUND'; end if;
  if not v_session.is_published then raise exception 'SESSION_CLOSED'; end if;
  if clock_timestamp() < v_session.starts_at then raise exception 'SESSION_NOT_STARTED'; end if;
  if clock_timestamp() >= v_session.ends_at then raise exception 'SESSION_ENDED'; end if;
  select id into v_booking from public.bookings where user_id = v_user and session_id = p_session_id;
  if not found then raise exception 'BOOKING_REQUIRED'; end if;
  if exists (select 1 from public.session_results where booking_id = v_booking and finished_at is not null) then raise exception 'PARTICIPATION_ENDED'; end if;
  if not exists (select 1 from public.booking_tasks where booking_id = v_booking and user_id = v_user and task_id = p_task_id) then
    raise exception 'INVALID_TASKS';
  end if;
  update public.tasks set completed = p_completed where user_id = v_user and id = p_task_id;
  if not found then raise exception 'INVALID_TASKS'; end if;
end;
$$;


ALTER FUNCTION "public"."set_room_task_completed"("p_session_id" "uuid", "p_task_id" bigint, "p_completed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_task_completion"("p_task_id" bigint, "p_completed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  if p_completed is null then raise exception 'INVALID_STATE'; end if;
  update public.tasks set completed = p_completed
    where user_id = v_user and id = p_task_id;
  if not found then raise exception 'TASK_NOT_FOUND'; end if;
end;
$$;


ALTER FUNCTION "public"."set_task_completion"("p_task_id" bigint, "p_completed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."set_task_completions"("p_task_ids" bigint[], "p_completed" boolean) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$ declare task_id bigint; begin
 if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
 if p_completed is null or coalesce(cardinality(p_task_ids),0)=0 then raise exception 'INVALID_TASKS'; end if;
 perform id from public.tasks where user_id=auth.uid() and id=any(p_task_ids) order by id for update;
 if (select count(*) from public.tasks where user_id=auth.uid() and id=any(p_task_ids) and not archived)<>(select count(distinct x) from unnest(p_task_ids) x) then raise exception 'INVALID_TASKS'; end if;
 for task_id in select distinct x from unnest(p_task_ids) x loop perform public.set_task_completion(task_id,p_completed); end loop;
end; $$;


ALTER FUNCTION "public"."set_task_completions"("p_task_ids" bigint[], "p_completed" boolean) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."stop_recurring_goal"("p_goal_id" "uuid") RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare v_user uuid := auth.uid();
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  update public.recurring_goals
    set active = false, paused_at = null, stopped_at = clock_timestamp()
    where id = p_goal_id and user_id = v_user and stopped_at is null;
  if not found then raise exception 'GOAL_NOT_FOUND'; end if;
end;
$$;


ALTER FUNCTION "public"."stop_recurring_goal"("p_goal_id" "uuid") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_recurring_task_titles"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
 update public.tasks set title=new.title where user_id=new.user_id and recurring_goal_id=new.id;
 return new;
end;
$$;


ALTER FUNCTION "public"."sync_recurring_task_titles"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_task_completed_at"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  if not new.completed then
    new.completed_at := null;
  elsif tg_op = 'INSERT' then
    new.completed_at := coalesce(new.completed_at, clock_timestamp());
  elsif new.completed is distinct from old.completed then
    new.completed_at := clock_timestamp();
  else
    new.completed_at := old.completed_at;
  end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."sync_task_completed_at"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."sync_weekly_goal_to_recurring"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.recurring_goals(
    id, user_id, title, cadence_unit, interval_count, target_count,
    starts_on, time_zone, active, paused_at, created_at
  ) values (
    new.id, new.user_id, new.title, 'week', 1, new.weekly_count,
    date_trunc('week', new.created_at at time zone 'Asia/Taipei')::date,
    'Asia/Taipei', new.active, case when new.active then null else clock_timestamp() end, new.created_at
  )
  on conflict (id) do update set
    title = excluded.title,
    target_count = excluded.target_count,
    active = excluded.active,
    paused_at = case when excluded.active then null else coalesce(public.recurring_goals.paused_at, clock_timestamp()) end;
  return new;
end;
$$;


ALTER FUNCTION "public"."sync_weekly_goal_to_recurring"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."track_booking_result"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  insert into public.session_results(booking_id, user_id, session_id, title, starts_at, ends_at)
    select new.id, new.user_id, s.id, s.title, s.starts_at, s.ends_at
    from public.sessions s where s.id = new.session_id and s.ends_at > clock_timestamp();
  return new;
end;
$$;


ALTER FUNCTION "public"."track_booking_result"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."track_recurring_skip"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$ begin
 if new.recurring_goal_id is not null then
 if new.archived and not new.completed then new.skipped_at:=coalesce(new.skipped_at,clock_timestamp()); else new.skipped_at:=null; end if;
 end if; return new; end; $$;


ALTER FUNCTION "public"."track_recurring_skip"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."track_result_assignment"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  if tg_op = 'DELETE' then
    delete from public.session_result_tasks rt using public.session_results r
      where rt.booking_id = old.booking_id and rt.task_id = old.task_id
        and r.booking_id = rt.booking_id and r.finished_at is null and r.ends_at > clock_timestamp();
    return old;
  end if;
  insert into public.session_result_tasks(booking_id, task_id, title, completed)
    select new.booking_id, t.id, t.title, t.completed from public.tasks t
    join public.session_results r on r.booking_id = new.booking_id
    where t.user_id = new.user_id and t.id = new.task_id and r.finished_at is null and r.ends_at > clock_timestamp()
    on conflict (booking_id, task_id) do update set title = excluded.title, completed = excluded.completed;
  return new;
end;
$$;


ALTER FUNCTION "public"."track_result_assignment"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."track_result_schedule"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.session_results set title = new.title, starts_at = new.starts_at, ends_at = new.ends_at
    where session_id = new.id and finished_at is null and ends_at > clock_timestamp();
  return new;
end;
$$;


ALTER FUNCTION "public"."track_result_schedule"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."track_result_task"() RETURNS "trigger"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
begin
  update public.session_result_tasks rt set title = new.title, completed = new.completed
    from public.session_results r where r.booking_id = rt.booking_id
      and r.user_id = new.user_id and rt.task_id = new.id and r.finished_at is null and r.ends_at > clock_timestamp();
  return new;
end;
$$;


ALTER FUNCTION "public"."track_result_task"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_booking_tasks"("p_booking_id" "uuid", "p_task_ids" bigint[]) RETURNS "void"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_session_id uuid;
  v_start timestamptz;
  v_ids bigint[];
  v_count integer;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  select session_id into v_session_id from public.bookings
    where id = p_booking_id and user_id = v_user;
  if not found then raise exception 'BOOKING_NOT_FOUND'; end if;

  -- 與預約／取消共用鎖定順序，避免同時取消與編輯。
  select starts_at into v_start from public.sessions where id = v_session_id for update;
  if v_start <= clock_timestamp() then raise exception 'SESSION_STARTED'; end if;
  perform id from public.bookings where id = p_booking_id and user_id = v_user for update;
  if not found then raise exception 'BOOKING_NOT_FOUND'; end if;

  select array_agg(distinct item) into v_ids from unnest(p_task_ids) as item where item is not null;
  
  perform id from public.tasks where user_id = v_user and id = any(v_ids) order by id for update;
  select count(*) into v_count from public.tasks
    where user_id = v_user and id = any(v_ids) and not completed and not archived;
  if v_count <> cardinality(v_ids) then raise exception 'INVALID_TASKS'; end if;

  delete from public.booking_tasks where booking_id = p_booking_id and user_id = v_user;
  insert into public.booking_tasks(booking_id, user_id, task_id)
    select p_booking_id, v_user, item from unnest(v_ids) as item;
end;
$$;


ALTER FUNCTION "public"."update_booking_tasks"("p_booking_id" "uuid", "p_task_ids" bigint[]) OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_time_zone" "text") RETURNS "date"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_goal public.recurring_goals%rowtype;
  v_effective date;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into v_goal from public.recurring_goals
    where id = p_goal_id and user_id = v_user and stopped_at is null for update;
  if not found then raise exception 'GOAL_NOT_FOUND'; end if;

  v_effective := greatest(
    (clock_timestamp() at time zone p_time_zone)::date,
    v_goal.starts_on
  );
  if p_ends_on is not null and p_ends_on < v_effective then raise exception 'INVALID_END_DATE'; end if;

  update public.recurring_goals set
    title = p_title,
    cadence_unit = p_cadence_unit,
    interval_count = p_interval_count,
    target_count = p_target_count,
    starts_on = v_effective,
    ends_on = p_ends_on,
    time_zone = p_time_zone
  where id = p_goal_id and user_id = v_user;
  return v_effective;
end;
$$;


ALTER FUNCTION "public"."update_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_time_zone" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."update_recurring_goal_v2"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") RETURNS "date"
    LANGUAGE "plpgsql" SECURITY DEFINER
    SET "search_path" TO ''
    AS $$
declare
  v_user uuid := auth.uid();
  v_goal public.recurring_goals%rowtype;
  v_today date;
begin
  if v_user is null then raise exception 'AUTH_REQUIRED'; end if;
  select * into v_goal from public.recurring_goals
    where id = p_goal_id and user_id = v_user and stopped_at is null for update;
  if not found then raise exception 'GOAL_NOT_FOUND'; end if;

  v_today := (clock_timestamp() at time zone p_time_zone)::date;
  if p_starts_on is null or p_starts_on < v_today then raise exception 'INVALID_START_DATE'; end if;
  if p_ends_on is not null and p_ends_on < p_starts_on then raise exception 'INVALID_END_DATE'; end if;

  update public.recurring_goals set
    title = p_title,
    cadence_unit = p_cadence_unit,
    interval_count = p_interval_count,
    target_count = p_target_count,
    starts_on = p_starts_on,
    ends_on = p_ends_on,
    time_zone = p_time_zone
  where id = p_goal_id and user_id = v_user;
  return p_starts_on;
end;
$$;


ALTER FUNCTION "public"."update_recurring_goal_v2"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_recurring_goal"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
begin
  new.title := btrim(new.title);
  if new.time_zone in ('PST', 'PDT') or not exists (
    select 1 from pg_catalog.pg_timezone_names where name = new.time_zone
  ) then
    raise exception 'INVALID_TIME_ZONE';
  end if;
  if new.stopped_at is not null then new.active := false; end if;
  if tg_op = 'UPDATE' then new.updated_at := clock_timestamp(); end if;
  return new;
end;
$$;


ALTER FUNCTION "public"."validate_recurring_goal"() OWNER TO "postgres";


CREATE OR REPLACE FUNCTION "public"."validate_user_time_zone"() RETURNS "trigger"
    LANGUAGE "plpgsql"
    SET "search_path" TO ''
    AS $$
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


ALTER FUNCTION "public"."validate_user_time_zone"() OWNER TO "postgres";

SET default_tablespace = '';

SET default_table_access_method = "heap";


CREATE TABLE IF NOT EXISTS "public"."attendance_events" (
    "event_id" "text" NOT NULL,
    "event_type" "text" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "room_sid" "text" NOT NULL,
    "participant_sid" "text" NOT NULL,
    "occurred_at" timestamp with time zone NOT NULL,
    "received_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "attendance_events_event_type_check" CHECK (("event_type" = ANY (ARRAY['participant_joined'::"text", 'participant_left'::"text"])))
);


ALTER TABLE "public"."attendance_events" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."attendance_release_gate" (
    "id" boolean DEFAULT true NOT NULL,
    "validated" boolean DEFAULT false NOT NULL,
    CONSTRAINT "attendance_release_gate_id_check" CHECK ("id")
);


ALTER TABLE "public"."attendance_release_gate" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."booking_events" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "occurred_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    "action" "text" NOT NULL,
    "booking_id" "uuid" NOT NULL,
    "user_id" "uuid",
    "session_id" "uuid" NOT NULL,
    "session_title" "text" NOT NULL,
    "starts_at" timestamp with time zone NOT NULL,
    "ends_at" timestamp with time zone NOT NULL,
    CONSTRAINT "booking_events_action_check" CHECK (("action" = ANY (ARRAY['booked'::"text", 'cancelled'::"text"])))
);


ALTER TABLE "public"."booking_events" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."booking_tasks" (
    "booking_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "task_id" bigint NOT NULL
);


ALTER TABLE "public"."booking_tasks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."bookings" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."bookings" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."hosting_eligibility" (
    "user_id" "uuid" NOT NULL,
    "unlocked_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."hosting_eligibility" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."hosting_notification_outbox" (
    "user_id" "uuid" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "sent_at" timestamp with time zone,
    "provider_message_id" "text",
    "delivery_id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "payload" "jsonb",
    "first_attempt_at" timestamp with time zone,
    "next_attempt_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "attempts" integer DEFAULT 0 NOT NULL,
    "lease_id" "uuid",
    "lease_until" timestamp with time zone,
    "needs_review" boolean DEFAULT false NOT NULL,
    "last_error" "text"
);


ALTER TABLE "public"."hosting_notification_outbox" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."reconciled_attendance" (
    "user_id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "verified_seconds" double precision DEFAULT 0 NOT NULL,
    "pending_connections" integer DEFAULT 0 NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."reconciled_attendance" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."recurring_goals" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "title" "text" NOT NULL,
    "cadence_unit" "text" NOT NULL,
    "interval_count" integer DEFAULT 1 NOT NULL,
    "target_count" integer DEFAULT 1 NOT NULL,
    "starts_on" "date" NOT NULL,
    "ends_on" "date",
    "time_zone" "text" NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "paused_at" timestamp with time zone,
    "stopped_at" timestamp with time zone,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "pending_rule" "jsonb",
    CONSTRAINT "recurring_goals_cadence_check" CHECK (("cadence_unit" = ANY (ARRAY['day'::"text", 'week'::"text", 'month'::"text"]))),
    CONSTRAINT "recurring_goals_date_check" CHECK ((("ends_on" IS NULL) OR ("ends_on" >= "starts_on"))),
    CONSTRAINT "recurring_goals_interval_check" CHECK (("interval_count" > 0)),
    CONSTRAINT "recurring_goals_state_check" CHECK ((("stopped_at" IS NULL) OR ("active" = false))),
    CONSTRAINT "recurring_goals_target_check" CHECK ((("target_count" > 0) AND ("target_count" <= 100))),
    CONSTRAINT "recurring_goals_title_check" CHECK ((("length"(TRIM(BOTH FROM "title")) >= 1) AND ("length"(TRIM(BOTH FROM "title")) <= 200)))
);


ALTER TABLE "public"."recurring_goals" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."room_messages" (
    "id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "name" "text" NOT NULL,
    "body" "text" NOT NULL,
    "created_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    CONSTRAINT "room_messages_body_check" CHECK ((("char_length"("body") >= 1) AND ("char_length"("body") <= 500)))
);


ALTER TABLE "public"."room_messages" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."room_presence" (
    "session_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "tab_id" "uuid" NOT NULL,
    "last_seen" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."room_presence" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."session_attendance" (
    "user_id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "participant_sid" "text" NOT NULL,
    "last_verified_at" timestamp with time zone NOT NULL,
    "verified_seconds" double precision DEFAULT 0 NOT NULL,
    "qualified_at" timestamp with time zone,
    CONSTRAINT "session_attendance_verified_seconds_check" CHECK (("verified_seconds" >= (0)::double precision))
);


ALTER TABLE "public"."session_attendance" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."session_reflections" (
    "booking_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "progress" "text",
    "next_step" "text" DEFAULT ''::"text" NOT NULL,
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "next_task_id" bigint,
    CONSTRAINT "session_reflections_next_step_check" CHECK (("char_length"("next_step") <= 500)),
    CONSTRAINT "session_reflections_progress_check" CHECK (("progress" = ANY (ARRAY['done'::"text", 'partial'::"text", 'pause'::"text"])))
);


ALTER TABLE "public"."session_reflections" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."session_result_tasks" (
    "booking_id" "uuid" NOT NULL,
    "task_id" bigint NOT NULL,
    "title" "text" NOT NULL,
    "completed" boolean NOT NULL
);


ALTER TABLE "public"."session_result_tasks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."session_results" (
    "booking_id" "uuid" NOT NULL,
    "user_id" "uuid" NOT NULL,
    "session_id" "uuid" NOT NULL,
    "title" "text" NOT NULL,
    "starts_at" timestamp with time zone NOT NULL,
    "ends_at" timestamp with time zone NOT NULL,
    "tracking_started_at" timestamp with time zone DEFAULT "clock_timestamp"() NOT NULL,
    "finished_at" timestamp with time zone
);


ALTER TABLE "public"."session_results" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."sessions" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "title" "text" NOT NULL,
    "starts_at" timestamp with time zone NOT NULL,
    "ends_at" timestamp with time zone NOT NULL,
    "capacity" integer DEFAULT 5 NOT NULL,
    "is_published" boolean DEFAULT false NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "room_kind" "text" DEFAULT 'quiet'::"text" NOT NULL,
    "creator_id" "uuid",
    "host_id" "uuid",
    "guidance_version" integer DEFAULT 0 NOT NULL,
    "host_fallback_reason" "text",
    CONSTRAINT "guided_duration" CHECK ((("guidance_version" = 0) OR ("ends_at" = ("starts_at" + '00:55:00'::interval)))),
    CONSTRAINT "sessions_capacity_check" CHECK ((("capacity" >= 1) AND ("capacity" <= 5))),
    CONSTRAINT "sessions_check" CHECK (("ends_at" > "starts_at")),
    CONSTRAINT "sessions_guidance_version_check" CHECK (("guidance_version" = ANY (ARRAY[0, 1]))),
    CONSTRAINT "sessions_host_fallback_reason_check" CHECK (("host_fallback_reason" = ANY (ARRAY['booking_cancelled'::"text", 'account_removed'::"text"]))),
    CONSTRAINT "sessions_room_kind_check" CHECK (("room_kind" = ANY (ARRAY['quiet'::"text", 'hosted'::"text"])))
);


ALTER TABLE "public"."sessions" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."tasks" (
    "user_id" "uuid" NOT NULL,
    "id" bigint NOT NULL,
    "title" "text" NOT NULL,
    "deadline" "date",
    "first_noticed" "date" DEFAULT CURRENT_DATE NOT NULL,
    "completed" boolean DEFAULT false NOT NULL,
    "archived" boolean DEFAULT false NOT NULL,
    "priority" boolean DEFAULT false NOT NULL,
    "note" "text",
    "sort_order" integer,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    "weekly_goal_id" "uuid",
    "occurrence_week" "date",
    "occurrence_number" integer,
    "recurring_goal_id" "uuid",
    "period_start" "date",
    "period_end" "date",
    "completed_at" timestamp with time zone,
    "skipped_at" timestamp with time zone,
    CONSTRAINT "task_occurrence_shape" CHECK (((("recurring_goal_id" IS NULL) AND ("period_start" IS NULL) AND ("period_end" IS NULL) AND ("weekly_goal_id" IS NULL) AND ("occurrence_week" IS NULL) AND ("occurrence_number" IS NULL)) OR (("recurring_goal_id" IS NOT NULL) AND ("period_start" IS NOT NULL) AND ("period_end" IS NOT NULL) AND ("period_end" >= "period_start") AND ("occurrence_number" > 0) AND ((("weekly_goal_id" IS NULL) AND ("occurrence_week" IS NULL)) OR (("weekly_goal_id" IS NOT NULL) AND ("occurrence_week" = "period_start")))))),
    CONSTRAINT "tasks_id_check" CHECK ((("id" > 0) AND ("id" <= '9007199254740991'::bigint))),
    CONSTRAINT "tasks_title_check" CHECK (("char_length"(TRIM(BOTH FROM "title")) > 0))
);


ALTER TABLE "public"."tasks" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."user_preferences" (
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "time_zone" "text",
    "updated_at" timestamp with time zone DEFAULT "now"() NOT NULL
);


ALTER TABLE "public"."user_preferences" OWNER TO "postgres";


CREATE TABLE IF NOT EXISTS "public"."weekly_goals" (
    "id" "uuid" DEFAULT "gen_random_uuid"() NOT NULL,
    "user_id" "uuid" DEFAULT "auth"."uid"() NOT NULL,
    "title" "text" NOT NULL,
    "weekly_count" integer NOT NULL,
    "active" boolean DEFAULT true NOT NULL,
    "created_at" timestamp with time zone DEFAULT "now"() NOT NULL,
    CONSTRAINT "weekly_goals_title_check" CHECK ((("length"(TRIM(BOTH FROM "title")) >= 1) AND ("length"(TRIM(BOTH FROM "title")) <= 200))),
    CONSTRAINT "weekly_goals_weekly_count_check" CHECK ((("weekly_count" >= 1) AND ("weekly_count" <= 7)))
);


ALTER TABLE "public"."weekly_goals" OWNER TO "postgres";


CREATE SEQUENCE IF NOT EXISTS "public"."weekly_task_ids"
    START WITH 1000000000000000
    INCREMENT BY 1
    NO MINVALUE
    MAXVALUE 9007199254740991
    CACHE 1;


ALTER SEQUENCE "public"."weekly_task_ids" OWNER TO "postgres";


ALTER TABLE ONLY "public"."attendance_events"
    ADD CONSTRAINT "attendance_events_pkey" PRIMARY KEY ("event_id");



ALTER TABLE ONLY "public"."attendance_events"
    ADD CONSTRAINT "attendance_events_room_sid_participant_sid_event_type_key" UNIQUE ("room_sid", "participant_sid", "event_type");



ALTER TABLE ONLY "public"."attendance_release_gate"
    ADD CONSTRAINT "attendance_release_gate_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."booking_events"
    ADD CONSTRAINT "booking_events_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."booking_tasks"
    ADD CONSTRAINT "booking_tasks_pkey" PRIMARY KEY ("booking_id", "task_id");



ALTER TABLE ONLY "public"."bookings"
    ADD CONSTRAINT "bookings_id_user_id_key" UNIQUE ("id", "user_id");



ALTER TABLE ONLY "public"."bookings"
    ADD CONSTRAINT "bookings_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."bookings"
    ADD CONSTRAINT "bookings_user_id_session_id_key" UNIQUE ("user_id", "session_id");



ALTER TABLE ONLY "public"."hosting_eligibility"
    ADD CONSTRAINT "hosting_eligibility_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."hosting_notification_outbox"
    ADD CONSTRAINT "hosting_notification_outbox_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."reconciled_attendance"
    ADD CONSTRAINT "reconciled_attendance_pkey" PRIMARY KEY ("user_id", "session_id");



ALTER TABLE ONLY "public"."recurring_goals"
    ADD CONSTRAINT "recurring_goals_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."recurring_goals"
    ADD CONSTRAINT "recurring_goals_user_id_id_key" UNIQUE ("user_id", "id");



ALTER TABLE ONLY "public"."room_messages"
    ADD CONSTRAINT "room_messages_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."room_presence"
    ADD CONSTRAINT "room_presence_pkey" PRIMARY KEY ("session_id", "user_id", "tab_id");



ALTER TABLE ONLY "public"."session_attendance"
    ADD CONSTRAINT "session_attendance_pkey" PRIMARY KEY ("user_id", "session_id");



ALTER TABLE ONLY "public"."session_reflections"
    ADD CONSTRAINT "session_reflections_pkey" PRIMARY KEY ("booking_id");



ALTER TABLE ONLY "public"."session_result_tasks"
    ADD CONSTRAINT "session_result_tasks_pkey" PRIMARY KEY ("booking_id", "task_id");



ALTER TABLE ONLY "public"."session_results"
    ADD CONSTRAINT "session_results_pkey" PRIMARY KEY ("booking_id");



ALTER TABLE ONLY "public"."sessions"
    ADD CONSTRAINT "sessions_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."tasks"
    ADD CONSTRAINT "tasks_pkey" PRIMARY KEY ("user_id", "id");



ALTER TABLE ONLY "public"."user_preferences"
    ADD CONSTRAINT "user_preferences_pkey" PRIMARY KEY ("user_id");



ALTER TABLE ONLY "public"."weekly_goals"
    ADD CONSTRAINT "weekly_goals_pkey" PRIMARY KEY ("id");



ALTER TABLE ONLY "public"."weekly_goals"
    ADD CONSTRAINT "weekly_goals_user_id_id_key" UNIQUE ("user_id", "id");



CREATE INDEX "attendance_events_account_session" ON "public"."attendance_events" USING "btree" ("user_id", "session_id");



CREATE INDEX "booking_events_booking_idx" ON "public"."booking_events" USING "btree" ("booking_id");



CREATE INDEX "booking_events_user_time_idx" ON "public"."booking_events" USING "btree" ("user_id", "occurred_at" DESC);



CREATE INDEX "booking_tasks_owner_task_idx" ON "public"."booking_tasks" USING "btree" ("user_id", "task_id");



CREATE INDEX "bookings_session_id_idx" ON "public"."bookings" USING "btree" ("session_id");



CREATE INDEX "room_messages_session_order" ON "public"."room_messages" USING "btree" ("session_id", "created_at", "id");



CREATE UNIQUE INDEX "task_recurring_occurrence" ON "public"."tasks" USING "btree" ("user_id", "recurring_goal_id", "period_start", "occurrence_number");



CREATE UNIQUE INDEX "task_weekly_occurrence" ON "public"."tasks" USING "btree" ("user_id", "weekly_goal_id", "occurrence_week", "occurrence_number");



CREATE OR REPLACE TRIGGER "check_booking_task_period" BEFORE INSERT OR UPDATE ON "public"."booking_tasks" FOR EACH ROW EXECUTE FUNCTION "public"."check_booking_task_period"();



CREATE OR REPLACE TRIGGER "detach_skipped_task" AFTER UPDATE ON "public"."tasks" FOR EACH ROW EXECUTE FUNCTION "public"."detach_skipped_task"();



CREATE OR REPLACE TRIGGER "host_booking_removed" AFTER DELETE ON "public"."bookings" FOR EACH ROW EXECUTE FUNCTION "public"."handle_host_booking_removed"();



CREATE OR REPLACE TRIGGER "normalize_missing_session_host" BEFORE UPDATE OF "host_id" ON "public"."sessions" FOR EACH ROW EXECUTE FUNCTION "public"."normalize_missing_session_host"();



CREATE OR REPLACE TRIGGER "sync_recurring_task_titles" AFTER UPDATE OF "title" ON "public"."recurring_goals" FOR EACH ROW WHEN (("old"."title" IS DISTINCT FROM "new"."title")) EXECUTE FUNCTION "public"."sync_recurring_task_titles"();



CREATE OR REPLACE TRIGGER "sync_task_completed_at" BEFORE INSERT OR UPDATE OF "completed", "completed_at" ON "public"."tasks" FOR EACH ROW EXECUTE FUNCTION "public"."sync_task_completed_at"();



CREATE OR REPLACE TRIGGER "sync_weekly_goal_to_recurring" AFTER INSERT OR UPDATE OF "title", "weekly_count", "active" ON "public"."weekly_goals" FOR EACH ROW EXECUTE FUNCTION "public"."sync_weekly_goal_to_recurring"();



CREATE OR REPLACE TRIGGER "track_booking_result" AFTER INSERT ON "public"."bookings" FOR EACH ROW EXECUTE FUNCTION "public"."track_booking_result"();



CREATE OR REPLACE TRIGGER "track_recurring_skip" BEFORE INSERT OR UPDATE ON "public"."tasks" FOR EACH ROW EXECUTE FUNCTION "public"."track_recurring_skip"();



CREATE OR REPLACE TRIGGER "track_result_assignment" AFTER INSERT OR DELETE ON "public"."booking_tasks" FOR EACH ROW EXECUTE FUNCTION "public"."track_result_assignment"();



CREATE OR REPLACE TRIGGER "track_result_schedule" AFTER UPDATE OF "title", "starts_at", "ends_at" ON "public"."sessions" FOR EACH ROW EXECUTE FUNCTION "public"."track_result_schedule"();



CREATE OR REPLACE TRIGGER "track_result_task" AFTER UPDATE OF "title", "completed" ON "public"."tasks" FOR EACH ROW EXECUTE FUNCTION "public"."track_result_task"();



CREATE OR REPLACE TRIGGER "validate_recurring_goal" BEFORE INSERT OR UPDATE ON "public"."recurring_goals" FOR EACH ROW EXECUTE FUNCTION "public"."validate_recurring_goal"();



CREATE OR REPLACE TRIGGER "validate_user_time_zone" BEFORE INSERT OR UPDATE ON "public"."user_preferences" FOR EACH ROW EXECUTE FUNCTION "public"."validate_user_time_zone"();



ALTER TABLE ONLY "public"."attendance_events"
    ADD CONSTRAINT "attendance_events_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."attendance_events"
    ADD CONSTRAINT "attendance_events_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."booking_events"
    ADD CONSTRAINT "booking_events_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."booking_tasks"
    ADD CONSTRAINT "booking_tasks_booking_id_user_id_fkey" FOREIGN KEY ("booking_id", "user_id") REFERENCES "public"."bookings"("id", "user_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."booking_tasks"
    ADD CONSTRAINT "booking_tasks_user_id_task_id_fkey" FOREIGN KEY ("user_id", "task_id") REFERENCES "public"."tasks"("user_id", "id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."bookings"
    ADD CONSTRAINT "bookings_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id");



ALTER TABLE ONLY "public"."bookings"
    ADD CONSTRAINT "bookings_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."hosting_eligibility"
    ADD CONSTRAINT "hosting_eligibility_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."hosting_notification_outbox"
    ADD CONSTRAINT "hosting_notification_outbox_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reconciled_attendance"
    ADD CONSTRAINT "reconciled_attendance_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."reconciled_attendance"
    ADD CONSTRAINT "reconciled_attendance_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."recurring_goals"
    ADD CONSTRAINT "recurring_goals_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."room_messages"
    ADD CONSTRAINT "room_messages_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."room_messages"
    ADD CONSTRAINT "room_messages_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."room_presence"
    ADD CONSTRAINT "room_presence_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."room_presence"
    ADD CONSTRAINT "room_presence_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_attendance"
    ADD CONSTRAINT "session_attendance_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_attendance"
    ADD CONSTRAINT "session_attendance_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_reflections"
    ADD CONSTRAINT "session_reflections_booking_id_fkey" FOREIGN KEY ("booking_id") REFERENCES "public"."session_results"("booking_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_reflections"
    ADD CONSTRAINT "session_reflections_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_result_tasks"
    ADD CONSTRAINT "session_result_tasks_booking_id_fkey" FOREIGN KEY ("booking_id") REFERENCES "public"."session_results"("booking_id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_results"
    ADD CONSTRAINT "session_results_booking_id_fkey" FOREIGN KEY ("booking_id") REFERENCES "public"."bookings"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."session_results"
    ADD CONSTRAINT "session_results_session_id_fkey" FOREIGN KEY ("session_id") REFERENCES "public"."sessions"("id");



ALTER TABLE ONLY "public"."session_results"
    ADD CONSTRAINT "session_results_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."sessions"
    ADD CONSTRAINT "sessions_creator_id_fkey" FOREIGN KEY ("creator_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."sessions"
    ADD CONSTRAINT "sessions_host_id_fkey" FOREIGN KEY ("host_id") REFERENCES "auth"."users"("id") ON DELETE SET NULL;



ALTER TABLE ONLY "public"."tasks"
    ADD CONSTRAINT "task_recurring_goal_fk" FOREIGN KEY ("user_id", "recurring_goal_id") REFERENCES "public"."recurring_goals"("user_id", "id");



ALTER TABLE ONLY "public"."tasks"
    ADD CONSTRAINT "task_weekly_goal_fk" FOREIGN KEY ("user_id", "weekly_goal_id") REFERENCES "public"."weekly_goals"("user_id", "id");



ALTER TABLE ONLY "public"."tasks"
    ADD CONSTRAINT "tasks_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."user_preferences"
    ADD CONSTRAINT "user_preferences_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



ALTER TABLE ONLY "public"."weekly_goals"
    ADD CONSTRAINT "weekly_goals_user_id_fkey" FOREIGN KEY ("user_id") REFERENCES "auth"."users"("id") ON DELETE CASCADE;



CREATE POLICY "Own preferences" ON "public"."user_preferences" TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Own recurring goals" ON "public"."recurring_goals" TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "Own weekly goals" ON "public"."weekly_goals" TO "authenticated" USING (("user_id" = "auth"."uid"())) WITH CHECK (("user_id" = "auth"."uid"()));



CREATE POLICY "Read own attendance" ON "public"."session_attendance" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Read own booking tasks" ON "public"."booking_tasks" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Read own bookings" ON "public"."bookings" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Read own hosting eligibility" ON "public"."hosting_eligibility" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



CREATE POLICY "Read own result tasks" ON "public"."session_result_tasks" FOR SELECT TO "authenticated" USING ((EXISTS ( SELECT 1
   FROM "public"."session_results" "r"
  WHERE (("r"."booking_id" = "session_result_tasks"."booking_id") AND ("r"."user_id" = ( SELECT "auth"."uid"() AS "uid"))))));



CREATE POLICY "Read own session results" ON "public"."session_results" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Read published sessions" ON "public"."sessions" FOR SELECT TO "authenticated", "anon" USING (("is_published" = true));



CREATE POLICY "Users create their own tasks" ON "public"."tasks" FOR INSERT TO "authenticated" WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Users delete their own tasks" ON "public"."tasks" FOR DELETE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Users read their own tasks" ON "public"."tasks" FOR SELECT TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



CREATE POLICY "Users update their own tasks" ON "public"."tasks" FOR UPDATE TO "authenticated" USING ((( SELECT "auth"."uid"() AS "uid") = "user_id")) WITH CHECK ((( SELECT "auth"."uid"() AS "uid") = "user_id"));



ALTER TABLE "public"."attendance_events" ENABLE ROW LEVEL SECURITY;


CREATE POLICY "attendance_owner_read" ON "public"."reconciled_attendance" FOR SELECT TO "authenticated" USING (("user_id" = "auth"."uid"()));



ALTER TABLE "public"."attendance_release_gate" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."booking_events" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."booking_tasks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."bookings" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."hosting_eligibility" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."hosting_notification_outbox" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."reconciled_attendance" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."recurring_goals" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."room_messages" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."room_presence" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."session_attendance" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."session_reflections" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."session_result_tasks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."session_results" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."sessions" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."tasks" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."user_preferences" ENABLE ROW LEVEL SECURITY;


ALTER TABLE "public"."weekly_goals" ENABLE ROW LEVEL SECURITY;


GRANT USAGE ON SCHEMA "public" TO "postgres";
GRANT USAGE ON SCHEMA "public" TO "anon";
GRANT USAGE ON SCHEMA "public" TO "authenticated";
GRANT USAGE ON SCHEMA "public" TO "service_role";



REVOKE ALL ON FUNCTION "public"."book_session"("p_session_id" "uuid", "p_task_ids" bigint[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."book_session"("p_session_id" "uuid", "p_task_ids" bigint[]) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."cancel_booking"("p_booking_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."cancel_booking"("p_booking_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."claim_hosting_email"("p_template" "jsonb") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."claim_hosting_email"("p_template" "jsonb") TO "service_role";



REVOKE ALL ON FUNCTION "public"."create_guided_session"("p_kind" "text", "p_starts_at" timestamp with time zone, "p_task_ids" bigint[], "p_title" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_guided_session"("p_kind" "text", "p_starts_at" timestamp with time zone, "p_task_ids" bigint[], "p_title" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."create_recurring_goal"("p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."create_recurring_goal"("p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."delete_recurring_goal"("p_goal_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."delete_recurring_goal"("p_goal_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."ensure_recurring_tasks"("p_date" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ensure_recurring_tasks"("p_date" "date") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."ensure_weekly_tasks"("p_week" "date") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."ensure_weekly_tasks"("p_week" "date") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."finish_hosting_email"("p_user_id" "uuid", "p_lease_id" "uuid", "p_message_id" "text", "p_error" "text", "p_permanent" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."finish_hosting_email"("p_user_id" "uuid", "p_lease_id" "uuid", "p_message_id" "text", "p_error" "text", "p_permanent" boolean) TO "service_role";



REVOKE ALL ON FUNCTION "public"."finish_my_session"("p_session_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."finish_my_session"("p_session_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_hosting_status"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_hosting_status"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_session_result"("p_session_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_session_result"("p_session_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_session_room"("p_session_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_session_room"("p_session_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"("p_session_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."get_waiting_session"("p_session_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."get_waiting_session"("p_session_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."leave_room_presence"("p_session_id" "uuid", "p_tab_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."leave_room_presence"("p_session_id" "uuid", "p_tab_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_available_sessions"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_available_sessions"() TO "anon";
GRANT ALL ON FUNCTION "public"."list_available_sessions"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."list_guided_sessions"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."list_guided_sessions"() TO "anon";
GRANT ALL ON FUNCTION "public"."list_guided_sessions"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."manage_created_session"("p_session_id" "uuid", "p_action" "text", "p_expected_others" integer, "p_starts_at" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."manage_created_session"("p_session_id" "uuid", "p_action" "text", "p_expected_others" integer, "p_starts_at" timestamp with time zone) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."manage_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_active" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."manage_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_active" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."move_booking_task"("p_source" "uuid", "p_target" "uuid", "p_task_id" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."move_booking_task"("p_source" "uuid", "p_target" "uuid", "p_task_id" bigint) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."my_session_counts"() FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."my_session_counts"() TO "authenticated";



REVOKE ALL ON FUNCTION "public"."my_session_display_name"("p_session_id" "uuid") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."record_attendance_event"("p_event_id" "text", "p_event_type" "text", "p_session_id" "uuid", "p_user_id" "uuid", "p_room_sid" "text", "p_participant_sid" "text", "p_occurred_at" timestamp with time zone) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."record_attendance_event"("p_event_id" "text", "p_event_type" "text", "p_session_id" "uuid", "p_user_id" "uuid", "p_room_sid" "text", "p_participant_sid" "text", "p_occurred_at" timestamp with time zone) TO "service_role";



REVOKE ALL ON FUNCTION "public"."record_verified_attendance"("p_user_id" "uuid", "p_session_id" "uuid", "p_participant_sid" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."record_verified_attendance"("p_user_id" "uuid", "p_session_id" "uuid", "p_participant_sid" "text") TO "service_role";



REVOKE ALL ON FUNCTION "public"."recurring_period_for"("p_cadence_unit" "text", "p_interval_count" integer, "p_starts_on" "date", "p_date" "date") FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."room_chat"("p_session_id" "uuid", "p_id" "uuid", "p_body" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."room_chat"("p_session_id" "uuid", "p_id" "uuid", "p_body" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."room_presence_heartbeat"("p_session_id" "uuid", "p_tab_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."room_presence_heartbeat"("p_session_id" "uuid", "p_tab_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."session_reflection"("p_session_id" "uuid", "p_progress" "text", "p_next_step" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."session_reflection"("p_session_id" "uuid", "p_progress" "text", "p_next_step" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."session_review_tasks"("p_session_id" "uuid", "p_complete_task" bigint) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."session_review_tasks"("p_session_id" "uuid", "p_complete_task" bigint) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_room_task_completed"("p_session_id" "uuid", "p_task_id" bigint, "p_completed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_room_task_completed"("p_session_id" "uuid", "p_task_id" bigint, "p_completed" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_task_completion"("p_task_id" bigint, "p_completed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_task_completion"("p_task_id" bigint, "p_completed" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."set_task_completions"("p_task_ids" bigint[], "p_completed" boolean) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."set_task_completions"("p_task_ids" bigint[], "p_completed" boolean) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."stop_recurring_goal"("p_goal_id" "uuid") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."stop_recurring_goal"("p_goal_id" "uuid") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."sync_task_completed_at"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."sync_weekly_goal_to_recurring"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."track_booking_result"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."track_result_assignment"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."track_result_schedule"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."track_result_task"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."update_booking_tasks"("p_booking_id" "uuid", "p_task_ids" bigint[]) FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_booking_tasks"("p_booking_id" "uuid", "p_task_ids" bigint[]) TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_time_zone" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_recurring_goal"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_ends_on" "date", "p_time_zone" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."update_recurring_goal_v2"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") FROM PUBLIC;
GRANT ALL ON FUNCTION "public"."update_recurring_goal_v2"("p_goal_id" "uuid", "p_title" "text", "p_cadence_unit" "text", "p_interval_count" integer, "p_target_count" integer, "p_starts_on" "date", "p_ends_on" "date", "p_time_zone" "text") TO "authenticated";



REVOKE ALL ON FUNCTION "public"."validate_recurring_goal"() FROM PUBLIC;



REVOKE ALL ON FUNCTION "public"."validate_user_time_zone"() FROM PUBLIC;



GRANT SELECT,REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."attendance_events" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."booking_events" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."booking_tasks" TO "service_role";
GRANT SELECT ON TABLE "public"."booking_tasks" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."bookings" TO "service_role";
GRANT SELECT ON TABLE "public"."bookings" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."hosting_eligibility" TO "service_role";
GRANT SELECT ON TABLE "public"."hosting_eligibility" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."hosting_notification_outbox" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."reconciled_attendance" TO "service_role";
GRANT SELECT ON TABLE "public"."reconciled_attendance" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."recurring_goals" TO "service_role";
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."recurring_goals" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."room_messages" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."room_presence" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."session_attendance" TO "service_role";
GRANT SELECT ON TABLE "public"."session_attendance" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."session_reflections" TO "service_role";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."session_result_tasks" TO "service_role";
GRANT SELECT ON TABLE "public"."session_result_tasks" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."session_results" TO "service_role";
GRANT SELECT ON TABLE "public"."session_results" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."sessions" TO "service_role";
GRANT SELECT ON TABLE "public"."sessions" TO "anon";
GRANT SELECT ON TABLE "public"."sessions" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."tasks" TO "service_role";
GRANT SELECT,INSERT,DELETE,UPDATE ON TABLE "public"."tasks" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."user_preferences" TO "service_role";
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."user_preferences" TO "authenticated";



GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLE "public"."weekly_goals" TO "service_role";
GRANT SELECT,INSERT,UPDATE ON TABLE "public"."weekly_goals" TO "authenticated";



ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON SEQUENCES TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON FUNCTIONS TO "postgres";






ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT ALL ON TABLES TO "postgres";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "anon";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "authenticated";
ALTER DEFAULT PRIVILEGES FOR ROLE "postgres" IN SCHEMA "public" GRANT REFERENCES,TRIGGER,TRUNCATE,MAINTAIN ON TABLES TO "service_role";







