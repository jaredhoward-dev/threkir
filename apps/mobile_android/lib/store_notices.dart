import 'delete_not_kept.dart';
import 'local_routine_store.dart';
import 'offline_sync_store.dart';
import 'routine_delete_refused.dart';
import 'routine_edit_conflict.dart';
import 'run_notices.dart';
import 'sync_service.dart';

/// Has the stores say what a sync did with something the runner changed. Their
/// answers can reach any screen, or none, so each notice goes through the
/// app's navigator.
void wireStoreNotices() {
  LocalRoutineStore.onDeleteRefused = showRoutineDeleteRefused;
  LocalRoutineStore.onEditConflict = showRoutineEditConflict;
  OfflineSyncStore.onDeleteNotKept = showDeleteNotKept;
  SyncService.sayNotices = showRunNotices;
}
