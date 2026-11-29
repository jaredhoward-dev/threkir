-- A finished erasure job keeps its row, not the personal data it carried.
--
-- `delete-account` drains the user's jobs (`payload->>user_id`) before the
-- auth-row cascade, but two kinds of job are created AFTER that drain and
-- carry the deleted person in a different key:
--
--   * the account-deletion receipt (`lifecycle_email`, template
--     `account_deleted`), enqueued once `admin.deleteUser` succeeds, carries
--     the plaintext address because the worker can no longer look it up
--     (decisions § 121);
--   * the orphan sweeps the cascade itself queues, `route_photo_orphan_sweep`
--     (20271106000020) and `dm_image_orphan_sweep` (20271213121604), carry
--     `{"paths": [...]}` whose every entry is `<user_id>/...`.
--
-- Both must run: the receipt is the Art 17 confirmation and the sweeps are
-- what erases the bytes. Draining them would undo the erasure. But once
-- finished, `private.purge_stale_jobs` (20260928_001) keeps the terminal row
-- for 30 days, so the address and the user id outlived the account by a
-- month — not "minutes", as § 121's amendment assumed.
--
-- This trigger strips those values the moment a row reaches a terminal
-- status (done / failed / cancelled), on every path that gets it there:
-- `finish_job`, `defer_job`'s exhausted-retry branch, an operator cancel.
-- The row itself, with `last_error`, `attempts` and `finished_at`, stays for
-- the 30-day diagnostic window. What a terminal row loses:
--
--   * `lifecycle_email`: the `email` key. Only `account_deleted` writes one
--     (every other template resolves the address from the user id). A
--     re-queued scrubbed row is a blank-address receipt, which the worker
--     already finishes as a permanent skip.
--   * the two orphan sweeps: `paths` becomes `[]` and `paths_scrubbed`
--     records how many there were. An empty list, not a missing key, on
--     purpose: the worker reads a missing `paths` as the unscoped nightly
--     backstop and an empty one as "nothing to do", so a re-queued scrubbed
--     row is a no-op. A failed sweep loses nothing either: the nightly
--     backstop re-derives every orphan from the bucket, not from this row.
--
-- The kinds that put an address of a NON-user in a payload (`safety_email`,
-- `safety_sms`, `club_verification_email`) are out of scope here; the person
-- they name has not asked for erasure.
--
-- ── Online safety ──
-- CREATE TRIGGER takes SHARE ROW EXCLUSIVE on `jobs` for the catalogue
-- write only; nothing is scanned under it. The one-off scrub below then
-- updates only rows that are ALREADY terminal, which no worker claims or
-- writes, under ROW EXCLUSIVE, so it contends with nothing the worker does.
-- The table holds at most 30 days of terminal rows (the purge above), so
-- the scan is bounded.

create function private.scrub_terminal_job_payload()
returns trigger
language plpgsql
set search_path = public, pg_temp
as $$
begin
  if new.kind = 'lifecycle_email' then
    new.payload := new.payload - 'email';
  elsif new.kind in ('route_photo_orphan_sweep', 'dm_image_orphan_sweep') then
    new.payload := new.payload || jsonb_build_object(
      'paths', '[]'::jsonb,
      'paths_scrubbed',
      coalesce((new.payload ->> 'paths_scrubbed')::integer, 0)
        + jsonb_array_length(new.payload -> 'paths')
    );
  end if;
  return new;
end;
$$;

revoke execute on function private.scrub_terminal_job_payload() from public, anon, authenticated;

comment on function private.scrub_terminal_job_payload() is
  'BEFORE UPDATE trigger on jobs: a row reaching done / failed / cancelled '
  'drops the account-deletion receipt''s plaintext email and empties an '
  'orphan sweep''s <user_id>/... paths (keeping a count), so the 30-day '
  'terminal retention keeps no personal data of an erased account.';

create trigger jobs_scrub_terminal_payload
  before update on public.jobs
  for each row
  when (
    new.status in ('done', 'failed', 'cancelled')
    and (
      (new.kind = 'lifecycle_email' and new.payload -> 'email' is not null)
      or (
        new.kind in ('route_photo_orphan_sweep', 'dm_image_orphan_sweep')
        and jsonb_typeof(new.payload -> 'paths') = 'array'
        and jsonb_array_length(new.payload -> 'paths') > 0
      )
    )
  )
  execute function private.scrub_terminal_job_payload();

-- Rows already terminal when this applies. A no-op `status = status` update
-- fires the trigger above, so the scrub has one definition.
update public.jobs
   set status = status
 where status in ('done', 'failed', 'cancelled')
   and (
     (kind = 'lifecycle_email' and payload -> 'email' is not null)
     or (
       kind in ('route_photo_orphan_sweep', 'dm_image_orphan_sweep')
       and jsonb_typeof(payload -> 'paths') = 'array'
       and jsonb_array_length(payload -> 'paths') > 0
     )
   );
