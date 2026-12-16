import 'package:api_client/api_client.dart';
import 'package:core_models/core_models.dart';
import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart';

import '../l10n/gen/app_localizations.dart';
import '../local_gym_store.dart';
import '../widgets/error_state.dart';
import '../widgets/official_badge.dart';
import '../widgets/stale_refresh_banner.dart';
import 'session_detail_screen.dart';
import '../screen_names.dart';

/// Read-only list of the user's session plans (session_planner.md P1). Tapping a
/// row opens the expanded read view. Building/editing lives on web first; the
/// detail screen's follow-along runner logs a gym_workout into [gymStore].
class SessionsScreen extends StatefulWidget {
  const SessionsScreen({super.key, required this.api, required this.gymStore});

  final ApiClient api;
  final LocalGymStore gymStore;

  @override
  State<SessionsScreen> createState() => _SessionsScreenState();
}

class _SessionsScreenState extends State<SessionsScreen> {
  bool _loading = true;
  bool _error = false;
  List<({SessionPlanRow plan, bool isOfficial})> _plans = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = _plans.isEmpty;
      _error = false;
    });
    try {
      final plans = await widget.api.fetchSessionPlans();
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _loading = false;
      });
    } catch (e) {
      debugPrint('SessionsScreen._load failed: $e');
      if (!mounted) return;
      if (_plans.isNotEmpty) showStaleRefreshBanner(context, e);
      setState(() {
        _loading = false;
        _error = _plans.isEmpty;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    return PushedPage(
      title: l10n.gymPeerSessions,
      body: _loading
          ? PageState(title: l10n.gymPeerSessions, child: ListSkeleton(label: l10n.commonLoading, hasLeading: false))
          : _error
              ? PageState(title: l10n.gymPeerSessions, child: AppErrorState(message: l10n.sessionLoadError, onRetry: _load))
              : _plans.isEmpty
                  ? PageState(title: l10n.gymPeerSessions, child: EmptyState(
                      icon: Icons.self_improvement,
                      title: l10n.sessionEmpty,
                      body: l10n.sessionEmptyHint,
                    ))
                  : RefreshIndicator(
                      onRefresh: _load,
                      child: ListView.builder(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.only(bottom: AppSpace.xl),
                        itemCount: _plans.length + 1,
                        itemBuilder: (context, index) => index == 0
                            ? PageHeader(title: l10n.gymPeerSessions)
                            : _card(l10n, _plans[index - 1]),
                      ),
                    ),
    );
  }

  Widget _card(AppLocalizations l10n,
      ({SessionPlanRow plan, bool isOfficial}) entry) {
    final p = entry.plan;
    final facts = [
      ?p.discipline,
      if (p.estDurationMin case final min?) l10n.sessionEstDuration(min),
    ];
    return ListCard.row(
      margin: const EdgeInsets.fromLTRB(
          AppInsets.gutter, 0, AppInsets.gutter, AppInsets.itemGap),
      title: p.title.isEmpty ? l10n.sessionUntitled : p.title,
      badge: entry.isOfficial ? const OfficialBadge() : null,
      subtitle: facts.isEmpty ? null : facts.join(' · '),
      chevron: true,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          settings: ScreenName.sessionDetail.settings,
          builder: (_) => SessionDetailScreen(
            api: widget.api,
            gymStore: widget.gymStore,
            planId: p.id,
            titleHint: p.title,
          ),
        ),
      ),
    );
  }
}
