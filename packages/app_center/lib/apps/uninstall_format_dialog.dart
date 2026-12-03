import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_labels.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_widgets/ubuntu_widgets.dart';
import 'package:yaru/yaru.dart';

/// The choice made in the uninstall format dialog.
enum UninstallSelection { snap, deb, both }

extension UninstallSelectionX on UninstallSelection {
  /// The package format removed by this choice, or null for [both].
  PackageFormat? get format => switch (this) {
    UninstallSelection.snap => PackageFormat.snap,
    UninstallSelection.deb => PackageFormat.deb,
    UninstallSelection.both => null,
  };

  /// Whether this choice removes only [format].
  bool isSingle(PackageFormat other) => format == other;

  /// Whether both installed formats are removed.
  bool get isBoth => this == UninstallSelection.both;

  /// The uninstall action ids of the installed [options] this choice covers.
  List<ActionId> actionIds(List<FormatOption> options) => [
    for (final option in options)
      if (option.action != null && (isBoth || isSingle(option.format)))
        option.action!.id,
  ];
}

/// Asks which package format to uninstall, when the app is installed in more
/// than one. Returns the choice, or null when the dialog is cancelled.
Future<UninstallSelection?> showUninstallFormatDialog(
  BuildContext context,
  AppDetailsEntry entry,
) => showDialog(
  context: context,
  builder: (_) => UninstallFormatDialog(entry: entry),
);

/// Lists the installed package formats and asks which one to uninstall.
class UninstallFormatDialog extends ConsumerStatefulWidget {
  const UninstallFormatDialog({required this.entry, super.key});

  final AppDetailsEntry entry;

  @override
  ConsumerState<UninstallFormatDialog> createState() =>
      _UninstallFormatDialogState();
}

class _UninstallFormatDialogState extends ConsumerState<UninstallFormatDialog> {
  /// Selected option; null before the formats are known.
  UninstallSelection? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(appDetailsModelProvider(widget.entry)).value;
    final appName = state?.app.name.valueOrNull ?? state?.app.appId ?? '';
    // Only installed formats can be uninstalled.
    // Debs are listed before snaps.
    final options = [
      for (final format in state?.formats ?? const <FormatOption>[])
        if (format.installState == InstallState.installed) format,
    ]..sort((a, b) => b.format.index.compareTo(a.format.index));
    final first = options.firstOrNull;
    if (first != null && _selected == null) {
      _selected = switch (first.format) {
        PackageFormat.snap => UninstallSelection.snap,
        PackageFormat.deb => UninstallSelection.deb,
      };
    }

    final chosen = _selected;
    // The choice is blocked when its format cannot be removed, or when the
    // Both choice covers a format that cannot be removed.
    final blocked = switch (chosen) {
      final selected? when selected.isBoth => options.any(
        (option) => option.action?.enabled != true,
      ),
      final selected? =>
        options
                .firstWhere((option) => option.format == selected.format)
                .action
                ?.enabled !=
            true,
      null => true,
    };

    final theme = Theme.of(context);

    return SimpleDialog(
      contentPadding: kDialogContentPadding,
      titlePadding: EdgeInsets.zero,
      title: YaruDialogTitleBar(title: Text(l10n.snapActionRemoveLabel)),
      children: [
        ConstrainedBox(
          constraints: const BoxConstraints(
            minWidth: kMaxDialogWidth,
            maxWidth: kMaxDialogWidth,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (options.length > 1)
                Text(
                  l10n.appDetailsUninstallChooseMessage(
                    appName,
                    options.first.format.localize(l10n),
                    options.last.format.localize(l10n),
                  ),
                ),
              const SizedBox(height: kSpacing),
              if (options.isEmpty)
                const Center(child: YaruCircularProgressIndicator())
              else
                _FormatsRadioGroup(
                  options: options,
                  selected: chosen,
                  appName: appName,
                  onSelected: (selection) =>
                      setState(() => _selected = selection),
                ),
              const SizedBox(height: kSpacingSmall),
              Text(
                l10n.appDetailsUninstallDataNote,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.hintColor,
                ),
              ),
              // Snap and deb removals are authorized separately.
              if (chosen == UninstallSelection.both)
                Text(
                  l10n.appDetailsUninstallBothAuthNote,
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.hintColor,
                  ),
                ),
              const SizedBox(height: kPagePadding),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(l10n.snapActionCancelLabel),
                  ),
                  const SizedBox(width: kSpacingSmall),
                  PushButton.elevated(
                    onPressed: blocked
                        ? null
                        : () => Navigator.of(context).pop(chosen),
                    child: Text(l10n.snapActionRemoveLabel),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _FormatsRadioGroup extends StatelessWidget {
  const _FormatsRadioGroup({
    required this.options,
    required this.selected,
    required this.appName,
    required this.onSelected,
  });

  final List<FormatOption> options;
  final UninstallSelection? selected;
  final String appName;
  final ValueChanged<UninstallSelection> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    UninstallSelection selectionOf(FormatOption option) =>
        switch (option.format) {
          PackageFormat.snap => UninstallSelection.snap,
          PackageFormat.deb => UninstallSelection.deb,
        };

    return RadioGroup<UninstallSelection>(
      groupValue: selected,
      onChanged: (selection) {
        if (selection != null) onSelected(selection);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: kSpacingSmall,
        children: [
          for (final option in options)
            _OptionCard(
              value: selectionOf(option),
              selected: selected,
              title: option.format.localize(l10n),
              subtitle: _optionDescription(context, l10n, option),
            ),
          _OptionCard(
            value: UninstallSelection.both,
            selected: selected,
            title: l10n.appDetailsUninstallBothLabel,
            subtitle: l10n.appDetailsUninstallBothDescription(appName),
          ),
        ],
      ),
    );
  }
}

/// A bordered radio option; the border takes the accent color when selected.
class _OptionCard extends StatelessWidget {
  const _OptionCard({
    required this.value,
    required this.selected,
    required this.title,
    required this.subtitle,
  });

  final UninstallSelection value;
  final UninstallSelection? selected;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isSelected = value == selected;

    return YaruBorderContainer(
      borderRadius: BorderRadius.circular(8),
      border: Border.all(
        color: isSelected ? theme.colorScheme.primary : theme.dividerColor,
      ),
      child: RadioListTile<UninstallSelection>(
        value: value,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        contentPadding: const EdgeInsets.symmetric(horizontal: kSpacingSmall),
        dense: true,
        title: Text(
          title,
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
        subtitle: Text(
          subtitle,
          style: theme.textTheme.bodySmall?.copyWith(color: theme.hintColor),
        ),
      ),
    );
  }
}

String _optionDescription(
  BuildContext context,
  AppLocalizations l10n,
  FormatOption option,
) {
  final version = option.version.valueOrNull;
  final size = option.size.valueOrNull;
  if (version == null) return kMissingValue;
  if (size == null) return l10n.appDetailsUninstallVersionLabel(version);
  return l10n.appDetailsUninstallVersionAndSize(
    version,
    context.formatByteSize(size.bytes),
  );
}
