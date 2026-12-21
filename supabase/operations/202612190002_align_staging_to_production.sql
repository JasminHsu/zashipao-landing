-- Historical one-time staging alignment applied on 2026-12-19.
-- Do not rerun. The resulting schema is captured by the active baseline.

begin;

SET local check_function_bodies = off;

CREATE TABLE "public"."attendance_events" (
  "event_id"        text                     NOT NULL,
  "event_type"      text                     NOT NULL,
  "user_id"         uuid                     NOT NULL,
  "session_id"      uuid                     NOT NULL,
  "room_sid"        text                     NOT NULL,
  "participant_sid" text                     NOT NULL,
  "occurred_at"     timestamp with time zone NOT NULL,
  "received_at"     timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT "attendance_events_event_type_check" CHECK ((event_type = ANY (ARRAY['participant_joined'::text, 'participant_left'::text]))),
  CONSTRAINT "attendance_events_pkey" PRIMARY KEY (event_id),
  CONSTRAINT "attendance_events_room_sid_participant_sid_event_type_key" UNIQUE (room_sid, participant_sid, event_type)
);

ALTER TABLE "public"."attendance_events"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."attendance_events" FROM "anon", "authenticated";

CREATE TABLE "public"."attendance_release_gate" (
  "id"        boolean NOT NULL DEFAULT true,
  "validated" boolean NOT NULL DEFAULT false,
  CONSTRAINT "attendance_release_gate_id_check" CHECK (id),
  CONSTRAINT "attendance_release_gate_pkey" PRIMARY KEY (id)
);

ALTER TABLE "public"."attendance_release_gate"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."attendance_release_gate" FROM "anon", "authenticated", "service_role";

CREATE TABLE "public"."hosting_eligibility" (
  "user_id"     uuid                     NOT NULL,
  "unlocked_at" timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT "hosting_eligibility_pkey" PRIMARY KEY (user_id)
);

ALTER TABLE "public"."hosting_eligibility"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "anon";

CREATE TABLE "public"."hosting_notification_outbox" (
  "user_id"             uuid                     NOT NULL,
  "created_at"          timestamp with time zone NOT NULL DEFAULT now(),
  "sent_at"             timestamp with time zone,
  "provider_message_id" text,
  "delivery_id"         uuid                     NOT NULL DEFAULT gen_random_uuid(),
  "payload"             jsonb,
  "first_attempt_at"    timestamp with time zone,
  "next_attempt_at"     timestamp with time zone NOT NULL DEFAULT now(),
  "attempts"            integer                  NOT NULL DEFAULT 0,
  "lease_id"            uuid,
  "lease_until"         timestamp with time zone,
  "needs_review"        boolean                  NOT NULL DEFAULT false,
  "last_error"          text,
  CONSTRAINT "hosting_notification_outbox_pkey" PRIMARY KEY (user_id)
);

ALTER TABLE "public"."hosting_notification_outbox"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "anon", "authenticated";

CREATE TABLE "public"."reconciled_attendance" (
  "user_id"             uuid                     NOT NULL,
  "session_id"          uuid                     NOT NULL,
  "verified_seconds"    double precision         NOT NULL DEFAULT 0,
  "pending_connections" integer                  NOT NULL DEFAULT 0,
  "updated_at"          timestamp with time zone NOT NULL DEFAULT now(),
  CONSTRAINT "reconciled_attendance_pkey" PRIMARY KEY (user_id, session_id)
);

ALTER TABLE "public"."reconciled_attendance"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "anon";

CREATE TABLE "public"."room_messages" (
  "id"         uuid                     NOT NULL,
  "session_id" uuid                     NOT NULL,
  "user_id"    uuid                     NOT NULL,
  "name"       text                     NOT NULL,
  "body"       text                     NOT NULL,
  "created_at" timestamp with time zone NOT NULL DEFAULT clock_timestamp(),
  CONSTRAINT "room_messages_body_check" CHECK (((char_length(body) >= 1) AND (char_length(body) <= 500))),
  CONSTRAINT "room_messages_pkey" PRIMARY KEY (id)
);

ALTER TABLE "public"."room_messages"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."room_messages" FROM "anon", "authenticated";

