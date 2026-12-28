-- Deciders whose account was already gone before 20280726400300 (decisions
-- § 3538). After the trigger, so a deletion between the two is not missed.
--
-- Its own file and not batched: ROW EXCLUSIVE only, over the few decisions an
-- account since deleted had made.

do $$
declare
  v_gone uuid;
begin
  for v_gone in
    select x.id
      from (
        select l.decided_by as id
          from private.segment_effort_state_log l
         where l.decided_by is not null
        union
        select (e.value ->> 'decided_by')::uuid
          from public.deleted_items d
         cross join lateral jsonb_array_elements(d.internal -> 'private.segment_effort_state_log') e
         where d.item_kind = 'run'
           and d.internal ? 'private.segment_effort_state_log'
           and e.value ->> 'decided_by' is not null
      ) x
     where x.id <> '00000000-0000-0000-0000-000000000000'
       and not exists (select 1 from auth.users u where u.id = x.id)
  loop
    perform private.forget_effort_decider(v_gone);
  end loop;
end;
$$;
