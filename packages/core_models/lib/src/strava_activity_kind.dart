/// What a Strava activity type becomes here: a run, a walk or a hike, or
/// something left out, with the kind it was left out as so the result screen
/// can count it.
///
/// One answer for every path an activity arrives by: the archive's "Activity
/// Type" cell, which Strava writes in the account's language, and the API's
/// `sport_type`. The names are the ones Strava's own site uses in each of its
/// languages. A name it does not know is left out as `other`, never taken for
/// a run.
///
/// Rides are left out although `cycle` is an activity type here: weekly and
/// lifetime distance, streaks and training load count every row, so a history
/// of rides would fill them (decisions § 3019).
///
/// TS↔Dart parity pair with
/// `apps/web/src/lib/integrations/strava_activity_kind.ts`, held to
/// `fixtures/strava_export_cases.json`, which the Edge Function and Go copies
/// read too.
library;

enum StravaLeftOutKind { ride, swim, gym, yoga, snow, water, other }

/// Exactly one of the two is set. [activityType] is `run`, `walk` or `hike`.
class StravaActivityClass {
  final String? activityType;
  final StravaLeftOutKind? leftOut;

  const StravaActivityClass.foot(String this.activityType) : leftOut = null;
  const StravaActivityClass.leftOut(StravaLeftOutKind this.leftOut)
      : activityType = null;
}

