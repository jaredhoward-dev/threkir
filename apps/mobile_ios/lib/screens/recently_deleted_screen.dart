import 'dart:async';

import 'package:api_client/api_client.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart'
    show
        AppButtonStyles,
        AppSpace,
        EmptyState,
        ListSkeleton,
        PageHeader,
        PageState,
        PushedPage;

import '../auth_change_aware.dart';
import '../auth_error.dart';
import '../deleted_items.dart';
import '../l10n/date_format.dart';
import '../l10n/gen/app_localizations.dart';
import '../l10n/locale_support.dart';
import '../restored_items.dart';
import '../server_refresh.dart';
import '../widgets/delete_item_dialog.dart';
import '../widgets/error_state.dart';
import '../widgets/top_banner.dart';

/// Settings, Account, Recently deleted: what the runner deleted in the last 28
/// days, each to restore or delete for good (issue #1684 P3.8, decisions
/// § 3214). Reached only while the server's `recently_deleted` switch is on.
class RecentlyDeletedScreen extends StatefulWidget {
  const RecentlyDeletedScreen({
    super.key,
    required this.api,
    required this.restored,
    this.apiClient,
    this.now,
  });

  final DeletedItemsApi api;
  final RestoredItems restored;

  /// Whose list this is: it is emptied and read again when they change.
  final ApiClient? apiClient;
  final DateTime Function()? now;

  @override
  State<RecentlyDeletedScreen> createState() => _RecentlyDeletedScreenState();
}

enum _Work { restoring, deleting }

