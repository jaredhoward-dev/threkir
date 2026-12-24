-- Issue #1684 P3.2 and P5.4, decisions § 3216, § 3198. Retiring a shoe or bike
-- and changing which one a run used are edits, so the app needs the level that
-- allows edits. Adding one already asks for 'add' through mcp_require_page().
-- From 20280412100000_mcp_gear.sql, plus that check.
create or replace function private.mcp_gear_edit_caller()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.mcp_gear_caller();
begin
  if not private.mcp_gear_edit_enabled() then
    raise exception 'Retiring a shoe or a bike, and setting which one a run used, are not switched on for connected apps.'
      using errcode = 'MCPF1';
  end if;
  perform private.mcp_require_level('edit');
  return v_uid;
end;
$$;

revoke execute on function private.mcp_gear_edit_caller() from public, anon, authenticated;
