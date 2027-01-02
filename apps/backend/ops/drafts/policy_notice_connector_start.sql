-- DRAFT. Nothing runs from this folder: the production sync reads
-- apps/backend/ops/tasks/ and nothing else.
--
-- Starts the connector policy change notice for every account created before
-- new_accounts_from, 00:00 UTC. Later accounts agreed to the new wording at
-- sign-up and may already have a connector switch, so the email's "nothing
-- starts sooner than 30 days" would be untrue for them; they get neither the
-- inbox row nor the email. The day cannot change once the notice has started.
--
-- The day must be the earliest new_accounts_from of the connector switches in
-- prod_config.json. The database refuses a start with no day, refuses it until
-- a test email has been sent (the test draft beside this one), and refuses the
-- placeholder below: the sign-off must be a GitHub link. Running it twice
-- changes nothing; a started notice only reports its status.
--
-- To run it, after the test has arrived and been read: copy this file to
--   apps/backend/ops/tasks/<YYYYMMDDHHMMSS>_policy_notice_connector_start.sql
-- with a later timestamp than the test's, check the day against
-- prod_config.json, replace SIGNOFF_LINK with the link to the sign-off, and
-- merge the PR. The backend release after it starts the
-- send; 200 accounts go in each minute.
--
-- Check: the sync summary's "Policy change notices" table. new_accounts_from
-- is the day below and left_out how many accounts it left out. state reads
-- "sending", then "sent"; sent_on is then the day for notice_sent_on.

select private.set_ops_task_result(
  private.start_policy_notice(
    'connector_changes', 'SIGNOFF_LINK', p_new_accounts_from => '2027-01-02')
);
