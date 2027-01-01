import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppMenuButton,
        AppRadius,
        AppSemanticColors,
        ConversationPage,
        ListSkeleton,
        PageHeader,
        PageState,
        PushedPage,
        reduceMotion,
        SheetScaffold,
        SkeletonBlock,
        StatusPill,
        syncMotionLoop,
        ThreadTitle,
        wrappingActionChip;

import '../char_limit.dart';
import '../fitness_surface_requests.dart';
import '../ai_disclosure.dart';
import '../ai_disclosure_memo.dart';
import '../backend_timeout.dart';
import '../coach_turn.dart';
import '../auth_error.dart';
import '../payload_hash.dart';
import '../preferences.dart' show activeDistanceUnit, activePreferences;
import '../race_service.dart';
import '../pro_sellable.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../l10n/number_format.dart';
import '../training.dart' show toIsoDate;
import '../training_service.dart';
import '../web_base_url.dart';
import '../weekly_goal.dart';
import '../widgets/ai_disclosure_notice.dart';
import '../widgets/char_limit_counter.dart';
import '../widgets/chat_composer.dart';
import '../widgets/ai_tag.dart';
import '../widgets/app_bar_actions.dart';
import '../widgets/chat_stick_to_bottom.dart';
import '../widgets/coach_share_sheet.dart';
import '../widgets/error_state.dart';
import '../widgets/pro_upsell_link.dart';
import '../widgets/confirm_destructive.dart';
import '../widgets/sign_in_required_state.dart';
import '../widgets/surface_peer_strip.dart';
import '../widgets/top_banner.dart';
import 'coaching_screen.dart';
import 'guided_runs_screen.dart';
import 'message_thread_screen.dart';
import 'plan_new_screen.dart';
import 'races_screen.dart';
import '../screen_names.dart';

/// The banner for a refused `/api/coach` request other than the daily cap,
/// always from the catalogue: the response body is English for logs and is
/// never shown (§ 2509). Twin of the status ladder in web's `CoachChat`.
String coachHttpErrorCopy(AppLocalizations l10n, int status) {
  if (status == 401) return l10n.coachSessionExpired;
  if (status == 409) return l10n.coachStaleThread;
  if (status >= 500) return l10n.coachUnavailable;
  return l10n.coachGenericError(status);
}

/// Truncate a coach message to a sidebar-thread title. Strips repeated
/// whitespace so multi-line user prompts collapse to a single line, then
/// caps at 48 chars with an ellipsis. Pure helper — used by the active
/// thread row and exposed for unit tests.
String coachTitleFromMessage(String content) {
  final trimmed = content.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (trimmed.length <= 48) return trimmed;
  return '${trimmed.substring(0, 47).trimRight()}…';
}

/// Render a relative archive label ("Today", "Yesterday", "3 days ago",
/// or a locale-formatted absolute date beyond a week). The optional [now]
/// is for tests; in production the call site uses `DateTime.now()`.
String coachArchiveLabel(DateTime t, String localeTag, {DateTime? now}) {
  final l10n = lookupAppLocalizations(localeFromTag(localeTag) ?? defaultLocale);
  final reference = now ?? DateTime.now();
  final diff = reference.difference(t);
  if (diff.inDays <= 0) return l10n.coachArchiveToday;
  if (diff.inDays == 1) return l10n.relativeYesterday;
  if (diff.inDays < 7) return l10n.coachArchiveDaysAgo(diff.inDays);
  return formatDateMed(t, localeTag);
}

/// One parsed Server-Sent-Events block from the `/api/coach` stream.
/// `event` is the event type (`meta`, `token`, `done`, `error`, or
/// `message` if no `event:` line was present); `data` is the JSON-decoded
/// payload from the `data:` line. Returns null if the block had no
/// `data:` payload or the JSON failed to decode.
class CoachSseEvent {
  final String event;
  final Map<String, dynamic> data;
  const CoachSseEvent({required this.event, required this.data});
}

/// Parse a single SSE block from the Coach stream. SSE blocks are
/// `\n\n`-delimited; the upstream `_readSse` splits on that, this helper
/// turns one block into a typed event. Pure — no side effects.
CoachSseEvent? parseCoachSseEvent(String block) {
  String event = 'message';
  String dataStr = '';
  for (final line in block.split('\n')) {
    if (line.startsWith('event:')) {
      event = line.substring(6).trim();
    } else if (line.startsWith('data:')) {
      dataStr += line.substring(5).trim();
    }
  }
  if (dataStr.isEmpty) return null;
  try {
    final decoded = jsonDecode(dataStr);
    if (decoded is! Map) return null;
    return CoachSseEvent(
      event: event,
      data: Map<String, dynamic>.from(decoded),
    );
  } catch (_) {
    return null;
  }
}

/// The description a Coach link to the plan wizard carries — `''` when it
/// carries none — or null when [href] is not such a link. The Coach answers
/// "build me a plan" with `[Build this plan](/plans/new?describe=…)`; only
/// that same-origin path is recognised, never an absolute URL.
@visibleForTesting
String? coachPlanLinkDescription(String href) {
  final uri = Uri.tryParse(href);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  if (uri.path != '/plans/new') return null;
  String describe;
  try {
    describe = uri.queryParameters['describe'] ?? '';
  } catch (_) {
    describe = '';
  }
  describe = describe.trim();
  return clampChars(describe, kPlanDescriptionMaxChars);
}

/// The query parameters a Coach fuelling link may carry to the web page.
const _kCoachFuelLinkParams = ['duration', 'carbs', 'fluid', 'heat'];

/// The web fuelling page a Coach fuelling link opens, or null when [href] is
/// not such a link. The Coach answers "how should I fuel my long run" with
/// `[Plan your fuelling](/nutrition/fuel?duration=…)` (decisions § 1975). The
/// phone has no route-less fuelling screen, so the link opens the web page on
/// the configured host. Only that same-origin path is recognised and only the
/// four fuelling parameters are carried across; the page validates each value
/// itself, because a model-written link is never trusted.
@visibleForTesting
String? coachFuelLinkWebUrl(String href, {String? webBase}) {
  final uri = Uri.tryParse(href);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  if (uri.path != '/nutrition/fuel') return null;
  Map<String, String> query;
  try {
    query = uri.queryParameters;
  } catch (_) {
    query = const {};
  }
  final kept = <String, String>{
    for (final k in _kCoachFuelLinkParams)
      if (query[k] != null && query[k]!.isNotEmpty) k: query[k]!,
  };
  final base = resolveWebBaseUrl(override: webBase);
  final target = Uri.parse('$base/nutrition/fuel');
  return (kept.isEmpty ? target : target.replace(queryParameters: kept))
      .toString();
}

final RegExp _planIdPath = RegExp(
    r'^/plans/[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');

/// The web page a Coach plan-edit link should open, or null when [href] is not
/// one. With AI plan edits live the Coach answers "move my long run to Sunday"
/// with `[Adjust my plan](/plans/<id>?adjust=…)`. The feature is web-only
/// (decisions § 24, § 1979), so the phone hands the link to the browser on
/// [webBase] rather than tapping a dead link. Only a same-origin plan path is
/// recognised, and only the `adjust` parameter is carried, re-encoded.
@visibleForTesting
Uri? coachPlanAdjustWebUri(String href, String webBase) {
  final uri = Uri.tryParse(href);
  if (uri == null || uri.hasScheme || uri.hasAuthority) return null;
  if (!_planIdPath.hasMatch(uri.path)) return null;
  String adjust;
  try {
    adjust = uri.queryParameters['adjust'] ?? '';
  } catch (_) {
    adjust = '';
  }
  adjust = adjust.trim();
  if (adjust.isEmpty) return null;
  final base = Uri.tryParse(webBase.replaceAll(RegExp(r'/$'), ''));
  if (base == null || !(base.scheme == 'https' || base.scheme == 'http')) {
    return null;
  }
  return base.replace(
    path: uri.path,
    queryParameters: {'adjust': adjust},
  );
}

/// The plan-picker value for "My season", the web picker's `?plan=season`.
/// Plan ids are uuids, so it can never be one.
const kCoachSeasonOption = 'season';

/// The plan-picker entry that opens the race calendar rather than picking a
/// plan scope. Plan ids are uuids, so it can never be one.
const kCoachFindRaceOption = 'find-race';

/// The `/api/coach` request body. `plan_scope` says what the Coach reads:
/// `plan` (the plan [planId], else the current one), `season` ([planId] and
/// the plans queued after it) or `none` (no plan); `plan_id` is the plan the
/// thread is kept under (issue #1213). `turn_id` names the question and is the
/// same on a retry, so the server answers it once (decisions § 3653).
Map<String, dynamic> coachRequestBody({
  required List<Map<String, String>> messages,
  required String? planId,
  required String planScope,
  required int recentRunsLimit,
  required String mode,
  required String? anchorMessageId,
  required String turnId,
}) =>
    {
      'messages': messages,
      'plan_id': planId,
      'plan_scope': planScope,
      'recent_runs_limit': recentRunsLimit,
      'mode': mode,
      'anchor_message_id': anchorMessageId,
      'turn_id': turnId,
    };

/// AI Coach chat. Mirrors `apps/web/src/lib/components/CoachChat.svelte`
/// + `/coach/+page.svelte`. One screen file by design — see backlog.
class CoachScreen extends StatefulWidget {
  final ApiClient api;
  final TrainingService training;
  final String? initialPlanId;

  /// Whether the deploy has the AI plan assistant live. Defaults to the
  /// capability manifest; tests inject it. Forwarded to the plan wizard a
  /// "Build this plan" link opens.
  final Future<bool> Function()? loadAiPlanAvailable;

  /// The wall clock the season is read against. Tests inject it to cross the
  /// local midnight a season shrinks at.
  final DateTime Function()? now;

  /// Backs the races list the season hint opens. Tests inject a fake.
  final RaceService? raceService;

  /// Posts a turn's body in place of the network. Tests inject a fake.
  final Future<CoachHttpReply> Function(String body)? postTurn;

  const CoachScreen({
    super.key,
    required this.api,
    required this.training,
    this.initialPlanId,
    this.loadAiPlanAvailable,
    this.now,
    this.raceService,
    this.postTurn,
  });

  @override
  State<CoachScreen> createState() => _CoachScreenState();
}

/// What `/api/coach` answered a turn with, before the body is read.
class CoachHttpReply {
  const CoachHttpReply({
    required this.statusCode,
    required this.contentType,
    required this.body,
  });

  final int statusCode;
  final String contentType;
  final Stream<List<int>> body;
}

/// One request to the Coach and the conversation it was sent from.
class _Turn {
  _Turn({
    required this.mode,
    required this.turnId,
    required this.text,
    required this.anchorId,
    required this.planId,
    required this.before,
    required this.known,
    required this.thread,
  }) : replyIdx = thread.length - 1;

  final String mode;
  final String turnId;
  final String? text;
  final String? anchorId;
  final String? planId;

  /// The conversation as it was, for a turn the server refused.
  final List<_Msg> before;

  /// The rows in it.
  final Set<String> known;

  /// The list this turn draws in. A plan switch puts another on screen, which
  /// the turn then leaves alone.
  List<_Msg> thread;
  final int replyIdx;
  bool started = false;
  bool done = false;

  /// The server has answered this id, so a retry needs another.
  bool answered = false;
  String? get retryId => answered ? null : turnId;
}

