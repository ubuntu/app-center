import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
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

extension AppDetailsShareTarget on AppDetailsViewState {
  /// Name of the snap that sharing and reporting refer to, or null when the
  /// active package is not a snap.
  ///
  /// There is no link that opens a deb in App Center, and the report form only
  /// takes snaps, so those actions are not offered for other formats. See
  /// #1929.
  String? get shareableSnapName {
    if (activePackage.format != PackageFormat.snap) return null;
    final named = formats
        .where((option) => option.sourceId == activePackage.sourceId)
        .map((option) => option.packageName)
        .firstOrNull;
    if (named != null && named.isNotEmpty) return named;
    // The source id is `snap:<name>`.
    final prefix = '${PackageFormat.snap.name}:';
    final fallback = activePackage.sourceId.startsWith(prefix)
        ? activePackage.sourceId.substring(prefix.length)
        : null;
    return fallback == null || fallback.isEmpty ? null : fallback;
  }
}
