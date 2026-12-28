-- Orders from before 20280721100000 take the policy their date has now, which is
-- what a cancel would have read (decisions § 3504). A date with no price left
-- says nothing about what was sold, so its orders keep NULL.
--
-- Locks: ROW EXCLUSIVE on event_orders and its rows, a small table.

set local lock_timeout = '5s';

update public.event_orders o
   set refund_policy = (
         select p.refund_policy
           from public.event_pricing p
          where p.event_id = o.event_id
            and (p.instance_start = o.instance_start or p.instance_start is null)
          order by p.instance_start nulls last
          limit 1)
 where o.refund_policy is null
   and exists (
         select 1 from public.event_pricing p
          where p.event_id = o.event_id
            and (p.instance_start = o.instance_start or p.instance_start is null));
