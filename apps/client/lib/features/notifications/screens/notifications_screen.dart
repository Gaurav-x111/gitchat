// apps/client/lib/features/notifications/screens/notifications_screen.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';

class NotificationsScreen extends ConsumerWidget {
  const NotificationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const colors = AppColors.dark;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          Tooltip(
            message: 'Mark all read',
            child: IconButton(
              icon: const Icon(Icons.delete),
              onPressed: () {
                // POST /github/notifications/mark-all-read
              },
            ),
          ),
        ],
      ),
      body: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 600),
          child: Padding(
            padding: const EdgeInsets.all(AppSpacing.lg),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Notifications',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                const SizedBox(height: AppSpacing.lg),
                _filterChips(colors),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _filterChips(AppColors c) => Wrap(
    spacing: AppSpacing.sm,
    runSpacing: AppSpacing.xs,
    children: [
      FilterChip(
        label: const Text('All'),
        selected: true,
        onSelected: (_) {},
        side: BorderSide(color: c.accentBlue),
      ),
      FilterChip(
        label: const Text('Mentions'),
        selected: false,
        onSelected: (_) {},
        side: BorderSide(color: c.accentBlue),
      ),
      FilterChip(
        label: const Text('Pull Requests'),
        selected: false,
        onSelected: (_) {},
        side: BorderSide(color: c.accentBlue),
      ),
      FilterChip(
        label: const Text('CI / Actions'),
        selected: false,
        onSelected: (_) {},
        side: BorderSide(color: c.accentBlue),
      ),
    ],
  );
}