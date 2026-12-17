import 'dart:math' as math;

import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

class CategoryCard extends StatelessWidget {
  const CategoryCard({required this.category, required this.onTap, super.key});

  final SnapCategoryEnum category;
  final VoidCallback onTap;

  static const _baseGridExtent = 112.0;
  static const _textGap = kMargin;
  static const _titleLines = 1;
  static const _descriptionLines = 2;

  static double gridExtent(BuildContext context) {
    final scale = MediaQuery.textScalerOf(context).scale(1);
    return _baseGridExtent * math.max(1.0, scale);
  }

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
                Icon(category.icon(true), size: 2 * kYaruIconSize),
                const SizedBox(width: kCardSpacing),
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        style: theme.textTheme.titleMedium,
                        maxLines: _titleLines,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: _textGap),
                      Text(
                        description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.hintColor,
                        ),
                        maxLines: _descriptionLines,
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
