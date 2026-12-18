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
    const minColumns = 2;
    final maxRows = (categories.length / minColumns).ceil();
    final cardExtent = CategoryCard.gridExtent(context);
    return FocusTraversalGroup(
      policy: ReadingOrderTraversalPolicy(),
      child: ResponsiveLayoutScrollView(
        // Cache the tallest layout so Tab and Shift+Tab can enter at either end.
        scrollCacheExtent: ScrollCacheExtent.pixels(
          maxRows * (cardExtent + kSpacingSmall),
        ),
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: kPagePadding),
              child: Semantics(
                header: true,
                child: Text(
                  label(context),
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.only(bottom: kPagePadding),
            sliver: Builder(
              builder: (context) {
                final columns = switch (ResponsiveLayout.of(context).type) {
                  ResponsiveLayoutType.small => minColumns,
                  ResponsiveLayoutType.medium => 3,
                  ResponsiveLayoutType.large => 4,
                };
                return SliverGrid.list(
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: columns,
                    mainAxisExtent: cardExtent,
                    mainAxisSpacing: kSpacingSmall,
                    crossAxisSpacing: kSpacingSmall,
                  ),
                  children: [
                    for (final category in categories)
                      _FocusableCategoryCard(category: category),
                  ],
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _FocusableCategoryCard extends StatelessWidget {
  const _FocusableCategoryCard({required this.category});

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