class _RecentlyDeletedScreenState extends State<RecentlyDeletedScreen>
    with AuthChangeAware<RecentlyDeletedScreen> {
  List<DeletedItem> _items = const [];
  DateTime? _next;
  bool _loading = true;
  Object? _loadError;
  bool _loadingMore = false;
  bool _moreFailed = false;

  /// The one item being restored or deleted. Every button waits for it.
  ({String key, _Work work})? _busy;

  /// Why an item is still here after a try, by [DeletedItem.key]. Kept on the
  /// row, since a banner would be gone before a long reason is read.
  final Map<String, String> _notes = {};

  /// Bumped by every read of the first page, so an answer that a later one
  /// overtook, or one for an account that left, is dropped.
  int _reads = 0;

  @override
  ApiClient? get authApi => widget.apiClient;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(RecentlyDeletedScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.restored, widget.restored)) oldWidget.restored.dispose();
  }

  @override
  void dispose() {
    widget.restored.dispose();
    super.dispose();
  }

  @override
  void onAuthUserChanged(String? userId) {
    setState(() {
      _items = const [];
      _next = null;
      _notes.clear();
    });
    _load();
  }

  Future<void> _load() async {
    final read = ++_reads;
    setState(() {
      _loading = _items.isEmpty;
      _loadError = null;
      _loadingMore = false;
      _moreFailed = false;
    });
    try {
      final page = await widget.api.list();
      if (!mounted || read != _reads) return;
      setState(() {
        _items = page.items;
        _next = page.next;
        _notes.clear();
      });
    } catch (e) {
      debugPrint('recently deleted: load failed: $e');
      if (!mounted || read != _reads) return;
      if (_items.isEmpty || e is DeletedItemsOff) {
        setState(() {
          _items = const [];
          _loadError = e;
        });
      } else {
        showTopBanner(context, _loadMessage(AppLocalizations.of(context), e));
      }
    } finally {
      if (mounted && read == _reads) setState(() => _loading = false);
    }
  }

  Future<void> _loadMore() async {
    final before = _next;
    if (before == null || _loadingMore) return;
    final read = _reads;
    setState(() {
      _loadingMore = true;
      _moreFailed = false;
    });
    try {
      final page = await widget.api.list(before: before);
      if (!mounted || read != _reads) return;
      final held = {for (final i in _items) i.key};
      setState(() {
        _items = [
          ..._items,
          for (final i in page.items)
            if (!held.contains(i.key)) i,
        ];
        _next = page.next;
      });
    } catch (e) {
      debugPrint('recently deleted: next page failed: $e');
      if (mounted && read == _reads) setState(() => _moreFailed = true);
    } finally {
      if (mounted && read == _reads) setState(() => _loadingMore = false);
    }
  }

  void _drop(DeletedItem item) {
    setState(() {
      _items = [
        for (final i in _items)
          if (i.key != item.key) i,
      ];
      _notes.remove(item.key);
    });
    // The rows on screen are gone but older ones are not.
    if (_items.isEmpty && _next != null) unawaited(_load());
  }

  Future<void> _restore(DeletedItem item) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final name = _name(l10n, item);
    setState(() {
      _busy = (key: item.key, work: _Work.restoring);
      _notes.remove(item.key);
    });
    try {
      await widget.restored.prepare(item);
      final result = await widget.api.restore(item);
      switch (result) {
        case RestoreResult.restored:
        case RestoreResult.alreadyRestored:
          final shown = await widget.restored.show(item);
          unawaited(refreshAfterServerChange());
          if (!mounted) return;
          _drop(item);
          final said = !shown
              ? l10n.recentlyDeletedRestoredNotShown(name)
              : result == RestoreResult.restored
                  ? l10n.recentlyDeletedRestored(name)
                  : l10n.recentlyDeletedAlreadyRestored(name);
          showTopBanner(
            context,
            item.goneOnStrava
                ? '$said ${l10n.recentlyDeletedGoneOnStrava}'
                : said,
            duration: shown && !item.goneOnStrava
                ? const Duration(seconds: 3)
                : kTopBannerMaxDuration,
          );
        case RestoreResult.notFound:
          if (!mounted) return;
          _drop(item);
          showTopBanner(
            context,
            l10n.recentlyDeletedRestoreGone(name),
            duration: kTopBannerMaxDuration,
          );
        case RestoreResult.conflict:
          if (!mounted) return;
          setState(
            () => _notes[item.key] = l10n.recentlyDeletedConflict(name),
          );
      }
    } catch (e) {
      debugPrint('recently deleted: restore failed: $e');
      if (mounted) {
        _failed(item, e, l10n.recentlyDeletedRestoreFailed(name));
      }
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _deleteForGood(DeletedItem item) async {
    if (_busy != null) return;
    final l10n = AppLocalizations.of(context);
    final name = _name(l10n, item);
    final ok = await confirmDeleteForGood(context, name);
    if (!ok || !mounted || _busy != null) return;
    setState(() {
      _busy = (key: item.key, work: _Work.deleting);
      _notes.remove(item.key);
    });
    try {
      final deleted = await widget.api.deleteForGood(item);
      if (!mounted) return;
      _drop(item);
      showTopBanner(
        context,
        deleted
            ? l10n.recentlyDeletedDeletedForGood(name)
            : l10n.recentlyDeletedAlreadyGone(name),
        duration: deleted ? const Duration(seconds: 3) : kTopBannerMaxDuration,
      );
    } catch (e) {
      debugPrint('recently deleted: delete for good failed: $e');
      if (mounted) _failed(item, e, l10n.recentlyDeletedDeleteFailed(name));
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  void _failed(DeletedItem item, Object error, String message) {
    final l10n = AppLocalizations.of(context);
    if (error is DeletedItemsOff) {
      setState(() {
        _items = const [];
        _next = null;
        _loadError = error;
      });
      return;
    }
    setState(
      () => _notes[item.key] = _offline(error) ? l10n.authErrorOffline : message,
    );
  }

  static bool _offline(Object error) =>
      error is TimeoutException ||
      classifyAuthError(error) == AuthErrorKind.offline;

  static String _loadMessage(AppLocalizations l10n, Object error) =>
      error is DeletedItemsOff
          ? l10n.recentlyDeletedOff
          : _offline(error)
              ? l10n.authErrorOffline
              : l10n.recentlyDeletedLoadFailed;

  static String _kind(AppLocalizations l10n, DeletedItemKind kind) =>
      switch (kind) {
        DeletedItemKind.food => l10n.recentlyDeletedKindFood,
        DeletedItemKind.gymWorkout => l10n.recentlyDeletedKindWorkout,
        DeletedItemKind.gymRoutine => l10n.recentlyDeletedKindRoutine,
        DeletedItemKind.sessionPlan => l10n.recentlyDeletedKindSessionPlan,
        DeletedItemKind.run => l10n.recentlyDeletedKindRun,
        DeletedItemKind.savedMeal => l10n.recentlyDeletedKindSavedMeal,
        DeletedItemKind.recipe => l10n.recentlyDeletedKindRecipe,
      };

  /// A run says its day too: most have no name, and two would read the same.
  String _kindLine(AppLocalizations l10n, DeletedItem item) {
    final kind = _kind(l10n, item.kind);
    final at = item.itemDate;
    if (item.kind != DeletedItemKind.run || at == null) return kind;
    final tag = localeToTag(Localizations.localeOf(context));
    return '$kind · ${formatDateMed(at, tag)}';
  }

  String _name(AppLocalizations l10n, DeletedItem item) =>
      item.name ?? _kindLine(l10n, item);

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final title = l10n.recentlyDeletedTitle;
    final error = _loadError;
    return PushedPage(
      title: title,
      body: _loading
          ? PageState(
              title: title,
              child: ListSkeleton(
                label: l10n.commonLoading,
                rowHeight: 96,
                hasLeading: false,
              ),
            )
          : error != null
              ? PageState(
                  title: title,
                  child: AppErrorState(
                    message: _loadMessage(l10n, error),
                    onRetry: _load,
                  ),
                )
              : _items.isEmpty && _next == null
                  ? PageState(
                      title: title,
                      child: EmptyState(
                        icon: Icons.restore_from_trash_outlined,
                        title: l10n.recentlyDeletedEmptyTitle,
                        body: l10n.recentlyDeletedEmptyBody,
                      ),
                    )
                  : _list(l10n),
    );
  }

  Widget _list(AppLocalizations l10n) {
    final now = (widget.now ?? DateTime.now)();
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.all(AppSpace.lg),
        children: [
          PageHeader(
            title: l10n.recentlyDeletedTitle,
            subtitle: l10n.recentlyDeletedIntro,
            padding: const EdgeInsets.only(bottom: AppSpace.md),
          ),
          for (final item in _items) ...[
            _row(l10n, item, now),
            const Divider(height: 1),
          ],
          if (_next != null) _more(l10n),
        ],
      ),
    );
  }

  Widget _row(AppLocalizations l10n, DeletedItem item, DateTime now) {
    final theme = Theme.of(context);
    final tag = localeToTag(Localizations.localeOf(context));
    final name = _name(l10n, item);
    final note = _notes[item.key];
    final restoring = _busy == (key: item.key, work: _Work.restoring);
    final quiet = theme.textTheme.bodyMedium
        ?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    const target = Size(48, 48);
    return Padding(
      key: ValueKey('deleted-item-${item.key}'),
      padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MergeSemantics(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name, style: theme.textTheme.titleMedium),
                if (item.name != null)
                  Text(_kindLine(l10n, item), style: quiet),
                Text(
                  l10n.recentlyDeletedOn(formatDateMed(item.deletedAt, tag)),
                  style: quiet,
                ),
                Text(
                  l10n.recentlyDeletedDaysLeft(item.daysLeft(now)),
                  style: quiet,
                ),
                if (item.goneOnStrava)
                  Text(
                    l10n.recentlyDeletedGoneOnStrava,
                    style: theme.textTheme.bodyMedium,
                  ),
              ],
            ),
          ),
          if (note != null)
            Padding(
              padding: const EdgeInsets.only(top: AppSpace.sm),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  note,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: theme.colorScheme.error),
                ),
              ),
            ),
          const SizedBox(height: AppSpace.sm),
          Wrap(
            spacing: AppSpace.sm,
            children: [
              OutlinedButton(
                key: ValueKey('deleted-item-restore-${item.key}'),
                style: OutlinedButton.styleFrom(minimumSize: target),
                onPressed: _busy == null ? () => _restore(item) : null,
                child: Text(
                  restoring
                      ? l10n.recentlyDeletedRestoring
                      : l10n.recentlyDeletedRestore,
                  semanticsLabel: restoring
                      ? l10n.recentlyDeletedRestoring
                      : l10n.recentlyDeletedRestoreLabel(name),
                ),
              ),
              TextButton(
                key: ValueKey('deleted-item-delete-${item.key}'),
                style: AppButtonStyles.danger(context).copyWith(
                  minimumSize: WidgetStatePropertyAll(target),
                ),
                onPressed: _busy == null ? () => _deleteForGood(item) : null,
                child: Text(
                  l10n.recentlyDeletedForGood,
                  semanticsLabel: l10n.recentlyDeletedForGoodLabel(name),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _more(AppLocalizations l10n) => Padding(
        padding: const EdgeInsets.symmetric(vertical: AppSpace.md),
        child: Column(
          children: [
            if (_moreFailed)
              Semantics(
                liveRegion: true,
                child: Text(l10n.recentlyDeletedLoadMoreFailed),
              ),
            TextButton(
              key: const ValueKey('deleted-items-more'),
              style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
              onPressed: _loadingMore ? null : _loadMore,
              child: Text(
                _loadingMore ? l10n.commonLoading : l10n.feedLoadMore,
              ),
            ),
          ],
        ),
      );
}
