-- A light preview of every catalogue segment's line (issue #1534, decisions
-- § 2706).
--
-- The park lists (the parks index and Races & courses, web and mobile) read
-- every listed course at once, and read `waypoints` for three things only: a
-- course's start (the near-me order), the box round a park's lines (the pin
-- of a park with no centroid) and the park card's thumbnail. At 142 courses
-- that was 82,360 points, about 5 MB; at 1,500 courses about 50 MB.
--
-- `global_segments.preview` holds `{"line": [[lat, lng], ...], "box": [south,
-- west, north, east]}`: the line simplified to at most 60 points (the most a
-- card thumbnail draws, `MAX_PREVIEW_POINTS` on web) by Ramer-Douglas-Peucker
-- with a tolerance that starts at 10 m and doubles until it fits, as the web
-- thumbnail's `previewPolyline` does, and the box round the WHOLE line. The
-- simplification keeps both ends, so `line[0]` is the course start. Null when
-- the line has no readable point.
--
-- It is derived, not supplied: `global_segments_set_preview`, a BEFORE INSERT
-- OR UPDATE trigger, computes it from the row's own `waypoints` on insert and
-- whenever `waypoints` changes, and otherwise puts the stored value back, so
-- a write to the column alone (an admin's, or anyone's) is discarded. The
-- catalogue load (`private.load_park_catalogue`) writes `waypoints` only when
-- the course line changed, so every load that moves a line moves its preview
-- in the same statement, and no writer can leave the two apart
-- (docs/backend/derived_state.md). The load needs no change.
--
-- Locks (docs/backend/migration_locks.md): one table. The column is added with
-- no default (metadata only), then backfilled inline: global_segments is the
-- bounded catalogue (155 rows locally, ~3 ms a row), not a high-volume table,
-- and the ACCESS EXCLUSIVE the ADD COLUMN takes is held to the end of the file,
-- about half a second today (it grows ~3 ms a course; a catalogue near 1,500
-- would hold it ~5 s, and should split the backfill into its own file). The
-- backfill also re-fires the gates trigger on every row, which re-derives the
-- same derived lines and keeps a curator's. The trigger is created after the backfill, which
-- it would otherwise undo (its UPDATE rule keeps the stored value when
-- `waypoints` is unchanged).

alter table global_segments add column preview jsonb;

comment on column global_segments.preview is
  'The line for list surfaces: {"line": [[lat, lng], ...] at most 60 points, both ends kept, "box": [south, '
  'west, north, east] round the whole line}; null when the line has no readable point. Derived from waypoints '
  'by global_segments_set_preview (private.global_segment_preview); a write to it alone is discarded '
  '(decisions § 2706).';

create function private.global_segment_preview(p_waypoints jsonb)
returns jsonb
language plpgsql
immutable
parallel safe
set search_path = pg_catalog, extensions
as $$
declare
  c_budget constant integer := 60;
  v_line jsonb := private.global_segment_line(p_waypoints);
  v_n integer := jsonb_array_length(v_line);
  v_box record;
  v_scale double precision;
  v_geom geometry;
  v_kept geometry;
  v_tolerance double precision := 10;
begin
  if v_n = 0 then
    return null;
  end if;

  select min((p ->> 0)::float8) as s, min((p ->> 1)::float8) as w,
         max((p ->> 0)::float8) as n, max((p ->> 1)::float8) as e
    into v_box
    from jsonb_array_elements(v_line) p;

  if v_n > c_budget then
    -- Simplify in metres on a local flat projection, each vertex carrying its
    -- index as M, so the kept points are read back from the line exactly
    -- rather than through the projection.
    v_scale := cos(radians((v_box.s + v_box.n) / 2));
    select st_makeline(array_agg(
             st_makepointm((p ->> 1)::float8 * 111320 * v_scale, (p ->> 0)::float8 * 110574, o - 1)
             order by o))
      into v_geom
      from jsonb_array_elements(v_line) with ordinality t(p, o);
    -- Ends and the order of the kept points are always kept, so the loop ends:
    -- a tolerance past the line's extent leaves its two ends.
    loop
      v_kept := st_simplify(v_geom, v_tolerance, true);
      exit when st_npoints(v_kept) <= c_budget;
      v_tolerance := v_tolerance * 2;
    end loop;
    select jsonb_agg(v_line -> st_m(d.geom)::integer order by d.path)
      into v_line
      from st_dumppoints(v_kept) d;
  end if;

  return jsonb_build_object(
    'line', v_line,
    'box', jsonb_build_array(v_box.s, v_box.w, v_box.n, v_box.e));
end;
$$;

comment on function private.global_segment_preview(jsonb) is
  'The list preview of a catalogue line (global_segments.preview): the readable points simplified by '
  'Ramer-Douglas-Peucker from 10 m, doubling, to at most 60, both ends kept, and the box round every readable '
  'point; null when none is readable (decisions § 2706).';

revoke execute on function private.global_segment_preview(jsonb) from public, anon, authenticated;

update global_segments set preview = private.global_segment_preview(waypoints);

-- SECURITY DEFINER: it fires as the writing role (an admin's `authenticated`
-- session), which holds no EXECUTE on the private helper.
create function private.global_segments_set_preview()
returns trigger
language plpgsql
security definer
set search_path = pg_catalog, private, pg_temp
as $$
begin
  if tg_op = 'INSERT' or new.waypoints is distinct from old.waypoints then
    new.preview := private.global_segment_preview(new.waypoints);
  else
    new.preview := old.preview;
  end if;
  return new;
end;
$$;

comment on function private.global_segments_set_preview() is
  'Keeps global_segments.preview derived from waypoints: computes it on insert and when waypoints changes, '
  'otherwise restores the stored value, so a write to the column alone is discarded (decisions § 2706).';

revoke execute on function private.global_segments_set_preview() from public, anon, authenticated;

create trigger global_segments_set_preview
  before insert or update on global_segments
  for each row execute function private.global_segments_set_preview();
