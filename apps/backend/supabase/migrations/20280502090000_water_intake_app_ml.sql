-- How much of a day's water connected apps added (issue #1684 P5.6, decisions
-- § 3227); 20280502100000 says how it is kept.
--
-- Lock: a column with a constant default and a CHECK added NOT VALID, both
-- catalogue-only, and nothing on another table. 20280502100100 validates it.

alter table public.water_intake add column app_ml integer not null default 0;
alter table public.water_intake
  add constraint water_intake_app_ml_check check (app_ml between 0 and ml) not valid;

comment on column public.water_intake.app_ml is
  'How much of ml connected apps added and the runner has not taken off since.';
