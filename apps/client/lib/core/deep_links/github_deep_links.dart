// Incoming https://github.com/* deep links (Android App Links):
// `gitchat/deeplinks` MethodChannel for the cold-start link and
// `gitchat/deeplinks/events` EventChannel for warm onNewIntent links.
import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../features/profile/widgets/user_profile_sheet.dart';

/// Parsed GitHub URL target.
sealed class GitHubLinkTarget {
  const GitHubLinkTarget();
}

class GitHubUserTarget extends GitHubLinkTarget {
  const GitHubUserTarget(this.username);
  final String username;
}

class GitHubRepoTarget extends GitHubLinkTarget {
  const GitHubRepoTarget(this.owner, this.repo);
  final String owner;
  final String repo;
}

/// Parses `https://github.com/<user>` and `https://github.com/<owner>/<repo>`
/// (deeper paths like /issues map to the repo). Null for other hosts/paths.
GitHubLinkTarget? parseGitHubUrl(String value) {
  final uri = Uri.tryParse(value);
  if (uri == null || uri.host != 'github.com') return null;
  final segments =
      uri.pathSegments.where((s) => s.isNotEmpty).toList(growable: false);
  if (segments.isEmpty) return null;
  if (segments.length == 1) return GitHubUserTarget(segments.first);
  return GitHubRepoTarget(segments[0], segments[1]);
}

/// Full-page host for [UserProfileSheet] so user deep links have a route
/// (the sheet's Message @user button starts an E2EE chat directly).
class GithubUserPage extends ConsumerWidget {
  const GithubUserPage({super.key, required this.username});

  final String username;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Scaffold(
      appBar: AppBar(title: Text('@$username')),
      body: UserProfileSheet(
        username: username,
        scrollController: ScrollController(),
        onNavigate: (path) => context.go(path),
        onPush: (path) => context.push(path),
      ),
    );
  }
}

/// Connects native deep-link intents to [router]. Returns a dispose fn.
void Function() installGitHubDeepLinks(GoRouter router) {
  var disposed = false;
  void handle(String? url) {
    if (disposed || url == null || url.isEmpty) return;
    final target = parseGitHubUrl(url);
    switch (target) {
      case GitHubRepoTarget(owner: final owner, repo: final repo):
        router.push(
            '/repo/${Uri.encodeComponent(owner)}/${Uri.encodeComponent(repo)}');
      case GitHubUserTarget(username: final username):
        router.push('/github-user/${Uri.encodeComponent(username)}');
      case null:
        break;
    }
  }

  const methodChannel = MethodChannel('gitchat/deeplinks');
  unawaited(() async {
    try {
      final initial =
          await methodChannel.invokeMethod<String>('getInitialLink');
      handle(initial);
    } on Object catch (_) {
      // No native link on this platform (web/desktop/tests).
    }
  }());

  const eventChannel = EventChannel('gitchat/deeplinks/events');
  final sub = eventChannel
      .receiveBroadcastStream()
      .listen((dynamic url) => handle(url as String?), onError: (_) {});

  return () {
    disposed = true;
    unawaited(sub.cancel());
  };
}
