-- The index behind race_board_changes (20280726700200, decisions § 3544).
--
-- A fifth index on a table written once per runner every ten seconds: 200
-- entries a second at 2,000 runners, about 44 bytes each, at the right-hand
-- edge of each race. No update reaches it but a rescheduled race's, and the
-- retention sweep removes its entries with the pings after 48 hours.
--
-- Lock: SHARE for the build, alone in this file. Pings wait for one scan of at
-- most a few days of pings; readers do not.

create index if not exists race_pings_by_race_received
  on public.race_pings (event_id, instance_start, received_at);
