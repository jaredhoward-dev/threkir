-- The verified clubs due a re-check come back in random order, not oldest
-- first. A check the resolver or the deadline cut short records nothing
-- (decisions § 2398), so its club stays the oldest due. Ten such clubs filled
-- every capped hourly run and no other club was ever re-checked again.
--
-- Same signature, so the grants stay as they are. `volatile` because
-- `random()` is.
create or replace function club_verifications_due_for_recheck(p_limit integer default 10)
returns table (id uuid, domain text, token text)
language sql
volatile
security definer
set search_path = public
as $$
  select r.id, r.domain, r.token
  from club_verification_requests r
  where r.status = 'approved'
    and r.proof_method in ('dns_txt', 'well_known')
    and coalesce(r.last_checked_at, r.decided_at) < now() - interval '20 hours'
  order by random()
  limit greatest(1, least(coalesce(p_limit, 10), 50));
$$;
