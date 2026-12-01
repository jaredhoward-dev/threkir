-- Attaches private.global_segment_efforts_server_created_at (20280111100000)
-- to global_segment_efforts, so a client insert's created_at is the server's
-- clock (decisions § 2639).
--
-- Locks: CREATE TRIGGER takes SHARE ROW EXCLUSIVE on global_segment_efforts
-- until commit; nothing is scanned.

drop trigger if exists global_segment_efforts_server_created_at on public.global_segment_efforts;
create trigger global_segment_efforts_server_created_at
  before insert on public.global_segment_efforts
  for each row execute function private.global_segment_efforts_server_created_at();
