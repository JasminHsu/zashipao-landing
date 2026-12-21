begin;

create or replace function public.record_attendance_event(
  p_event_id text,
  p_event_type text,
  p_session_id uuid,
  p_user_id uuid,
  p_room_sid text,
  p_participant_sid text,
  p_occurred_at timestamptz
) returns void
language plpgsql
security definer
set search_path to ''
as $$
declare
  v_start timestamptz;
  v_end timestamptz;
  v_seconds double precision;
  v_pending integer;
  v_count integer;
begin
  if p_event_id is null or length(p_event_id) not between 1 and 256
    or p_event_type is null or p_event_type not in ('participant_joined','participant_left')
    or p_room_sid is null or length(p_room_sid) not between 1 and 256
    or p_participant_sid is null or length(p_participant_sid) not between 1 and 256
    or p_user_id is null or p_session_id is null or p_occurred_at is null
    or not isfinite(p_occurred_at) or p_occurred_at > clock_timestamp() + interval '5 minutes'
  then
    raise exception 'INVALID_ATTENDANCE_EVENT';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(p_user_id::text, 1123));

  select s.starts_at, s.ends_at
    into v_start, v_end
    from public.sessions s
    join public.bookings b on b.session_id = s.id
    where s.id = p_session_id and b.user_id = p_user_id;

  if not found then
    return;
  end if;

  insert into public.attendance_events(
    event_id,
    event_type,
    user_id,
    session_id,
    room_sid,
    participant_sid,
    occurred_at
  ) values (
    p_event_id,
    p_event_type,
    p_user_id,
    p_session_id,
    p_room_sid,
    p_participant_sid,
    p_occurred_at
  ) on conflict do nothing;

  if not exists(
    select 1
      from public.attendance_events
      where event_id = p_event_id
        and event_type = p_event_type
        and user_id = p_user_id
        and session_id = p_session_id
        and room_sid = p_room_sid
        and participant_sid = p_participant_sid
        and occurred_at = p_occurred_at
  ) then
    raise exception 'ATTENDANCE_EVENT_CONFLICT';
  end if;

  -- A session counts from the first join to the last departure. Reconnect gaps stay
  -- inside that span, while the session boundaries cap the maximum credit.
  with participant_pairs as (
    select
      room_sid,
      participant_sid,
      min(occurred_at) filter (where event_type = 'participant_joined') as joined,
      max(occurred_at) filter (where event_type = 'participant_left') as departed
    from public.attendance_events
    where user_id = p_user_id and session_id = p_session_id
    group by room_sid, participant_sid
  ), attendance_span as (
    select
      min(joined) as first_joined,
      max(departed) as last_departed,
      count(*) filter (
        where joined is null or departed is null or departed < joined
      )::integer as pending_connections
    from participant_pairs
  )
  select
    case
      when first_joined is null
        or last_departed is null
        or greatest(first_joined, v_start) >= least(last_departed, v_end)
      then 0
      else extract(epoch from least(last_departed, v_end) - greatest(first_joined, v_start))
    end,
    pending_connections
    into v_seconds, v_pending
    from attendance_span;

  insert into public.reconciled_attendance(
    user_id,
    session_id,
    verified_seconds,
    pending_connections
  ) values (
    p_user_id,
    p_session_id,
    coalesce(v_seconds, 0),
    coalesce(v_pending, 0)
  )
  on conflict(user_id, session_id) do update
    set verified_seconds = excluded.verified_seconds,
        pending_connections = excluded.pending_connections,
        updated_at = clock_timestamp();

  select count(*)
    into v_count
    from public.reconciled_attendance
    where user_id = p_user_id and verified_seconds >= 2400;

  if v_count >= 5
    and exists(select 1 from public.attendance_release_gate where id and validated)
  then
    insert into public.hosting_eligibility(user_id)
      values(p_user_id)
      on conflict do nothing;
    insert into public.hosting_notification_outbox(user_id)
      values(p_user_id)
      on conflict do nothing;
  end if;
end;
$$;

comment on function public.record_attendance_event(text, text, uuid, uuid, text, text, timestamptz)
  is 'Records idempotent LiveKit attendance events and measures each session from first join to last departure.';

commit;
