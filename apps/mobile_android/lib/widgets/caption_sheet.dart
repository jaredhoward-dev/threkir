import 'package:flutter/material.dart';
import 'package:ui_kit/ui_kit.dart' show SheetScaffold;

import '../l10n/gen/app_localizations.dart';
import 'char_limit_counter.dart';
import 'form_sheet.dart';

/// Opens the caption editor the photo galleries share (run, route and club
/// photos). A sheet, because a gallery tile is as tall as its photo and
/// caption: an editor inside one was drawn below the tile, where no tap
/// reaches it (decisions § 3379).
Future<void> showCaptionSheet(
  BuildContext context, {
  required String title,
  required String? initial,
  required String saveLabel,
  required String cancelLabel,
  required Future<bool> Function(String? caption) onSave,
}) =>
    showFormSheet<void>(
      context,
      builder: (_) => CaptionSheet(
        title: title,
        initial: initial,
        saveLabel: saveLabel,
        cancelLabel: cancelLabel,
        onSave: onSave,
      ),
    );

/// It owns the typed text and stays open, with the field locked and a spinner
/// on Save, until the write settles: [onSave] answers whether the caption was
/// stored, and only a stored caption closes the sheet. A failed write leaves
/// the person's text in the field to retry (issue #1374 FS-11; conventions
/// § A write that failed keeps what the person typed). The caller reports the
/// failure, since it knows which gallery's copy to use.
class CaptionSheet extends StatefulWidget {
  const CaptionSheet({
    super.key,
    required this.title,
    required this.initial,
    required this.cancelLabel,
    required this.saveLabel,
    required this.onSave,
  });

  final String title;
  final String? initial;
  final String cancelLabel;
  final String saveLabel;

  /// Writes the caption (null when cleared) and answers whether it was stored.
  final Future<bool> Function(String? caption) onSave;

  @override
  State<CaptionSheet> createState() => _CaptionSheetState();
}

class _CaptionSheetState extends State<CaptionSheet> {
  late final _ctrl = TextEditingController(text: widget.initial ?? '');
  late final FieldSnapshot _opened;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _opened = FieldSnapshot([_ctrl]);
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (refuseTooLong(context, [_ctrl])) return;
    if (_saving) return;
    final next = _ctrl.text.trim();
    setState(() => _saving = true);
    final stored = await widget.onSave(next.isEmpty ? null : next);
    if (!mounted) return;
    if (stored) {
      Navigator.pop(context);
    } else {
      setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return SheetDiscardGuard(
      isDirty: () => _opened.changed,
      isBusy: () => _saving,
      child: SheetScaffold(
        title: Text(widget.title),
        body: Padding(
          // Room for the label the field's outline carries on its top edge.
          padding: const EdgeInsets.only(top: 8),
          child: TextField(
            controller: _ctrl,
            autofocus: true,
            buildCounter: charLimitCounter(_ctrl, 280),
            minLines: 1,
            maxLines: 4,
            readOnly: _saving,
            keyboardType: TextInputType.text,
            textInputAction: TextInputAction.done,
            textCapitalization: TextCapitalization.sentences,
            onSubmitted: (_) => _save(),
            decoration: InputDecoration(
              labelText: AppLocalizations.of(context).photoCaptionLabel,
            ),
          ),
        ),
        actions: OverflowBar(
          alignment: MainAxisAlignment.end,
          overflowAlignment: OverflowBarAlignment.end,
          spacing: 8,
          children: [
            TextButton(
              onPressed: _saving ? null : () => Navigator.maybePop(context),
              child: Text(widget.cancelLabel),
            ),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: _saving
                  ? SizedBox.square(
                      dimension: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        semanticsLabel: widget.saveLabel,
                      ),
                    )
                  : Text(widget.saveLabel),
            ),
          ],
        ),
      ),
    );
  }
}
