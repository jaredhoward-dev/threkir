-- A session plan's blocks and items are read by whoever reads the plan and
-- written only by its author or an admin of its club. One FOR ALL policy covered
-- both, and its USING clause is the read rule.

set local lock_timeout = '3s';

drop policy "session plan blocks inherit plan visibility" on public.session_plan_blocks;

create policy "session plan blocks are readable with their plan"
  on public.session_plan_blocks for select
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_blocks.plan_id
      and (
        p.author_id = (select auth.uid())
        or p.is_public = true
        or (p.club_id is not null and private.is_club_member(p.club_id))
      )
  ));

create policy "session plan blocks are added by the plan's writers"
  on public.session_plan_blocks for insert
  with check (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_blocks.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

create policy "session plan blocks are changed by the plan's writers"
  on public.session_plan_blocks for update
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_blocks.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ))
  with check (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_blocks.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

create policy "session plan blocks are deleted by the plan's writers"
  on public.session_plan_blocks for delete
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_blocks.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

revoke insert, update, delete on public.session_plan_blocks from anon;

drop policy "session plan items inherit plan visibility" on public.session_plan_items;

create policy "session plan items are readable with their plan"
  on public.session_plan_items for select
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_items.plan_id
      and (
        p.author_id = (select auth.uid())
        or p.is_public = true
        or (p.club_id is not null and private.is_club_member(p.club_id))
      )
  ));

create policy "session plan items are added by the plan's writers"
  on public.session_plan_items for insert
  with check (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_items.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

create policy "session plan items are changed by the plan's writers"
  on public.session_plan_items for update
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_items.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ))
  with check (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_items.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

create policy "session plan items are deleted by the plan's writers"
  on public.session_plan_items for delete
  using (exists (
    select 1 from public.session_plans p
    where p.id = session_plan_items.plan_id
      and (
        p.author_id = (select auth.uid())
        or (p.club_id is not null and private.is_club_admin(p.club_id))
      )
  ));

revoke insert, update, delete on public.session_plan_items from anon;
