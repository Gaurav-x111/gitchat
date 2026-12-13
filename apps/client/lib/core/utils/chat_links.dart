// apps/client/lib/core/utils/chat_links.dart
// URL detection for chat/explore text plus the single tap policy:
// github.com links open inside GitChat, everything else goes external.
import 'dart:async';

import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../deep_links/github_deep_links.dart';

class ChatUrlMatch {
  const ChatUrlMatch({required this.start, required this.end, required this.url});
  final int start;
  final int end;
  final String url;
}

final RegExp _urlPattern = RegExp(r"""https?://[^\s<>\[\]{}"']+""");

/// Trailing sentence/bracket punctuation that is not part of the URL.
const String _trailingPunctuation = '.,;:!?)]}';

String _trimTrailing(String url) {
  var end = url.length;
  while (end > 0 && _trailingPunctuation.contains(url[end - 1])) {
    end -= 1;
  }
  return url.substring(0, end);
}

/// All http(s) URLs in [text] (markdown `[label](url)` forms match the URL).
List<ChatUrlMatch> findChatUrls(String text) {
  final matches = <ChatUrlMatch>[];
  for (final match in _urlPattern.allMatches(text)) {
    final raw = match.group(0)!;
    final url = _trimTrailing(raw);
    if (url.isEmpty || url == 'http://' || url == 'https://') continue;
    matches.add(ChatUrlMatch(
      start: match.start,
      end: match.start + url.length,
      url: url,
    ));
  }
  return matches;
}

/// First github.com URL in [text], if any (drives inline preview cards).
String? firstGitHubUrl(String text) {
  for (final match in findChatUrls(text)) {
    if (parseGitHubUrl(match.url) != null) return match.url;
  }
  return null;
}

/// Tap policy: GitHub repo/user URLs route inside GitChat; other http(s)
/// URLs open externally. Non-http(s) input is ignored.
Future<void> openChatUrl(BuildContext context, String url) async {
  final uri = Uri.tryParse(url);
  if (uri == null || (uri.scheme != 'http' && uri.scheme != 'https')) return;
  final target = parseGitHubUrl(url);
  switch (target) {
    case GitHubRepoTarget(owner: final owner, repo: final repo):
      GoRouter.of(context).push(
          '/repo/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(repo)}');
      return;
    case GitHubUserTarget(username: final username):
      GoRouter.of(context)
          .push('/github-user/${Uri.encodeComponent(username)}');
      return;
    case null:
      break;
  }
  unawaited(launchUrl(uri, mode: LaunchMode.externalApplication));
}
