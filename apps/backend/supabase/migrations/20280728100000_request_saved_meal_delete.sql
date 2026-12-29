-- A connected app asks to delete a saved meal or recipe, and the runner's
-- answer in Threkir is what does it (issue #1684, decisions § 3562; the
-- follow-up § 3235 left until Recently deleted held the kind, § 3555).
--
--   * public.mcp_request_saved_meal_delete(saved meal, request_id): behind
--     `mcp_own_data_write` and `mcp_saved_meals`, the consent page's saved
--     meals, the runner's "edit" level for the app and their health-data
--     consent, each read on every call, as mcp_request_saved_meal_edit reads
--     them (20280507100000).
--   * Nothing else is new. public.change_requests already holds the kinds
--     'saved_meal' and 'recipe' and the action 'delete'; the fingerprint, the
--     reply, the limits (20 deletes a day, five waiting), the 24 hours and the
--     trigger that drops a meal's requests are theirs. The runner's yes goes
--     through public.answer_change_request to private.put_in_trash, which has
--     taken both kinds since 20280727200000, and the undo through
--     public.restore_deleted_item.
--   * Asked only while Recently deleted is on for the runner, so an approved
--     delete can always be undone.
--   * The request shows the meal's name, its usual meal, a recipe's servings
--     and one serving's amounts, which is what the app can read of it.
--
-- SQLSTATEs as there: MCPV1 refused as asked, MCPN1 no such item, MCPF1 switched
-- off or not allowed, MCPL1 a limit.
--
-- Lock: one function (docs/backend/migration_locks.md).

set local lock_timeout = '5s';

create or replace function public.mcp_request_saved_meal_delete(p_saved_meal_id uuid, p_request_id text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_own_data_write_gate();
  v_request public.change_requests;
  v_id uuid;
  v_saved jsonb;
  v_fields jsonb;
begin
  perform private.mcp_require_level('edit');
  if not private.mcp_saved_meals_enabled() then
    raise exception 'Saved meals are not switched on for connected apps.' using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_page('saved_meals');

  v_request.request_id := p_request_id;
  v_request.payload_hash := encode(sha256(convert_to('saved_meal-delete' || coalesce(p_saved_meal_id::text, ''), 'UTF8')), 'hex');
  v_id := private.find_change_request(v_uid, v_request.request_id, v_request.payload_hash);
  if v_id is not null then
    return private.change_request_reply(v_id, true);
  end if;
  if not private.recently_deleted_enabled() then
    raise exception 'Recently deleted is not switched on for this runner, so a delete could not be undone and a connected app cannot ask for one. The runner can delete the saved meal in Threkir.'
      using errcode = 'MCPF1';
  end if;
  if not private.health_data_consented(v_uid) then
    raise exception 'Turn on health data consent in Threkir to let a connected app ask to change saved meals.' using errcode = 'MCPF1';
  end if;

  if p_saved_meal_id is not null then
    perform 1 from public.meal_templates t where t.id = p_saved_meal_id and t.user_id = v_uid for update;
    perform 1 from public.recipes r where r.id = p_saved_meal_id and r.user_id = v_uid for update;
    select m.saved into v_saved from private.saved_meals(v_uid, p_saved_meal_id) m;
  end if;
  if v_saved is null then
    raise exception 'The runner has no saved meal or recipe with that id. It may have been deleted already; take it from list_saved_meals.' using errcode = 'MCPN1';
  end if;

  v_request.item_kind := case v_saved ->> 'kind' when 'recipe' then 'recipe' else 'saved_meal' end;
  v_fields := private.saved_meal_fields(v_saved);
  v_request.user_id := v_uid;
  v_request.item_id := p_saved_meal_id;
  v_request.item_name := v_saved ->> 'name';
  v_request.action := 'delete';
  v_request.before := (v_fields - 'name' - 'foods')
    || jsonb_build_object('per_serving', private.saved_meal_per_serving(v_request.item_kind, v_fields));
  v_request.fingerprint := private.change_item_fingerprint(v_request);
  return private.store_change_request(v_request);
end;
$$;

revoke execute on function public.mcp_request_saved_meal_delete(uuid, text) from public, anon, authenticated;
grant execute on function public.mcp_request_saved_meal_delete(uuid, text) to mcp_connector, service_role;
