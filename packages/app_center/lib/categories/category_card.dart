import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

class CategoryCard extends StatelessWidget {
  const CategoryCard({required this.category, required this.onTap, super.key});

  final SnapCategoryEnum category;
  final VoidCallback onTap;

  static double gridExtent(BuildContext context) => 112;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final name = category.localize(l10n);
    final description = category.description(l10n);

    return MergeSemantics(
      child: Semantics(
        button: true,
        label: '$name. $description',
        child: YaruBanner(
          padding: const EdgeInsets.all(kCardSpacing),
          onTap: onTap,
          child: ExcludeSemantics(
            child: Row(
              children: [
                Icon(category.icon(false), size: kIconSize),
                const SizedBox(width: kCardSpacing),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: theme.textTheme.titleMedium,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.hintColor,
                        ),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
