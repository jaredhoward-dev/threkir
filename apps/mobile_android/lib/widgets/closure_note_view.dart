import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show AppSemanticColors;
import 'package:url_launcher/url_launcher.dart';

import '../closure_note.dart';
import '../l10n/gen/app_localizations.dart';
import 'top_banner.dart';

/// A park course's status note, with the source it names as a link that opens
/// in the browser (decisions § 3383). Web's half is `ClosureSourceLink.svelte`.
class ClosureNoteView extends StatelessWidget {
  final String note;

  const ClosureNoteView({super.key, required this.note});

  Future<void> _open(BuildContext context, String url) async {
    final l10n = AppLocalizations.of(context);
    var ok = false;
    try {
      ok = await launchUrl(Uri.parse(url), mode: LaunchMode.externalApplication);
    } catch (e) {
      debugPrint('closure source: launch failed for $url: $e');
    }
    if (!ok && context.mounted) {
      showTopBanner(context, l10n.messagesLinkOpenFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final read = readClosureNote(note);
    final source = read.source;
    if (source == null) return Text(read.text);
    final theme = Theme.of(context);
    final label = AppLocalizations.of(context).parksClosureSource(source.name);
    void open() => _open(context, source.url);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (read.text.isNotEmpty) Text(read.text),
        Semantics(
          container: true,
          link: true,
          label: label,
          onTap: open,
          excludeSemantics: true,
          child: InkWell(
            key: const Key('park-course-closure-source'),
            onTap: open,
            borderRadius: BorderRadius.circular(4),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: AppSemanticColors.ofTheme(theme).primaryText,
                        decoration: TextDecoration.underline,
                        decorationColor: AppSemanticColors.ofTheme(theme).primaryText,
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                  Icon(
                    Icons.open_in_new,
                    size: 16,
                    color: theme.colorScheme.primary,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
