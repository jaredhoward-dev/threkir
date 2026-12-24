-- Runs in Recently deleted (decisions § 3224): its files are closed to the
-- owner as well.
-- Alone in its file, so it holds a lock on no other table
-- (docs/backend/migration_locks.md § One table per migration).

create policy "trashed run files are not read" on storage.objects
  as restrictive for select to authenticated
  using (bucket_id <> 'runs' or not private.is_trashed_run_file(name));
create policy "trashed run files are not uploaded" on storage.objects
  as restrictive for insert to authenticated
  with check (bucket_id <> 'runs' or not private.is_trashed_run_file(name));
create policy "trashed run files are not overwritten" on storage.objects
  as restrictive for update to authenticated
  using (bucket_id <> 'runs' or not private.is_trashed_run_file(name))
  with check (bucket_id <> 'runs' or not private.is_trashed_run_file(name));
create policy "trashed run files are not deleted" on storage.objects
  as restrictive for delete to authenticated
  using (bucket_id <> 'runs' or not private.is_trashed_run_file(name));
