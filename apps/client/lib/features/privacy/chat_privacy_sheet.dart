// Per-chat overrides for privacy toggles (global + per-chat). Persisted
// locally through PrivacyPreferencesController; never sent to the server.
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../di/feature_providers.dart';
import 'privacy_preferences.dart';

Future<void> showChatPrivacyOverridesSheet(
  BuildContext context,
  WidgetRef ref, {
  required String chatKey,
  required String title,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (_) => ChatPrivacyOverridesSheet(
      chatKey: chatKey,
      title: title,
    ),
  );
}

class ChatPrivacyOverridesSheet extends ConsumerWidget {
  const ChatPrivacyOverridesSheet({
    super.key,
    required this.chatKey,
    required this.title,
  });

  final String chatKey;
  final String title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final privacy = ref.watch(privacyPreferencesProvider);
    final controller = ref.read(privacyPreferencesProvider.notifier);
    final normalized = PrivacyPreferences.normalizeKey(chatKey);
    final override =
        privacy.overrides[normalized] ?? const ChatPrivacyOverride();
    final colors = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFFE6EDF3)
        : const Color(0xFF1F2328);
    final muted = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF8B949E)
        : const Color(0xFF57606A);
    final bg = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xFF1E2530)
        : const Color(0xFFF6F8FA);

    Widget tri(
      String prefix,
      bool? current,
      ValueChanged<bool?> onChanged,
    ) {
      Widget chip(String key, bool? value, String label) => Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              key: Key('$prefix-$key'),
              label: Text(label),
              selected: current == value,
              onSelected: (_) => onChanged(value),
            ),
          );
      return Wrap(
        spacing: 0,
        runSpacing: 6,
        children: [
          chip('global', null, 'Use global'),
          chip('on', true, 'On'),
          chip('off', false, 'Off'),
        ],
      );
    }

    return SafeArea(
      key: const Key('chat-privacy-sheet'),
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Privacy for \$title',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: colors,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              'Applies only to this conversation. Disabling read receipts '
              'only stops sending yours — others may still send theirs.',
              style: TextStyle(fontSize: 12, color: muted),
            ),
            const SizedBox(height: 14),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Send read receipts',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Global: ${privacy.sendReadReceipts ? 'on' : 'off'} · '
                    '',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                  const SizedBox(height: 8),
                  tri(
                    'chat-privacy-read',
                    override.sendReadReceipts,
                    (v) => controller
                        .setChatReadReceiptsOverride(chatKey, v),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    'Send typing indicators',
                    style: TextStyle(
                      fontWeight: FontWeight.w600,
                      color: colors,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    'Global: ${privacy.sendTypingIndicators ? 'on' : 'off'} · '
                    '$kTypingIndicatorsHonestNote',
                    style: TextStyle(fontSize: 11, color: muted),
                  ),
                  const SizedBox(height: 8),
                  tri(
                    'chat-privacy-typing',
                    override.sendTypingIndicators,
                    (v) => controller.setChatTypingOverride(chatKey, v),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
