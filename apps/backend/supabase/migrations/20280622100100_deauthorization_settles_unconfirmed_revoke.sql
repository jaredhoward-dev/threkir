-- An athlete revoking our access at the provider settles a revoke we could not
-- confirm (decisions § 3380).
--
-- revoke_unconfirmed_at (20280622100000) asks the runner to remove the app at
-- Strava. Doing that sends the deauthorization event, but
-- disconnect_deauthorized_athlete() looked at live links only, so the next
-- visit asked them again. It now also clears the stamp on the athlete's
-- disconnected links, unless the link's tokens were stored after the event:
-- that grant is a later one, which the event says nothing about. `updated_at`
-- is when tokens were last stored, and a Disconnect leaves it alone. A clock
-- difference can only leave the notice standing.
--
-- These links are not returned: the callers count and settle live ones. The
-- function is otherwise 20280401100000's, and `create or replace` keeps its
-- grants.
--
-- Lock: function only (docs/backend/migration_locks.md).

create or replace function public.disconnect_deauthorized_athlete(
  p_provider text,
  p_external_id text,
  p_event_time bigint,
  p_refused_user_id uuid default null,
  p_refused_updated_at timestamptz default null
)
returns table (user_id uuid, outcome text, updated_at timestamptz)
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_clock_skew constant interval := interval '2 minutes';
  v_event_at timestamptz := to_timestamp(p_event_time);
  v_link record;
begin
  if p_provider is null or p_external_id is null or p_event_time is null then
    raise exception 'disconnect_deauthorized_athlete: provider, external id and event time required'
      using errcode = '22023';
  end if;

  for v_link in
    select i.id, i.user_id, i.updated_at
      from public.integrations i
     where i.provider = p_provider
       and i.external_id = p_external_id
       and i.disconnected_at is null
     order by i.id
       for update
  loop
    user_id := v_link.user_id;
    updated_at := v_link.updated_at;

    if v_link.updated_at > v_event_at + c_clock_skew then
      outcome := 'kept';
    elsif v_link.updated_at >= v_event_at - c_clock_skew
      and (v_link.user_id, v_link.updated_at) is distinct from (p_refused_user_id, p_refused_updated_at)
    then
      outcome := 'undecided';
    else
      perform public.delete_user_provider_secrets(v_link.user_id, p_provider);
      update public.integrations i
         set disconnected_at = now(),
             disconnected_reason = 'athlete_deauthorized',
             sync_cursor = null
       where i.id = v_link.id;
      outcome := 'disconnected';
    end if;
    return next;
  end loop;

  update public.integrations i
     set revoke_unconfirmed_at = null
   where i.provider = p_provider
     and i.external_id = p_external_id
     and i.disconnected_at is not null
     and i.revoke_unconfirmed_at is not null
     and i.updated_at <= v_event_at;
end;
$$;