const Map<String, List<String>> _names = {
  'run': [
    'berlari', 'carrera', 'carrerademontaña', 'carreraenpista',
    'carreravirtual', 'correr', 'corrida', 'corridaemtrilho',
    'corridavirtual', 'corsa', 'corsavirtuale', 'courseàpied',
    'courseàpiedvirtuelle', 'hardloopsessie', 'hardlopen', 'laritrail',
    'larivirtual', 'lauf', 'laufen', 'run', 'running', 'trail', 'traillauf',
    'trailrun', 'trailrunning', 'virtualrun', 'virtuelehardloopsessie',
    'virtuellerlauf', 'виртуальныйзабег', 'забег', 'трейлраннинг',
    'トレイルランニング', 'バーチャルラン', 'ランニング', '山徑越野跑', '模拟跑步', '虛擬跑步活動', '越野跑', '跑步',
  ],
  'walk': [
    'berjalan', 'caminata', 'caminhada', 'camminata', 'marche', 'passeio',
    'spazieren', 'spazierengehen', 'spaziergang', 'walk', 'walking',
    'wandelen', 'wandeling', 'ходьба', 'ウォーキング', '健走', '步行',
  ],
  'hike': [
    'escursione', 'hike', 'hiken', 'hiking', 'mendaki', 'randonnée',
    'senderismo', 'trilha', 'wandern', 'wanderung', 'хайкинг', 'ハイキング', '健行',
    '远足',
  ],
  'ride': [
    'bersepeda', 'bersepedavirtual', 'bicicleta', 'bicicletadegravilla',
    'bicicletademontanha', 'bicicletademontanhaelétrica',
    'bicicletademontaña', 'bicicletademontañaeléctrica', 'bicicletademão',
    'bicicletaeléctrica', 'bicicletaelétrica', 'bicicletaparagrava',
    'bicicletavirtual', 'biking', 'ciclismo', 'cycling', 'cyclisme', 'ebike',
    'ebikefahrt', 'ebikeride', 'ebikerit', 'ebikeライド', 'ebiking',
    'emountainbike', 'emountainbikefahrt', 'emountainbikeride',
    'emountainbikerit', 'emountainbiking', 'emtb', 'emtbライド',
    'fahrtmitdemgravelbike', 'fietsrit', 'gravel', 'gravelbikeride',
    'gravelbikerit', 'gravelbiking', 'gravelfahrt', 'gravelride',
    'gravelrit', 'handbike', 'handcycle', 'handfietsen', 'medankerikil',
    'mountainbike', 'mountainbikeelétrica', 'mountainbikefahrt',
    'mountainbikeride', 'mountainbikerit', 'mountainbiking', 'pedalada',
    'pedaladadebicicletaelétrica', 'pedaladademountainbike',
    'pedaladaemgravelbike', 'pedaladaemmountainbikeelétrica',
    'pedaladavirtual', 'pedalatavirtuale', 'perjalananebike',
    'perjalananebikegunung', 'radfahren', 'radfahrt', 'ride', 'sepedagunung',
    'sepedagununglistrik', 'sepedalistrik', 'sortieenvttélectrique',
    'sortievtt', 'trailbersepedamedankerikil', 'triciclomanual',
    'velomobiel', 'velomobil', 'velomobile', 'velomóvil', 'virtualride',
    'virtuelefietsrit', 'virtuelleradfahrt', 'voltadebicicleta',
    'voltadebicicletadegravel', 'voltadebicicletademontanha',
    'voltadebicicletademontanhaelétrica', 'voltadebicicletaelétrica',
    'voltavirtualdebicicleta', 'vtt', 'vttélectrique', 'vueltaciclística',
    'vueltaciclísticavirtual', 'vueltaenbicicletaeléctrica',
    'vueltaenbicicletaparagrava', 'vélo', 'vélomobile', 'vélovirtuel',
    'véloélectrique', 'велозаезд', 'веломобиль', 'виртуальныйзаезд',
    'горныйвелозаезд', 'горныйвелосипед', 'горныйзаезднаэлектровелосипеде',
    'гравийныйвелозаезд', 'заезд', 'заезднагорномэлектровелосипеде',
    'заезднаэлектровелосипеде', 'ручнойвелосипед', 'электровелосипед',
    'グラベルバイクライド', 'グラベルライド', 'ハンドサイクル', 'バーチャルライド', 'ベロモービル', 'マウンテンバイク',
    'マウンテンバイクライド', 'ライド', '山地自行车', '山地自行车骑行', '山地車', '山地車騎乘', '手动自行车',
    '手搖自行車', '模拟骑行', '电动山地自行车', '电动山地自行车骑行', '电动自行车', '电动自行车骑行', '砾石路自行车骑行',
    '砾石路骑行', '碎石路自行車騎乘', '碎石路騎乘', '虛擬騎乘', '躺車', '電動山地車', '電動山地車騎乘', '電動自行車',
    '電動自行車騎乘', '騎車', '骑行',
  ],
  'swim': [
    'berenang', 'nado', 'natación', 'natation', 'natação', 'nuoto',
    'schwimmen', 'swim', 'swimming', 'zwemsessie', 'заплыв', '水泳', '游泳',
  ],
  'gym': [
    'allenamentoconipesi', 'allenamentogenerico', 'angkatbeban', 'crossfit',
    'crossfitsessie', 'crosstrainer', 'crosstrainersessie', 'ejercicios',
    'eliptikal', 'elliptical', 'elliptique', 'ellittica', 'elíptica',
    'elíptico', 'elítica', 'entraînement', 'entraînementauxpoids',
    'entrenamiento', 'entrenamientoconpesas', 'escaladoradepeldaños',
    'escaleras', 'fisioterapia', 'fysiotherapie', 'gewichtstraining',
    'highintensityintervaltraining', 'hiit', 'krachttraining', 'olahraga',
    'physicaltherapy', 'physiotherapie', 'simuladordeescada',
    'simulateurdescalier', 'stairstepper', 'stepapparaat', 'stepper',
    'strengthtraining', 'stufenstepper', 'subidadedegraus',
    'séancedekinésithérapie', 'terapiafísica', 'terapifisik', 'training',
    'treinamentocompeso', 'treino', 'treinocompeso', 'treinohiit',
    'véloelliptique', 'weighttraining', 'workout', 'кроссфит',
    'силоваятренировка', 'тренажерстеппер', 'тренировка', 'физиотерапия',
    'эллиптическийтренажер', 'ウェイトトレーニング', 'エリプティカル', 'クロスフィット', 'ステアーステッパー',
    'ワークアウト', '举重训练', '健身', '全面健身', '椭圆机', '橢圓機', '混合健身', '物理治療', '理学療法',
    '理疗', '跳台阶', '踏步機', '踏步機鍛鍊', '重量訓練', '鍛煉', '锻炼', '高強度間歇訓練', '高强度间歇训练',
  ],
  'yoga': [
    'ioga', 'pilates', 'yoga', 'yogasessie', 'йога', 'пилатес', 'ピラティス',
    'ヨガ', '彼拉提斯', '普拉提', '瑜伽', '瑜珈',
  ],
  'snow': [
    'alpineski', 'alpineskiën', 'backcountryski', 'deportedeinvierno',
    'desportodeinverno', 'eislaufen', 'esportedeinverno', 'esquialpino',
    'esquiforadepista', 'esquifreeride', 'esquinórdico', 'esquíalpino',
    'esquídefondo', 'esquídemontaña', 'esquídetravesía', 'esquínórdico',
    'iceskate', 'noordsskiën', 'nordicski', 'nordischerskilanglauf',
    'offpisteskiën', 'olahragamusimdingin', 'patinagemnogelo',
    'patinajesobrehielo', 'patinaçãonogelo', 'patinàglace',
    'pattinaggiosughiaccio', 'racchettedaneve', 'raquetasdenieve',
    'raquetedeneve', 'raquettes', 'schaatsen', 'schneeschuhwanderung',
    'scialpino', 'scifuoripista', 'scinordico', 'seluncures', 'skialpin',
    'skialpine', 'skiderandonnée', 'skinordik', 'skinordique',
    'skipegunungan', 'skitouren', 'sneeuwschoenwandelen', 'snowboard',
    'snowboarden', 'snowboardsessie', 'snowshoe', 'sportdhiver',
    'sportinvernale', 'wintersport', 'бэккантри', 'горныелыжи',
    'зимнийвидспорта', 'коньки', 'лыжи', 'снегоступы', 'сноуборд', 'アイススケート',
    'アルペンスキー', 'ウィンタースポーツ', 'スノーシュー', 'スノーボード', 'ノルディックスキー', 'バックカントリースキー',
    '冬季运动', '冬季運動', '北欧滑雪', '溜冰', '滑冰', '滑雪板', '越野滑雪', '野外滑雪', '雪鞋', '雪鞋競走',
    '高山滑雪',
  ],
  'water': [
    'aviron', 'avironindoor', 'barcaaremi', 'berlayar', 'bermainkayak',
    'berselancar', 'caiaque', 'caiaquismo', 'canoa', 'canoagem', 'canoe',
    'canoeing', 'canottaggio', 'canottaggiovirtuale', 'canoë',
    'deporteacuático', 'desportoaquático', 'esporteaquático', 'kajakfahren',
    'kajakfahrt', 'kajakken', 'kano', 'kanoën', 'kanu', 'kayak', 'kayaking',
    'kitesurf', 'kitesurfen', 'mendayung', 'mendayungvirtual', 'olahragaair',
    'paddle', 'paddleberdiri', 'paddlesurf', 'paddling', 'peddelboarden',
    'piragüa', 'remo', 'remoempé', 'remoindoor', 'removirtual', 'roeien',
    'row', 'rowing', 'rudern', 'sail', 'segeln', 'selancar', 'selancarangin',
    'selancarlayang', 'sportacquatico', 'sportsnautiques', 'standuppaddeln',
    'standuppaddle', 'standuppaddling', 'suppen', 'surf', 'surfderemo',
    'surfe', 'surfen', 'surfing', 'varen', 'vela', 'virtualrow',
    'virtueelroeien', 'virtuellesrudern', 'voile', 'wassersport',
    'watersport', 'windsurf', 'windsurfen', 'zeilen', 'виндсерфинг',
    'виртуальнаягребля', 'водныйвидспорта', 'гребля', 'греблянадоскестоя',
    'кайтсерфинг', 'каноэ', 'каякинг', 'парусныйспорт', 'серфинг',
    'ウインドサーフィン', 'ウォータースポーツ', 'カイトサーフィン', 'カヌーイング', 'カヤッキング', 'サーフィン',
    'スタンドアップパドル', 'セーリング', 'バーチャルローイング', 'ローイング', '冲浪', '划船', '帆船', '水上运动',
    '水上運動', '独木舟', '獨木舟', '皮划艇', '立式划槳', '立式单桨冲浪', '航行', '虚拟赛艇', '虛擬划船',
    '衝浪', '輕型獨木舟', '輕型獨木舟活動', '風帆衝浪', '風箏衝浪', '风帆冲浪', '风筝冲浪',
  ],
  'other': [
    'arrampicatasuroccia', 'badminton', 'baile', 'baloncesto', 'basket',
    'basketbal', 'basketball', 'basquete', 'basquetebol', 'bulutangkis',
    'bádminton', 'cadeiraderodas', 'calcio', 'carrozzina',
    'courseenfauteuil', 'cricket', 'críquet', 'críquete', 'dance', 'dans',
    'danse', 'danza', 'dança', 'escalada', 'escaladaderoca',
    'escaladaemrochas', 'escalade', 'esquiderodas', 'esquísobreruedas',
    'football', 'footballsoccer', 'futebol', 'fußball', 'fútbol', 'golf',
    'golfe', 'golfen', 'golfsessie', 'inlineskate', 'inlineskaten',
    'klettern', 'kriket', 'kursiroda', 'padel', 'pallacanestro', 'pallavolo',
    'panjattebing', 'patinagememlinha', 'patinajeenlínea', 'patinaçãoinline',
    'pattinaggioinlinea', 'picklebal', 'pickleball', 'pádel', 'racquetball',
    'raquetebol', 'rockclimb', 'rockclimbing', 'roller', 'rollerski',
    'rollski', 'rollstuhl', 'rolskiën', 'rolstoel', 'rotsklimmen',
    'ráquetbol', 'sepakbola', 'sepaturoda', 'silladeruedas', 'skate',
    'skateboard', 'skateboarden', 'skiroll', 'skiroller', 'skiàroulettes',
    'soccer', 'squash', 'tabletennis', 'tafeltennis', 'tanzen', 'tari',
    'tenis', 'tenisdemesa', 'tenismeja', 'tennis', 'tennisdetable',
    'tennistavolo', 'tischtennis', 'ténis', 'ténisdemesa', 'tênis',
    'tênisdemesa', 'voetballen', 'voleibol', 'voli', 'volleybal',
    'volleyball', 'vôlei', 'wheelchair', 'бадминтон', 'баскетбол',
    'волейбол', 'гольф', 'креслоколяска', 'крикет', 'настольныйтеннис',
    'падел', 'пиклбол', 'ракетбол', 'роликовыеконьки', 'роликовыелыжи',
    'скалолазание', 'сквош', 'скейтбординг', 'танцы', 'теннис', 'футбол',
    'インラインスケート', 'クリケット', 'ゴルフ', 'サッカー', 'スカッシュ', 'スケートボード', 'ダンス', 'テニス',
    'バスケットボール', 'バドミントン', 'バレーボール', 'パデル', 'ピックルボール', 'ラケットボール', 'ロッククライミング',
    'ローラースキー', '乒乓球', '匹克球', '卓球', '四轮滑雪板', '壁球', '排球', '攀岩', '板式網球', '板球',
    '桌球', '溜直排輪', '滑板', '滾輪滑雪', '直排轮滑', '短柄墙球', '短柄牆球', '笼式网球', '篮球', '籃球',
    '網球', '网球', '羽毛球', '羽球', '舞蹈', '足球', '車いす', '輪椅', '轮椅', '高尔夫', '高爾夫球',
  ],
};

