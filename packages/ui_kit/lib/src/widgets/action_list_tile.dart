import 'package:flutter/material.dart';

/// A [ListTile] with a labelled button ("Remove", "Share") at its end, which
/// moves under the text at large text.
///
/// Material holds a tile's trailing widget to 56 dp, so at 2x text a button's
/// label was cut through the middle, and a long label left the title a column
/// two or three letters wide. Past 1.3x the button has a line of its own.
class ActionListTile extends StatelessWidget {
  const ActionListTile({
    super.key,
    this.leading,
    required this.title,
    this.subtitle,
    required this.action,
    this.contentPadding,
    this.isThreeLine = false,
  });

  final Widget? leading;
  final Widget title;
  final Widget? subtitle;
  final Widget action;
  final EdgeInsetsGeometry? contentPadding;
  final bool isThreeLine;

  @override
  Widget build(BuildContext context) {
    final subtitle = this.subtitle;
    if (MediaQuery.textScalerOf(context).scale(1) <= 1.3) {
      return ListTile(
        leading: leading,
        title: title,
        subtitle: subtitle,
        trailing: action,
        contentPadding: contentPadding,
        isThreeLine: isThreeLine,
      );
    }
    return ListTile(
      leading: leading,
      title: title,
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          ?subtitle,
          Align(alignment: AlignmentDirectional.centerEnd, child: action),
        ],
      ),
      contentPadding: contentPadding,
    );
  }
}
