import 'package:flutter/material.dart';

/// A dialog that asks the runner to pick one of [options], each of which pops
/// the dialog with its value.
///
/// Material's `SimpleDialog` keeps its title still and scrolls only the
/// options, so a title that wraps at a large text size takes their room. Here
/// the title scrolls away with them (decisions § 3379).
class OptionDialog extends StatelessWidget {
  final String title;
  final List<Widget> options;

  const OptionDialog({super.key, required this.title, required this.options});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return AlertDialog(
      scrollable: true,
      title: Text(title),
      titleTextStyle: text.titleLarge,
      contentTextStyle: text.bodyMedium,
      contentPadding: const EdgeInsets.fromLTRB(0, 12, 0, 16),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: options,
      ),
    );
  }
}