final Map<String, String> _kindByName = {
  for (final entry in _names.entries)
    for (final name in entry.value) name: entry.key,
};

final _separators = RegExp("[\\s\\-_./()'’・\u200b]");

/// `Trail Run`, `TrailRun` and `trail_run` are one name.
String _normalise(String raw) =>
    raw.toLowerCase().replaceAll(_separators, '');

StravaActivityClass classifyStravaActivity(String? raw) {
  final name = _normalise(raw ?? '');
  var kind = _kindByName[name];
  if (kind == null) {
    // Strava adds sport types; its foot and wheel ones keep these endings.
    if (name.endsWith('run')) {
      kind = 'run';
    } else if (name.endsWith('walk')) {
      kind = 'walk';
    } else if (name.endsWith('hike')) {
      kind = 'hike';
    } else if (name.endsWith('ride')) {
      kind = 'ride';
    } else {
      kind = 'other';
    }
  }
  return kind == 'run' || kind == 'walk' || kind == 'hike'
      ? StravaActivityClass.foot(kind)
      : StravaActivityClass.leftOut(StravaLeftOutKind.values.byName(kind));
}

/// The run names in [_names] that say the run was on a virtual course.
const _virtualRunNames = {
  'carreravirtual', 'corridavirtual', 'corsavirtuale', 'courseàpiedvirtuelle',
  'larivirtual', 'virtualrun', 'virtuelehardloopsessie', 'virtuellerlauf',
  'виртуальныйзабег', 'バーチャルラン', '模拟跑步', '虛擬跑步活動',
};

/// Whether a Strava activity was indoors, by one rule for the archive and the
/// linked account: its own file says so, Strava's `trainer` flag is set, or
/// Strava names it a virtual run. A signal the path does not have is left
/// out; no signal at all is not indoor.
bool stravaActivityIndoor({
  required String? sport,
  bool? fileIndoor,
  bool? trainer,
}) =>
    fileIndoor == true ||
    trainer == true ||
    _virtualRunNames.contains(_normalise(sport ?? ''));
