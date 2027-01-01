import 'package:flutter/material.dart';

/// The [AlertDialog] of a question with a button drawn in the error colour. Its
/// other text and outlined buttons take the ordinary text colour: in light,
/// coral type beside the error red reads as two red answers.
///
/// A button that keeps the accent names its own colour. [destructive] is false
/// while a dialog that only sometimes has a dangerous button has none.
/// `delete_dialog_guard_test.dart` fails a plain [AlertDialog] with one.
class DestructiveAlertDialog extends StatelessWidget {
  const DestructiveAlertDialog({
    super.key,
    this.destructive = true,
    this.scrollable = false,
    this.title,
    this.content,
    this.actions,
  });

  final bool destructive;
  final bool scrollable;
  final Widget? title;
  final Widget? content;
  final List<Widget>? actions;

  @override
  Widget build(BuildContext context) {
    final dialog = AlertDialog(
      scrollable: scrollable,
      title: title,
      content: content,
      actions: actions,
    );
    if (!destructive) return dialog;
    final theme = Theme.of(context);
    final ink = theme.colorScheme.onSurface;
    return Theme(
      data: theme.copyWith(
        textButtonTheme: TextButtonThemeData(
          style: TextButton.styleFrom(foregroundColor: ink)
              .merge(theme.textButtonTheme.style),
        ),
        outlinedButtonTheme: OutlinedButtonThemeData(
          style: OutlinedButton.styleFrom(foregroundColor: ink)
              .merge(theme.outlinedButtonTheme.style),
        ),
      ),
      child: dialog,
    );
  }
}
