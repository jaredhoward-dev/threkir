-- Attaches private.global_segment_efforts_keep_server_stamp
-- (20280111100100) to global_segment_efforts, so no client write sets
-- server_matched_at (decisions § 2639).
--
-- Locks: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on global_segment_efforts
-- until commit; nothing is scanned.

drop trigger if exists global_segment_efforts_keep_server_stamp on public.global_segment_efforts;
create trigger global_segment_efforts_keep_server_stamp
  before insert or update on public.global_segment_efforts
  for each row execute function private.global_segment_efforts_keep_server_stamp();
