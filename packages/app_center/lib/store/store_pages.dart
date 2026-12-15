import 'dart:math' as math;

import 'package:app_center/about/about.dart';
import 'package:app_center/addons/addons.dart';
import 'package:app_center/categories/categories.dart';
import 'package:app_center/explore/explore.dart';
import 'package:app_center/games/games.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/manage/local_deb_updates_model.dart';
import 'package:app_center/manage/manage.dart';
import 'package:app_center/manage/snap_updates_model.dart';
import 'package:app_center/search/search.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:yaru/yaru.dart';

part 'store_pages.g.dart';

class _NavigationTile extends StatelessWidget {
  const _NavigationTile({
    required this.title,
    this.leading,
    this.trailing,
  });

  final Widget? leading;
  final Widget? title;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final listTileTheme = theme.listTileTheme;
    final scope = YaruMasterTileScope.maybeOf(context);
    final isSelected = scope?.selected ?? false;

    final backgroundColor = isSelected
        ? listTileTheme.selectedTileColor
        : listTileTheme.tileColor;

    return YaruMasterTile(
      title: title,
      decoration: BoxDecoration(
        border: BoxBorder.all(color: Colors.transparent, width: 2),
        borderRadius: const BorderRadius.all(
          Radius.circular(kYaruButtonRadius),
        ),
        color: backgroundColor,
      ),
      focusDecoration: BoxDecoration(
        border: BoxBorder.all(color: theme.primaryColor, width: 2),
        borderRadius: const BorderRadius.all(
          Radius.circular(kYaruButtonRadius),
        ),
        color: backgroundColor ?? theme.cardColor,
      ),
      leading: leading,
      trailing: trailing,
      selected: isSelected,
    );
  }
}

class _NavigationDivider extends StatelessWidget {
  const _NavigationDivider();

  @override
  Widget build(BuildContext context) {
    final theme = YaruMasterDetailTheme.of(context);
    final listPadding = theme.listPadding ?? EdgeInsets.zero;
    final direction = Directionality.of(context);
    final insets = listPadding.resolve(direction);
    // This is a standalone entry, so it inherits the list insets and spacing
    // between entries, but none of YaruMasterTile's own padding or interaction.
    final verticalInset = math.max(0.0, 8.0 - (theme.tileSpacing ?? 0));
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsets.only(
          left: math.max(0, 16 - insets.left),
          right: math.max(0, 16 - insets.right),
        ),
        child: Divider(
          thickness: 1,
          height: 1.0 + 2 * verticalInset,
          indent: 0,
          endIndent: 0,
        ),
      ),
    );
  }
}

final displayedCategories = [
  SnapCategoryEnum.featured,
  SnapCategoryEnum.productivity,
  SnapCategoryEnum.development,
];

typedef StorePage = ({
  Widget Function(BuildContext context, bool selected) tileBuilder,
  Widget Function(BuildContext context, YaruWindowTitleBar title) pageBuilder,
});

/// Builds the list of top-level navigation tabs.
List<StorePage> buildStorePages() => [
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(ExplorePage.icon(selected)),
      title: Text(ExplorePage.label(context)),
    ),
    pageBuilder: (_, title) => YaruDetailPage(
      appBar: title,
      body: const ExplorePage(),
    ),
  ),
  for (final category in displayedCategories)
    (
      tileBuilder: (context, selected) => _NavigationTile(
        leading: Icon(category.icon(selected)),
        title: Text(category.localize(AppLocalizations.of(context))),
      ),
      pageBuilder: (_, title) => YaruDetailPage(
        appBar: title,
        body: SearchPage(category: category.categoryName),
      ),
    ),
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(GamesPage.icon(selected)),
      title: Text(GamesPage.label(context)),
    ),
    pageBuilder: (_, title) => YaruDetailPage(
      appBar: title,
      body: const GamesPage(),
    ),
  ),
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(AllCategoriesPage.icon(selected)),
      title: Text(AllCategoriesPage.label(context)),
    ),
    pageBuilder: (_, title) => YaruDetailPage(
      appBar: title,
      body: const AllCategoriesPage(),
    ),
  ),
  (
    tileBuilder: (context, selected) => const Spacer(),
    pageBuilder: (_, title) => const SizedBox.shrink(),
  ),
  (
    tileBuilder: (context, selected) => const _NavigationDivider(),
    pageBuilder: (_, title) => const SizedBox.shrink(),
  ),
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(ManagePage.icon(selected)),
      title: Text(ManagePage.label(context)),
      trailing: Consumer(
        builder: (context, ref, child) {
          final snapUpdates = ref.watch(snapUpdatesModelProvider);
          final debUpdates = ref.watch(localDebUpdatesModelProvider);

          final snapCount = snapUpdates.value?.length ?? 0;
          final debCount = debUpdates.value?.length ?? 0;
          final totalCount = snapCount + debCount;

          return totalCount > 0
              ? Badge(label: Text('$totalCount'))
              : const SizedBox.shrink();
        },
      ),
    ),
    pageBuilder: (_, title) => YaruDetailPage(
      appBar: title,
      body: const ManagePage(),
    ),
  ),
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(AddonsPage.icon(selected)),
      title: Text(AddonsPage.label(context)),
    ),
    pageBuilder: (context, _) => YaruDetailPage(
      appBar: YaruWindowTitleBar(
        title: Text(AddonsPage.label(context)),
        border: BorderSide.none,
      ),
      body: const AddonsPage(),
    ),
  ),
  (
    tileBuilder: (context, selected) => _NavigationTile(
      leading: Icon(AboutPage.icon(selected)),
      title: Text(AboutPage.label(context)),
    ),
    pageBuilder: (_, title) => YaruDetailPage(
      appBar: title,
      body: const AboutPage(),
    ),
  ),
];

@riverpod
List<StorePage> storePages(Ref ref) => buildStorePages();
