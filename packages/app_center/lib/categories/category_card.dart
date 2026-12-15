import 'dart:math' as math;

import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/snapd/snapd.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

class CategoryCard extends StatefulWidget {
  const CategoryCard({required this.category, required this.onTap, super.key});

  final SnapCategoryEnum category;
  final VoidCallback onTap;

  static const _textGap = 2.0;
  static const _titleLines = 1;
  static const _descriptionLines = 2;

  static double gridExtent(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final textHeight =
        _lineHeight(context, theme.titleMedium) * _titleLines +
        _textGap +
        _lineHeight(context, theme.bodyMedium) * _descriptionLines;
    // Keep room for the unscaled icon, the banner padding and its Card margin.
    return math.max(
      112,
      math.max(kIconSize, textHeight) + 2 * (kCardSpacing + kCardMargin),
    );
  }

  static double _lineHeight(BuildContext context, TextStyle? style) {
    final painter = TextPainter(
      text: TextSpan(style: _effectiveStyle(context, style)),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
    );
    final height = painter.preferredLineHeight.ceilToDouble();
    painter.dispose();
    return height;
  }

  static TextStyle _effectiveStyle(BuildContext context, TextStyle? style) {
    var effectiveStyle = style == null || style.inherit
        ? DefaultTextStyle.of(context).style.merge(style)
        : style;
    if (MediaQuery.boldTextOf(context)) {
      effectiveStyle = effectiveStyle.merge(
        const TextStyle(fontWeight: FontWeight.bold),
      );
    }
    return effectiveStyle;
  }

  @override
  State<CategoryCard> createState() => _CategoryCardState();
}

class _CategoryCardState extends State<CategoryCard> {
  final _tooltipKey = GlobalKey<TooltipState>();

  void _onFocusChange(bool focused) {
    if (focused) {
      _tooltipKey.currentState?.ensureTooltipVisible();
    } else if (_tooltipKey.currentState != null) {
      Tooltip.dismissAllToolTips();
    }
  }

  bool _isTitleTruncated(BuildContext context, String name, double cardWidth) {
    final titleWidth = math.max(
      0.0,
      cardWidth - 2 * (kCardMargin + kCardSpacing) - kIconSize - kCardSpacing,
    );
    final painter = TextPainter(
      text: TextSpan(
        text: name,
        style: CategoryCard._effectiveStyle(
          context,
          Theme.of(context).textTheme.titleMedium,
        ),
      ),
      textDirection: Directionality.of(context),
      textScaler: MediaQuery.textScalerOf(context),
      locale: Localizations.maybeLocaleOf(context),
      maxLines: CategoryCard._titleLines,
      ellipsis: '…',
    )..layout(maxWidth: titleWidth);
    final truncated = painter.didExceedMaxLines;
    painter.dispose();
    return truncated;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final category = widget.category;
    final name = category.localize(l10n);
    final description = category.description(l10n);

    final card = MergeSemantics(
      child: Semantics(
        button: true,
        label: '$name. $description',
        child: YaruBanner(
          padding: const EdgeInsets.all(kCardSpacing),
          onTap: widget.onTap,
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
                        maxLines: CategoryCard._titleLines,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: CategoryCard._textGap),
                      Text(
                        description,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.hintColor,
                        ),
                        maxLines: CategoryCard._descriptionLines,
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

    return LayoutBuilder(
      builder: (context, constraints) {
        if (!_isTitleTruncated(context, name, constraints.maxWidth)) {
          return card;
        }

        return Focus(
          // Observe the banner's existing focus without adding a tab stop.
          canRequestFocus: false,
          includeSemantics: false,
          onFocusChange: _onFocusChange,
          child: Tooltip(
            key: _tooltipKey,
            // The card already exposes the full title. Also silence the
            // overlay's text so it doesn't create a second spoken label.
            richMessage: WidgetSpan(
              child: ExcludeSemantics(child: Text(name)),
            ),
            excludeFromSemantics: true,
            ignorePointer: true,
            triggerMode: TooltipTriggerMode.manual,
            // Anchor to the card edge so the tooltip leaves its description visible.
            verticalOffset: constraints.maxHeight / 2,
            child: card,
          ),
        );
      },
    );
  }
}
