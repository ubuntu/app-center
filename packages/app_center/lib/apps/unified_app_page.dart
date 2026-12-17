import 'dart:async';

import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_labels.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/apps/app_link_actions.dart';
import 'package:app_center/apps/app_page.dart';
import 'package:app_center/apps/app_title_bar.dart';
import 'package:app_center/apps/apps_utils.dart';
import 'package:app_center/apps/package_format_dialog.dart';
import 'package:app_center/apps/uninstall_dependents_dialog.dart';
import 'package:app_center/apps/uninstall_format_dialog.dart';
import 'package:app_center/constants.dart';
import 'package:app_center/error/error.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/manage/local_snap_providers.dart';
import 'package:app_center/ratings/ratings_l10n.dart';
import 'package:app_center/snapd/snap_report.dart';
import 'package:app_center/widgets/hyperlink_text.dart';
import 'package:app_center/widgets/shimmer_placeholder.dart';
import 'package:app_center/widgets/widgets.dart';
import 'package:app_center_ratings_client/app_center_ratings_client.dart';
import 'package:collection/collection.dart';
import 'package:flutter_html/flutter_html.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shimmer/shimmer.dart';
import 'package:yaru/yaru.dart';

/// Placeholder unified details page, laid out like the snap page.
class UnifiedAppPage extends ConsumerWidget {
  const UnifiedAppPage({required this.entry, super.key});

  final AppDetailsEntry entry;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(appDetailsModelProvider(entry));

    if (details.error is AppNotFound) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted && Navigator.canPop(context)) {
          ref.invalidate(filteredLocalSnapsProvider);
          Navigator.pop(context);
        }
      });
      return const Center(child: YaruCircularProgressIndicator());
    }

    return details.when(
      data: (state) => ResponsiveLayoutBuilder(
        builder: (_) => _UnifiedAppView(entry: entry, state: state),
      ),
      error: (error, stackTrace) => ErrorView(
        error: error,
        onRetry: () => ref.invalidate(appDetailsIdentityProvider(entry)),
      ),
      loading: () => const Center(child: YaruCircularProgressIndicator()),
    );
  }
}

class _UnifiedAppView extends StatelessWidget {
  const _UnifiedAppView({required this.entry, required this.state});

  final AppDetailsEntry entry;
  final AppDetailsViewState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final layout = ResponsiveLayout.of(context);
    final app = state.app;
    final name = app.name.valueOrNull ?? app.appId;
    final publisher = state.activePackage.publisher.valueOrNull;
    final icon = app.icon.valueOrNull;
    final screenshots = app.screenshots.valueOrNull ?? const <String>[];
    final description = app.description.valueOrNull;
    final categories = _categoryLabels(l10n, state.activePackage.categories);

    return AppPage(
      selectable: true,
      titleBar: AppTitleBar(
        iconUrl: icon?.mapOrNull(
          network: (icon) => icon.url,
          file: (icon) => icon.path,
        ),
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTitle(
              title: name,
              publisher: publisher?.name,
              verifiedPublisher:
                  publisher?.validation == PublisherValidation.verified,
              starredPublisher:
                  publisher?.validation == PublisherValidation.starred,
              large: true,
            ),
            if (categories.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(categories.join(', ')),
            ],
          ],
        ),
        actions: switch (state.shareReport) {
          null => null,
          final share => _IconRow(
            shareUrl: share.shareUrl,
            reportSnapName: share.reportSnapName,
            title: name,
          ),
        },
      ),
      actionBar: _ActionBar(entry: entry, state: state),
      infoBar: _InfoBar(state: state),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            app.summary.valueOrNull ?? '',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: kPagePadding),
          if (screenshots.isNotEmpty) ...[
            // Dragging over the gallery would select text through it.
            SelectionContainer.disabled(
              child: ScreenshotGallery(
                title: name,
                urls: screenshots,
                height: layout.totalWidth / 2,
              ),
            ),
            const SizedBox(height: kSectionSpacing),
          ],
          if (description != null) ...[
            _Description(description: description),
            const SizedBox(height: kSectionSpacing),
          ],
          _AdditionalInfo(state: state),
        ],
      ),
    );
  }
}

