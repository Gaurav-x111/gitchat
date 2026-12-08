// apps/client/lib/core/utils/github_avatar_url.dart

/// GitHub's username-based avatar endpoint. It redirects to the canonical
/// avatars.githubusercontent.com URL that requires a numeric user id.
String githubAvatarUrl(String username, {int size = 80}) {
  final clean = username.trim().replaceFirst(RegExp(r'^@'), '');
  if (clean.isEmpty) return '';
  return 'https://github.com/${Uri.encodeComponent(clean)}.png?size=$size';
}

bool isDataImage(String value) => value.startsWith('data:image/');
