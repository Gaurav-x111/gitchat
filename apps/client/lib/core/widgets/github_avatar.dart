// apps/client/lib/core/widgets/github_avatar.dart
import 'package:material_ui/material_ui.dart';

import '../utils/github_avatar_url.dart';

/// Avatar that always shows the user's GitHub picture when it is reachable and
/// falls back to their initial (instead of throwing an image decode error).
class GithubAvatar extends StatelessWidget {
  const GithubAvatar({
    super.key,
    required this.username,
    this.url,
    this.radius = 20,
    this.backgroundColor,
  });

  final String username;
  final String? url;
  final double radius;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final clean = username.trim().replaceFirst(RegExp(r'^@'), '');
    final initial = clean.isEmpty
        ? '?'
        : clean.substring(0, 1).toUpperCase();
    final fallback = Center(
      child: Text(
        initial,
        style: TextStyle(
          fontSize: radius * 0.85,
          color: Theme.of(context).textTheme.bodyMedium?.color,
        ),
      ),
    );

    final usernameUrl = githubAvatarUrl(clean, size: radius * 4 > 160
        ? 160
        : (radius * 4).round());
    final primary = (url != null && url!.isNotEmpty) ? url! : usernameUrl;

    final cacheSize = (radius * 4).ceil().clamp(1, 512);
    Widget network(String source, Widget onError) => Image.network(
      source,
      width: radius * 2,
      height: radius * 2,
      fit: BoxFit.cover,
      gaplessPlayback: true,
      // Decode at display size once; cached raster paints in one frame.
      cacheWidth: cacheSize,
      errorBuilder: (context, error, stackTrace) => onError,
    );

    final secondChance = primary == usernameUrl
        ? fallback
        : network(usernameUrl, fallback);

    return CircleAvatar(
      radius: radius,
      backgroundColor: backgroundColor,
      child: ClipOval(child: network(primary, secondChance)),
    );
  }
}