typedef _Unsure = ({String text, String? planId, Set<String> known});

class _Msg {
  String? id;
  final String role;
  // Content is a ValueNotifier so the SSE token-stream path can append
  // characters at the engine's pace without setStating CoachScreen
  // (which would rebuild the AppBar, drawer, every prior message, and
  // the composer per token). Bubble widgets subscribe via
  // ValueListenableBuilder so only the active assistant bubble rebuilds.
  final ValueNotifier<String> content;
  String? reaction;
  _Msg({this.id, required this.role, required String content, this.reaction})
      : content = ValueNotifier<String>(content);
}

class _ContextSummary {
  final String? planName;
  /// The Coach reads the season, so the plan chip names it instead of a plan.
  final bool season;
  final int? planWeeks;
  /// Null when it could not be read, which is not "no runs".
  final int? runCount;
  final bool hrZonesLoaded;
  final int? weeklyGoalMetres;
  const _ContextSummary({
    required this.planName,
    this.season = false,
    required this.planWeeks,
    required this.runCount,
    required this.hrZonesLoaded,
    required this.weeklyGoalMetres,
  });
}

class _CoachScreenState extends State<CoachScreen> {
  static const _runLimitOptions = [10, 20, 50, 100];
  // Pre-handshake placeholders. Real values land on the SSE `meta`
  // event from the server (TIER_LIMITS in apps/web/src/lib/coach/types.ts).
  // Seed conservatively with the free cap so the banner can't flash
  // "10 of 10" for a free user's first paint.
  static const _freeDailyLimit = 2;
  static const _proDailyLimit = 10;

  /// Web's composer cap.
  static const _messageMaxChars = 600;

  final _scrollCtrl = ScrollController();
  late final _stick = ChatStickToBottom(_scrollCtrl);
  final _draftCtrl = TextEditingController();
  final _contextRowScroll = ScrollController();
  final _editCtrl = TextEditingController();
  // Generation counter for _loadContext. A plan switch refires the
  // load while a previous one may still be in flight; a stale response
  // landing after the user moved on shouldn't clobber the fresh result.
  int _ctxGen = 0;
  // The same for the conversation, which a plan switch or Retry reloads.
  int _threadGen = 0;

  List<TrainingPlanRow> _plans = const [];

  /// The plans name the conversation, so until they are read none is opened
  /// and nothing is sent (decisions § 3442).
  bool _plansRead = false;
  bool _plansFailed = false;
  int _plansGen = 0;
  String? _planId;
  // `plan`, `season` or `none`; see [coachRequestBody].
  String _planScope = 'plan';

  /// The plans "My season" would send. Offered only when something is queued
  /// behind the current plan; one plan alone is the plan option.
  List<TrainingPlanRow> get _seasonPlans => currentSeasonPlans(
      [for (final p in _plans) if (p.status == 'active') p],
      toIsoDate((widget.now ?? DateTime.now)()));

  /// The scope actually in force. The season is re-read from the clock on
  /// every build while the choice is kept from the pick, so a screen left
  /// open past the night its first block ends can hold `season` with one
  /// plan left; that is the plan option, and the picker, strip and request
  /// all read it the same way.
  String get _effectiveScope =>
      _planScope == 'season' && _seasonPlans.length <= 1 ? 'plan' : _planScope;

  /// The active conversation, whatever is on screen: a reply and a live row
  /// go here even while an archive is open (decisions § 3519).
  List<_Msg> _messages = [];
  List<_Msg> _archiveMessages = [];

  /// The question whose answer stopped. The server has it, so it is answered
  /// again, never sent again.
  CutAnswer? _cut;

  /// A question that may still turn out to be saved: the request failed with
  /// no word on it. Looked up before the same text is sent again.
  _Unsure? _unsure;

  /// The last ask that got no clear end. The same ask again is a retry and
  /// goes under the same id, so the server answers it once (decisions § 3653).
  AskedTurn? _unsettled;
  bool _threadLoaded = false;
  bool _threadFailed = false;

  /// The request carries the conversation on screen, so until that has been
  /// read the Coach would answer without what came before (decisions § 3506).
  bool get _canSend => _plansRead && _threadLoaded && !_threadFailed;
  bool _busy = false;

  List<DateTime> _archives = const [];
  bool _archivesFailed = false;
  DateTime? _viewingArchiveAt;
  String? _editingId;
  int _runsLimit = 20;

  String _tier = 'free';
  int _dailyLimit = _freeDailyLimit;
  int _usedToday = 0;

  /// Until the tier and today's count have both been read, [_dailyLimit] and
  /// [_usedToday] are seeds: they are not quoted, and they do not take the
  /// composer away. The server checks both on every message.
  bool _allowanceRead = false;
  bool _tierKnown = false;
  bool _usageKnown = false;
  bool get _allowanceKnown => _tierKnown && _usageKnown;
  bool get _allowanceFailed => _allowanceRead && !_allowanceKnown;
  bool get _showsUsage => _allowanceKnown && _remaining <= 3;
  bool get _limitReached => _allowanceKnown && _usedToday >= _dailyLimit;
  int get _remaining => (_dailyLimit - _usedToday).clamp(0, _dailyLimit);

  _ContextSummary? _ctx;
  RealtimeChannel? _realtimeChannel;
  StreamSubscription<dynamic>? _streamSub;

  /// GDPR Art 6(1)(a) first-use consent state. `_consentChecked` is false
  /// until the bootstrap fetch returns; `_disclosure` holds the versioned
  /// record. Until it grades at [kAiDisclosureVersionCoach] the chat
  /// surface is not rendered — no SSE request can fire. The gate is the
  /// COACH rung, not the current one: a runner who accepted the older
  /// Coach-only disclosure consented to exactly this, and re-prompting
  /// them here to unlock a different feature would be bundling. See
  /// audit/gdpr (2026-05-25) and decisions.md § 571.
  bool _consentChecked = false;
  AiDisclosureRecord _disclosure = const AiDisclosureRecord();
  bool _consentSaving = false;
  String? _consentError;

  // Off until the capability manifest says the AI plan assistant is live.
  bool _aiPlan = false;

  @override
  void initState() {
    super.initState();
    _planId = widget.initialPlanId;
    // A remembered grant opens the chat at once; _bootstrap still re-reads
    // the record and swaps to the disclosure if the server disagrees, and the
    // endpoint grades consent on every turn regardless (ai_disclosure_memo).
    final remembered = AiDisclosureMemo.peek(widget.api.userId);
    if (remembered != null &&
        checkAiDisclosure(remembered, kAiDisclosureVersionCoach).ok) {
      _disclosure = remembered;
      _consentChecked = true;
    }
    _bootstrap();
    _loadAiPlanAvailability();
    _loadShareCoaches();
  }

  // Share with coach (issue #1215 Phase 3): offered on an answer only while
  // the server gate is open and the runner has an active coach. Each read
  // fails closed to "not offered" on its own, and neither blocks the chat.
  List<CoachAthleteLink> _shareCoaches = const [];

  Future<void> _loadShareCoaches() async {
    var enabled = false;
    try {
      enabled = await widget.api.fetchCoachShareEnabled();
    } catch (e) {
      debugPrint('coach_screen: share gate lookup failed: $e');
    }
    if (!enabled) return;
    var coaches = const <CoachAthleteLink>[];
    try {
      coaches = await widget.api.fetchMyCoaches();
    } catch (e) {
      debugPrint('coach_screen: coaches lookup failed: $e');
    }
    if (!mounted || coaches.isEmpty) return;
    setState(() => _shareCoaches = coaches);
  }

