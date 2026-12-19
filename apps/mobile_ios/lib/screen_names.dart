import 'package:flutter/widgets.dart';

/// The name a pushed page route carries, which error reporting's screen trail
/// reads from `RouteSettings.name` (decisions § 2700, § 2723).
///
/// A name says what the screen is for, not which class builds it, so an
/// obfuscated build and a renamed widget report the same screen. The
/// constructor is private: a name is one of the constants below, never an
/// id, a place or anything a runner typed. `screen_name_guard_test.dart`
/// fails a page route in `lib/` that carries none, and a name here that no
/// route uses.
final class ScreenName {
  const ScreenName._(this.path);

  final String path;

  /// What a route pushed as this screen passes as its `settings:`.
  RouteSettings get settings => RouteSettings(name: path);

  @override
  String toString() => path;

  static const confirmAge = ScreenName._('account/confirm_age');
  static const signIn = ScreenName._('account/sign_in');
  static const signUp = ScreenName._('account/sign_up');
  static const appUpdateRequired = ScreenName._('app/update_required');
  static const challengeDetail = ScreenName._('challenge/detail');
  static const challengeForm = ScreenName._('challenge/form');
  static const challengeInvite = ScreenName._('challenge/invite');
  static const challenges = ScreenName._('challenges');
  static const clubDetail = ScreenName._('club/detail');
  static const clubForm = ScreenName._('club/form');
  static const clubInvite = ScreenName._('club/invite');
  static const coach = ScreenName._('coach');
  static const coaching = ScreenName._('coaching');
  static const coachingAthlete = ScreenName._('coaching/athlete');
  static const courseDrive = ScreenName._('course_drive');
  static const downloadMyData = ScreenName._('download_my_data');
  static const checkpointCheckin = ScreenName._('event/checkpoint_checkin');
  static const courseLinesMap = ScreenName._('event/course_lines_map');
  static const eventDetail = ScreenName._('event/detail');
  static const eventForm = ScreenName._('event/form');
  static const groupRun = ScreenName._('group_run');
  static const groupRunForm = ScreenName._('group_run/form');
  static const groupRunPin = ScreenName._('group_run/pin');
  static const explore = ScreenName._('explore');
  static const exploreSegmentsMap = ScreenName._('explore/segments_map');
  static const gear = ScreenName._('gear');
  static const gearForm = ScreenName._('gear/form');
  static const gearRotations = ScreenName._('gear/rotations');
  static const goalForm = ScreenName._('goal/form');
  static const guidedRuns = ScreenName._('guided_runs');
  static const guidedRunDetail = ScreenName._('guided_runs/detail');
  static const gym = ScreenName._('gym');
  static const gymExercise = ScreenName._('gym/exercise');
  static const exercisePicker = ScreenName._('gym/exercise_picker');
  static const routinePublicPreview = ScreenName._('gym/public_routine');
  static const routinePublicLibrary = ScreenName._('gym/public_routines');
  static const gymRecords = ScreenName._('gym/records');
  static const routineDetail = ScreenName._('gym/routine');
  static const routineForm = ScreenName._('gym/routine_form');
  static const routineLibrary = ScreenName._('gym/routines');
  static const gymSession = ScreenName._('gym/session');
  static const gymWorkout = ScreenName._('gym/workout');
  static const gymWorkoutForm = ScreenName._('gym/workout_form');
  static const help = ScreenName._('help');
  static const helpForScreen = ScreenName._('help/for_screen');
  static const helpGuide = ScreenName._('help/guide');
  static const importRuns = ScreenName._('import');
  static const liveSpectator = ScreenName._('live/spectator');
  static const logMenu = ScreenName._('log_menu');
  static const messages = ScreenName._('messages');
  static const groupThread = ScreenName._('messages/group');
  static const groupCreate = ScreenName._('messages/group_new');
  static const messageThread = ScreenName._('messages/thread');
  static const nutrition = ScreenName._('nutrition');
  static const barcodeScan = ScreenName._('nutrition/barcode_scan');
  static const nutritionLog = ScreenName._('nutrition/log');
  static const nutritionMeal = ScreenName._('nutrition/meal');
  static const platePhoto = ScreenName._('nutrition/plate_photo');
  static const nutritionTargets = ScreenName._('nutrition/targets');
  static const collections = ScreenName._('collections');
  static const collection = ScreenName._('collections/collection');
  static const park = ScreenName._('park');
  static const parkCourse = ScreenName._('park/course');
  static const parkCourseBoard = ScreenName._('park/course_board');
  static const parkCourseMap = ScreenName._('park/course_map');
  static const parksList = ScreenName._('parks/list');
  static const people = ScreenName._('people');
  static const planDetail = ScreenName._('plan/detail');
  static const planLibrary = ScreenName._('plan/library');
  static const planLibraryLink = ScreenName._('plan/library_link');
  static const planLibraryPreview = ScreenName._('plan/library_preview');
  static const planNew = ScreenName._('plan/new');
  static const seasonPlan = ScreenName._('plan/season');
  static const planWorkout = ScreenName._('plan/workout');
  static const planWorkoutEdit = ScreenName._('plan/workout_edit');
  static const plans = ScreenName._('plans');
  static const profile = ScreenName._('profile');
  static const avatarCrop = ScreenName._('profile/avatar_crop');
  static const editProfile = ScreenName._('profile/edit');
  static const progress = ScreenName._('progress');
  static const periodSummary = ScreenName._('progress/period');
  static const recap = ScreenName._('progress/recap');
  static const raceDetail = ScreenName._('race/detail');
  static const races = ScreenName._('races');
  static const routeBuilder = ScreenName._('route/builder');
  static const routeDetail = ScreenName._('route/detail');
  static const publicRoute = ScreenName._('route/public');
  static const roadbook = ScreenName._('route/roadbook');
  static const addRun = ScreenName._('run/add');
  static const runDetail = ScreenName._('run/detail');
  static const runGlanceMap = ScreenName._('run/glance_map');
  static const publicRun = ScreenName._('run/public');
  static const runs = ScreenName._('runs');
  static const segmentDetail = ScreenName._('segment/detail');
  static const segments = ScreenName._('segments');
  static const sessionDetail = ScreenName._('session/detail');
  static const sessionRunner = ScreenName._('session/runner');
  static const sessions = ScreenName._('sessions');
  static const settingsAbout = ScreenName._('settings/about');
  static const settingsAccount = ScreenName._('settings/account');
  static const bodyMetrics = ScreenName._('settings/body_metrics');
  static const planCalendarFeed = ScreenName._('settings/calendar_feed');
  static const devices = ScreenName._('settings/devices');
  static const settingsIntegrations = ScreenName._('settings/integrations');
  static const lineCalibration = ScreenName._('settings/line_calibration');
  static const nearbyArea = ScreenName._('settings/nearby_area');
  static const parkrunBarcode = ScreenName._('settings/parkrun_barcode');
  static const settingsPreferences = ScreenName._('settings/preferences');
  static const privacyZones = ScreenName._('settings/privacy_zones');
  static const settingsPro = ScreenName._('settings/pro');
  static const settingsSafety = ScreenName._('settings/safety');
  static const yourShares = ScreenName._('settings/shares');
  static const watchLive = ScreenName._('settings/watch_live');
  static const setupWizard = ScreenName._('setup_wizard');
  static const simWatch = ScreenName._('sim_watch');
  static const simWatchScreens = ScreenName._('sim_watch/screens');
  static const followRequests = ScreenName._('social/follow_requests');
}
