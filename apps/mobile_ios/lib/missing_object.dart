import 'package:supabase_flutter/supabase_flutter.dart' show StorageException;

/// Whether a Storage read failed because the file is not there, which no retry
/// can change, as against a network or server failure, which one might.
/// Storage answers a missing object with 404, or on some paths 400 and an
/// "Object not found" body.
bool isMissingStorageObject(Object error) =>
    error is StorageException &&
    (error.statusCode == '404' ||
        '${error.error} ${error.message}'
            .toLowerCase()
            .replaceAll('_', ' ')
            .contains('not found'));
