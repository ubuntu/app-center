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
    final painter = _textPainter(context, style);
    final height = painter.preferredLineHeight.ceilToDouble();
    painter.dispose();
    return height;
  }

  static TextPainter _textPainter(
    BuildContext context,
    TextStyle? style, {
    String? text,
    int? maxLines,
    String? ellipsis,
  }) => TextPainter(
    text: TextSpan(text: text, style: _effectiveStyle(context, style)),
    textDirection: Directionality.of(context),
    textScaler: MediaQuery.textScalerOf(context),
    locale: Localizations.maybeLocaleOf(context),
    maxLines: maxLines,
    ellipsis: ellipsis,
  );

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
  final _cardKey = GlobalKey();

  void _onFocusChange(bool focused) {
    if (focused) {
      // Let the previously focused card finish dismissing its tooltip first.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final cardContext = _cardKey.currentContext;
        if (cardContext != null && Focus.of(cardContext).hasFocus) {
          _tooltipKey.currentState?.ensureTooltipVisible();
        }
      });
    } else if (_tooltipKey.currentState != null) {
      Tooltip.dismissAllToolTips();
    }
  }

  bool _isTitleTruncated(BuildContext context, String name, double cardWidth) {
    final titleWidth = math.max(
      0.0,
      cardWidth - 2 * (kCardMargin + kCardSpacing) - kIconSize - kCardSpacing,
    );
    final painter = CategoryCard._textPainter(
      context,
      Theme.of(context).textTheme.titleMedium,
      text: name,
      maxLines: CategoryCard._titleLines,
      ellipsis: '…',
    )..layout(maxWidth: titleWidth);
    final truncated = painter.didExceedMaxLines;
    painter.dispose();
    return truncated;
  }

  static Offset _positionTooltip(TooltipPositionContext context) {
    // Anchor at the top edge. If there isn't room above, Flutter can place
    // the tooltip over the title area instead of over the next row.
    final cardTop = context.target.dy - context.targetSize.height / 2;
    final position = positionDependentBox(
      size: context.overlaySize,
      childSize: context.tooltipSize,
      target: Offset(context.target.dx, cardTop),
      preferBelow: false,
    );
    return Offset(
      position.dx,
      math.min(
        position.dy,
        cardTop + context.targetSize.height - context.tooltipSize.height,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final theme = Theme.of(context);
    final category = widget.category;
    final name = category.localize(l10n);
    final description = category.description(l10n);

    final card = MergeSemantics(
      // Tooltip inserts its own wrappers only for a non-empty message.
      // Preserve the banner (and its focus node) when those wrappers change.
      key: _cardKey,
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
        final truncated = _isTitleTruncated(
          context,
          name,
          constraints.maxWidth,
        );
        return Focus(
          // Observe the banner's existing focus without adding a tab stop.
          canRequestFocus: false,
          includeSemantics: false,
          onFocusChange: truncated ? _onFocusChange : null,
          child: Tooltip(
            key: _tooltipKey,
            // The card already exposes the full title. Also silence the
            // overlay's text so it doesn't create a second spoken label.
            richMessage: truncated
                ? WidgetSpan(
                    // The surrounding tooltip paragraph scales its WidgetSpan.
                    child: ExcludeSemantics(
                      child: Text(name, textScaler: TextScaler.noScaling),
                    ),
                  )
                : const TextSpan(),
            excludeFromSemantics: true,
            ignorePointer: true,
            triggerMode: TooltipTriggerMode.manual,
            positionDelegate: _positionTooltip,
            child: card,
          ),
        );
      },
    );
  }
}
