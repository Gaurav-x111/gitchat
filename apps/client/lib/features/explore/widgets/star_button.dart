// GitHub-style ☆ STAR toggle for a repository full name (owner/repo).
// State comes from repoStarredProvider (Worker GET .../starred) and
// toggles through the Worker star/unstar endpoints.
import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_theme.dart';
import '../state/github_activity_providers.dart';

class StarButton extends ConsumerStatefulWidget {
  const StarButton({super.key, required this.fullName, this.compact = false});

  final String fullName;
  final bool compact;

  @override
  ConsumerState<StarButton> createState() => _StarButtonState();
}

class _StarButtonState extends ConsumerState<StarButton> {
  bool _toggling = false;

  Future<void> _toggle(bool currentlyStarred) async {
    if (_toggling) return;
    setState(() => _toggling = true);
    try {
      await toggleRepoStar(
        ref,
        widget.fullName,
        currentlyStarred: currentlyStarred,
      );
    } on Object catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not update star: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _toggling = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final starred =
        ref.watch(repoStarredProvider(widget.fullName)).valueOrNull ?? false;
    final colors = Theme.of(context).brightness == Brightness.dark
        ? AppColors.dark
        : AppColors.light;
    return OutlinedButton.icon(
      onPressed: _toggling ? null : () => unawaited(_toggle(starred)),
      icon: Icon(
        starred ? Icons.star : Icons.star_border,
        size: widget.compact ? 14 : 16,
        color: starred ? Colors.amber : colors.textSecondary,
      ),
      label: Text(starred ? 'STARRED' : 'STAR'),
      style: OutlinedButton.styleFrom(
        foregroundColor: starred ? Colors.amber : colors.textSecondary,
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}
