import 'package:app_center/l10n.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Copies [link] to the clipboard and tells the user, visually and to screen
/// readers, that it was copied.
///
/// [context] must have a [ScaffoldMessenger] above it.
void copyLinkToClipboard(BuildContext context, String link) {
  final l10n = AppLocalizations.of(context);
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(content: Text(l10n.snapPageShareLinkCopiedMessage)),
  );
  SemanticsService.sendAnnouncement(
    View.of(context),
    l10n.snapPageShareLinkCopiedMessage,
    Directionality.of(context),
  );
  Clipboard.setData(ClipboardData(text: link));
}