CREATE TABLE "public"."session_attendance" (
  "user_id"          uuid                     NOT NULL,
  "session_id"       uuid                     NOT NULL,
  "participant_sid"  text                     NOT NULL,
  "last_verified_at" timestamp with time zone NOT NULL,
  "verified_seconds" double precision         NOT NULL DEFAULT 0,
  "qualified_at"     timestamp with time zone,
  CONSTRAINT "session_attendance_pkey" PRIMARY KEY (user_id, session_id),
  CONSTRAINT "session_attendance_verified_seconds_check" CHECK ((verified_seconds >= (0)::double precision))
);

ALTER TABLE "public"."session_attendance"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."session_attendance" FROM "anon";

CREATE TABLE "public"."session_reflections" (
  "booking_id"   uuid                     NOT NULL,
  "user_id"      uuid                     NOT NULL,
  "progress"     text,
  "next_step"    text                     NOT NULL DEFAULT ''::text,
  "updated_at"   timestamp with time zone NOT NULL DEFAULT now(),
  "next_task_id" bigint,
  CONSTRAINT "session_reflections_next_step_check" CHECK ((char_length(next_step) <= 500)),
  CONSTRAINT "session_reflections_pkey" PRIMARY KEY (booking_id),
  CONSTRAINT "session_reflections_progress_check" CHECK ((progress = ANY (ARRAY['done'::text, 'partial'::text, 'pause'::text])))
);

ALTER TABLE "public"."session_reflections"
  ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE "public"."session_reflections" FROM "anon", "authenticated";

ALTER TABLE "public"."recurring_goals"
  ADD COLUMN "pending_rule" jsonb;

ALTER TABLE "public"."sessions"
  ADD COLUMN "room_kind" text NOT NULL DEFAULT 'quiet'::text;

ALTER TABLE "public"."sessions"
  ADD COLUMN "creator_id" uuid;

ALTER TABLE "public"."sessions"
  ADD COLUMN "host_id" uuid;

ALTER TABLE "public"."sessions"
  ADD COLUMN "guidance_version" integer NOT NULL DEFAULT 0;

ALTER TABLE "public"."sessions"
  ADD COLUMN "host_fallback_reason" text;

ALTER TABLE "public"."tasks"
  ADD COLUMN "skipped_at" timestamp WITH time zone;

CREATE OR REPLACE FUNCTION public.book_session (
  p_session_id uuid,
  p_task_ids   bigint[]
)
  RETURNS uuid
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.cancel_booking (
  p_booking_id uuid
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

CREATE OR REPLACE FUNCTION public.check_booking_task_period()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.claim_hosting_email (
  p_template jsonb
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."claim_hosting_email"(jsonb) FROM PUBLIC, "anon", "authenticated";

CREATE OR REPLACE FUNCTION public.create_guided_session (
  p_kind      text,
  p_starts_at timestamp with time zone,
  p_task_ids  bigint[],
  p_title     text                     DEFAULT ''::text
)
  RETURNS uuid
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.detach_skipped_task()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$ begin
 if new.skipped_at is not null and old.skipped_at is null then
 delete from public.booking_tasks bt using public.bookings b,public.sessions s where bt.user_id=new.user_id and bt.task_id=new.id and b.id=bt.booking_id and s.id=b.session_id and s.starts_at>clock_timestamp();
 end if; return new; end; $function$;

REVOKE ALL ON FUNCTION "public"."detach_skipped_task"() FROM "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.ensure_recurring_tasks (
  p_date date
)
  RETURNS integer
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
end; $function$;

CREATE OR REPLACE FUNCTION public.finish_hosting_email (
  p_user_id    uuid,
  p_lease_id   uuid,
  p_message_id text,
  p_error      text,
  p_permanent  boolean
)
  RETURNS boolean
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) FROM PUBLIC, "anon", "authenticated";

CREATE OR REPLACE FUNCTION public.get_hosting_status()
  RETURNS jsonb
  LANGUAGE plpgsql
  STABLE
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
begin
  if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
  return jsonb_build_object(
    'eligible',exists(select 1 from public.hosting_eligibility where user_id=auth.uid()),
    'qualifying_sessions',(select count(*) from public.reconciled_attendance where user_id=auth.uid() and verified_seconds>=2400),
    'pending_sessions',(select count(*) from public.reconciled_attendance where user_id=auth.uid() and pending_connections>0));
end;
$function$;

