-- Take rides, swims, yoga and the rest out of every total without deleting
-- them (issue #1638, decisions § 3018).
--
-- The phone's Strava archive import saved every activity as a run. Retyping a
-- ride to `cycle` would keep it off personal bests and boards but not out of
-- weekly and lifetime distance, streaks, training load, goals or open
-- challenges, which add up every row in `runs`. So the repair moves such a row
-- into private.held_strava_activities, whole, and can put it back under the
-- same id. While it is held nothing in the app sees it, and deleting the
-- account deletes it.
--
-- Nothing here runs by itself. hold_misfiled_strava_activities counts by
-- default and writes only with p_apply => true; the committed ops task calls
-- the count. The live run is a second task, after the owner has read it.
--
-- Left where they are, and counted:
--   * a row with something a person added to it (a photo, comment, kudos,
--     reaction, share, fundraiser, event result, a plan workout ticked by
--     hand, withheld heart rate), because removing the run would remove that;
--   * a sport name the classifier does not know.
--
-- What moving a row recomputes by trigger: personal bests, plan matches, route
-- counts, segment times. Distance badges the remaining runs no longer reach
-- are taken back here; restoring the rows earns them again. Streak, PR-count
-- and challenge badges already given stay. The track file stays in Storage.
--
-- Locks: new objects only.

create table private.held_strava_activities (
  run_id     uuid primary key,
  user_id    uuid not null references auth.users (id) on delete cascade,
  kind       text not null,
  run        jsonb not null,
  gear_ids   uuid[] not null default '{}',
  held_at    timestamptz not null default now()
);
create index held_strava_activities_user on private.held_strava_activities (user_id);
alter table private.held_strava_activities enable row level security;
revoke all on private.held_strava_activities from public, anon, authenticated;

comment on table private.held_strava_activities is
  'Activities a Strava archive import wrongly saved as runs, moved here whole by private.hold_misfiled_strava_activities and put back by private.restore_held_strava_activities (decisions § 3018).';

-- The shared sport classifier (apps/web/src/lib/integrations/
-- strava_activity_kind.ts, decisions § 3019): run, walk, hike, or the kind an
-- activity is left out as. Null for a name it does not know, where the
-- importers say "other": an importer may leave an unknown activity out, but a
-- repair must not act on one. _shared/strava_activity_kind.test.ts holds it
-- to fixtures/strava_export_cases.json.
create or replace function private.strava_sport_kind(p_raw text)
returns text
language plpgsql
immutable
set search_path = pg_catalog
as $$
declare
  v_name text := regexp_replace(lower(coalesce(p_raw, '')), '[[:space:]\-_./()''’・\u00a0\u200b]', '', 'g');
begin
  return case
    when v_name in (
      'berlari', 'carrera', 'carrerademontaña', 'carreraenpista', 'carreravirtual', 'correr',
      'corrida', 'corridaemtrilho', 'corridavirtual', 'corsa', 'corsavirtuale', 'courseàpied',
      'courseàpiedvirtuelle', 'hardloopsessie', 'hardlopen', 'laritrail', 'larivirtual', 'lauf',
      'laufen', 'run', 'running', 'trail', 'traillauf', 'trailrun', 'trailrunning', 'virtualrun',
      'virtuelehardloopsessie', 'virtuellerlauf', 'виртуальныйзабег', 'забег', 'трейлраннинг',
      'トレイルランニング', 'バーチャルラン', 'ランニング', '山徑越野跑', '模拟跑步', '虛擬跑步活動', '越野跑', '跑步'
    ) then 'run'
    when v_name in (
      'berjalan', 'caminata', 'caminhada', 'camminata', 'marche', 'passeio', 'spazieren',
      'spazierengehen', 'spaziergang', 'walk', 'walking', 'wandelen', 'wandeling', 'ходьба',
      'ウォーキング', '健走', '步行'
    ) then 'walk'
    when v_name in (
      'escursione', 'hike', 'hiken', 'hiking', 'mendaki', 'randonnée', 'senderismo', 'trilha',
      'wandern', 'wanderung', 'хайкинг', 'ハイキング', '健行', '远足'
    ) then 'hike'
    when v_name in (
      'bersepeda', 'bersepedavirtual', 'bicicleta', 'bicicletadegravilla', 'bicicletademontanha',
      'bicicletademontanhaelétrica', 'bicicletademontaña', 'bicicletademontañaeléctrica',
      'bicicletademão', 'bicicletaeléctrica', 'bicicletaelétrica', 'bicicletaparagrava',
      'bicicletavirtual', 'biking', 'ciclismo', 'cycling', 'cyclisme', 'ebike', 'ebikefahrt',
      'ebikeride', 'ebikerit', 'ebikeライド', 'ebiking', 'emountainbike', 'emountainbikefahrt',
      'emountainbikeride', 'emountainbikerit', 'emountainbiking', 'emtb', 'emtbライド',
      'fahrtmitdemgravelbike', 'fietsrit', 'gravel', 'gravelbikeride', 'gravelbikerit',
      'gravelbiking', 'gravelfahrt', 'gravelride', 'gravelrit', 'handbike', 'handcycle',
      'handfietsen', 'medankerikil', 'mountainbike', 'mountainbikeelétrica', 'mountainbikefahrt',
      'mountainbikeride', 'mountainbikerit', 'mountainbiking', 'pedalada',
      'pedaladadebicicletaelétrica', 'pedaladademountainbike', 'pedaladaemgravelbike',
      'pedaladaemmountainbikeelétrica', 'pedaladavirtual', 'pedalatavirtuale', 'perjalananebike',
      'perjalananebikegunung', 'radfahren', 'radfahrt', 'ride', 'sepedagunung',
      'sepedagununglistrik', 'sepedalistrik', 'sortieenvttélectrique', 'sortievtt',
      'trailbersepedamedankerikil', 'triciclomanual', 'velomobiel', 'velomobil', 'velomobile',
      'velomóvil', 'virtualride', 'virtuelefietsrit', 'virtuelleradfahrt', 'voltadebicicleta',
      'voltadebicicletadegravel', 'voltadebicicletademontanha',
      'voltadebicicletademontanhaelétrica', 'voltadebicicletaelétrica',
      'voltavirtualdebicicleta', 'vtt', 'vttélectrique', 'vueltaciclística',
      'vueltaciclísticavirtual', 'vueltaenbicicletaeléctrica', 'vueltaenbicicletaparagrava',
      'vélo', 'vélomobile', 'vélovirtuel', 'véloélectrique', 'велозаезд', 'веломобиль',
      'виртуальныйзаезд', 'горныйвелозаезд', 'горныйвелосипед', 'горныйзаезднаэлектровелосипеде',
      'гравийныйвелозаезд', 'заезд', 'заезднагорномэлектровелосипеде',
      'заезднаэлектровелосипеде', 'ручнойвелосипед', 'электровелосипед', 'グラベルバイクライド', 'グラベルライド',
      'ハンドサイクル', 'バーチャルライド', 'ベロモービル', 'マウンテンバイク', 'マウンテンバイクライド', 'ライド', '山地自行车', '山地自行车骑行',
      '山地車', '山地車騎乘', '手动自行车', '手搖自行車', '模拟骑行', '电动山地自行车', '电动山地自行车骑行', '电动自行车', '电动自行车骑行',
      '砾石路自行车骑行', '砾石路骑行', '碎石路自行車騎乘', '碎石路騎乘', '虛擬騎乘', '躺車', '電動山地車', '電動山地車騎乘', '電動自行車',
      '電動自行車騎乘', '騎車', '骑行'
    ) then 'ride'
    when v_name in (
      'berenang', 'nado', 'natación', 'natation', 'natação', 'nuoto', 'schwimmen', 'swim',
      'swimming', 'zwemsessie', 'заплыв', '水泳', '游泳'
    ) then 'swim'
    when v_name in (
      'allenamentoconipesi', 'allenamentogenerico', 'angkatbeban', 'crossfit', 'crossfitsessie',
      'crosstrainer', 'crosstrainersessie', 'ejercicios', 'eliptikal', 'elliptical',
      'elliptique', 'ellittica', 'elíptica', 'elíptico', 'elítica', 'entraînement',
      'entraînementauxpoids', 'entrenamiento', 'entrenamientoconpesas', 'escaladoradepeldaños',
      'escaleras', 'fisioterapia', 'fysiotherapie', 'gewichtstraining',
      'highintensityintervaltraining', 'hiit', 'krachttraining', 'olahraga', 'physicaltherapy',
      'physiotherapie', 'simuladordeescada', 'simulateurdescalier', 'stairstepper',
      'stepapparaat', 'stepper', 'strengthtraining', 'stufenstepper', 'subidadedegraus',
      'séancedekinésithérapie', 'terapiafísica', 'terapifisik', 'training', 'treinamentocompeso',
      'treino', 'treinocompeso', 'treinohiit', 'véloelliptique', 'weighttraining', 'workout',
      'кроссфит', 'силоваятренировка', 'тренажерстеппер', 'тренировка', 'физиотерапия',
      'эллиптическийтренажер', 'ウェイトトレーニング', 'エリプティカル', 'クロスフィット', 'ステアーステッパー', 'ワークアウト', '举重训练',
      '健身', '全面健身', '椭圆机', '橢圓機', '混合健身', '物理治療', '理学療法', '理疗', '跳台阶', '踏步機', '踏步機鍛鍊', '重量訓練',
      '鍛煉', '锻炼', '高強度間歇訓練', '高强度间歇训练'
    ) then 'gym'
    when v_name in (
      'ioga', 'pilates', 'yoga', 'yogasessie', 'йога', 'пилатес', 'ピラティス', 'ヨガ', '彼拉提斯', '普拉提',
      '瑜伽', '瑜珈'
    ) then 'yoga'
    when v_name in (
      'alpineski', 'alpineskiën', 'backcountryski', 'deportedeinvierno', 'desportodeinverno',
      'eislaufen', 'esportedeinverno', 'esquialpino', 'esquiforadepista', 'esquifreeride',
      'esquinórdico', 'esquíalpino', 'esquídefondo', 'esquídemontaña', 'esquídetravesía',
      'esquínórdico', 'iceskate', 'noordsskiën', 'nordicski', 'nordischerskilanglauf',
      'offpisteskiën', 'olahragamusimdingin', 'patinagemnogelo', 'patinajesobrehielo',
      'patinaçãonogelo', 'patinàglace', 'pattinaggiosughiaccio', 'racchettedaneve',
      'raquetasdenieve', 'raquetedeneve', 'raquettes', 'schaatsen', 'schneeschuhwanderung',
      'scialpino', 'scifuoripista', 'scinordico', 'seluncures', 'skialpin', 'skialpine',
      'skiderandonnée', 'skinordik', 'skinordique', 'skipegunungan', 'skitouren',
      'sneeuwschoenwandelen', 'snowboard', 'snowboarden', 'snowboardsessie', 'snowshoe',
      'sportdhiver', 'sportinvernale', 'wintersport', 'бэккантри', 'горныелыжи',
      'зимнийвидспорта', 'коньки', 'лыжи', 'снегоступы', 'сноуборд', 'アイススケート', 'アルペンスキー',
      'ウィンタースポーツ', 'スノーシュー', 'スノーボード', 'ノルディックスキー', 'バックカントリースキー', '冬季运动', '冬季運動', '北欧滑雪', '溜冰',
      '滑冰', '滑雪板', '越野滑雪', '野外滑雪', '雪鞋', '雪鞋競走', '高山滑雪'
    ) then 'snow'
    when v_name in (
      'aviron', 'avironindoor', 'barcaaremi', 'berlayar', 'bermainkayak', 'berselancar',
      'caiaque', 'caiaquismo', 'canoa', 'canoagem', 'canoe', 'canoeing', 'canottaggio',
      'canottaggiovirtuale', 'canoë', 'deporteacuático', 'desportoaquático', 'esporteaquático',
      'kajakfahren', 'kajakfahrt', 'kajakken', 'kano', 'kanoën', 'kanu', 'kayak', 'kayaking',
      'kitesurf', 'kitesurfen', 'mendayung', 'mendayungvirtual', 'olahragaair', 'paddle',
      'paddleberdiri', 'paddlesurf', 'paddling', 'peddelboarden', 'piragüa', 'remo', 'remoempé',
      'remoindoor', 'removirtual', 'roeien', 'row', 'rowing', 'rudern', 'sail', 'segeln',
      'selancar', 'selancarangin', 'selancarlayang', 'sportacquatico', 'sportsnautiques',
      'standuppaddeln', 'standuppaddle', 'standuppaddling', 'suppen', 'surf', 'surfderemo',
      'surfe', 'surfen', 'surfing', 'varen', 'vela', 'virtualrow', 'virtueelroeien',
      'virtuellesrudern', 'voile', 'wassersport', 'watersport', 'windsurf', 'windsurfen',
      'zeilen', 'виндсерфинг', 'виртуальнаягребля', 'водныйвидспорта', 'гребля',
      'греблянадоскестоя', 'кайтсерфинг', 'каноэ', 'каякинг', 'парусныйспорт', 'серфинг',
      'ウインドサーフィン', 'ウォータースポーツ', 'カイトサーフィン', 'カヌーイング', 'カヤッキング', 'サーフィン', 'スタンドアップパドル', 'セーリング',
      'バーチャルローイング', 'ローイング', '冲浪', '划船', '帆船', '水上运动', '水上運動', '独木舟', '獨木舟', '皮划艇', '立式划槳',
      '立式单桨冲浪', '航行', '虚拟赛艇', '虛擬划船', '衝浪', '輕型獨木舟', '輕型獨木舟活動', '風帆衝浪', '風箏衝浪', '风帆冲浪', '风筝冲浪'
    ) then 'water'
    when v_name in (
      'arrampicatasuroccia', 'badminton', 'baile', 'baloncesto', 'basket', 'basketbal',
      'basketball', 'basquete', 'basquetebol', 'bulutangkis', 'bádminton', 'cadeiraderodas',
      'calcio', 'carrozzina', 'courseenfauteuil', 'cricket', 'críquet', 'críquete', 'dance',
      'dans', 'danse', 'danza', 'dança', 'escalada', 'escaladaderoca', 'escaladaemrochas',
      'escalade', 'esquiderodas', 'esquísobreruedas', 'football', 'footballsoccer', 'futebol',
      'fußball', 'fútbol', 'golf', 'golfe', 'golfen', 'golfsessie', 'inlineskate',
      'inlineskaten', 'klettern', 'kriket', 'kursiroda', 'padel', 'pallacanestro', 'pallavolo',
      'panjattebing', 'patinagememlinha', 'patinajeenlínea', 'patinaçãoinline',
      'pattinaggioinlinea', 'picklebal', 'pickleball', 'pádel', 'racquetball', 'raquetebol',
      'rockclimb', 'rockclimbing', 'roller', 'rollerski', 'rollski', 'rollstuhl', 'rolskiën',
      'rolstoel', 'rotsklimmen', 'ráquetbol', 'sepakbola', 'sepaturoda', 'silladeruedas',
      'skate', 'skateboard', 'skateboarden', 'skiroll', 'skiroller', 'skiàroulettes', 'soccer',
      'squash', 'tabletennis', 'tafeltennis', 'tanzen', 'tari', 'tenis', 'tenisdemesa',
      'tenismeja', 'tennis', 'tennisdetable', 'tennistavolo', 'tischtennis', 'ténis',
      'ténisdemesa', 'tênis', 'tênisdemesa', 'voetballen', 'voleibol', 'voli', 'volleybal',
      'volleyball', 'vôlei', 'wheelchair', 'бадминтон', 'баскетбол', 'волейбол', 'гольф',
      'креслоколяска', 'крикет', 'настольныйтеннис', 'падел', 'пиклбол', 'ракетбол',
      'роликовыеконьки', 'роликовыелыжи', 'скалолазание', 'сквош', 'скейтбординг', 'танцы',
      'теннис', 'футбол', 'インラインスケート', 'クリケット', 'ゴルフ', 'サッカー', 'スカッシュ', 'スケートボード', 'ダンス', 'テニス',
      'バスケットボール', 'バドミントン', 'バレーボール', 'パデル', 'ピックルボール', 'ラケットボール', 'ロッククライミング', 'ローラースキー', '乒乓球',
      '匹克球', '卓球', '四轮滑雪板', '壁球', '排球', '攀岩', '板式網球', '板球', '桌球', '溜直排輪', '滑板', '滾輪滑雪', '直排轮滑',
      '短柄墙球', '短柄牆球', '笼式网球', '篮球', '籃球', '網球', '网球', '羽毛球', '羽球', '舞蹈', '足球', '車いす', '輪椅', '轮椅',
      '高尔夫', '高爾夫球'
    ) then 'other'
    when v_name ~ 'run$' then 'run'
    when v_name ~ 'walk$' then 'walk'
    when v_name ~ 'hike$' then 'hike'
    when v_name ~ 'ride$' then 'ride'
  end;
end;
$$;
revoke execute on function private.strava_sport_kind(text) from public, anon, authenticated;

create or replace function private.hold_misfiled_strava_activities(p_apply boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_result jsonb;
  v_user uuid;
  v_badges integer := 0;
begin
  create temporary table if not exists pg_temp.misfiled_strava (
    run_id uuid primary key, user_id uuid, kind text, distance_m numeric, attached boolean
  ) on commit drop;
  truncate pg_temp.misfiled_strava;

  insert into pg_temp.misfiled_strava
  select r.id, r.user_id, k.kind, r.distance_m,
         exists (select 1 from run_photos x where x.run_id = r.id)
         or exists (select 1 from run_comments x where x.run_id = r.id)
         or exists (select 1 from run_kudos x where x.run_id = r.id)
         or exists (select 1 from run_reactions x where x.run_id = r.id)
         or exists (select 1 from run_shares x where x.run_id = r.id)
         or exists (select 1 from fundraisers x where x.run_id = r.id)
         or exists (select 1 from event_results x where x.run_id = r.id)
         or exists (select 1 from private.withheld_run_hr x where x.run_id = r.id)
         or exists (
           select 1 from plan_workouts x
            where x.completed_run_id = r.id
              and not exists (select 1 from private.plan_workout_auto_links a where a.workout_id = x.id)
         )
    from runs r
    cross join lateral (select private.strava_sport_kind(r.metadata ->> 'strava_activity_type') as kind) k
   where r.source = 'strava'
     and r.metadata ->> 'imported_from' = 'strava'
     and r.activity_type in ('run', 'walk', 'hike')
     and k.kind not in ('run', 'walk', 'hike');

  select jsonb_build_object(
    'dry_run', not p_apply,
    'activities', count(*) filter (where not attached),
    'runners', count(distinct user_id) filter (where not attached),
    'km', coalesce(round(sum(distance_m) filter (where not attached) / 1000), 0),
    'by_kind', (
      select coalesce(jsonb_object_agg(b.kind, b.n), '{}'::jsonb)
        from (select kind, count(*) as n from pg_temp.misfiled_strava where not attached group by kind) b
    ),
    'left_with_something_attached', count(*) filter (where attached),
    'left_with_an_unknown_sport', (
      select count(*) from runs r
       where r.source = 'strava'
         and r.metadata ->> 'imported_from' = 'strava'
         and r.metadata ? 'strava_activity_type'
         and private.strava_sport_kind(r.metadata ->> 'strava_activity_type') is null
    )
  ) into v_result
  from pg_temp.misfiled_strava;

  if not p_apply then
    return v_result;
  end if;

  insert into private.held_strava_activities (run_id, user_id, kind, run, gear_ids)
  select r.id, r.user_id, m.kind, to_jsonb(r),
         coalesce((select array_agg(g.gear_id) from run_gear g where g.run_id = r.id), '{}')
    from pg_temp.misfiled_strava m
    join runs r on r.id = m.run_id
   where not m.attached;

  delete from runs r
   using pg_temp.misfiled_strava m
   where r.id = m.run_id and not m.attached;

  for v_user in
    select distinct user_id from pg_temp.misfiled_strava where not attached order by user_id
  loop
    v_badges := v_badges + revoke_unmet_distance_achievements(v_user);
  end loop;

  return v_result || jsonb_build_object('distance_badges_taken_back', v_badges);
end;
$$;
revoke execute on function private.hold_misfiled_strava_activities(boolean) from public, anon, authenticated;

-- Put held activities back as they were, for everyone, one runner or one kind.
-- One whose activity has been imported again since stays held.
create or replace function private.restore_held_strava_activities(
  p_user_id uuid default null,
  p_kind text default null
)
returns jsonb
language plpgsql
security definer
set search_path = public, pg_catalog
as $$
declare
  v_restored uuid[];
  v_left integer;
begin
  -- runs_a_skip_held_activity (20280223100300) skips the insert of a held id
  -- unless this is set, for this transaction only.
  perform set_config('threkir.restoring_held_activities', 'on', true);
  with back as (
    insert into runs
    select (jsonb_populate_record(null::runs, h.run)).*
      from private.held_strava_activities h
     where (p_user_id is null or h.user_id = p_user_id)
       and (p_kind is null or h.kind = p_kind)
    on conflict do nothing
    returning id
  )
  select coalesce(array_agg(id), '{}') into v_restored from back;

  insert into run_gear (run_id, gear_id)
  select h.run_id, g.id
    from private.held_strava_activities h
    cross join lateral unnest(h.gear_ids) as u(gear_id)
    join gear g on g.id = u.gear_id
   where h.run_id = any(v_restored)
  on conflict do nothing;

  delete from private.held_strava_activities h where h.run_id = any(v_restored);
  perform set_config('threkir.restoring_held_activities', 'off', true);

  select count(*) into v_left from private.held_strava_activities h
   where (p_user_id is null or h.user_id = p_user_id)
     and (p_kind is null or h.kind = p_kind);
  return jsonb_build_object(
    'restored', coalesce(array_length(v_restored, 1), 0),
    'still_held', v_left
  );
end;
$$;
revoke execute on function private.restore_held_strava_activities(uuid, text) from public, anon, authenticated;
