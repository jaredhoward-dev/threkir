-- Safety alerts that had finished before 20280716100000, sent to a contact whose
-- account is already gone (decisions § 3487). A no-op `status = status` fires
-- jobs_scrub_erased_contact, so what is cleared has one definition.
--
-- Only a row naming an account that no longer exists. A row with an address and
-- no account id cannot be tied to anybody, so it is left to purge-stale-jobs,
-- which deletes it within 30 days of finishing.
--
-- Its own file and not batched, for the reasons in 20280108131455: ROW
-- EXCLUSIVE only, over a set the 30-day purge keeps small.

update public.jobs j
   set status = j.status
 where j.kind in ('safety_email', 'safety_sms')
   and j.status in ('done', 'failed', 'cancelled')
   and j.payload ->> 'contact_user_id' is not null
   and not exists (
     select 1 from auth.users u where u.id::text = j.payload ->> 'contact_user_id'
   );
