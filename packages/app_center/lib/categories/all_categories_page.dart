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
    return ResponsiveLayoutScrollView(
      centerContent: false,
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
          sliver: Builder(
            builder: (context) => SliverGrid.list(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: switch (ResponsiveLayout.of(context).type) {
                  ResponsiveLayoutType.small => 2,
                  ResponsiveLayoutType.medium => 3,
                  ResponsiveLayoutType.large => 4,
                },
                mainAxisExtent: CategoryCard.gridExtent(context),
                mainAxisSpacing: kSpacingSmall,
                crossAxisSpacing: kSpacingSmall,
              ),
              children: [
                for (final category in categories)
                  CategoryCard(
                    category: category,
                    onTap: () => StoreNavigator.pushSearch(
                      context,
                      category: category.categoryName,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
