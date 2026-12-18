import 'package:app_center/apps/app_details_entry.dart';
import 'package:app_center/apps/app_details_labels.dart';
import 'package:app_center/apps/app_details_model.dart';
import 'package:app_center/apps/app_details_state.dart';
import 'package:app_center/l10n.dart';
import 'package:app_center/layout.dart';
import 'package:app_center/widgets/channel_dropdown.dart';
import 'package:collection/collection.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ubuntu_widgets/ubuntu_widgets.dart';
import 'package:yaru/yaru.dart';

Future<void> showSnapChannelSwitchDialog(
  BuildContext context,
  AppDetailsEntry entry,
) => showDialog(
  context: context,
  builder: (_) => SnapChannelSwitchDialog(entry: entry),
);

/// Picks a channel for the active snap, installing it or switching channel.
class SnapChannelSwitchDialog extends ConsumerStatefulWidget {
  const SnapChannelSwitchDialog({required this.entry, super.key});

  final AppDetailsEntry entry;

  @override
  ConsumerState<SnapChannelSwitchDialog> createState() =>
      _ChannelSwitchDialogState();
}

class _ChannelSwitchDialogState extends ConsumerState<SnapChannelSwitchDialog> {
  String? _selected;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final state = ref.watch(appDetailsModelProvider(widget.entry)).value;
    final appName = state?.app.name.valueOrNull ?? state?.app.appId ?? '';
    final group = state?.targets.firstWhereOrNull(
      (group) => group.sourceId == state.activePackage.sourceId,
    );
    final options = group?.options ?? const <TargetOption>[];
    // The installed channel when the snap is already installed, otherwise the
    // displayed one, so the dialog opens on what the page currently shows.
    final selected =
        _selected ??
        state?.activePackage.installedChannel ??
        state?.activePackage.channel ??
        (options.isNotEmpty ? options.first.label : null);
    final option = options.firstWhereOrNull(
      (option) => option.label == selected,
    );
    // The installed option's action would uninstall, so picking the current
    // channel is not a valid switch.
    final actionId = option?.action;
    final blocked =
        actionId == null ||
        !actionId.enabled ||
        actionId.kind == ActionKind.uninstall;
    final installed =
        state?.activePackage.installState == InstallState.installed;

    void run() {
      if (actionId == null) return;
      final model = ref.read(appDetailsModelProvider(widget.entry).notifier);
      Navigator.of(context).pop();
      model.execute(actionId.id);
    }

    return SimpleDialog(
      contentPadding: kDialogContentPadding,
      titlePadding: EdgeInsets.zero,
      title: YaruDialogTitleBar(
        title: Text(l10n.snapActionSwitchChannelTitle(appName)),
      ),
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (options.isEmpty)
              const Center(child: YaruCircularProgressIndicator())
            else ...[
              Text(
                l10n.snapPageChannelLabel,
                style: Theme.of(context).textTheme.labelLarge,
              ),
              const SizedBox(height: kSpacingSmall),
              ChannelDropdown(
                channels: [for (final option in options) option.label],
                selected: selected,
                label: selected ?? kMissingValue,
                onSelected: (value) => setState(() => _selected = value),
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
                    onPressed: blocked ? null : run,
                    child: Text(
                      installed
                          ? l10n.snapActionSwitchChannelLabel
                          : l10n.snapActionInstallLabel,
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ],
    );
  }
}
