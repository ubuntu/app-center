import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_labels.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/mapping/package_source_descriptor.dart';
import 'package:collection/collection.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_widgets/ubuntu_widgets.dart';
import 'package:yaru/yaru.dart';

/// The order the formats are listed in: debs before snaps.
const _listingOrder = [PackageFormat.deb, PackageFormat.snap];

/// The uninstall action ids of the installed [options] among [formats].
List<ActionId> uninstallActionIds(
  List<FormatOption> options,
  Set<PackageFormat> formats,
) => [
  for (final option in options)
    if (option.installState == InstallState.installed &&
        option.action != null &&
        formats.contains(option.format))
      option.action!.id,
];

/// Asks which package format to uninstall, when the app is installed in more
/// than one. Returns the formats to uninstall, or null when the dialog is
/// cancelled.
Future<Set<PackageFormat>?> showUninstallFormatDialog(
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
  /// Formats picked by the user; null while the default applies.
  Set<PackageFormat>? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(appDetailsModelProvider(widget.entry)).value;
    final appName = state?.app.name.valueOrNull ?? state?.app.appId ?? '';
    // Only installed formats can be uninstalled.
    final options =
        [
          for (final format in state?.formats ?? const <FormatOption>[])
            if (format.installState == InstallState.installed) format,
        ]..sort(
          (a, b) => _listingOrder
              .indexOf(a.format)
              .compareTo(_listingOrder.indexOf(b.format)),
        );
    final installed = {for (final option in options) option.format};
    // Removing every installed format is the default choice. It is resolved
    // here rather than stored, so it covers formats that are still loading.
    // A picked format may stop being installed while the dialog is open.
    final chosen = options.isEmpty
        ? null
        : _selected?.intersection(installed) ?? installed;
    // The choice is blocked when it is empty or covers a format that cannot
    // be removed.
    final blocked =
        chosen == null ||
        chosen.isEmpty ||
        options.any(
          (option) =>
              chosen.contains(option.format) && option.action?.enabled != true,
        );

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
                  onSelected: (formats) => setState(() => _selected = formats),
                ),
              const SizedBox(height: kSpacingSmall),
              Text(
                l10n.appDetailsUninstallDataNote,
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
  final Set<PackageFormat>? selected;
  final String appName;
  final ValueChanged<Set<PackageFormat>> onSelected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);

    // Radio values are compared by identity, so the choices are created once
    // per build and the selection is resolved to one of them.
    final choices = [
      for (final option in options) {option.format},
      {for (final option in options) option.format},
    ];
    final groupValue = choices.firstWhereOrNull(
      (choice) => selected != null && setEquals(choice, selected),
    );

    return RadioGroup<Set<PackageFormat>>(
      groupValue: groupValue,
      onChanged: (formats) {
        if (formats != null) onSelected(formats);
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: kSpacingSmall,
        children: [
          for (final (index, option) in options.indexed)
            _OptionCard(
              value: choices[index],
              selected: groupValue,
              title: option.format.localize(l10n),
              subtitle: _optionDescription(context, l10n, option),
            ),
          _OptionCard(
            value: choices.last,
            selected: groupValue,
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

  final Set<PackageFormat> value;
  final Set<PackageFormat>? selected;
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
      child: RadioListTile<Set<PackageFormat>>(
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
