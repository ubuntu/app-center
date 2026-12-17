import 'package:app_center/layout.dart';
import 'package:material_ui/material_ui.dart';
import 'package:yaru/yaru.dart';

/// Shared card surface for apps and categories.
class IconBanner extends StatelessWidget {
  const IconBanner({
    required this.label,
    required this.icon,
    required this.child,
    super.key,
    this.onTap,
    this.compact = false,
  });

  final String label;
  final Widget icon;
  final Widget child;
  final VoidCallback? onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    return MergeSemantics(
      child: Semantics(
        button: true,
        label: label,
        child: YaruBanner(
          padding: const EdgeInsets.all(kCardSpacing),
          onTap: onTap,
          child: Flex(
            direction: compact ? Axis.vertical : Axis.horizontal,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              icon,
              const SizedBox(width: kCardSpacing, height: kCardSpacing),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}
