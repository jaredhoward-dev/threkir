import 'generated/db_rows.dart';

/// A held record and the activity of the run that set it, which the record's
/// own row does not say. Null when that run is gone.
typedef PersonalRecord = ({PersonalRecordRow row, String? activityType});
