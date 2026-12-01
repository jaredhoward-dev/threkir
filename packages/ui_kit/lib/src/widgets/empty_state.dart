import 'package:flutter/material.dart';

/// Shared whole-surface empty state — the "no data yet" sibling of
/// [ErrorState], reusing its icon size (48) and padding (32) so
/// empty and errored surfaces read as one family instead of drifting per
/// screen; the titleMedium title + bodySmall body split is this widget's
/// own.
///
/// Under bounded height it fills the surface, centres vertically, and
/// stays scrollable when cramped (keyboard up, pull-to-refresh hosts).
/// Under unbounded height (embedded in an outer scrollable) it renders
/// just the content, leaving scrolling to the host.
///
/// [EmptyState.inline] is the one-row form for one empty section of a page
/// that otherwise has rows (a "My challenges" heading with nothing under it),
/// the sibling of `ErrorState.inline`.
class EmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? body;
  final String? ctaLabel;
  final VoidCallback? onCta;
  final IconData ctaIcon;

  /// Key for the primary CTA button, so a test or a tour can find it.
  final Key? ctaKey;

  /// Further ways out below the CTA, for a surface with more than one honest
  /// next step (the plans list offers its built-in starter plans here). Laid
  /// out by the caller; this widget only spaces it.
  final Widget? footer;

  /// Art drawn in place of [icon], for a "nothing yet" surface that opts in
  /// (the app passes its mascot here). An error is never an empty state: the
  /// app's ErrorState has no art slot, so a failure can never carry one.
  final Widget? illustration;

  /// Further typed ways out under the primary CTA, drawn as text buttons in a
  /// wrapping row, for a surface with more than one honest next step (the
  /// dashboard's welcome offers record, import and plan). Use [footer] only
  /// for content that is not a button.
  final List<EmptyStateAction> secondaryActions;

  final bool _inline;

  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.ctaLabel,
    this.onCta,
    this.ctaIcon = Icons.add,
    this.ctaKey,
    this.footer,
    this.illustration,
    this.secondaryActions = const [],
  })  : _inline = false,
        assert((ctaLabel == null) == (onCta == null),
            'ctaLabel and onCta must be provided together');

  /// One row: a small icon, the title (and body) and an optional text-button
  /// action. Takes only the height it needs and never scrolls, so it sits
  /// under a section heading inside a page that already does.
  const EmptyState.inline({
    super.key,
    required this.icon,
    required this.title,
    this.body,
    this.ctaLabel,
    this.onCta,
    this.ctaIcon = Icons.add,
    this.ctaKey,
  })  : footer = null,
        illustration = null,
        secondaryActions = const [],
        _inline = true,
        assert((ctaLabel == null) == (onCta == null),
            'ctaLabel and onCta must be provided together');

  Widget _buildInline(ThemeData theme) {
    final muted = theme.colorScheme.onSurfaceVariant;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(icon, size: 20, color: theme.colorScheme.outline),
          ),
          const SizedBox(width: 12),
          // Text and action share a line while they fit; long copy or large
          // text puts the action under it, as ErrorState.inline does.
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title,
                        style: theme.textTheme.bodyMedium
                            ?.copyWith(color: muted)),
                    if (body != null)
                      Text(body!,
                          style:
                              theme.textTheme.bodySmall?.copyWith(color: muted)),
                  ],
                ),
                if (ctaLabel != null)
                  TextButton.icon(
                    key: ctaKey,
                    onPressed: onCta,
                    icon: Icon(ctaIcon, size: 18),
                    label: Text(ctaLabel!),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    if (_inline) return _buildInline(theme);
    final content = Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            illustration ??
                Icon(icon, size: 48, color: theme.colorScheme.outline),
            const SizedBox(height: 12),
            Text(
              title,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            if (body != null) ...[
              const SizedBox(height: 4),
              Text(
                body!,
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
              ),
            ],
            if (ctaLabel != null) ...[
              const SizedBox(height: 16),
              FilledButton.icon(
                key: ctaKey,
                onPressed: onCta,
                icon: Icon(ctaIcon),
                label: Text(ctaLabel!),
              ),
            ],
            if (secondaryActions.isNotEmpty) ...[
              SizedBox(height: ctaLabel == null ? 16 : 8),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 8,
                children: [
                  for (final a in secondaryActions)
                    TextButton.icon(
                      key: a.key,
                      onPressed: a.onPressed,
                      icon: Icon(a.icon),
                      label: Text(a.label),
                    ),
                ],
              ),
            ],
            if (footer != null) ...[
              const SizedBox(height: 16),
              footer!,
            ],
          ],
        ),
      ),
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (!constraints.hasBoundedHeight) return content;
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: constraints.maxHeight),
            child: content,
          ),
        );
      },
    );
  }
}

/// One secondary way out of an [EmptyState]; the label comes translated from
/// the caller, since ui_kit has no catalogue.
class EmptyStateAction {
  final String label;
  final IconData icon;
  final VoidCallback onPressed;

  /// Key for the drawn button, so a test or a tour can find it.
  final Key? key;

  const EmptyStateAction({
    required this.label,
    required this.icon,
    required this.onPressed,
    this.key,
  });
}
