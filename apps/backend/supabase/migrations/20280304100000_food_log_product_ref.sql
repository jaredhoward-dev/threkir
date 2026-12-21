-- food_log keeps the catalogue product apart from the idempotency key
-- (issue #1672 H8, decisions § 3108).
--
-- external_id did two jobs. Clients stored the catalogue product in it
-- ('off:<barcode>', 'usda:<fdc id>'), which repeats every time the same food
-- is eaten; the unique (user_id, external_id) index makes it a key that names
-- one write. So the second log of any searched food, and any saved meal logged
-- twice, was refused with 23505.
--
--   * product_ref is the catalogue product, '<source>:<code>'. Not unique.
--   * external_id is only the key of one write, unique per runner as before:
--     today the connector's 'mcp:<request_id>:<n>' (20280221100000). Its
--     function and the index are unchanged.
--
-- Installed apps and cached web pages go on sending the product in
-- external_id, and so do backups made before this. The trigger moves it across
-- on the way in, before the unique index is checked, so they can log a food
-- again without an update. A product_ref the writer did send is kept.
--
-- No policy or grant changes: the table's owner-only policies, the consent
-- triggers and the health-consent read policy cover the new column, the
-- connector's column grant does not name it, and public_food_log does not
-- project it.
--
-- Lock: ADD COLUMN nullable with no default, and CREATE TRIGGER, both brief.
-- The CHECK holds over the all-null column and food_log is not a high-volume
-- table (docs/backend/migration_locks.md). Existing rows move in the next
-- file, so this lock is not held for the update.

alter table public.food_log
  add column product_ref text check (product_ref is null or length(product_ref) <= 200);

comment on column public.food_log.product_ref is
  'Catalogue product the entry was logged from, <source>:<code> (off, usda). Repeats freely.';
comment on column public.food_log.external_id is
  'Idempotency key of the write that made the row (mcp:<request_id>:<n>), unique per user. Never a product: see product_ref.';

create or replace function private.food_log_split_product_ref()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  if new.external_id ~ '^(off|usda):' and length(new.external_id) <= 200 then
    new.product_ref := coalesce(new.product_ref, new.external_id);
    new.external_id := null;
  end if;
  return new;
end;
$$;

revoke execute on function private.food_log_split_product_ref() from public, anon, authenticated;

create trigger food_log_split_product_ref
  before insert or update of external_id on public.food_log
  for each row execute function private.food_log_split_product_ref();
