import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LengthLimitingTextInputFormatter;
import 'package:ui_kit/ui_kit.dart' show AppRadius, AppSpace;

import '../l10n/gen/app_localizations.dart';

/// Where a conversation is typed: the direct and group threads and the Coach
/// chat, so the field, the Send button and their places are the same in all
/// three (decisions § 3002).
///
/// Send is off while there is nothing to send. [busy] means a send or a reply
/// is in flight: Send and the photo buttons are off, and with [showBusy] Send
/// spins.
class ChatComposer extends StatelessWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.hint,
    required this.onSend,
    this.busy = false,
    this.showBusy = false,
    this.enabled = true,
    this.maxLength,
    this.semanticLabel,
    this.photo,
    this.onAttachPhoto,
    this.attachEnabled = true,
    this.onRemovePhoto,
  });

  final TextEditingController controller;
  final String hint;
  final VoidCallback onSend;
  final bool busy;
  final bool showBusy;

  /// Whether the field takes text at all; off once the Coach's daily
  /// allowance is spent.
  final bool enabled;

  /// The column's cap on a message, enforced while typing.
  final int? maxLength;

  /// Names the field where the hint does not say whom it writes to.
  final String? semanticLabel;

  /// A picked photo waiting to go with the message.
  final Uint8List? photo;

  /// Null where a message carries no photo, which leaves the button out.
  final VoidCallback? onAttachPhoto;
  final bool attachEnabled;
  final VoidCallback? onRemovePhoto;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = AppLocalizations.of(context);
    final photo = this.photo;
    final field = TextField(
      key: const ValueKey('message-composer'),
      controller: controller,
      enabled: enabled,
      minLines: 1,
      maxLines: 5,
      textCapitalization: TextCapitalization.sentences,
      inputFormatters: [
        if (maxLength case final max?) LengthLimitingTextInputFormatter(max),
      ],
      decoration: InputDecoration(
        hintText: hint,
        // A pill rather than the form field's corners: it is where you talk,
        // not a value being filled in.
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(AppRadius.xl),
        ),
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(
            horizontal: AppSpace.md, vertical: AppSpace.smPlus),
      ),
    );
    return Container(
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: theme.dividerColor)),
      ),
      padding: const EdgeInsets.fromLTRB(
          AppSpace.smPlus, AppSpace.sm, AppSpace.sm, AppSpace.sm),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (photo != null) ...[
            Row(
              key: const ValueKey('dm-photo-draft'),
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppRadius.md),
                  child: Image.memory(
                    photo,
                    height: 96,
                    fit: BoxFit.cover,
                    semanticLabel: l10n.messagesPhotoDraftAlt,
                  ),
                ),
                IconButton(
                  key: const ValueKey('dm-photo-remove'),
                  tooltip: l10n.messagesPhotoRemove,
                  icon: const Icon(Icons.close),
                  onPressed: busy ? null : onRemovePhoto,
                ),
              ],
            ),
            const SizedBox(height: AppSpace.sm),
          ],
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (onAttachPhoto != null) ...[
                IconButton(
                  key: const ValueKey('dm-attach-photo'),
                  tooltip: l10n.messagesPhotoAttach,
                  icon: const Icon(Icons.add_photo_alternate_outlined),
                  onPressed: busy || !attachEnabled ? null : onAttachPhoto,
                ),
                const SizedBox(width: AppSpace.xs),
              ],
              Expanded(
                child: semanticLabel == null
                    ? field
                    // semantics-children: names the composer; its hint is a different line, so nothing reads twice
                    : Semantics(label: semanticLabel, child: field),
              ),
              const SizedBox(width: AppSpace.sm),
              ListenableBuilder(
                listenable: controller,
                builder: (context, _) {
                  final canSend = enabled &&
                      !busy &&
                      attachEnabled &&
                      (controller.text.trim().isNotEmpty || photo != null);
                  return IconButton.filled(
                    key: const ValueKey('message-send'),
                    tooltip: l10n.messagesSend,
                    icon: busy && showBusy
                        ? const SizedBox.square(
                            dimension: 24,
                            child: Padding(
                              padding: EdgeInsets.all(3),
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          )
                        : const Icon(Icons.send),
                    onPressed: canSend ? onSend : null,
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// Puts a message that did not go back in the box, above anything typed since:
/// dropping either one loses the runner's words.
void restoreUnsentText(TextEditingController controller, String body) {
  if (body.isEmpty) return;
  final since = controller.text;
  final text = since.trim().isEmpty ? body : '$body\n$since';
  controller.value = TextEditingValue(
    text: text,
    selection: TextSelection.collapsed(offset: text.length),
  );
}

/// A message on its way to the server, drawn as a bubble until it is stored.
class PendingChatMessage {
  PendingChatMessage(this.localId, this.body, this.createdAt);

  final String localId;
  final String body;
  final DateTime createdAt;
}
