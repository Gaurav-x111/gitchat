// apps/client/lib/features/profile/widgets/github_contribution_card.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/theme/app_theme.dart';
import '../../di/providers.dart';

class GitHubContributionCard extends ConsumerWidget {
  const GitHubContributionCard({super.key, required this.username});

  final String username;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    final contributions = ref.watch(githubContributionsProvider(username));
    final events = ref.watch(githubEventsProvider(username));

    return Container(
      padding: const EdgeInsets.all(AppSpacing.md),
      decoration: BoxDecoration(
        color: colors.bgSurface,
        borderRadius: BorderRadius.circular(AppSpacing.cardRadius),
        border: Border.all(color: colors.borderSubtle),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.bar_chart, size: 18, color: colors.statusOnline),
              const SizedBox(width: AppSpacing.sm),
              Expanded(
                child: Text(
                  '${contributions.valueOrNull?.total ?? 0} contributions in the last year',
                  style: TextStyle(
                    color: colors.textPrimary,
                    fontWeight: FontWeight.w600,
                    fontSize: 13,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppSpacing.sm,
                  vertical: AppSpacing.xs,
                ),
                decoration: BoxDecoration(
                  color: colors.bgElevated,
                  borderRadius: BorderRadius.circular(AppSpacing.xs),
                  border: Border.all(color: colors.borderSubtle),
                ),
                child: Text(
                  DateTime.now().year.toString(),
                  style: TextStyle(color: colors.textSecondary, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacing.md),
          contributions.when(
            loading: () => const SizedBox(
              height: 100,
              child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ),
            error: (error, _) => Text(
              'Contribution data unavailable',
              style: TextStyle(color: colors.textSecondary, fontSize: 12),
            ),
            data: (data) => _Heatmap(days: data.days, colors: colors),
          ),
          const SizedBox(height: AppSpacing.md),
          _ActivityList(events: events.valueOrNull ?? const [], colors: colors),
        ],
      ),
    );
  }
}

class _Heatmap extends StatelessWidget {
  const _Heatmap({required this.days, required this.colors});

  final List<ContributionDay> days;
  final AppColors colors;

  @override
  Widget build(BuildContext context) {
    final byDate = <String, ContributionDay>{
      for (final day in days)
        '${day.date.year.toString().padLeft(4, '0')}-'
            '${day.date.month.toString().padLeft(2, '0')}-'
            '${day.date.day.toString().padLeft(2, '0')}': day,
    };
    final today = DateTime.now();
    final start = today.subtract(const Duration(days: 364));
    final first = start.subtract(Duration(days: start.weekday % 7));
    final weeks = <List<ContributionDay?>>[];
    for (var week = 0; week < 53; week++) {
      final column = <ContributionDay?>[];
      for (var day = 0; day < 7; day++) {
        final date = first.add(Duration(days: week * 7 + day));
        final key = '${date.year.toString().padLeft(4, '0')}-'
            '${date.month.toString().padLeft(2, '0')}-'
            '${date.day.toString().padLeft(2, '0')}';
        column.add(byDate[key]);
      }
      weeks.add(column);
    }

    final months = <Widget>[];
    var lastMonth = -1;
    for (var week = 0; week < weeks.length; week++) {
      final date = first.add(Duration(days: week * 7));
      if (date.month != lastMonth && date.isBefore(today)) {
        lastMonth = date.month;
        months.add(SizedBox(
          width: 24,
          child: Text(
            _monthLabel(date.month),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.visible,
            style: TextStyle(fontSize: 9, color: colors.textSecondary),
          ),
        ));
      } else {
        months.add(const SizedBox(width: 15));
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Column(
                children: [
                  const SizedBox(height: 15),
                  for (final label in ['', 'Mon', '', 'Wed', '', 'Fri', ''])
                    SizedBox(
                      width: 24,
                      height: 15,
                      child: Text(
                        label,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.visible,
                        style: TextStyle(
                          fontSize: 8,
                          color: colors.textSecondary,
                        ),
                      ),
                    ),
                ],
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: months),
                  Row(
                    children: [
                      for (final week in weeks)
                        Column(
                          children: [
                            for (final day in week)
                              Padding(
                                padding: const EdgeInsets.all(2),
                                child: Tooltip(
                                  message: day == null
                                      ? 'No activity'
                                      : '${day.count} contributions on '
                                          '${day.date.toString().substring(0, 10)}',
                                  child: Container(
                                    width: 11,
                                    height: 11,
                                    decoration: BoxDecoration(
                                      color: _levelColor(day?.level ?? 0),
                                      borderRadius: BorderRadius.circular(2),
                                      border: Border.all(
                                        color: colors.borderSubtle
                                            .withValues(alpha: 0.35),
                                        width: 0.5,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                    ],
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.sm),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            Text('Less', style: TextStyle(fontSize: 9, color: colors.textSecondary)),
            const SizedBox(width: 4),
            for (var level = 0; level <= 4; level++)
              Container(
                width: 10,
                height: 10,
                margin: const EdgeInsets.only(right: 2),
                decoration: BoxDecoration(
                  color: _levelColor(level),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            const SizedBox(width: 4),
            Text('More', style: TextStyle(fontSize: 9, color: colors.textSecondary)),
          ],
        ),
      ],
    );
  }

  Color _levelColor(int level) => switch (level) {
        1 => const Color(0xFF0E4429),
        2 => const Color(0xFF006D32),
        3 => const Color(0xFF26A641),
        4 => const Color(0xFF39D353),
        _ => colors.bgElevated,
      };

  String _monthLabel(int month) => const [
        'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
        'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
      ][month - 1];
}

class _ActivityList extends StatelessWidget {
  const _ActivityList({required this.events, required this.colors});

  final List<GithubEventSummary> events;
  final AppColors colors;

  @override
  Widget build(BuildContext context) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Contribution activity',
            style: TextStyle(
              color: colors.textPrimary,
              fontWeight: FontWeight.w600,
              fontSize: 12,
            ),
          ),
          if (events.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacing.sm),
              child: Text(
                'No public activity yet.',
                style: TextStyle(color: colors.textSecondary, fontSize: 11),
              ),
            ),
          for (final event in events.take(5))
            Padding(
              padding: const EdgeInsets.only(top: AppSpacing.xs),
              child: Row(
                children: [
                  Icon(Icons.commit, size: 12, color: colors.statusOnline),
                  const SizedBox(width: AppSpacing.sm),
                  Expanded(
                    child: Text(
                      event.description,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: colors.textSecondary, fontSize: 11),
                    ),
                  ),
                ],
              ),
            ),
        ],
      );
}
