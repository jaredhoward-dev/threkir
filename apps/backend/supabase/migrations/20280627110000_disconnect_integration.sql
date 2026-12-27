-- One locked call ends the link a Disconnect was asked for, and a link the
-- runner did not end can be told to them (decisions § 3397).
--
-- The runner's Disconnect dropped the tokens and then stamped the row, in two
-- requests. A connect from another tab between them stored new tokens, went
-- live, and was then stamped disconnected with those tokens left in Vault.
-- disconnect_integration() locks the row, as every token writer does, and ends
-- it only while `updated_at`, which says when tokens were last stored (§ 3183),
-- is still the one the caller read before asking the provider to revoke. The
-- reason is always `user_initiated`, also on a link the provider's own event
-- ended a moment earlier, because our revoke is what caused that event.
--
-- drop_parked_integration_tokens() closes the same gap in a refused connect's
-- clean-up, which read `disconnected_at` and then dropped the tokens: another
-- connect going live in between lost the tokens it had just stored.
--
-- Both are service role only. A runner calling the first directly would drop
-- our tokens with the grant still live at the provider.
--
-- end_dismissed_for holds the `disconnected_at` of the ended link whose notice
-- the runner has closed. It names one end, so a later end is told again with
-- nothing to reset. The table-level grants (20270408_001) and the owner-only
-- policy already cover a new column.
--
-- Lock: a nullable column with no default, so ACCESS EXCLUSIVE on
-- `integrations` for a catalogue change only (docs/backend/migration_locks.md).

alter table public.integrations
  add column if not exists end_dismissed_for timestamptz;

comment on column public.integrations.end_dismissed_for is
  'The disconnected_at of the ended link whose "new runs stopped arriving" '
  'notice the runner has closed. The notice shows while the two differ. '
  'Decisions § 3397.';

create or replace function public.disconnect_integration(
  p_user_id uuid,
  p_provider text,
  p_seen_updated_at timestamptz,
  p_revoke text
)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_id uuid;
  v_updated_at timestamptz;
begin
  if p_user_id is null or p_provider is null
    or p_revoke is null or p_revoke not in ('ok', 'failed', 'skipped')
  then
    raise exception 'disconnect_integration: user, provider and revoke outcome required'
      using errcode = '22023';
  end if;

  select i.id, i.updated_at
    into v_id, v_updated_at
    from public.integrations i
   where i.user_id = p_user_id
     and i.provider = p_provider
     for update;

  if v_id is null then
    return 'none';
  end if;
  if v_updated_at is distinct from p_seen_updated_at then
    return 'newer';
  end if;

  perform public.delete_user_provider_secrets(p_user_id, p_provider);
  update public.integrations i
     set disconnected_at = now(),
         disconnected_reason = 'user_initiated',
         sync_cursor = null,
         revoke_unconfirmed_at = case p_revoke
           when 'failed' then now()
           when 'ok' then null
           else i.revoke_unconfirmed_at
         end
   where i.id = v_id;
  return 'disconnected';
end;
$$;

revoke execute on function public.disconnect_integration(uuid, text, timestamptz, text)
  from public, anon, authenticated;
grant execute on function public.disconnect_integration(uuid, text, timestamptz, text)
  to service_role;

comment on function public.disconnect_integration(uuid, text, timestamptz, text) is
  'Ends the runner''s own link at their request: Vault tokens dropped and the '
  'row stamped user_initiated under one lock, only while updated_at is the one '
  'the caller read. Returns disconnected, newer (nothing written) or none. '
  'Service role only. Decisions § 3397.';

create or replace function public.drop_parked_integration_tokens(
  p_user_id uuid,
  p_provider text
)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  perform 1
    from public.integrations i
   where i.user_id = p_user_id
     and i.provider = p_provider
     and i.disconnected_at is not null
     for update;
  if not found then
    return false;
  end if;
  perform public.delete_user_provider_secrets(p_user_id, p_provider);
  return true;
end;
$$;

revoke execute on function public.drop_parked_integration_tokens(uuid, text)
  from public, anon, authenticated;
grant execute on function public.drop_parked_integration_tokens(uuid, text)
  to service_role;

comment on function public.drop_parked_integration_tokens(uuid, text) is
  'Drops the Vault tokens of a link that is not live, judged under its lock. '
  'Returns whether it did. Service role only. Decisions § 3397.';
