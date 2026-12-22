import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/manage/local_deb_providers.dart';
import 'package:app_center/manage/manage_app_actions.dart';
import 'package:app_center/manage/manage_app_data.dart';
import 'package:app_center/manage/manage_l10n.dart';
import 'package:app_center/store/store.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:snapd/snapd.dart';
import 'package:yaru/yaru.dart';

/// Position of a tile within a grouped list, used to apply the correct
/// border radius (rounded top, bottom, both, or none).
enum ManageTilePosition { first, middle, last, single }

/// A list tile for displaying an installed app (snap or deb) on the manage page.
///
/// Shows the app icon, name, install date, size, source/version info, and
/// action buttons. Adapts its layout for small screens by moving date and size
/// into the subtitle row.
///
/// [showOnlyUpdate] controls whether the tile shows update-only actions (for
/// the updates section) or full actions like open/remove (for the installed
/// section). [hasFixedSize] gives the trailing action buttons a fixed minimum
/// width, so that they line up across the tiles of the installed section.
class ManageAppTile extends ConsumerWidget {
  const ManageAppTile({
    required this.app,
    this.position = ManageTilePosition.middle,
    this.showOnlyUpdate = false,
    this.hasFixedSize = false,
    super.key,
  });

  final ManageAppData app;
  final ManageTilePosition position;
  final bool showOnlyUpdate;
  final bool hasFixedSize;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final border = BorderSide(color: Theme.of(context).colorScheme.outline);
    // Hide the date in the updates section, where it is ambiguous
    final dateTimeSinceUpdate = app.installDate != null && !showOnlyUpdate
        ? DateTime.now().difference(app.installDate!)
        : null;
    const radius = Radius.circular(8);
    // Hide size for debs in the updates section
    final shouldShowSize =
        app.installedSize != null && !(showOnlyUpdate && app is ManageDebData);
    final sizeText = shouldShowSize
        ? context.formatByteSize(app.installedSize!, precision: 0)
        : null;
    // The deb details page is driven by the Appstream component.
    final canShowDetails = switch (app) {
      ManageDebData(:final debInfo) => debInfo.hasAppstreamEntry,
      ManageSnapData() => true,
    };
    final tileSemanticLabel = [
      app.name,
      sourceSemanticLabel(l10n, app),
      if (dateTimeSinceUpdate != null)
        dateTimeSinceUpdate.managePageUpdateSinceDateTimeAgo(l10n),
      if (sizeText != null) l10n.managePageInstalledSizeSemanticLabel(sizeText),
      if (canShowDetails) l10n.managePageShowDetailsLabel,
    ].join(', ');
    final nameText = Text(
      app.name,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      textAlign: TextAlign.start,
    );
    final actionButtons = Align(
      alignment: Alignment.centerRight,
      child: IntrinsicWidth(
        child: ManageAppActions(
          app: app,
          showOnlyUpdate: showOnlyUpdate,
        ),
      ),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: switch (position) {
          ManageTilePosition.first => const BorderRadius.only(
            topLeft: radius,
            topRight: radius,
          ),
          ManageTilePosition.middle => BorderRadius.zero,
          ManageTilePosition.last => const BorderRadius.only(
            bottomLeft: radius,
            bottomRight: radius,
          ),
          ManageTilePosition.single => const BorderRadius.all(radius),
        },
        border: switch (position) {
          ManageTilePosition.first => Border(
            top: border,
            left: border,
            right: border,
            bottom: border,
          ),
          ManageTilePosition.middle => Border(
            left: border,
            right: border,
            bottom: border,
          ),
          ManageTilePosition.last => Border(
            bottom: border,
            left: border,
            right: border,
          ),
          ManageTilePosition.single => Border.fromBorderSide(border),
        },
      ),
      child: YaruListTile(
        key: ValueKey(app.id),
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: MergeSemantics(
          child: Semantics(
            label: tileSemanticLabel,
            child: InkWell(
              borderRadius: BorderRadius.circular(20),
              onTap: canShowDetails ? () => _navigateToApp(context) : null,
              child: ExcludeSemantics(
                child: switch (app) {
                  ManageDebData(debInfo: final debInfo)
                      when debInfo.component != null =>
                    DebAppIcon(component: debInfo.component!, size: 40),
                  _ => AppIcon(iconUrl: app.iconUrl, size: 40),
                },
              ),
            ),
          ),
        ),
        title: Row(
          children: [
            Expanded(
              flex: 2,
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: ExcludeSemantics(
                  child: canShowDetails
                      ? Clickable(
                          onTap: () => _navigateToApp(context),
                          child: nameText,
                        )
                      : nameText,
                ),
              ),
            ),
            if (ResponsiveLayout.of(context).type !=
                ResponsiveLayoutType.small) ...[
              Expanded(
                flex: 2,
                child: dateTimeSinceUpdate != null
                    ? ExcludeSemantics(
                        child: Text(
                          dateTimeSinceUpdate.managePageUpdateSinceDateTimeAgo(
                            l10n,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.start,
                        ),
                      )
                    : const SizedBox(),
              ),
              Expanded(
                child: sizeText != null
                    ? ExcludeSemantics(
                        child: Text(
                          sizeText,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                        ),
                      )
                    : const SizedBox(),
              ),
              const Spacer(),
            ],
          ],
        ),
        subtitle: Column(
          children: [
            Row(
              children: [
                _SourceDisplay(app: app),
              ],
            ),
            if (ResponsiveLayout.of(context).type == ResponsiveLayoutType.small)
              Row(
                children: [
                  Expanded(
                    flex: 2,
                    child: dateTimeSinceUpdate != null
                        ? ExcludeSemantics(
                            child: Text(
                              dateTimeSinceUpdate
                                  .managePageUpdateSinceDateTimeAgo(l10n),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          )
                        : const SizedBox(),
                  ),
                  Expanded(
                    child: sizeText != null
                        ? ExcludeSemantics(
                            child: Text(
                              sizeText,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                            ),
                          )
                        : const SizedBox(),
                  ),
                  const Spacer(),
                ],
              ),
          ],
        ),
        // The fixed width keeps the action buttons aligned across tiles, but
        // it is only a minimum: extra content such as the "quit to update"
        // notice must not push the buttons out of the tile.
        trailing: hasFixedSize
            ? IntrinsicWidth(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 220),
                  child: actionButtons,
                ),
              )
            : IntrinsicWidth(child: actionButtons),
      ),
    );
  }

  /// Navigates to the snap detail page or deb detail page when the icon or
  /// name is tapped.
  void _navigateToApp(BuildContext context) {
    app.map(
      snap: (snapData) =>
          StoreNavigator.pushSnap(context, name: snapData.snap.name),
      localDeb: (debData) =>
          StoreNavigator.pushDeb(context, id: debData.debInfo.id),
    );
  }
}