  Future<void> _shareWithCoach(_Msg m) async {
    final coach = await showCoachShareSheet(
      context,
      api: widget.api,
      messageId: m.id!,
      content: m.content.value,
      coaches: _shareCoaches,
    );
    if (coach == null || !mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: ScreenName.messageThread.settings,
        builder: (_) => MessageThreadScreen(
          api: widget.api,
          partnerId: coach.userId,
          partnerName: coach.displayName,
          partnerAvatarUrl: coach.avatarUrl,
        ),
      ),
    );
  }

  Future<void> _loadAiPlanAvailability() async {
    var available = false;
    try {
      available =
          await (widget.loadAiPlanAvailable ?? fetchAiPlanAvailable)();
    } catch (e) {
      debugPrint('coach_screen: AI plan capability lookup failed: $e');
    }
    if (!mounted || !available) return;
    setState(() => _aiPlan = true);
  }

  @override
  void dispose() {
    _streamSub?.cancel();
    _realtimeChannel?.unsubscribe();
    _stick.dispose();
    _scrollCtrl.dispose();
    _draftCtrl.dispose();
    _contextRowScroll.dispose();
    _editCtrl.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    _plansRead = false;
    // Resolve the consent state BEFORE anything that could fan out to
    // /api/coach (which forwards health-adjacent data to Anthropic).
    // _reloadAll + _subscribeRealtime can run regardless — they hit
    // Supabase directly and do not transmit data to the AI provider.
    try {
      _disclosure =
          aiDisclosureFromProfileRow(await widget.api.fetchAiDisclosure());
      final uid = widget.api.userId;
      if (uid != null) AiDisclosureMemo.remember(uid, _disclosure);
    } catch (e) {
      // Fail closed — a lookup error means the disclosure stays up.
      debugPrint('coach_screen: consent lookup failed: $e');
      _disclosure = const AiDisclosureRecord();
    }
    // setState even when the memo already opened the chat: the fresh record
    // may have withdrawn what the memo granted.
    if (!mounted) return;
    setState(() => _consentChecked = true);
    await _loadPlans();
  }

  Future<void> _loadPlans() async {
    final gen = ++_plansGen;
    setState(() {
      _plansRead = false;
      _plansFailed = false;
    });
    List<TrainingPlanRow>? plans;
    try {
      plans = await widget.training.fetchMyPlans().timeout(kBackendLoadTimeout);
    } catch (e) {
      debugPrint('coach_screen: plans load failed: $e');
    }
    if (!mounted || gen != _plansGen) return;
    if (plans == null) {
      setState(() => _plansFailed = true);
      return;
    }
    setState(() {
      _plans = plans!;
      _plansRead = true;
      if (_planId != null && !_plans.any((p) => p.id == _planId)) {
        _planId = null;
      }
      // Default to the plan the dashboard calls current (decisions § 2008),
      // not whichever active plan the list happens to put first: with a
      // block queued behind the current one, that could be the later block.
      _planId ??= currentOrUpcomingPlan(
              [for (final p in _plans) if (p.status == 'active') p],
              toIsoDate(DateTime.now()))
          ?.id;
    });
    await _reloadAll();
    if (mounted) _subscribeRealtime();
  }

  Future<void> _acceptCoachConsent() async {
    if (_consentSaving) return;
    setState(() {
      _consentSaving = true;
      _consentError = null;
    });
    try {
      // The copy above is the current disclosure, so accepting it grants
      // the current scope — and the record the screen then trusts is the
      // one the SERVER returned, never a locally synthesised stamp
      // (decisions § 560).
      final row = await widget.api
          .recordAiDisclosureConsent(kAiDisclosureCurrentVersion);
      final record = aiDisclosureFromProfileRow(row);
      final uid = widget.api.userId;
      if (uid != null) AiDisclosureMemo.remember(uid, record);
      if (!mounted) return;
      setState(() {
        _disclosure = record;
        _consentSaving = false;
      });
    } catch (e) {
      debugPrint('CoachScreen._acceptCoachConsent failed: $e');
      if (!mounted) return;
      setState(() {
        _consentError = friendlyError(AppLocalizations.of(context), e);
        _consentSaving = false;
      });
    }
  }

  Future<void> _reloadAll() async {
    final gen = ++_threadGen;
    setState(() {
      _threadLoaded = false;
      _viewingArchiveAt = null;
    });
    await Future.wait([_loadThread(gen), _loadArchives(), _loadAllowance()]);
    if (!mounted || gen != _threadGen) return;
    await _loadContext();
    _scrollToBottom(force: true);
  }

  /// Null when [read] failed: each caller shows that, never an empty answer
  /// (decisions § 3427).
  Future<T?> _tryRead<T extends Object>(
      String what, Future<T> Function() read) async {
    try {
      return await read();
    } catch (e) {
      debugPrint('coach_screen: $what read failed: $e');
      return null;
    }
  }

  Future<void> _loadThread(int gen) async {
    final planId = _planId;
    final rows = await _tryRead(
        'thread',
        () => widget.api
            .fetchCoachMessages(planId: planId)
            .timeout(kBackendLoadTimeout));
    if (!mounted || gen != _threadGen) return;
    setState(() {
      _messages = [
        for (final r in rows ?? const <CoachMessageRow>[])
          _Msg(id: r.id, role: r.role, content: r.content, reaction: r.reaction),
      ];
      if (rows != null && rows.isNotEmpty) {
        final last = rows.last;
        _cut = overdueQuestion(
              (id: last.id, role: last.role, content: last.content),
              last.createdAt,
              (widget.now ?? DateTime.now)(),
            ) ??
            _cut;
      }
      _threadFailed = rows == null;
      _threadLoaded = true;
    });
  }

  Future<void> _loadArchives() async {
    final planId = _planId;
    final archives = await _tryRead(
        'archives', () => widget.api.listCoachArchives(planId: planId));
    if (!mounted || planId != _planId) return;
    setState(() {
      _archivesFailed = archives == null;
      if (archives != null) _archives = archives;
    });
  }

  Future<void> _loadAllowance() async {
    final (used, pro) = await (
      _tryRead('usage', widget.api.getCoachUsage),
      _tryRead('tier', widget.api.isPro),
    ).wait;
    if (!mounted) return;
    setState(() {
      _allowanceRead = true;
      if (used != null) {
        _usedToday = used;
        _usageKnown = true;
      }
      if (pro != null) {
        _tier = pro ? 'pro' : 'free';
        _dailyLimit = pro ? _proDailyLimit : _freeDailyLimit;
        _tierKnown = true;
      }
    });
  }

  Future<void> _loadContext() async {
    final api = widget.api;
    final viewerId = api.userId;
    if (viewerId == null) return;
    final gen = ++_ctxGen;
    String? planName;
    var isSeason = false;
    int? planWeeks;
    int? runCount;
    bool hrZonesLoaded = false;
    int? weeklyGoalMetres;
    try {
      if (_effectiveScope == 'season') {
        final season = _seasonPlans;
        isSeason = true;
        final details = await Future.wait(season.map((p) =>
            widget.training.fetchPlan(p.id).timeout(kBackendLoadTimeout)));
        if (gen != _ctxGen) return;
        planWeeks = details.fold<int>(0, (n, d) => n + d.weeks.length);
      } else if (_planId != null) {
        final p = _plans.firstWhere(
          (x) => x.id == _planId,
          orElse: () => _plans.isNotEmpty
              ? _plans.first
              : TrainingPlanRow(
                  id: '',
                  userId: '',
                  name: '',
                  goalEvent: '',
                  goalDistanceM: 0,
                  startDate: DateTime.now(),
                  endDate: DateTime.now(),
                  daysPerWeek: 0,
                  status: 'draft',
                  source: 'manual',
                  createdAt: DateTime.now(),
                  isTemplate: false,
                  isPublicTemplate: false,
                ),
        );
        if (p.id == _planId) {
          planName = p.name;
          final detail = await widget.training
              .fetchPlan(_planId!)
              .timeout(kBackendLoadTimeout);
          if (gen != _ctxGen) return;
          planWeeks = detail.weeks.length;
        }
      }
      runCount = await api
          .countRunsForUser(viewerId, limit: _runsLimit)
          .timeout(kBackendLoadTimeout);
      if (gen != _ctxGen) return;
      final prefs = await api
              .fetchUserSettingsPrefs(viewerId)
              .timeout(kBackendLoadTimeout) ??
          const <String, dynamic>{};
      if (gen != _ctxGen) return;
      final zones = prefs['hr_zones'] as Map?;
      if (zones != null) {
        final ks = ['z1', 'z2', 'z3', 'z4', 'z5'];
        hrZonesLoaded =
            ks.every((k) => zones[k] is num && (zones[k] as num) > 0);
      }
      final goal = prefs['weekly_mileage_goal_m'];
      if (goal is num && goal > 0) weeklyGoalMetres = goal.toInt();
    } catch (_) {
      // Fall through with whatever we managed to gather. Hitting the
      // timeout (or any error) leaves the caught fields at their defaults.
    }
    if (!mounted || gen != _ctxGen) return;
    setState(() {
      _ctx = _ContextSummary(
        planName: planName,
        season: isSeason,
        planWeeks: planWeeks,
        runCount: runCount,
        hrZonesLoaded: hrZonesLoaded,
        weeklyGoalMetres: weeklyGoalMetres,
      );
    });
  }

  void _subscribeRealtime() {
    final viewerId = widget.api.userId;
    if (viewerId == null) return;
    _realtimeChannel?.unsubscribe();
    _realtimeChannel = Supabase.instance.client
        .channel('coach_messages:$viewerId:${_planId ?? "no_plan"}')
        .onPostgresChanges(
          event: PostgresChangeEvent.insert,
          schema: 'public',
          table: 'coach_messages',
          filter: PostgresChangeFilter(
            type: PostgresChangeFilterType.eq,
            column: 'user_id',
            value: viewerId,
          ),
          callback: (payload) {
            // Realtime callback can fire in the gap between user-pop
            // and channel.unsubscribe (the latter is async). Without
            // the mounted guard, setState here throws "called after
            // dispose" and the unhandled error is reported to Sentry.
            if (mounted) onLiveRow(payload.newRecord);
          },
        )
        .subscribe();
  }

  /// A row the server has just stored, by this phone's turn or another device.
  @visibleForTesting
  void onLiveRow(Map<String, dynamic> row) {
    if (row['archived_at'] != null) return;
    if ((row['plan_id'] as String?) != _planId) return;
    // The read that failed brings this row too, with the rest.
    if (_threadFailed) return;
    final id = row['id'] as String?;
    if (id == null) return;
    final role = (row['role'] as String?) ?? 'assistant';
    final content = (row['content'] as String?) ?? '';
    final unsure = _unsure;
    // The question that failed was saved after all.
    if (!_busy &&
        unsure != null &&
        role == 'user' &&
        content == unsure.text &&
        unsure.planId == _planId &&
        !unsure.known.contains(id)) {
      _unsure = null;
      if (_draftCtrl.text.trim() == content) _draftCtrl.clear();
    }
    // A question asked after this one is a new one, whatever it says.
    if (role == 'assistant') _unsettled = null;
    final at = liveRowIndex(_records(_messages),
        id: id, role: role, content: content);
    setState(() {
      if (at == -1) {
        _messages.add(_Msg(
          id: id,
          role: role,
          content: content,
          reaction: row['reaction'] as String?,
        ));
      } else if (_messages[at].id == null) {
        _messages[at].id = id;
        // Tokens still on their way would be added after the full text.
        if (!_busy) _messages[at].content.value = content;
      }
    });
    if (at == -1 && _viewingArchiveAt == null) _scrollToBottom();
  }

  List<TurnMessage> _records(List<_Msg> messages) => [
        for (final m in messages)
          (id: m.id, role: m.role, content: m.content.value),
      ];

  bool get _answerCut => !_busy && stillCut(_records(_messages), _cut);

  /// Follows new content only while the runner is at the bottom of the
  /// log (issue #1214); [force] is for their own turn and thread switches.
  Future<void> _scrollToBottom({bool force = false}) =>
      _stick.scrollToBottom(context, force: force);

  Future<void> _send() async {
    final t = _draftCtrl.text.trim();
    if (t.isEmpty || _busy || !_canSend) return;
    if (refuseTooLong(context, [_draftCtrl])) return;
    _draftCtrl.clear();
    await _ask(t);
  }

  Future<void> _ask(String text) async {
    final unsure = _unsure;
    if (unsure != null &&
        unsure.text == text &&
        unsure.planId == _planId &&
        !await _wasNotSaved(unsure)) {
      return;
    }
    if (!mounted) return;
    if (isCutQuestion(_records(_messages), _cut, text)) {
      await _retryAnswer(typed: text);
      return;
    }
    await _runTurn(mode: 'send', userText: text);
  }

  /// True when the question can be sent again. When the server turns out to
  /// have it, its answer is asked for instead.
  Future<bool> _wasNotSaved(_Unsure question) async {
    final shown = _shownIds();
    setState(() => _busy = true);
    final rows = await _reread(question.planId);
    if (!mounted) return false;
    setState(() => _busy = false);
    if (rows == null || question.planId != _planId) {
      _giveBack(question.text);
      if (rows == null) {
        showTopBanner(context, AppLocalizations.of(context).coachTransportError);
      }
      return false;
    }
    _unsure = null;
    final saved =
        savedQuestionId(_records(rows), question.known, question.text);
    if (saved == null) return true;
    final turnId = _unsettled?.text == question.text ? _unsettled?.turnId : null;
    setState(() {
      _adoptRows(rows, shown);
      _cut = (questionId: saved, partial: '', turnId: turnId);
    });
    if (_answerCut) {
      await _runTurn(mode: 'regenerate', turnId: turnId);
    } else {
      _unsettled = null;
    }
    return false;
  }

  /// Asks for the answer that stopped. The conversation is read first: the
  /// server may have finished it after the connection dropped. [typed] is the
  /// question when it was typed again: with the first one gone, it is sent.
  Future<void> _retryAnswer({String? typed}) async {
    final cut = _cut;
    if (cut == null || _busy || !_canSend) return;
    final planId = _planId;
    final shown = _shownIds();
    setState(() => _busy = true);
    final rows = await _reread(planId);
    if (!mounted) return;
    setState(() => _busy = false);
    if (planId != _planId) {
      if (typed != null) _giveBack(typed);
      return;
    }
    final l10n = AppLocalizations.of(context);
    if (rows == null) {
      if (typed != null) _giveBack(typed);
      showTopBanner(context, l10n.coachTransportError);
      return;
    }
    if (!rows.any((m) => m.id == cut.questionId)) {
      if (typed != null) {
        setState(() {
          _adoptRows(rows, shown);
          _cut = null;
        });
        _unsettled = null;
        await _runTurn(mode: 'send', userText: typed);
        return;
      }
      showTopBanner(context, coachHttpErrorCopy(l10n, 409));
      return;
    }
    setState(() => _adoptRows(rows, shown));
    if (!_answerCut) {
      _unsettled = null;
      if (typed != null && askedAfter(_records(_messages), cut.questionId)) {
        _giveBack(typed);
      }
      return;
    }
    final last = _messages.last;
    final lastId = last.id;
    if (last.role == 'assistant' && lastId != null) {
      await _regenerate(lastId, turnId: cut.turnId);
    } else {
      await _runTurn(mode: 'regenerate', turnId: cut.turnId);
    }
  }

  Set<String> _shownIds() => {for (final m in _messages) ?m.id};

  /// The conversation as the server has it, or null when it could not be read.
  Future<List<_Msg>?> _reread(String? planId) async {
    final rows = await _tryRead(
        'thread',
        () => widget.api
            .fetchCoachMessages(planId: planId)
            .timeout(kBackendLoadTimeout));
    if (rows == null) return null;
    return [
      for (final r in rows)
        _Msg(id: r.id, role: r.role, content: r.content, reaction: r.reaction),
    ];
  }

  /// Takes the server's account of the conversation, keeping what arrived live
  /// while it was being read. [known] is what was here before.
  void _adoptRows(List<_Msg> rows, Set<String> known) {
    final read = {for (final m in rows) m.id};
    _messages = [
      ...rows,
      for (final m in _messages)
        if (m.id != null && !known.contains(m.id) && !read.contains(m.id)) m,
    ];
    _threadFailed = false;
  }

  Future<void> _regenerate(String assistantId, {String? turnId}) async {
    if (_busy) return;
    final idx = _messages.indexWhere((m) => m.id == assistantId);
    if (idx == -1) return;
    await _runTurn(
        mode: 'regenerate',
        anchorId: assistantId,
        turnId: turnId,
        keep: _messages.sublist(0, idx));
  }

  Future<void> _commitEdit() async {
    final newText = _editCtrl.text.trim();
    final id = _editingId;
    if (newText.isEmpty || id == null || _busy) return;
    if (refuseTooLong(context, [_editCtrl])) return;
    final idx = _messages.indexWhere((m) => m.id == id);
    if (idx == -1) return;
    setState(() => _editingId = null);
    await _runTurn(
        mode: 'edit',
        userText: newText,
        anchorId: id,
        keep: _messages.sublist(0, idx));
  }

  Future<CoachHttpReply> _post(String token, String body) async {
    final fake = widget.postTurn;
    if (fake != null) return fake(body);
    // Each call uses a fresh HttpClient so a redirect / error leaves no
    // half-open connection. Audit/coach May 2026 Medium #10.
    final c = HttpClient();
    try {
      final r = await c.postUrl(Uri.parse('${resolveWebBaseUrl()}/api/coach'));
      r.headers.set(HttpHeaders.contentTypeHeader, 'application/json');
      // Production Lambda reads `x-supabase-authorization` only —
      // CloudFront's Lambda OAC sigv4-signs every origin request in
      // the `Authorization` header, so forwarding the viewer's
      // bearer token in that slot would collide with IAM auth on the
      // Function URL. The SvelteKit dev wrapper accepts the same
      // header for parity. See apps/web/lambda/coach/src/index.ts.
      r.headers.set('x-supabase-authorization', 'Bearer $token');
      // CloudFront's Lambda OAC can't hash the body itself — the
      // client supplies the sigv4 payload hash or the Function URL
      // 403s (#590).
      r.headers.set('x-amz-content-sha256', payloadSha256Hex(body));
      r.add(utf8.encode(body));
      final res = await r.close();
      return CoachHttpReply(
        statusCode: res.statusCode,
        contentType: res.headers.value(HttpHeaders.contentTypeHeader) ?? '',
        body: res,
      );
    } catch (_) {
      c.close(force: true);
      rethrow;
    }
  }

  Future<void> _runTurn({
    required String mode,
    String? userText,
    String? anchorId,
    String? turnId,
    List<_Msg>? keep,
  }) async {
    final l10n = AppLocalizations.of(context);
    final before = _messages;
    final questionId = askedQuestionId(_records(keep ?? before), userText);
    final again = repeatedTurnId(
      _unsettled,
      text: userText,
      anchorId: anchorId,
      questionId: questionId,
      planId: _planId,
    );
    final turn = _Turn(
      mode: mode,
      turnId: turnId ?? again ?? const Uuid().v4(),
      text: userText,
      anchorId: anchorId,
      planId: _planId,
      before: before,
      known: _shownIds(),
      thread: [
        ...(keep ?? before),
        if (userText != null) _Msg(role: 'user', content: userText),
        _Msg(role: 'assistant', content: ''),
      ],
    );
    _unsettled = (
      text: userText,
      anchorId: anchorId,
      questionId: questionId,
      planId: _planId,
      turnId: turn.turnId,
    );
    setState(() {
      _busy = true;
      _messages = turn.thread;
    });
    _scrollToBottom(force: true);

    try {
      final token = widget.postTurn != null
          ? ''
          : Supabase.instance.client.auth.currentSession?.accessToken;
      if (token == null) {
        showTopBanner(context, l10n.coachSignInFirst);
        _withdraw(turn);
        return;
      }
      final payloadMessages = turn.thread
          .sublist(0, turn.replyIdx)
          .map((m) => {'role': m.role, 'content': m.content.value})
          .toList();
      final body = jsonEncode(coachRequestBody(
        messages: payloadMessages,
        planId: _planId,
        planScope: _effectiveScope,
        recentRunsLimit: _runsLimit,
        mode: mode,
        anchorMessageId: anchorId,
        turnId: turn.turnId,
      ));

      var res = await _post(token, body);
      if (res.statusCode == 401) {
        // Stale JWT — refresh once + replay. The supabase-flutter
        // refreshSession() drains its own retry budget; if it returns
        // null we fall through to the 401 surface below.
        String? newToken;
        try {
          final refreshed =
              await Supabase.instance.client.auth.refreshSession();
          newToken = refreshed.session?.accessToken;
        } catch (e) {
          debugPrint('coach_screen: refreshSession failed: $e');
        }
        // Outside the catch: a replay that drops is not a refusal.
        if (newToken != null) res = await _post(newToken, body);
      }

      if (res.statusCode != 200 || !res.contentType.contains('event-stream')) {
        final raw = await utf8.decoder.bind(res.body).join();
        Map<String, dynamic> j = const {};
        try {
          j = jsonDecode(raw) as Map<String, dynamic>;
        } catch (e) {
          debugPrint('coach_screen: non-JSON error body: $e');
        }
        if (turnInHand(res.statusCode, j['code'])) {
          if (j['code'] == coachTurnAnswered) {
            turn.answered = true;
            _unsettled = null;
          } else {
            await _awaitAnswer(turn);
          }
          final recovered = await _recover(turn);
          final shown = _records(_messages);
          final seen = turn.answered
              ? answeredInView(shown, turn.known, turn.text)
              : answerArrived(shown, turn.known);
          if (!recovered && !seen) {
            _offerRetry(turn, l10n.coachUnavailable);
          }
          return;
        }
        var saved = false;
        if (mayHaveSaved(res.statusCode)) {
          saved = await _recover(turn);
        } else {
          _withdraw(turn);
        }
        if (res.statusCode == 401) {
          if (mounted) {
            showTopBanner(context, l10n.coachSessionExpired);
          }
        } else if (res.statusCode == 429) {
          final used = (j['used'] as num?)?.toInt() ?? _dailyLimit;
          if (mounted) {
            setState(() {
              _usedToday = used;
              _usageKnown = true;
              if (j['tier'] is String) {
                _tier = j['tier'] as String;
                _tierKnown = true;
              }
              if (j['limit'] is num) {
                _dailyLimit = (j['limit'] as num).toInt();
              }
            });
            showTopBanner(context, l10n.coachDailyLimitError(_dailyLimit));
          }
        } else if (!saved) {
          // Every status maps to catalogue copy: the server's `error` /
          // `message` fields are English and are for logs (§ 2509).
          _offerRetry(turn, coachHttpErrorCopy(l10n, res.statusCode));
        }
        return;
      }
      if (mounted) setState(() => _usedToday++);
      await _readSse(res.body, turn);
      await _settleStream(turn);
    } catch (e) {
      // Transport-layer failure (DNS, TLS, abort, timeout). Map to a
      // user-actionable string; full detail to debugPrint for triage.
      // Audit/coach May 2026 Low #16.
      debugPrint('coach_screen: transport error: $e');
      if (!await _recover(turn)) _offerRetry(turn, l10n.coachTransportError);
    } finally {
      if (mounted) {
        setState(() => _busy = false);
        if (_answerCut && _viewingArchiveAt == null) _scrollToBottom();
      }
      if (mounted) await _loadArchives();
    }
  }

  /// Another request has this question, so its answer is on its way and is
  /// waited for. A retry is offered once it is overdue.
  Future<void> _awaitAnswer(_Turn turn) async {
    final polls = coachAnswerWait.inSeconds ~/ coachAnswerPoll.inSeconds;
    for (var i = 0; mounted; i++) {
      final rows = await _reread(turn.planId);
      if (rows != null && answerArrived(_records(rows), turn.known)) return;
      if (i >= polls) return;
      await Future<void>.delayed(coachAnswerPoll);
    }
  }

  void _offerRetry(_Turn turn, String message) {
    if (!mounted) return;
    showTopBanner(
      context,
      message,
      duration: const Duration(seconds: 6),
      actionLabel: AppLocalizations.of(context).errorStateRetry,
      onAction: () => _retryTurn(turn),
    );
  }

  /// Retry hook for the failure banners. The turn has been withdrawn, so its
  /// question is back in the box or in the edit form it came from.
  void _retryTurn(_Turn turn) {
    if (!mounted || _busy || !_canSend) return;
    if (_viewingArchiveAt != null || turn.planId != _planId) return;
    final text = turn.text;
    final anchorId = turn.anchorId;
    final idx = anchorId == null
        ? -1
        : _messages.indexWhere((m) => m.id == anchorId);
    if (text == null) {
      if (anchorId != null && idx != -1) {
        _regenerate(anchorId);
      } else {
        _retryAnswer();
      }
      return;
    }
    if (_editingId != null && _editingId == anchorId) {
      _commitEdit();
      return;
    }
    // What was typed after the question stays in the box. A box that no longer
    // starts with it has been changed since, and Retry sends what it says.
    final box = _draftCtrl.text;
    if (box.trim() == text) {
      _draftCtrl.clear();
    } else if (box.startsWith('$text\n')) {
      _draftCtrl.text = box.substring(text.length + 1);
    } else {
      _send();
      return;
    }
    _ask(text);
  }

  /// Puts [list] on screen unless another conversation has taken its place.
  void _redraw(_Turn turn, List<_Msg> list) {
    if (!identical(_messages, turn.thread)) return;
    _messages = list;
    turn.thread = list;
  }

  /// The server stored nothing, so the conversation is as it was.
  void _withdraw(_Turn turn) {
    if (!mounted) return;
    setState(() {
      _redraw(
          turn, [...turn.before, ...turn.thread.sublist(turn.replyIdx + 1)]);
      if (turn.text == null) _markUnanswered(turn.before, turn.retryId);
    });
    _returnText(turn);
  }

  /// Marks the question [thread] ends with, if it does, as still to answer.
  bool _markUnanswered(List<_Msg> thread, String? turnId) {
    if (thread.isEmpty || thread.last.role != 'user') return false;
    final id = thread.last.id;
    if (id == null) return false;
    _cut = (questionId: id, partial: '', turnId: turnId);
    return true;
  }

  /// A question goes back in the box, as a message that did not go does in the
  /// other chats, and an edit back in its form.
  void _returnText(_Turn turn) {
    final text = turn.text;
    if (text == null) return;
    if (turn.mode == 'edit' &&
        _editingId == null &&
        _messages.any((m) => m.id == turn.anchorId)) {
      _editCtrl.text = text;
      setState(() => _editingId = turn.anchorId);
    } else {
      _giveBack(text);
    }
  }

  void _giveBack(String text) {
    if (_draftCtrl.text.trim() != text) restoreUnsentText(_draftCtrl, text);
  }

  /// The request failed without saying whether the question was stored, so the
  /// server is asked before it is offered to be sent again. True when the
  /// conversation has the question, waiting for an answer or answered.
  Future<bool> _recover(_Turn turn) async {
    final rows = await _reread(turn.planId);
    if (!mounted) return true;
    final text = turn.text;
    final bubble =
        turn.replyIdx > 0 ? turn.thread[turn.replyIdx - 1] : null;
    final live = text != null && bubble?.role == 'user' ? bubble?.id : null;
    if (rows == null) {
      if (live != null) {
        setState(() {
          _redraw(turn, [...turn.thread]..removeAt(turn.replyIdx));
          _cut = (questionId: live, partial: '', turnId: turn.retryId);
        });
        return true;
      }
      if (text != null) {
        _unsure = (text: text, planId: turn.planId, known: turn.known);
      }
      _withdraw(turn);
      return false;
    }
    final saved =
        live ??
        (text == null
            ? null
            : savedQuestionId(_records(rows), turn.known, text));
    if (answerArrived(_records(rows), turn.known)) _unsettled = null;
    var unanswered = false;
    setState(() {
      if (identical(_messages, turn.thread)) {
        _adoptRows(rows, turn.known);
      }
      if (turn.answered && turn.planId == _planId) _cut = null;
      if (saved != null) {
        _cut = (questionId: saved, partial: '', turnId: turn.retryId);
      } else if (text == null) {
        unanswered = _markUnanswered(rows, turn.retryId);
      }
    });
    if (text == null) return unanswered;
    if (saved != null) return true;
    _unsure = (text: text, planId: turn.planId, known: turn.known);
    _returnText(turn);
    return false;
  }

  /// A stream that closed. One that did not finish leaves the question where
  /// the server has it, or gives it back when the server does not.
  Future<void> _settleStream(_Turn turn) async {
    if (!mounted) return;
    final l10n = AppLocalizations.of(context);
    final reply = turn.thread[turn.replyIdx].content.value;
    if (turn.done && reply.isNotEmpty) {
      _unsettled = null;
      return;
    }
    if (!turn.started) {
      if (!await _recover(turn)) _offerRetry(turn, l10n.coachTransportError);
      return;
    }
    final question =
        turn.replyIdx > 0 ? turn.thread[turn.replyIdx - 1] : null;
    final questionId = question?.role == 'user' ? question?.id : null;
    final lost = questionId == null && reply.isEmpty && turn.text != null;
    setState(() {
      if (reply.isEmpty) {
        _redraw(turn, [
          for (final (i, m) in turn.thread.indexed)
            if (i != turn.replyIdx && !(lost && i == turn.replyIdx - 1)) m,
        ]);
      }
      if (questionId != null) {
        _cut = (questionId: questionId, partial: reply, turnId: turn.turnId);
      }
    });
    if (lost) _giveBack(turn.text!);
    if (questionId == null) showTopBanner(context, l10n.coachStreamFailed);
  }

  Future<void> _readSse(Stream<List<int>> body, _Turn turn) async {
    final completer = Completer<void>();
    String buffer = '';
    _streamSub = utf8.decoder.bind(body).listen(
      (chunk) {
        buffer += chunk;
        while (true) {
          final i = buffer.indexOf('\n\n');
          if (i == -1) break;
          final block = buffer.substring(0, i);
          buffer = buffer.substring(i + 2);
          _handleSseEvent(block, turn);
        }
      },
      onDone: () => completer.complete(),
      onError: (e) {
        // [_settleStream] says what became of the question.
        debugPrint('CoachScreen stream error: $e');
        completer.complete();
      },
      cancelOnError: true,
    );
    await completer.future;
  }

  /// The row for a bubble may have arrived live first, as a message of its own.
  void _claimRow(_Turn turn, int at, String id) {
    setState(() {
      turn.thread[at].id = id;
      for (var i = turn.thread.length - 1; i > at; i--) {
        if (turn.thread[i].id == id) turn.thread.removeAt(i);
      }
    });
  }

  void _handleSseEvent(String block, _Turn turn) {
    // SSE events can land after the user pops the screen — the HTTP
    // client is closed in the catch/finally but stream blocks may still
    // be in-flight. Guarding once at the top is enough; every setState
    // below is gated by this early return.
    if (!mounted) return;
    final parsed = parseCoachSseEvent(block);
    if (parsed == null) return;
    final event = parsed.event;
    final data = parsed.data;
    if (event == 'meta') {
      turn.started = true;
      final userMessageId = data['user_message_id'] as String?;
      if (userMessageId != null && turn.replyIdx > 0) {
        final m = turn.thread[turn.replyIdx - 1];
        if (m.role == 'user' && m.id == null) {
          _claimRow(turn, turn.replyIdx - 1, userMessageId);
        }
      }
      if (data['tier'] is String) {
        setState(() {
          _tier = data['tier'] as String;
          _tierKnown = true;
        });
      }
      final limits = data['limits'];
      if (limits is Map && limits['daily_limit'] is num) {
        setState(() => _dailyLimit = (limits['daily_limit'] as num).toInt());
      }
    } else if (event == 'token') {
      // No setState — the bubble subscribes via ValueListenableBuilder.
      turn.thread[turn.replyIdx].content.value +=
          (data['text'] as String?) ?? '';
      if (_viewingArchiveAt == null && identical(_messages, turn.thread)) {
        _scrollToBottom();
      }
    } else if (event == 'done') {
      turn.done = true;
      final id = data['assistant_message_id'] as String?;
      if (id != null) _claimRow(turn, turn.replyIdx, id);
    } else if (event == 'error') {
      // The server gives the message back when nothing was streamed, and only
      // this event says so.
      if (turn.thread[turn.replyIdx].content.value.isEmpty) {
        setState(() => _usedToday = math.max(0, _usedToday - 1));
      }
    }
  }

  Future<void> _archiveCurrent() async {
    if (_messages.isEmpty || _viewingArchiveAt != null) return;
    final l10n = AppLocalizations.of(context);
    final ok = await showDialog<bool>(
          context: context,
          builder: (_) => AlertDialog(
            scrollable: true,
            title: Text(l10n.coachArchiveTitle),
            content: Text(l10n.coachArchiveBody),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(l10n.coachArchiveCancel),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(l10n.coachArchiveConfirm),
              ),
            ],
          ),
        ) ??
        false;
    if (!ok) return;
    await _doArchive();
  }

  Future<void> _doArchive() async {
    final l10n = AppLocalizations.of(context);
    try {
      await widget.api.archiveCoachThread(planId: _planId);
      if (!mounted) return;
      setState(() {
        _messages = [];
        _cut = null;
        _unsure = null;
        _unsettled = null;
        _threadFailed = false;
        _viewingArchiveAt = null;
      });
      await _loadArchives();
    } catch (e) {
      debugPrint('New conversation failed: $e');
      if (!mounted) return;
      showTopBanner(
        context,
        l10n.coachNewConversationFailed,
        duration: const Duration(seconds: 6),
        actionLabel: l10n.errorStateRetry,
        onAction: _doArchive,
      );
    }
  }

  Future<void> _viewArchive(DateTime t) async {
    final l10n = AppLocalizations.of(context);
    try {
      final rows =
          await widget.api.fetchCoachArchive(archivedAt: t, planId: _planId);
      if (!mounted) return;
      setState(() {
        _viewingArchiveAt = t;
        _archiveMessages = rows
            .map((r) => _Msg(
                id: r.id,
                role: r.role,
                content: r.content,
                reaction: r.reaction))
            .toList();
      });
      Navigator.maybePop(context);
      _scrollToBottom(force: true);
    } catch (e) {
      debugPrint('Open archive failed: $e');
      if (!mounted) return;
      showTopBanner(context, l10n.coachOpenArchiveFailed);
    }
  }

  Future<void> _backToActive() async {
    setState(() => _viewingArchiveAt = null);
    // A reload replaces the list a reply is being written into.
    if (_busy) {
      await _scrollToBottom(force: true);
      return;
    }
    await _reloadAll();
  }

  /// Runs the delete behind the swipe's `confirmDismiss`: on success the
  /// row animates away (true), on failure it snaps back (false) and a
  /// banner explains why — so a failed delete can't leave a phantom-gone
  /// row that silently reappears on the next reload.
  Future<bool> _deleteArchive(DateTime t) async {
    try {
      await widget.api.deleteCoachArchive(archivedAt: t, planId: _planId);
      return true;
    } catch (e) {
      debugPrint('coach archive delete failed: $e');
      if (mounted) {
        showTopBanner(
            context, AppLocalizations.of(context).coachArchiveDeleteFailed(friendlyError(AppLocalizations.of(context), e)));
      }
      return false;
    }
  }

  Future<void> _confirmDeleteArchive(DateTime t) async {
    final l10n = AppLocalizations.of(context);
    final ok = await confirmDestructive(
      context,
      title: l10n.coachArchiveDeleteTitle,
      body: l10n.coachArchiveDeleteBody,
      confirmLabel: l10n.coachArchiveDelete,
      cancelLabel: l10n.coachArchiveCancel,
    );
    if (!ok) return;
    if (await _deleteArchive(t) && mounted) _onArchiveDismissed(t);
  }

  void _onArchiveDismissed(DateTime t) {
    final wasViewing = _viewingArchiveAt == t;
    setState(() {
      _archives = _archives.where((x) => x != t).toList();
      if (wasViewing) _viewingArchiveAt = null;
    });
    if (wasViewing) _backToActive();
  }

  Future<void> _react(String messageId, String reaction) async {
    final idx = _messages.indexWhere((m) => m.id == messageId);
    if (idx == -1) return;
    final previous = _messages[idx].reaction;
    final next = previous == reaction ? null : reaction;
    setState(() => _messages[idx].reaction = next);
    try {
      await widget.api.setCoachReaction(messageId: messageId, reaction: next);
    } catch (e) {
      debugPrint('coach reaction write failed: $e');
      if (!mounted) return;
      // The list may have been rebuilt by a reload or a realtime insert while
      // the write was in flight, so re-resolve rather than reverting the
      // instance captured above.
      final at = _messages.indexWhere((m) => m.id == messageId);
      if (at != -1) setState(() => _messages[at].reaction = previous);
      showTopBanner(
          context, AppLocalizations.of(context).coachReactionFailed);
    }
  }

  Future<void> _copy(String content) async {
    await Clipboard.setData(ClipboardData(text: content));
    if (!mounted) return;
    showTopBanner(context, AppLocalizations.of(context).coachCopied,
        duration: Duration(seconds: 1));
  }

  /// flutter_markdown's default `onTapLink` calls `url_launcher` on every
  /// scheme it parses, including `javascript:`, `file:`, and `data:` —
  /// vectors a model-authored response can carry through. The web path
  /// goes through DOMPurify which strips them; mobile does not. Whitelist
  /// http(s) and mailto schemes only; everything else is silently dropped
  /// (the markdown still renders the link's TEXT, the user just can't
  /// tap it).
  Future<void> _onCoachLinkTap(String text, String? href, String title) async {
    if (href == null || href.isEmpty) return;
    final planDescription = coachPlanLinkDescription(href);
    if (planDescription != null) {
      await _openPlanWizard(planDescription);
      return;
    }
    final fuelUrl = coachFuelLinkWebUrl(href);
    if (fuelUrl != null) {
      try {
        await launchUrl(Uri.parse(fuelUrl),
            mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('coach fuelling link tap failed: $e');
      }
      return;
    }
    final adjustUri = coachPlanAdjustWebUri(href, resolveWebBaseUrl());
    if (adjustUri != null) {
      try {
        await launchUrl(adjustUri, mode: LaunchMode.externalApplication);
      } catch (e) {
        debugPrint('coach plan-edit link tap failed: $e');
      }
      return;
    }
    final Uri? uri = Uri.tryParse(href);
    if (uri == null) return;
    final scheme = uri.scheme.toLowerCase();
    const allowedSchemes = {'http', 'https', 'mailto'};
    if (!allowedSchemes.contains(scheme) && scheme.isNotEmpty) {
      // Relative URLs (no scheme) are inline run / route links like
      // /runs/{id}; treat them as in-app navigation candidates rather
      // than launching externally.
      return;
    }
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('coach link tap failed: $e');
    }
  }

  Future<void> _openPlanWizard(String description) async {
    try {
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.planNew.settings,
          builder: (_) => PlanNewScreen(
            training: widget.training,
            apiClient: widget.api,
            initialDescription: description.isEmpty ? null : description,
            loadAiPlanAvailable: widget.loadAiPlanAvailable,
          ),
        ),
      );
    } catch (e) {
      debugPrint('coach_screen: opening the plan wizard failed: $e');
    }
  }

  void _onPlanChanged(String? next) {
    setState(() {
      _archives = const [];
      if (next == kCoachSeasonOption) {
        // The season thread is kept under its first plan.
        _planScope = 'season';
        _planId = _seasonPlans.first.id;
      } else if ((next ?? '').isEmpty) {
        _planScope = 'none';
        _planId = null;
      } else {
        _planScope = 'plan';
        _planId = next;
      }
    });
    _reloadAll();
    _subscribeRealtime();
  }

  String _archiveLabel(DateTime t) =>
      coachArchiveLabel(t, localeToTag(Localizations.localeOf(context)));

  String _activeThreadTitle(AppLocalizations l10n) {
    for (final m in _messages) {
      if (m.role == 'user') return coachTitleFromMessage(m.content.value);
    }
    return _threadFailed
        ? l10n.messagesThreadLoadError
        : l10n.coachNewConversation;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final cs = theme.colorScheme;
    final hasPlan = _planId != null;

    // The whole chat surface is auth-only (consent stamp, usage cap,
    // message persistence) — a signed-out viewer would watch every
    // RPC silently default and only learn at send time. Fail closed
    // into the sign-in state instead (issue #237).
    if (widget.api.userId == null) {
      return PushedPage(
        title: l10n.coachTitle,
        // The heading and the peers scroll with the sign-in prompt, so at
        // large text they never push it off the screen.
        body: CustomScrollView(
          slivers: [
            SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  PageHeader(title: l10n.coachTitle),
                  // Guided runs are local scripts with no API behind them,
                  // so the library stays reachable from here signed out.
                  _peerStrip(l10n),
                ],
              ),
            ),
            // The prompt scrolls itself (it is a pull-to-refresh surface
            // elsewhere), so it fills what the heading leaves.
            SliverFillRemaining(
              child: SignInRequiredState(
                  api: widget.api, onSignedIn: _bootstrap),
            ),
          ],
        ),
      );
    }

    // GDPR Art 6(1)(a) gate. _consentChecked stays false until the
    // bootstrap fetch settles so we never flash the chat surface
    // before the lookup completes. A record that doesn't grade at the
    // Coach rung means the user must accept the disclosure before any
    // chat fans out.
    if (!_consentChecked) {
      return PushedPage(
        title: l10n.coachTitle,
        body: PageState(
          title: l10n.coachTitle,
          child: Column(
          key: const ValueKey('coach-consent-skeleton'),
          children: [
            Expanded(
              child: ListSkeleton(
                label: l10n.commonLoading,
                rows: 4,
                rowHeight: 72,
                hasLeading: false,
              ),
            ),
            const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 16),
              child: SkeletonBlock(height: 56, radius: 28),
            ),
          ],
        )),
      );
    }
    if (!checkAiDisclosure(_disclosure, kAiDisclosureVersionCoach).ok) {
      return _buildCoachConsentScaffold(theme, l10n);
    }

    final contextRow = _buildContextRow(theme, l10n);
    return ConversationPage(
      titleSpacing: 0,
      toolbarHeight: ThreadTitle.toolbarHeight(context, subtitle: false),
      title: ThreadTitle(
        avatar: const CoachAvatar(size: 32),
        title: l10n.coachTitle,
      ),
      actions: [
        Builder(
          builder: (ctx) => AppBarActions(
            actions: [
              if (_messages.isNotEmpty && _viewingArchiveAt == null)
                AppBarAction(
                  icon: const Icon(Icons.add_comment_outlined),
                  label: l10n.coachNewChatTooltip,
                  onPressed: _busy ? null : _archiveCurrent,
                ),
              ..._peerActions(l10n,
                  onHistory:
                      _plansRead ? () => Scaffold.of(ctx).openDrawer() : null),
            ],
          ),
        ),
      ],
      drawer: _plansRead ? _buildArchivesDrawer(theme, l10n) : null,
      header: _viewingArchiveAt != null
          ? _buildArchiveBanner(theme, l10n)
          : null,
      body: _plansFailed
          ? AppErrorState(message: l10n.plansLoadError, onRetry: _loadPlans)
          : _threadLoaded
              ? _buildScroll(theme, l10n, hasPlan)
              : ListSkeleton(
                  label: l10n.commonLoading,
                  rows: 4,
                  rowHeight: 72,
                  hasLeading: false,
                ),
      // What the Coach reads sits above the composer and what is left today
      // under it, as on web, so nothing but the bar stands above the
      // messages (decisions § 2726, § 2996). The allowance is outside the
      // context row's height cap: in the header that cap scrolled the
      // exhausted banner and its See Pro link out of sight on a 360 x 800
      // phone (issue #1374 finding 11).
      footer: _viewingArchiveAt == null && !_plansFailed
          ? Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ?contextRow,
                _buildComposer(l10n),
                if (_showsUsage)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: _buildUsage(theme, l10n, cs),
                    ),
                  ),
              ],
            )
          : null,
    );
  }

  /// The chat's bar menu: chat history, then the two surfaces the signed-out
  /// and consent states show as peers, each going where its peer goes.
  List<AppBarAction> _peerActions(AppLocalizations l10n,
      {required VoidCallback? onHistory}) {
    final prefs = activePreferences;
    return [
      if (onHistory != null)
        AppBarAction(
          key: const Key('coach-menu-history'),
          icon: const Icon(Icons.history),
          label: l10n.coachHistoryTooltip,
          description: l10n.coachHistoryDescription,
          onPressed: onHistory,
          menuOnly: true,
        ),
      AppBarAction(
        key: const Key('coach-menu-guided-runs'),
        icon: const Icon(Icons.headset_mic_outlined),
        label: l10n.guidedRunsTitle,
        description: l10n.guidedRunsDescription,
        onPressed: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            settings: ScreenName.guidedRuns.settings,
            builder: (_) => const GuidedRunsScreen(),
          ),
        ),
        menuOnly: true,
      ),
      if (prefs != null)
        AppBarAction(
          key: const Key('coach-menu-coaching'),
          icon: const Icon(Icons.groups_outlined),
          label: l10n.coachingTitle,
          description: l10n.coachingDescription,
          onPressed: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: ScreenName.coaching.settings,
              builder: (_) =>
                  CoachingScreen(api: widget.api, preferences: prefs),
            ),
          ),
          menuOnly: true,
        ),
    ];
  }

  /// Coaching's three surfaces as peers: this chat, Guided runs and Athletes
  /// & coaches. Web reaches guided runs from a rail on `/coach`; on mobile
  /// they and Athletes & coaches sat on You, a page of settings, where
  /// nothing about the surrounding rows suggests a workout library or a
  /// roster (#666 I7, issue #1374 owner decision). A labelled peer is the
  /// mobile shape of that rail. Athletes & coaches needs an account, so a
  /// signed-out viewer sees the two that work without one. The chat itself
  /// carries them in its bar menu ([_peerActions]).
  Widget _peerStrip(AppLocalizations l10n) {
    final prefs = activePreferences;
    final signedIn = widget.api.userId != null;
    return SurfacePeerStrip(
      label: l10n.coachTitle,
      peers: [
        SurfacePeer(label: l10n.coachTitle),
        SurfacePeer(
          label: l10n.guidedRunsTitle,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              settings: ScreenName.guidedRuns.settings,
              builder: (_) => const GuidedRunsScreen(),
            ),
          ),
        ),
        if (signedIn && prefs != null)
          SurfacePeer(
            label: l10n.coachingTitle,
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                settings: ScreenName.coaching.settings,
                builder: (_) =>
                    CoachingScreen(api: widget.api, preferences: prefs),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildCoachConsentScaffold(ThemeData theme, AppLocalizations l10n) {
    // GDPR Art 6(1)(a) first-use disclosure. Renders instead of the
    // chat surface until the user clicks "I consent". Mirrors the
    // /coach disclosure modal on web. See audit/gdpr (2026-05-25).
    final cs = theme.colorScheme;
    return PushedPage(
      title: l10n.coachTitle,
      // One scroll: the heading and the peers move with the disclosure.
      body: ListView(
        children: [
          PageHeader(title: l10n.coachTitle),
          // The disclosure gates the AI chat only; the peers it sits beside
          // need no consent.
          _peerStrip(l10n),
          _consentBody(theme, l10n, cs),
        ],
      ),
    );
  }

  Widget _consentBody(ThemeData theme, AppLocalizations l10n, ColorScheme cs) {
    return Padding(
          padding: const EdgeInsets.fromLTRB(16, 20, 16, 24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                l10n.coachConsentHeadline,
                style: theme.textTheme.headlineSmall,
              ),
              const SizedBox(height: 12),
              const AiDisclosureNotice(),
              const SizedBox(height: 12),
              Text(
                l10n.coachConsentAction,
                style: theme.textTheme.bodyMedium,
              ),
              if (_consentError != null) ...[
                const SizedBox(height: 12),
                Text(
                  _consentError!,
                  style: theme.textTheme.bodyMedium?.copyWith(color: cs.error),
                ),
              ],
              const SizedBox(height: 24),
              OverflowBar(
                alignment: MainAxisAlignment.end,
                overflowAlignment: OverflowBarAlignment.end,
                spacing: 12,
                overflowSpacing: 4,
                children: [
                  TextButton(
                    onPressed:
                        _consentSaving ? null : () => Navigator.maybePop(context),
                    child: Text(l10n.coachConsentCancel),
                  ),
                  FilledButton(
                    onPressed: _consentSaving ? null : _acceptCoachConsent,
                    child: Text(_consentSaving
                        ? l10n.coachConsentSaving
                        : l10n.coachConsentAccept),
                  ),
                ],
              ),
            ],
          ),
        );
  }

  Widget _buildArchivesDrawer(ThemeData theme, AppLocalizations l10n) {
    return Drawer(
      child: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.all(16),
              child: FilledButton.icon(
                icon: const Icon(Icons.add),
                label: Text(l10n.coachNewChat),
                onPressed: (_messages.isEmpty && _viewingArchiveAt == null) ||
                        _busy
                    ? null
                    : () {
                        Navigator.pop(context);
                        if (_viewingArchiveAt != null) {
                          _backToActive();
                        } else {
                          _archiveCurrent();
                        }
                      },
              ),
            ),
            const Divider(height: 1),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    title: Text(_activeThreadTitle(l10n)),
                    subtitle: Text(l10n.coachActiveThread(
                        _messages.isNotEmpty ? ' · ${_messages.length}' : '')),
                    selected: _viewingArchiveAt == null,
                    onTap: () {
                      if (_viewingArchiveAt != null) {
                        Navigator.pop(context);
                        _backToActive();
                      } else {
                        Navigator.pop(context);
                      }
                    },
                  ),
                  if (_archivesFailed)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: AppErrorState.inline(
                        key: const Key('coach-archives-error'),
                        message: l10n.coachHistoryLoadFailed,
                        onRetry: _loadArchives,
                      ),
                    ),
                  for (final t in _archives)
                    ListTile(
                      key: ValueKey(t.toIso8601String()),
                      title: Text(_archiveLabel(t)),
                      subtitle: Text(l10n.coachArchiveTapToView),
                      selected: _viewingArchiveAt == t,
                      onTap: () => _viewArchive(t),
                      trailing: AppMenuButton(
                        tooltip: l10n.coachArchiveActions,
                        actions: [
                          AppBarAction(
                            icon: const Icon(Icons.delete_outline),
                            label: l10n.coachArchiveDelete,
                            destructive: true,
                            onPressed: () => _confirmDeleteArchive(t),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// The chips above the composer: the plan and runs window the Coach reads
  /// and the settings it reads. Null while there is nothing to show.
  Widget? _buildContextRow(ThemeData theme, AppLocalizations l10n) {
    final c = _ctx;
    final cs = theme.colorScheme;
    final items = <Widget>[];
    // The plan chip does not wait for the context read: until that lands the
    // runner could not change scope at all.
    if (c != null || _plans.isNotEmpty) {
      // The chip names what is in force now. A season read before its first
      // block ended still sits in [c] until the next load, so its weeks are
      // only shown while the scope still matches.
      final season = _effectiveScope == 'season';
      final planName = season
          ? l10n.coachSeasonName
          : (c == null || c.season
              ? _plans.where((p) => p.id == _planId).firstOrNull?.name
              : c.planName);
      final weeks = c != null && season == c.season ? c.planWeeks : null;
      final planLabel = planName == null
          ? l10n.coachContextNoPlan
          : (weeks != null
              ? l10n.coachContextPlanWeeks(planName, weeks)
              : planName);
      items.add(_plans.isNotEmpty
          ? _pickerChip(
              theme,
              key: const Key('coach-plan-picker'),
              icon: Icons.calendar_month,
              label: planLabel,
              tooltip: l10n.coachPlanPickerTooltip,
              muted: planName == null,
              onPressed: () => _openPlanSheet(l10n),
            )
          : _chip(cs,
              icon: Icons.calendar_month, label: planLabel, muted: true));
      if (c != null) _addContextChips(items, theme, l10n, c);
    }
    if (items.isEmpty && !_allowanceFailed) return null;
    // Wrapped, not scrolled sideways: a horizontal scroller clipped the runs
    // window at the right edge on a 360 dp phone, with nothing saying more
    // of the row was off screen. Capped and scrolled downwards instead, with
    // its thumb showing, because at 2x text on a 320 x 640 phone the wrapped
    // row alone outgrew the space above the keyboard and pushed the composer
    // off the bottom.
    final room = MediaQuery.sizeOf(context).height -
        MediaQuery.viewInsetsOf(context).bottom;
    // The allowance under the composer (§ 2996) comes out of the same
    // quarter, so the footer stands no taller than when it ended this row.
    final usageStyle = theme.textTheme.bodySmall;
    final usageHeight = _showsUsage
        ? MediaQuery.textScalerOf(context).scale(usageStyle?.fontSize ?? 12) *
                (usageStyle?.height ?? 1.4) +
            6 * 2 +
            8
        : 0.0;
    return Padding(
      key: const Key('coach-context-strip'),
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
      child: ConstrainedBox(
        constraints: BoxConstraints(
            maxHeight: math.max(0, room * 0.25 - usageHeight)),
        child: Scrollbar(
          controller: _contextRowScroll,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _contextRowScroll,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (_allowanceFailed)
                  AppErrorState.inline(
                    key: const Key('coach-allowance-error'),
                    message: _tierKnown
                        ? l10n.coachUsageLoadFailed
                        : l10n.coachTierLoadFailed,
                    onRetry: _loadAllowance,
                  ),
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  children: items,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  void _addContextChips(List<Widget> chips, ThemeData theme,
      AppLocalizations l10n, _ContextSummary c) {
    final cs = theme.colorScheme;
    chips.add(c.runCount == 0
        ? _chip(cs, icon: Icons.directions_run, label: l10n.coachContextNoRuns)
        : _pickerChip(
            theme,
            key: const Key('coach-runs-picker'),
            icon: Icons.directions_run,
            label: l10n.coachContextLastRuns(_runsLimit),
            tooltip: l10n.coachRunsWindowTitle,
            onPressed: () => _openRunsSheet(l10n),
          ));
    if (c.hrZonesLoaded) {
      chips.add(_chip(cs, icon: Icons.monitor_heart, label: l10n.coachContextHr));
    }
    final unit = activeDistanceUnit;
    final goal = weeklyGoalToInput(c.weeklyGoalMetres, unit);
    if (goal != null) {
      final distance = formatFixed(
          goal, goal == goal.roundToDouble() ? 0 : 1, activeLocaleTag);
      chips.add(_chip(cs,
          icon: Icons.flag_outlined,
          label: l10n.coachContextWeeklyGoal(distance, unit.name)));
    }
  }

  /// A context chip that opens a sheet of choices; padded to a 48 dp target.
  Widget _pickerChip(
    ThemeData theme, {
    required Key key,
    required IconData icon,
    required String label,
    required String tooltip,
    required VoidCallback onPressed,
    bool muted = false,
  }) {
    final cs = theme.colorScheme;
    final color = muted ? cs.onSurfaceVariant : cs.onSurface;
    return wrappingActionChip(
      key: key,
      tooltip: tooltip,
      leading: Icon(icon, size: 18, color: color),
      label: label,
      labelStyle: theme.textTheme.labelMedium?.copyWith(color: color),
      trailing: Icon(Icons.arrow_drop_down, size: 18, color: color),
      onPressed: _busy ? null : onPressed,
    );
  }

  /// A modal sheet listing [options], the [selected] one ticked; resolves to
  /// the one tapped, or null when dismissed.
  Future<T?> _showOptionSheet<T>({
    required String title,
    required T selected,
    required List<(T, String)> options,
    Widget Function(BuildContext sheet)? footer,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (sheet) => SheetScaffold(
        title: Text(title),
        body: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final (value, label) in options)
              ListTile(
                key: ValueKey('coach-option-$value'),
                contentPadding: EdgeInsets.zero,
                title: Text(label),
                selected: value == selected,
                trailing: value == selected ? const Icon(Icons.check) : null,
                onTap: () => Navigator.pop(sheet, value),
              ),
            if (footer != null) footer(sheet),
          ],
        ),
      ),
    );
  }

  Future<void> _openPlanSheet(AppLocalizations l10n) async {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final current =
        _effectiveScope == 'season' ? kCoachSeasonOption : (_planId ?? '');
    final picked = await _showOptionSheet<String>(
      title: l10n.coachPlanPickerTooltip,
      selected: current,
      options: [
        ('', l10n.coachNoPlanOption),
        if (_seasonPlans.length > 1) (kCoachSeasonOption, l10n.coachSeasonOption),
        for (final p in _plans)
          (
            p.id,
            p.status == 'active'
                ? l10n.coachPlanActive(p.name)
                : (p.status == 'completed' ? l10n.coachPlanDone(p.name) : p.name),
          ),
      ],
      // My season is only offered once a plan is queued behind the current
      // one, so with one plan the sheet says how to get it.
      footer: _seasonPlans.length == 1
          ? (sheet) => Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Divider(),
                  ListTile(
                    key: const Key('coach-season-hint-action'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(l10n.coachSeasonHint,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: cs.onSurfaceVariant)),
                    subtitle: Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(l10n.coachSeasonHintAction,
                          style: theme.textTheme.labelLarge
                              ?.copyWith(color: AppSemanticColors.ofTheme(theme).primaryText)),
                    ),
                    onTap: () => Navigator.pop(sheet, kCoachFindRaceOption),
                  ),
                ],
              )
          : null,
    );
    if (!mounted || picked == null) return;
    if (picked == kCoachFindRaceOption) {
      _openRaces();
    } else if (picked != current) {
      _onPlanChanged(picked);
    }
  }

  Future<void> _openRunsSheet(AppLocalizations l10n) async {
    final picked = await _showOptionSheet<int>(
      title: l10n.coachRunsWindowTitle,
      selected: _runsLimit,
      options: [
        for (final n in _runLimitOptions) (n, l10n.coachContextLastRuns(n)),
      ],
    );
    if (!mounted || picked == null || picked == _runsLimit) return;
    setState(() => _runsLimit = picked);
    _loadContext();
  }

  void _openRaces() {
    openFitnessSurface(
      context,
      FitnessTab.races,
      fallbackName: ScreenName.races,
      fallback: () => RacesScreen(
        service: widget.raceService ?? RaceService(),
        api: widget.api,
      ),
    );
  }

  Widget _chip(ColorScheme cs,
      {required IconData icon, required String label, bool muted = false}) {
    return StatusPill(
      icon: icon,
      label: label,
      foreground: muted ? cs.onSurfaceVariant : cs.onSurface,
      outline: cs.outlineVariant,
    );
  }

  Widget _buildArchiveBanner(ThemeData theme, AppLocalizations l10n) {
    return Container(
      color: theme.colorScheme.surfaceContainerHighest,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Row(
        children: [
          const Icon(Icons.history, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              l10n.coachArchiveBanner(_archiveLabel(_viewingArchiveAt!)),
              style: theme.textTheme.bodySmall,
            ),
          ),
          TextButton.icon(
            onPressed: _backToActive,
            icon: const Icon(Icons.arrow_back, size: 16),
            label: Text(l10n.coachBackToActive),
          ),
        ],
      ),
    );
  }

  /// Today's allowance, under the composer.
  Widget _buildUsage(ThemeData theme, AppLocalizations l10n, ColorScheme cs) {
    final upsell = _limitReached && _tier != 'pro';
    final String text;
    if (_limitReached) {
      text = _tier == 'pro'
          ? l10n.coachLimitReachedPro
          : l10n.coachLimitReachedFree;
    } else {
      text = l10n.coachMessagesLeft(_remaining);
    }
    // A count of what is left is information, so it sits on the neutral
    // surface; only an exhausted allowance takes the warning colour.
    final sem = AppSemanticColors.ofTheme(theme);
    final background =
        _limitReached ? sem.warning : cs.surfaceContainerHighest;
    final foreground = _limitReached ? sem.onWarning : cs.onSurfaceVariant;
    return Container(
      key: const Key('coach-limit-banner'),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadius.md),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      child: upsell
          ? ProUpsellLink(message: text, color: foreground)
          : Text(
              text,
              style: theme.textTheme.bodySmall?.copyWith(color: foreground),
            ),
    );
  }

  Widget _buildScroll(ThemeData theme, AppLocalizations l10n, bool hasPlan) {
    final archive = _viewingArchiveAt != null;
    final failed = _threadFailed && !archive;
    final shown = archive ? _archiveMessages : _messages;
    final cut = !archive && _answerCut;
    // A reload replaces the list a reply is being written into.
    void retry() {
      if (!_busy) _reloadAll();
    }

    if (failed && _messages.isEmpty) {
      return AppErrorState(
          message: l10n.messagesThreadLoadError, onRetry: retry);
    }
    if (_messages.isEmpty && _viewingArchiveAt == null) {
      final isNewRunner = _ctx?.runCount == 0;
      // With the plan assistant live, a plan-building prompt replaces the
      // weakest chip so each set stays at four.
      final suggestions = isNewRunner
          ? [
              if (_aiPlan) l10n.coachSuggestBuildFirst5kPlan,
              l10n.coachSuggestNewFirstRun,
              l10n.coachSuggestNewFirstFeel,
              if (!_aiPlan) l10n.coachSuggestNewHowOften,
              l10n.coachSuggestNewWalkRun,
            ]
          : hasPlan
              ? [
                  l10n.coachSuggestPlanRest,
                  l10n.coachSuggestPlanOnTrack,
                  _aiPlan
                      ? l10n.coachSuggestPlanNextRace
                      : l10n.coachSuggestPlanLongRun,
                  l10n.coachSuggestPlanToday,
                ]
              : [
                  if (_aiPlan) l10n.coachSuggestBuildHalfPlan,
                  l10n.coachSuggestNoPlanLastRun,
                  l10n.coachSuggestNoPlanEasyPace,
                  l10n.coachSuggestNoPlanWeekOff,
                  if (!_aiPlan) l10n.coachSuggestNoPlanTempo,
                ];
      return ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.all(16),
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              hasPlan
                  ? l10n.coachEmptyPromptPlan
                  : l10n.coachEmptyPromptNoPlan,
              style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final s in suggestions)
                wrappingActionChip(
                  label: s,
                  onPressed: _busy
                      ? null
                      : () {
                          _draftCtrl.text = s;
                        },
                ),
            ],
          ),
        ],
      );
    }
    return Stack(
      children: [
        ListView.builder(
          controller: _scrollCtrl,
          padding: const EdgeInsets.all(16),
          itemCount: shown.length + (failed ? 1 : 0) + (cut ? 1 : 0),
          itemBuilder: (context, i) {
            if (failed && i == 0) {
              return AppErrorState.inline(
                  message: l10n.messagesThreadLoadError, onRetry: retry);
            }
            final at = failed ? i - 1 : i;
            if (at < shown.length) return _buildBubble(theme, l10n, shown[at]);
            return AppErrorState.inline(
              key: const Key('coach-answer-cut'),
              message: l10n.coachStreamFailed,
              onRetry: _retryAnswer,
            );
          },
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 12,
          child: Center(
            child: JumpToLatestButton(
              controller: _stick,
              label: l10n.coachJumpToLatest,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBubble(ThemeData theme, AppLocalizations l10n, _Msg m) {
    final cs = theme.colorScheme;
    final isUser = m.role == 'user';
    final isEditing = _editingId == m.id && m.id != null && isUser;
    // The colours of a [DmBubble]: the runner's own words look the same in
    // every chat. The edit form is a field, so it sits on the plain surface.
    final own = isUser && !isEditing;
    final bg = own ? cs.primary : cs.surfaceContainerHighest;
    final fg = own ? cs.onPrimary : cs.onSurface;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment:
            isUser ? MainAxisAlignment.end : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Flexible(
            child: Column(
              crossAxisAlignment:
                  isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
              children: [
                // Every Coach message is labelled, not only the first (EU AI
                // Act Art. 50, decisions § 2227).
                if (!isUser) _buildAiByline(theme, l10n),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 10),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: isEditing
                      ? _buildEditForm(l10n)
                      : ValueListenableBuilder<String>(
                          valueListenable: m.content,
                          builder: (context, content, _) => isUser
                              ? Text(content, style: TextStyle(color: fg))
                              : (content.isEmpty && _busy
                                  ? _buildTyping(theme)
                                  : MarkdownBody(
                                      data: content,
                                      selectable: true,
                                      onTapLink: _onCoachLinkTap,
                                      // imageBuilder: deny everything.
                                      // flutter_markdown's default
                                      // builder happily decodes
                                      // `data:image/...` URIs and
                                      // even fetches `http://` URLs
                                      // — both vectors a model can
                                      // carry. Web's DOMPurify strips
                                      // <img> via ALLOWED_TAGS; mirror
                                      // that posture here.
                                      // /audit/all xss Medium.
                                      imageBuilder:
                                          (uri, title, alt) =>
                                              const SizedBox.shrink(),
                                      styleSheet:
                                          MarkdownStyleSheet.fromTheme(theme)
                                              .copyWith(
                                        p: TextStyle(
                                            color: fg, height: 1.45),
                                        a: TextStyle(
                                          color: AppSemanticColors.ofTheme(
                                                  theme)
                                              .primaryText,
                                          decoration:
                                              TextDecoration.underline,
                                        ),
                                        listBullet: TextStyle(color: fg),
                                      ),
                                    )),
                        ),
                ),
                if (m.id != null && _viewingArchiveAt == null)
                  _buildBubbleActions(theme, l10n, m, isUser),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAiByline(ThemeData theme, AppLocalizations l10n) {
    return Padding(
      key: const ValueKey('coach-ai-byline'),
      padding: const EdgeInsets.only(bottom: 4),
      // A Wrap, so at large text on a narrow phone the AI tag drops under
      // the name instead of overflowing the bubble.
      child: Wrap(
        spacing: 6,
        runSpacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const CoachAvatar(size: 22),
          Text(
            l10n.coachTitle,
            style: theme.textTheme.labelMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
              fontWeight: FontWeight.w600,
            ),
          ),
          const AiTag(),
        ],
      ),
    );
  }

  Widget _buildEditForm(AppLocalizations l10n) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextField(
          controller: _editCtrl,
          buildCounter:
              charLimitCounter(_editCtrl, _messageMaxChars, onlyOver: true),
          minLines: 2,
          maxLines: 6,
          autofocus: true,
          decoration: InputDecoration(
            labelText: l10n.coachEditMessageLabel,
          ),
        ),
        const SizedBox(height: 8),
        OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 4,
          overflowSpacing: 4,
          children: [
            TextButton(
              onPressed: () => setState(() => _editingId = null),
              child: Text(l10n.coachEditCancel),
            ),
            FilledButton(
              onPressed: _busy ? null : _commitEdit,
              child: Text(l10n.coachEditSaveResend),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTyping(ThemeData theme) {
    return SizedBox(
      width: 36,
      height: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: List.generate(3, (i) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 1.5),
            child: _Dot(delayMs: i * 160),
          );
        }),
      ),
    );
  }

  Widget _buildBubbleActions(
      ThemeData theme, AppLocalizations l10n, _Msg m, bool isUser) {
    final cs = theme.colorScheme;
    final iconColor = cs.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.only(top: 4, left: 4, right: 4),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          IconButton(
            tooltip: l10n.coachActionCopy,
            icon: Icon(Icons.copy_all, size: 16, color: iconColor),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: () => _copy(m.content.value),
          ),
          if (isUser)
            IconButton(
              tooltip: l10n.coachActionEdit,
              icon: Icon(Icons.edit_outlined, size: 16, color: iconColor),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _busy
                  ? null
                  : () {
                      _editCtrl.text = m.content.value;
                      setState(() => _editingId = m.id);
                    },
            )
          else ...[
            IconButton(
              tooltip: l10n.coachActionRegenerate,
              icon: Icon(Icons.refresh, size: 16, color: iconColor),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: _busy ? null : () => _regenerate(m.id!),
            ),
            IconButton(
              tooltip: l10n.coachActionHelpful,
              isSelected: m.reaction == 'up',
              icon: Icon(
                m.reaction == 'up'
                    ? Icons.thumb_up
                    : Icons.thumb_up_outlined,
                size: 16,
                color: m.reaction == 'up' ? cs.primary : iconColor,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => _react(m.id!, 'up'),
            ),
            IconButton(
              tooltip: l10n.coachActionNotHelpful,
              isSelected: m.reaction == 'down',
              icon: Icon(
                m.reaction == 'down'
                    ? Icons.thumb_down
                    : Icons.thumb_down_outlined,
                size: 16,
                color: m.reaction == 'down' ? cs.error : iconColor,
              ),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
              onPressed: () => _react(m.id!, 'down'),
            ),
            if (_shareCoaches.isNotEmpty)
              IconButton(
                key: const ValueKey('coach-share-action'),
                tooltip: l10n.coachShareAction,
                icon: Icon(Icons.forward, size: 16, color: iconColor),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
                onPressed: () => _shareWithCoach(m),
              ),
          ],
        ],
      ),
    );
  }

  Widget _buildComposer(AppLocalizations l10n) => ChatComposer(
        controller: _draftCtrl,
        maxChars: _messageMaxChars,
        hint: _limitReached
            ? l10n.coachComposerHintLimit
            : l10n.coachComposerHint,
        enabled: !_busy && !_limitReached,
        busy: _busy || !_canSend,
        showBusy: _busy,
        onSend: _send,
      );
}

