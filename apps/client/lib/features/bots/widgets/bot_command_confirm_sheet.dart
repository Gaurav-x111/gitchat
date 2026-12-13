// Confirmation bottom sheet for destructive/irreversible bot commands.
// Shown before merge / squash_merge / close / recreate / ignore_* /
// request_changes. Non-destructive commands never reach this sheet.
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';

const Set<String> kDestructiveBotCommands = <String>{
  'merge',
  'squash_merge',
  'close',
  'recreate',
  'ignore_major',
  'ignore_minor',
  'ignore_dependency',
  'request_changes',
};

class BotCommandConfirmResult {
  const BotCommandConfirmResult({this.body});

  final String? body;
}

String botCommandTitle(String command) => switch (command) {
      'merge' => 'Merge pull request',
      'squash_merge' => 'Squash & merge pull request',
      'close' => 'Close pull request',
      'recreate' => 'Recreate Dependabot PR',
      'ignore_major' => 'Ignore major version',
      'ignore_minor' => 'Ignore minor version',
      'ignore_dependency' => 'Ignore dependency',
      'request_changes' => 'Request changes',
      _ => 'Confirm action',
    };

String botCommandConsequence(String command, String target) => switch (command) {
      'merge' =>
        'This merges $target into its base branch on GitHub. '
            'The pull request will be marked merged.',
      'squash_merge' =>
        'This squash-merges $target into its base branch on GitHub as a '
            'single commit. The pull request will be marked merged.',
      'close' =>
        'This closes $target on GitHub without merging it. '
            'It can be reopened later.',
      'recreate' =>
        'Dependabot will close and recreate $target against the latest '
            'base branch.',
      'ignore_major' =>
        'Dependabot will ignore future major-version updates for the '
            'dependency in $target.',
      'ignore_minor' =>
        'Dependabot will ignore future minor-version updates for the '
            'dependency in $target.',
      'ignore_dependency' =>
        'Dependabot will stop opening pull requests for this dependency '
        'in this repository.',
      'request_changes' =>
        'Your feedback will be posted as a review requesting changes '
        'on $target.',
      _ => 'This action will be executed on GitHub for $target.',
    };

Future<BotCommandConfirmResult?> showBotCommandConfirmSheet(
  BuildContext context, {
  required AppColors colors,
  required String command,
  required String repoFullName,
  int? targetNumber,
}) {
  final target = targetNumber != null
      ? '$repoFullName #$targetNumber'
      : repoFullName;
  return showModalBottomSheet<BotCommandConfirmResult>(
    context: context,
    isScrollControlled: true,
    backgroundColor: colors.bgSurface,
    builder: (sheetContext) => _BotCommandConfirmSheet(
      colors: colors,
      command: command,
      target: target,
    ),
  );
}

class _BotCommandConfirmSheet extends StatefulWidget {
  const _BotCommandConfirmSheet({
    required this.colors,
    required this.command,
    required this.target,
  });

  final AppColors colors;
  final String command;
  final String target;

  @override
  State<_BotCommandConfirmSheet> createState() => _BotCommandConfirmSheetState();
}

class _BotCommandConfirmSheetState extends State<_BotCommandConfirmSheet> {
  final _bodyController = TextEditingController();
  bool _bodyTouched = false;

  bool get _needsBody => widget.command == 'request_changes';
  bool get _canConfirm =>
      !_needsBody || _bodyController.text.trim().isNotEmpty;

  @override
  void dispose() {
    _bodyController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colors = widget.colors;
    final title = botCommandTitle(widget.command);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(
            child: Container(
              width: 40,
              height: 4,
              decoration: BoxDecoration(
                color: colors.borderSubtle,
                borderRadius: BorderRadius.circular(999),
              ),
            ),
          ),
          const SizedBox(height: AppSpacing.lg),
          Row(
            children: [
              Icon(Icons.warning_amber_outlined, color: colors.dangerRed),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  title,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: colors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.sm),
          Text(
            widget.target,
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: colors.textSecondary,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          Text(
            botCommandConsequence(widget.command, widget.target),
            style: TextStyle(fontSize: 13, color: colors.textSecondary),
          ),
          if (_needsBody) ...[
            const SizedBox(height: AppSpacing.md),
            TextField(
              controller: _bodyController,
              autofocus: true,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(
                labelText: 'Review feedback (required)',
                hintText: 'What needs to change?',
              ),
              onChanged: (_) {
                if (!_bodyTouched) {
                  setState(() => _bodyTouched = true);
                } else {
                  setState(() {});
                }
              },
            ),
            if (_bodyTouched && !_canConfirm) ...[
              const SizedBox(height: AppSpacing.xs),
              Text(
                'Feedback is required to request changes.',
                style: TextStyle(fontSize: 12, color: colors.dangerRed),
              ),
            ],
          ],
          const SizedBox(height: AppSpacing.xl),
          Row(
            children: [
              Expanded(
                child: Semantics(
                  button: true,
                  label: 'Cancel',
                  child: OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      foregroundColor: colors.textPrimary,
                      side: BorderSide(color: colors.borderSubtle),
                    ),
                    child: const Text('Cancel'),
                  ),
                ),
              ),
              const SizedBox(width: AppSpacing.md),
              Expanded(
                child: Semantics(
                  button: true,
                  enabled: _canConfirm,
                  label: 'Confirm $title',
                  child: FilledButton(
                    onPressed: _canConfirm
                        ? () => Navigator.of(context).pop(
                              BotCommandConfirmResult(
                                body: _needsBody
                                    ? _bodyController.text.trim()
                                    : null,
                              ),
                            )
                        : null,
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                      backgroundColor: colors.dangerRed,
                      foregroundColor: Colors.white,
                    ),
                    child: const Text('Confirm'),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