/// Returns the [ManageTilePosition] for a tile at [index] in a list of
/// [length], so the first and last tiles get rounded corners.
ManageTilePosition determineTilePosition({
  required int index,
  required int length,
}) {
  if (length == 1) {
    return ManageTilePosition.single;
  }

  if (index == length - 1) {
    return ManageTilePosition.last;
  }

  if (index == 0) {
    return ManageTilePosition.first;
  } else {
    return ManageTilePosition.middle;
  }
}

/// Displays the package source info: channel + version for snaps, or just
/// version for debs. Shows "current → update" when an update is available.
///
/// This info is purely decorative; its accessible description is already
/// carried by the tile's composite label (see [sourceSemanticLabel]), so its
/// own semantics are excluded to avoid duplicate announcements.
class _SourceDisplay extends StatelessWidget {
  const _SourceDisplay({required this.app});

  final ManageAppData app;

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: app.map(
        snap: (snapData) =>
            _buildSnapSource(snapData.snap, snapData.updateVersion),
        localDeb: (debData) => _buildDebSource(debData.debInfo),
      ),
    );
  }

  Widget _buildSnapSource(Snap snap, String? updateVersion) {
    final version = snap.version;
    final versionText = updateVersion != null
        ? '$version → $updateVersion'
        : version;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(snap.channel),
        const SizedBox(width: 4),
        Text(versionText),
      ],
    );
  }

  Widget _buildDebSource(LocalDebInfo debInfo) {
    final version = debInfo.packageInfo.packageId.version;
    final updateVersion = debInfo.updateVersion;
    final versionText = updateVersion != null
        ? '$version → $updateVersion'
        : version;

    return Text(versionText);
  }
}

/// Returns the accessible label describing an app's source: channel +
/// version for snaps, or just version for debs. Includes the update version
/// when one is available. Used to build [ManageAppTile]'s composite label.
String sourceSemanticLabel(AppLocalizations l10n, ManageAppData app) {
  return app.map(
    snap: (snapData) {
      final snap = snapData.snap;
      final updateVersion = snapData.updateVersion;
      return updateVersion != null
          ? l10n.managePageChannelVersionUpdateSemanticLabel(
              snap.channel,
              snap.version,
              updateVersion,
            )
          : l10n.managePageChannelVersionSemanticLabel(
              snap.channel,
              snap.version,
            );
    },
    localDeb: (debData) {
      final debInfo = debData.debInfo;
      final version = debInfo.packageInfo.packageId.version;
      final updateVersion = debInfo.updateVersion;
      return updateVersion != null
          ? l10n.managePageVersionUpdateSemanticLabel(version, updateVersion)
          : l10n.managePageVersionSemanticLabel(version);
    },
  );
}
