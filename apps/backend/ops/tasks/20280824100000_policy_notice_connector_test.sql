-- DRAFT. Nothing runs from this folder: the production sync reads
-- apps/backend/ops/tasks/ and nothing else.
--
-- Sends the connector policy change notice to ONE account as a test: the only
-- app_admins account (with none or several it refuses and sends nothing). The
-- delivery is recorded is_test, and the send date cannot come from it: sent_on
-- stays empty until the real send has dealt with every account.
--
-- To run it: copy this file, unchanged, to
--   apps/backend/ops/tasks/<YYYYMMDDHHMMSS>_policy_notice_connector_test.sql
-- in a PR. The backend release after the merge runs it once. To test changed
-- wording, copy it again under a new timestamp.
--
-- Check: the sync summary's "Policy change notices" table shows
-- test_emails_sent = 1 once the worker has sent it (a dry-run dispatch of
-- Release Backend reads it again), and the notice is in the admin account's
-- inbox in the app and in its mailbox.

select private.set_ops_task_result(private.send_policy_notice_test('connector_changes'));
