-- A safety alert gets thirty attempts instead of the queue's five. The worker
-- tries one every 30 seconds for the first two and a half minutes, as it
-- always has, and then every two minutes until about fifty minutes have passed,
-- so an outage of the mail or text service no longer loses it.
--
-- A trigger, because five functions queue these jobs.
create function private.jobs_safety_attempts()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.max_attempts := greatest(new.max_attempts, 30);
  return new;
end;
$$;

revoke execute on function private.jobs_safety_attempts() from public, anon, authenticated;

create trigger jobs_safety_attempts
  before insert on public.jobs
  for each row
  when (new.kind in ('safety_email', 'safety_sms'))
  execute function private.jobs_safety_attempts();

update public.jobs
   set max_attempts = 30
 where kind in ('safety_email', 'safety_sms')
   and status in ('queued', 'running')
   and max_attempts < 30;