/// Share and report buttons of the title bar.
class _IconRow extends StatelessWidget {
  const _IconRow({
    required this.shareUrl,
    required this.reportSnapName,
    required this.title,
  });

  final String shareUrl;
  final String reportSnapName;
  final String title;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    // The buttons are not text content; dragging over them should not select
    // anything.
    return SelectionContainer.disabled(
      child: Row(
        children: [
          YaruIconButton(
            icon: Icon(
              YaruIcons.share,
              semanticLabel: l10n.snapPageShareSemanticLabel,
            ),
            onPressed: () => copyLinkToClipboard(context, shareUrl),
          ),
          YaruIconButton(
            icon: Icon(
              YaruIcons.flag,
              semanticLabel: l10n.snapPageReportSemanticLabel,
            ),
            onPressed: () => unawaited(
              showDialog<void>(
                context: context,
                builder: (context) => ResponsiveLayoutBuilder(
                  builder: (context) =>
                      SnapReport(name: title, snapName: reportSnapName),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

List<String> _categoryLabels(
  AppLocalizations l10n,
  FieldState<List<AppCategory>> categories,
) => [
  for (final category in categories.valueOrNull ?? const <AppCategory>[])
    if (category != AppCategory.featured) category.localize(l10n),
];

class _Description extends StatelessWidget {
  const _Description({required this.description});

  final RichContent description;

  @override
  Widget build(BuildContext context) => switch (description.type) {
    // The page is wrapped in a SelectionArea, so the description must not
    // create its own selectable texts to join the page-wide selection.
    RichContentType.markdown => MarkdownDescription(
      data: description.text,
      selectable: false,
    ),
    RichContentType.html => Html(
      data: description.text,
      style: {
        'body': Style(margin: Margins.zero, padding: HtmlPaddings.zero),
      },
    ),
    RichContentType.plain => Text(description.text),
  };
}

class _ActionBar extends ConsumerWidget {
  const _ActionBar({required this.entry, required this.state});

  final AppDetailsEntry entry;
  final AppDetailsViewState state;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context);
    final model = ref.read(appDetailsModelProvider(entry).notifier);
    final operation = state.operation;
    final primary = state.actions.primary;
    final uninstall = state.actions.secondary.firstWhereOrNull(
      (action) => action.kind == ActionKind.uninstall,
    );
    final otherActions = state.actions.secondary
        .where(
          (action) =>
              action.kind != ActionKind.uninstall &&
              action.kind != ActionKind.cancel,
        )
        .toList();

    VoidCallback? run(ActionDescriptor action) => action.enabled
        ? () => unawaited(
            model.execute(
              action.id,
              confirmUninstall: (dependents) => confirmUninstallWithDependents(
                context,
                appName: state.app.name.valueOrNull ?? state.app.appId,
                dependents: dependents,
              ),
            ),
          )
        : null;

    // The uninstall actions of the formats currently installed.
    final installedActions = [
      for (final format in state.formats)
        if (format.installState == InstallState.installed) format.action,
    ].nonNulls.toList();

    Future<void> runUninstall() async {
      Future<bool> confirm(List<String> dependents) =>
          confirmUninstallWithDependents(
            context,
            appName: state.app.name.valueOrNull ?? state.app.appId,
            dependents: dependents,
          );

      // Nothing to remove, e.g. the state changed since the button was built.
      if (installedActions.isEmpty) return;
      if (installedActions.length == 1) {
        final action = installedActions.single;
        if (!action.enabled) return;
        await model.execute(action.id, confirmUninstall: confirm);
        return;
      }
      final formats = await showUninstallFormatDialog(context, entry);
      if (!context.mounted || formats == null) return;
      // Every action is validated before the first one starts, so a disabled
      // uninstall leaves both formats untouched.
      await model.executeSeveral(
        uninstallActionIds(state.formats, formats),
        confirmUninstall: confirm,
      );
    }

    // The action buttons are not text content; dragging over them should not
    // select their labels.
    return SelectionContainer.disabled(
      child: Wrap(
        runSpacing: kSpacing,
        spacing: kSpacing,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          // Actions may still target another package.
          if (!state.decided)
            const SizedBox.square(
              dimension: kLoaderMediumHeight,
              child: YaruCircularProgressIndicator(),
            )
          else ...[
            if (operation != null)
              ActiveChangeStatus(
                key: ValueKey(operation.id),
                actionLabel: operation.kind.localize(l10n),
                progress: operation.progress,
                onCancelPressed: operation.canCancel
                    ? () => unawaited(model.cancel(operation.id))
                    : null,
              )
            else if (primary != null)
              YaruSplitButton(
                onPressed: primary.kind == ActionKind.uninstall
                    ? (primary.enabled ? () => unawaited(runUninstall()) : null)
                    : run(primary),
                child: Text(
                  primary.kind.localize(l10n),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            for (final action in otherActions)
              OutlinedButton(
                onPressed: run(action),
                child: Text(action.kind.localize(l10n)),
              ),
            if (uninstall != null && primary?.kind != ActionKind.uninstall)
              OutlinedButton(
                onPressed: uninstall.enabled
                    ? () => unawaited(runUninstall())
                    : null,
                child: Text(l10n.snapActionRemoveLabel),
              ),
            if (state.formats.length > 1)
              YaruPopupMenuButton<void>(
                showArrow: false,
                semanticLabel: l10n.appMoreActionsSemanticLabel,
                childPadding: const EdgeInsets.symmetric(horizontal: 2),
                itemBuilder: (_) => [
                  PopupMenuItem<void>(
                    onTap: () =>
                        unawaited(showPackageFormatDialog(context, entry)),
                    child: IntrinsicWidth(
                      child: ListTile(
                        mouseCursor: SystemMouseCursors.click,
                        title: Text(l10n.appDetailsChoosePackageFormatAction),
                      ),
                    ),
                  ),
                ],
                child: const Icon(YaruIcons.view_more),
              ),
          ],
        ],
      ),
    );
  }
}

class _InfoBar extends StatelessWidget {
  const _InfoBar({required this.state});

  final AppDetailsViewState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final active = state.activePackage;
    final release = state.release;
    final size = release.size.valueOrNull;
    final confinement = active.confinement.valueOrNull;
    final version = release.version.valueOrNull ?? '';
    final channel = active.channel;
    final displayedVersion = channel == null || channel == 'latest/stable'
        ? version
        : '$channel $version';

    return Wrap(
      spacing: kPagePadding,
      runSpacing: 32,
      children: [
        ?_ratingsItem(context, l10n),
        if (confinement != null)
          _InfoItem(
            label: Text(l10n.snapPageConfinementLabel),
            value: ConfinementLabel(confinement),
          ),
        _InfoItem(
          label: Text(l10n.snapPageVersionLabel),
          value: Tooltip(
            message: displayedVersion,
            child: Text(
              displayedVersion,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
        ),
        _InfoItem(
          label: Text(
            size?.kind == SizeKind.installed ||
                    (size == null &&
                        release.kind != ReleaseKind.update &&
                        active.installState == InstallState.installed)
                ? l10n.appDetailsInstalledSizeLabel
                : l10n.snapPageDownloadSizeLabel,
          ),
          value: Text(
            size == null ? kMissingValue : context.formatByteSize(size.bytes),
          ),
        ),
      ],
    );
  }

  Widget? _ratingsItem(BuildContext context, AppLocalizations l10n) {
    final isLightTheme = Theme.of(context).brightness == Brightness.light;
    Widget shimmer(Widget child) => Shimmer.fromColors(
      baseColor: isLightTheme ? kShimmerBaseLight : kShimmerBaseDark,
      highlightColor: isLightTheme
          ? kShimmerHighLightLight
          : kShimmerHighLightDark,
      child: ShimmerPlaceholder(child: child),
    );

    return state.app.ratings.mapOrNull(
      loading: (_) => _InfoItem(
        label: shimmer(Text(RatingsBand.insufficientVotes.localize(l10n))),
        value: shimmer(Text(l10n.snapRatingsVotes(0))),
      ),
      value: (field) => _InfoItem(
        label: Text(
          field.value.band.localize(l10n),
          style: TextStyle(
            color: field.value.band.getColor(context),
            fontWeight: FontWeight.w500,
          ),
        ),
        value: Text(l10n.snapRatingsVotes(field.value.totalVotes)),
      ),
    );
  }
}

class _InfoItem extends StatelessWidget {
  const _InfoItem({required this.label, required this.value});

  final Widget label;
  final Widget value;

  @override
  Widget build(BuildContext context) {
    final layout = ResponsiveLayout.of(context);

    return SizedBox(
      width:
          (layout.totalWidth -
              (layout.snapInfoColumnCount - 1) * kPagePadding) /
          layout.snapInfoColumnCount,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          label,
          DefaultTextStyle.merge(
            style: const TextStyle(fontWeight: FontWeight.w500),
            child: value,
          ),
        ],
      ),
    );
  }
}

class _AdditionalInfo extends StatelessWidget {
  const _AdditionalInfo({required this.state});

  final AppDetailsViewState state;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final active = state.activePackage;
    final footer = state.footer;
    final notAvailable = l10n.appDetailsNotAvailable;
    final categories = _categoryLabels(l10n, active.categories);
    final links = footer.links.valueOrNull ?? const {};
    final packageName = state.formats
        .firstWhereOrNull((format) => format.sourceId == active.sourceId)
        ?.packageName;
    final installDate = footer.installDate.valueOrNull;
    final releaseDate = state.release.releaseDate.valueOrNull;

    _InfoItem item(String label, String value) =>
        _InfoItem(label: Text(label), value: Text(value));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          l10n.appDetailsAdditionalInfoLabel,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: kPagePadding),
        Wrap(
          spacing: kPagePadding,
          runSpacing: 32,
          children: [
            item(
              l10n.snapPagePublisherLabel,
              footer.publisher.valueOrNull?.name ?? notAvailable,
            ),
            item(
              l10n.snapPagePublishedLabel,
              releaseDate == null
                  ? l10n.appPublishedUnknown
                  : formatAppDate(releaseDate),
            ),
            item(
              l10n.snapPageLicenseLabel,
              footer.license.valueOrNull ?? l10n.appLicenseUnknown,
            ),
            item(
              l10n.appDetailsCategoryLabel,
              categories.isEmpty ? notAvailable : categories.join(', '),
            ),
            item(
              l10n.appDetailsInstallDateLabel,
              installDate != null
                  ? formatAppDate(installDate)
                  : active.installState == InstallState.installed
                  ? notAvailable
                  : l10n.appDetailsNotInstalled,
            ),
            _InfoItem(
              label: Text(l10n.snapPageLinksLabel),
              value: links.isEmpty
                  ? Text(notAvailable)
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        for (final MapEntry(key: type, value: url)
                            in links.entries)
                          HyperlinkText(
                            text: switch (type) {
                              AppLink.homepage => l10n.appUrlTypeHomepage,
                              AppLink.contact => l10n.appUrlTypeContact(
                                footer.publisher.valueOrNull?.name ?? '',
                              ),
                              AppLink.unknown => l10n.appUrlTypeUnknown,
                            },
                            link: url,
                          ),
                      ],
                    ),
            ),
            item(
              l10n.appDetailsPackageNameLabel,
              packageName == null || packageName.isEmpty
                  ? notAvailable
                  : packageName,
            ),
            item(
              l10n.appDetailsPackageFormatLabel,
              active.format.localize(l10n),
            ),
          ],
        ),
      ],
    );
  }
}
