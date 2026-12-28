-- Names the runner on the safety jobs raised before 20280722100000 (decisions
-- § 3508), so an erasure in the next 30 days finds them too.
--
-- Only where the run or the contact request is still there to say whose it is.
-- A job whose run is gone cannot be told apart from one whose runner only
-- deleted that run, so it is left to purge-stale-jobs, which deletes it within
-- 30 days of finishing.
--
-- Its own file and not batched, for the reasons in 20280108131455: ROW
-- EXCLUSIVE only, over a set the 30-day purge keeps small. The run is looked up
-- by primary key; the CASE keeps a malformed id from failing the cast.

update public.jobs j
   set payload = j.payload || jsonb_build_object('owner_user_id', r.user_id)
  from public.runs r
 where j.kind in ('safety_email', 'safety_sms')
   and not j.payload ?| array['owner_user_id', 'owner_erased']
   and r.id = case
     when j.payload ->> 'run_id' ~* '^[0-9a-f]{8}(-[0-9a-f]{4}){3}-[0-9a-f]{12}$'
     then (j.payload ->> 'run_id')::uuid
   end;

update public.jobs j
   set payload = j.payload || jsonb_build_object('owner_user_id', sc.owner_id)
  from public.safety_contacts sc
 where j.kind = 'safety_email'
   and not j.payload ?| array['owner_user_id', 'owner_erased']
   and sc.confirm_token::text = j.payload ->> 'confirm_token';
