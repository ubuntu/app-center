import 'dart:async';

import 'package:app_center/categories/category_card.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:app_center/store/store_navigator.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

class AllCategoriesPage extends StatelessWidget {
  const AllCategoriesPage({super.key});

  static IconData icon(bool selected) => YaruIcons.unordered_list;
  static String label(BuildContext context) =>
      AppLocalizations.of(context).snapCategoryAll;

  @override
  Widget build(BuildContext context) {
    final categories = SnapCategoryEnum.values.where(
      (category) => !category.hidden,
    );
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: ResponsiveLayoutBuilder(
        builder: (context) {
          final columns = switch (ResponsiveLayout.of(context).type) {
            ResponsiveLayoutType.small => 2,
            ResponsiveLayoutType.medium => 3,
            ResponsiveLayoutType.large => 4,
          };
          final cardExtent = CategoryCard.gridExtent(context);
          final rows = (categories.length / columns).ceil();
          return CustomScrollView(
            // Keep every card in the focus tree, including when tabbing into
            // the directory from the opposite end of the current scroll.
            scrollCacheExtent: ScrollCacheExtent.pixels(
              rows * (cardExtent + kSpacingSmall) + 2 * kPagePadding,
            ),
            slivers: [
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    kPagePadding,
                    kPagePadding,
                    kPagePadding,
                    kPagePadding - kCardMargin,
                  ),
                  child: Semantics(
                    header: true,
                    focused: true,
                    child: Text(
                      label(context),
                      style: Theme.of(context).textTheme.headlineSmall,
                    ),
                  ),
                ),
              ),
              SliverPadding(
                // YaruBanner's Card supplies the last 4 px of the outer gutter.
                padding: const EdgeInsets.fromLTRB(
                  kPagePadding - kCardMargin,
                  0,
                  kPagePadding - kCardMargin,
                  kPagePadding - kCardMargin,
                ),
                sliver: SliverGrid.list(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: cardExtent,
                    mainAxisSpacing: kSpacingSmall,
                    crossAxisSpacing: kSpacingSmall,
                  ),
                  children: [
                    for (final category in categories)
                      _DirectoryCard(
                        category: category,
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _DirectoryCard extends StatelessWidget {
  const _DirectoryCard({required this.category});

  final SnapCategoryEnum category;

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      includeSemantics: false,
      onFocusChange: (focused) {
        if (!focused || !context.mounted) return;
        // Native traversal checks only the edge in the direction of travel.
        // When focus enters a scrolled grid, the target can lie at either edge.
        for (final edge in [
          ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
          ScrollPositionAlignmentPolicy.keepVisibleAtStart,
        ]) {
          unawaited(Scrollable.ensureVisible(context, alignmentPolicy: edge));
        }
      },
      child: CategoryCard(
        category: category,
        onTap: () => StoreNavigator.pushSearch(
          context,
          category: category.categoryName,
        ),
      ),
    );
  }
}