class _Dot extends StatefulWidget {
  final int delayMs;
  const _Dot({required this.delayMs});

  @override
  State<_Dot> createState() => _DotState();
}

class _DotState extends State<_Dot> with SingleTickerProviderStateMixin {
  late final AnimationController _c;
  bool _scheduled = false;

  @override
  void initState() {
    super.initState();
    // Off-tier deliberately: a typing rhythm is content, not chrome timing.
    // See `AppMotion` in ui_kit for why there is no rung for this role.
    _c = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 600),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (reduceMotion(context)) {
      syncMotionLoop(context, _c);
      return;
    }
    if (_scheduled) {
      syncMotionLoop(context, _c, reverse: true);
      return;
    }
    // The three dots are staggered so the row reads as a wave rather than a
    // blink, which `syncMotionLoop` has no notion of — hence the delay here
    // and the seam call inside it.
    _scheduled = true;
    Future.delayed(Duration(milliseconds: widget.delayMs), () {
      if (!mounted) return;
      syncMotionLoop(context, _c, reverse: true);
    });
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  Widget _dot(Color color) => Container(
        width: 6,
        height: 6,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      );

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    // WCAG 2.3.3 (Animation from Interactions) — a parked controller sits at
    // 0.3 opacity, which reads as a disabled dot rather than a still one, so
    // the reduced pose is a full-strength static dot instead.
    if (reduceMotion(context)) return _dot(cs.onSurfaceVariant);
    return FadeTransition(
      opacity: Tween<double>(begin: 0.3, end: 1).animate(_c),
      child: _dot(cs.onSurfaceVariant),
    );
  }
}