REVOKE ALL ON FUNCTION "public"."get_hosting_status"() FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.get_session_room (
  p_session_id uuid
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
declare v_base jsonb; v_metadata jsonb;
begin
  v_base := public.get_session_room_before_guidance(p_session_id);
  select jsonb_build_object('room_kind',s.room_kind,'guidance_version',s.guidance_version,'host_id',s.host_id,
    'host_fallback_reason',s.host_fallback_reason,
    'host_name',coalesce(nullif(left(btrim(u.raw_user_meta_data->>'nickname'),24),''),'夥伴'))
    into v_metadata from public.sessions s left join auth.users u on u.id=s.host_id where s.id=p_session_id;
  return v_base || v_metadata;
end;
$function$;

CREATE OR REPLACE FUNCTION public.get_session_room_before_guidance (
  p_session_id uuid
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"(uuid) FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.handle_host_booking_removed()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
begin
  -- Existing cancellation locks the session. Other participants and their tasks stay intact.
  update public.sessions set host_id=null, room_kind='quiet', host_fallback_reason='booking_cancelled'
    where id=old.session_id and host_id=old.user_id and guidance_version=1 and ends_at>clock_timestamp();
  return old;
end;
$function$;

REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.list_available_sessions()
  RETURNS TABLE (
    id           uuid,
    title        text,
    starts_at    timestamp with time zone,
    ends_at      timestamp with time zone,
    capacity     integer,
    booked_count bigint
  )
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
  select s.id, s.title, s.starts_at, s.ends_at, s.capacity, count(b.id)
  from public.sessions s left join public.bookings b on b.session_id = s.id
  where s.is_published and s.ends_at > now()
  group by s.id order by s.starts_at;
$function$;

CREATE OR REPLACE FUNCTION public.list_guided_sessions()
  RETURNS TABLE (
    id               uuid,
    title            text,
    starts_at        timestamp with time zone,
    ends_at          timestamp with time zone,
    capacity         integer,
    booked_count     bigint,
    room_kind        text,
    guidance_version integer,
    host_name        text
  )
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
  select a.id,a.title,a.starts_at,a.ends_at,a.capacity,a.booked_count,s.room_kind,s.guidance_version,
    case when s.host_id is not null then coalesce(nullif(left(btrim(u.raw_user_meta_data->>'nickname'),24),''),'夥伴') else null end
  from public.list_available_sessions() a join public.sessions s on s.id=a.id
  left join auth.users u on u.id=s.host_id order by a.starts_at;
$function$;

REVOKE ALL ON FUNCTION "public"."list_guided_sessions"() FROM PUBLIC, "service_role";

CREATE OR REPLACE FUNCTION public.manage_created_session (
  p_session_id      uuid,
  p_action          text,
  p_expected_others integer,
  p_starts_at       timestamp with time zone DEFAULT NULL::timestamp WITH time zone
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.manage_recurring_goal (
  p_goal_id        uuid,
  p_title          text,
  p_cadence_unit   text,
  p_interval_count integer,
  p_target_count   integer,
  p_ends_on        date,
  p_active         boolean
)
  RETURNS date
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
end; $function$;

REVOKE ALL ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.move_booking_task (
  p_source  uuid,
  p_target  uuid,
  p_task_id bigint
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.my_session_counts()
  RETURNS TABLE (
    session_id   uuid,
    booked_count bigint,
    capacity     integer
  )
  LANGUAGE sql
  STABLE
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
  select s.id, (select count(*) from public.bookings b where b.session_id=s.id), s.capacity
  from public.sessions s
  where exists(select 1 from public.bookings mine where mine.session_id=s.id and mine.user_id=auth.uid());
$function$;

REVOKE ALL ON FUNCTION "public"."my_session_counts"() FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.normalize_missing_session_host()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
begin
  if old.host_id is not null and new.host_id is null and new.room_kind = 'hosted' then
    new.room_kind := 'quiet';
    new.host_fallback_reason := coalesce(new.host_fallback_reason,'account_removed');
  end if;
  return new;
end;
$function$;

REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.purge_expired_room_messages()
  RETURNS void
  LANGUAGE sql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
delete from public.room_messages m using public.sessions s where m.session_id=s.id and s.ends_at<=now();
$function$;

REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.record_attendance_event (
  p_event_id        text,
  p_event_type      text,
  p_session_id      uuid,
  p_user_id         uuid,
  p_room_sid        text,
  p_participant_sid text,
  p_occurred_at     timestamp with time zone
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) FROM PUBLIC, "anon", "authenticated";

CREATE OR REPLACE FUNCTION public.record_verified_attendance (
  p_user_id         uuid,
  p_session_id      uuid,
  p_participant_sid text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
begin
  raise exception 'ATTENDANCE_WEBHOOK_REQUIRED';
end;
$function$;

REVOKE ALL ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) FROM PUBLIC, "anon", "authenticated";

CREATE OR REPLACE FUNCTION public.room_chat (
  p_session_id uuid,
  p_id         uuid DEFAULT NULL::uuid,
  p_body       text DEFAULT NULL::text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."room_chat"(uuid, uuid, text) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.session_reflection (
  p_session_id uuid,
  p_progress   text DEFAULT NULL::text,
  p_next_step  text DEFAULT NULL::text
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

REVOKE ALL ON FUNCTION "public"."session_reflection"(uuid, text, text) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.session_review_tasks (
  p_session_id    uuid,
  p_complete_task bigint DEFAULT NULL::bigint
)
  RETURNS jsonb
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
end; $function$;

REVOKE ALL ON FUNCTION "public"."session_review_tasks"(uuid, bigint) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.set_task_completions (
  p_task_ids  bigint[],
  p_completed boolean
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$ declare task_id bigint; begin
 if auth.uid() is null then raise exception 'AUTH_REQUIRED'; end if;
 if p_completed is null or coalesce(cardinality(p_task_ids),0)=0 then raise exception 'INVALID_TASKS'; end if;
 perform id from public.tasks where user_id=auth.uid() and id=any(p_task_ids) order by id for update;
 if (select count(*) from public.tasks where user_id=auth.uid() and id=any(p_task_ids) and not archived)<>(select count(distinct x) from unnest(p_task_ids) x) then raise exception 'INVALID_TASKS'; end if;
 for task_id in select distinct x from unnest(p_task_ids) x loop perform public.set_task_completion(task_id,p_completed); end loop;
end; $function$;

REVOKE ALL ON FUNCTION "public"."set_task_completions"(bigint[], boolean) FROM PUBLIC, "anon", "service_role";

CREATE OR REPLACE FUNCTION public.sync_recurring_task_titles()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
begin
 update public.tasks set title=new.title where user_id=new.user_id and recurring_goal_id=new.id;
 return new;
end;
$function$;

REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM PUBLIC, "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.track_recurring_skip()
  RETURNS TRIGGER
  LANGUAGE plpgsql
  SET search_path TO ''
  AS $function$ begin
 if new.recurring_goal_id is not null then
 if new.archived and not new.completed then new.skipped_at:=coalesce(new.skipped_at,clock_timestamp()); else new.skipped_at:=null; end if;
 end if; return new; end; $function$;

REVOKE ALL ON FUNCTION "public"."track_recurring_skip"() FROM "anon", "authenticated", "service_role";

CREATE OR REPLACE FUNCTION public.update_booking_tasks (
  p_booking_id uuid,
  p_task_ids   bigint[]
)
  RETURNS void
  LANGUAGE plpgsql
  SECURITY DEFINER
  SET search_path TO ''
  AS $function$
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
$function$;

ALTER TABLE "public"."attendance_events"
  ADD CONSTRAINT "attendance_events_session_id_fkey" FOREIGN KEY (session_id) REFERENCES public.sessions(id) ON DELETE CASCADE;

ALTER TABLE "public"."attendance_events"
  ADD CONSTRAINT "attendance_events_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."hosting_eligibility"
  ADD CONSTRAINT "hosting_eligibility_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."hosting_notification_outbox"
  ADD CONSTRAINT "hosting_notification_outbox_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."reconciled_attendance"
  ADD CONSTRAINT "reconciled_attendance_session_id_fkey" FOREIGN KEY (session_id) REFERENCES public.sessions(id) ON DELETE CASCADE;

ALTER TABLE "public"."reconciled_attendance"
  ADD CONSTRAINT "reconciled_attendance_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."room_messages"
  ADD CONSTRAINT "room_messages_session_id_fkey" FOREIGN KEY (session_id) REFERENCES public.sessions(id) ON DELETE CASCADE;

ALTER TABLE "public"."room_messages"
  ADD CONSTRAINT "room_messages_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."session_attendance"
  ADD CONSTRAINT "session_attendance_session_id_fkey" FOREIGN KEY (session_id) REFERENCES public.sessions(id) ON DELETE CASCADE;

ALTER TABLE "public"."session_attendance"
  ADD CONSTRAINT "session_attendance_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."session_reflections"
  ADD CONSTRAINT "session_reflections_booking_id_fkey" FOREIGN KEY (booking_id) REFERENCES public.session_results(booking_id) ON DELETE CASCADE;

ALTER TABLE "public"."session_reflections"
  ADD CONSTRAINT "session_reflections_user_id_fkey" FOREIGN KEY (user_id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "guided_duration" CHECK (((guidance_version = 0) OR (ends_at = (starts_at + '00:55:00'::interval))));

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "sessions_creator_id_fkey" FOREIGN KEY (creator_id) REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "sessions_guidance_version_check" CHECK ((guidance_version = ANY (ARRAY[0, 1])));

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "sessions_host_fallback_reason_check" CHECK ((host_fallback_reason = ANY (ARRAY['booking_cancelled'::text, 'account_removed'::text])));

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "sessions_host_id_fkey" FOREIGN KEY (host_id) REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE "public"."sessions"
  ADD CONSTRAINT "sessions_room_kind_check" CHECK ((room_kind = ANY (ARRAY['quiet'::text, 'hosted'::text])));

CREATE INDEX attendance_events_account_session ON public.attendance_events USING btree (user_id, session_id);

CREATE INDEX room_messages_session_order ON public.room_messages USING btree (session_id, created_at, id);

CREATE TRIGGER check_booking_task_period
  BEFORE INSERT OR UPDATE ON public.booking_tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.check_booking_task_period();

CREATE TRIGGER host_booking_removed
  AFTER DELETE ON public.bookings
  FOR EACH ROW
  EXECUTE FUNCTION public.handle_host_booking_removed();

CREATE TRIGGER sync_recurring_task_titles
  AFTER UPDATE OF title ON public.recurring_goals
  FOR EACH ROW
  WHEN ((old.title IS DISTINCT FROM new.title))
  EXECUTE FUNCTION public.sync_recurring_task_titles();

CREATE TRIGGER normalize_missing_session_host
  BEFORE UPDATE OF host_id ON public.sessions
  FOR EACH ROW
  EXECUTE FUNCTION public.normalize_missing_session_host();

CREATE TRIGGER detach_skipped_task
  AFTER UPDATE ON public.tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.detach_skipped_task();

CREATE TRIGGER track_recurring_skip
  BEFORE INSERT OR UPDATE ON public.tasks
  FOR EACH ROW
  EXECUTE FUNCTION public.track_recurring_skip();

CREATE POLICY "Read own hosting eligibility" ON "public"."hosting_eligibility"
  FOR SELECT
  TO "authenticated"
  USING ((user_id = auth.uid()));

CREATE POLICY "attendance_owner_read" ON "public"."reconciled_attendance"
  FOR SELECT
  TO "authenticated"
  USING ((user_id = auth.uid()));

CREATE POLICY "Read own attendance" ON "public"."session_attendance"
  FOR SELECT
  TO "authenticated"
  USING ((user_id = auth.uid()));

REVOKE ALL ON FUNCTION "public"."check_booking_task_period"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."check_booking_task_period"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."claim_hosting_email"(jsonb) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."claim_hosting_email"(jsonb) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."claim_hosting_email"(jsonb) TO "service_role";

GRANT EXECUTE ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."create_guided_session"(text, timestamp WITH time zone, bigint[], text) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."detach_skipped_task"() TO PUBLIC;

REVOKE ALL ON FUNCTION "public"."detach_skipped_task"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."detach_skipped_task"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."finish_hosting_email"(uuid, uuid, text, text, boolean) TO "service_role";

GRANT EXECUTE ON FUNCTION "public"."get_hosting_status"() TO "authenticated";

REVOKE ALL ON FUNCTION "public"."get_hosting_status"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."get_hosting_status"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."get_session_room_before_guidance"(uuid) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."get_session_room_before_guidance"(uuid) TO "postgres";

REVOKE ALL ON FUNCTION "public"."handle_host_booking_removed"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."handle_host_booking_removed"() TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."list_guided_sessions"() TO "anon", "authenticated";

REVOKE ALL ON FUNCTION "public"."list_guided_sessions"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."list_guided_sessions"() TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."manage_created_session"(uuid, text, integer, timestamp WITH time zone) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."manage_recurring_goal"(uuid, text, text, integer, integer, date, boolean) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."move_booking_task"(uuid, uuid, bigint) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."my_session_counts"() TO "authenticated";

REVOKE ALL ON FUNCTION "public"."my_session_counts"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."my_session_counts"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."normalize_missing_session_host"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."normalize_missing_session_host"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."purge_expired_room_messages"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."purge_expired_room_messages"() TO "postgres";

REVOKE ALL ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."record_attendance_event"(text, text, uuid, uuid, text, text, timestamp WITH time zone) TO "service_role";

REVOKE ALL ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."record_verified_attendance"(uuid, uuid, text) TO "service_role";

GRANT EXECUTE ON FUNCTION "public"."room_chat"(uuid, uuid, text) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."room_chat"(uuid, uuid, text) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."room_chat"(uuid, uuid, text) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."session_reflection"(uuid, text, text) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."session_reflection"(uuid, text, text) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."session_reflection"(uuid, text, text) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."session_review_tasks"(uuid, bigint) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."session_review_tasks"(uuid, bigint) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."session_review_tasks"(uuid, bigint) TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."set_task_completions"(bigint[], boolean) TO "authenticated";

REVOKE ALL ON FUNCTION "public"."set_task_completions"(bigint[], boolean) FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."set_task_completions"(bigint[], boolean) TO "postgres";

REVOKE ALL ON FUNCTION "public"."sync_recurring_task_titles"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."sync_recurring_task_titles"() TO "postgres";

GRANT EXECUTE ON FUNCTION "public"."track_recurring_skip"() TO PUBLIC;

REVOKE ALL ON FUNCTION "public"."track_recurring_skip"() FROM "postgres";

GRANT EXECUTE ON FUNCTION "public"."track_recurring_skip"() TO "postgres";

REVOKE ALL ON TABLE "public"."attendance_events" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."attendance_events" TO "postgres";

REVOKE ALL ON TABLE "public"."attendance_events" FROM "service_role";

GRANT MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE ON TABLE "public"."attendance_events" TO "service_role";

REVOKE ALL ON TABLE "public"."attendance_release_gate" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."attendance_release_gate" TO "postgres";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "authenticated";

GRANT SELECT ON TABLE "public"."hosting_eligibility" TO "authenticated";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."hosting_eligibility" TO "postgres";

REVOKE ALL ON TABLE "public"."hosting_eligibility" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."hosting_eligibility" TO "service_role";

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."hosting_notification_outbox" TO "postgres";

REVOKE ALL ON TABLE "public"."hosting_notification_outbox" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."hosting_notification_outbox" TO "service_role";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "authenticated";

GRANT SELECT ON TABLE "public"."reconciled_attendance" TO "authenticated";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."reconciled_attendance" TO "postgres";

REVOKE ALL ON TABLE "public"."reconciled_attendance" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."reconciled_attendance" TO "service_role";

REVOKE ALL ON TABLE "public"."room_messages" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."room_messages" TO "postgres";

REVOKE ALL ON TABLE "public"."room_messages" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."room_messages" TO "service_role";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "authenticated";

GRANT SELECT ON TABLE "public"."session_attendance" TO "authenticated";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."session_attendance" TO "postgres";

REVOKE ALL ON TABLE "public"."session_attendance" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_attendance" TO "service_role";

REVOKE ALL ON TABLE "public"."session_reflections" FROM "postgres";

GRANT DELETE, INSERT, MAINTAIN, REFERENCES, SELECT, TRIGGER, TRUNCATE, UPDATE ON TABLE "public"."session_reflections" TO "postgres";

REVOKE ALL ON TABLE "public"."session_reflections" FROM "service_role";

GRANT MAINTAIN, REFERENCES, TRIGGER, TRUNCATE ON TABLE "public"."session_reflections" TO "service_role";

insert into public.attendance_release_gate (id, validated)
values (true, false)
on conflict (id) do nothing;

commit;
