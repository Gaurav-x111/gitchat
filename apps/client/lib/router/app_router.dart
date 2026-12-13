// apps/client/lib/router/app_router.dart
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../core/widgets/adaptive_shell.dart';
import '../features/di/providers.dart';
import '../features/auth/screens/auth_screen.dart';
import '../features/call/screens/call_screen.dart';
import '../features/chat/screens/chat_screen.dart';
import '../features/explore/screens/create_post_page.dart';
import '../features/explore/screens/explore_repos_screen.dart';
import '../features/explore/screens/explore_screen.dart';
import '../features/explore/screens/post_detail_page.dart';
import '../features/group_chat/screens/group_chat_screen.dart';
import '../features/bots/screens/bot_thread_screen.dart';
import '../features/messages/screens/messages_screen.dart';
import '../features/notifications/screens/notifications_screen.dart';
import '../features/settings/screens/settings_screen.dart';
import '../core/deep_links/github_deep_links.dart';
import '../features/code/screens/code_screen.dart';
import '../features/code/screens/repo_browser_screen.dart';

/// Root navigator key: chat routes are parented here so pushing a chat
/// from any tab/sheet/repo screen stacks on the root navigator instead of
/// colliding with the branch navigator's Page keys
/// ('!keyReservation.contains(key)' crash).
final rootNavigatorKey = GlobalKey<NavigatorState>();

Page<void> _chatPage(GoRouterState state) => MaterialPage<void>(
      // pageKey is unique per imperative push; uri distinguishes chats.
      key: ValueKey('chat-${state.pageKey.value}-${state.uri}'),
      child: ChatScreen(username: state.pathParameters['username'] ?? ''),
    );

/// Router is a provider so the redirect guard can react to auth changes.
final routerProvider = Provider<GoRouter>((ref) {
  final notifier = ValueNotifier<AuthState>(ref.read(authNotifierProvider));

  final router = GoRouter(
    navigatorKey: rootNavigatorKey,
    initialLocation: '/auth',
    refreshListenable: notifier,
    redirect: (context, state) {
      final auth = notifier.value;
      final location = state.uri.toString();
      if (location == '/' || location.startsWith('/auth')) {
        return auth.isAuthenticated ? '/messages' : null;
      }
      if (auth.isAuthenticated) return null;

      // Public: the Explore feed and individual posts.
      if (location == '/explore' || location.startsWith('/explore/post/')) {
        return null;
      }
      return '/auth';
    },
    routes: [
      GoRoute(
        path: '/',
        redirect: (context, state) => '/auth',
      ),
      GoRoute(
        path: '/auth',
        name: 'auth',
        builder: (context, state) => const AuthScreen(),
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigationShell) =>
            AdaptiveShell(navigationShell: navigationShell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/messages',
                name: 'messages',
                builder: (context, state) => const MessagesScreen(),
                routes: [
                  GoRoute(
                    path: 'chat/:username',
                    name: 'chat',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) => _chatPage(state),
                  ),
                  GoRoute(
                    path: 'dm/:username',
                    name: 'dmChat',
                    parentNavigatorKey: rootNavigatorKey,
                    pageBuilder: (context, state) => _chatPage(state),
                  ),
                  GoRoute(
                    path: 'bots/:threadId',
                    name: 'botThread',
                    builder: (context, state) => BotThreadScreen(
                      threadId: state.pathParameters['threadId'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'group/:groupId',
                    name: 'groupChat',
                    builder: (context, state) => GroupChatScreen(
                        groupId: state.pathParameters['groupId'] ?? ''),
                  ),
                ],
              ),
            ],
          ),
          // Branch order MUST match AdaptiveShell._destinations order:
          // Messages(0), My Code(1), Explore(2), Notifications(3), Settings(4).
          // Previously Explore/Code were swapped and Settings lived outside
          // the shell, so tab taps used context.go() (not goBranch) and tore
          // down/rebuilt branch navigators, producing duplicate Page keys
          // ('!keyReservation.contains(key)') in the root Navigator.
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/code',
                name: 'code',
                builder: (context, state) => const CodeScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/explore',
                name: 'explore',
                builder: (context, state) => const ExploreScreen(),
                routes: [
                  GoRoute(
                    path: 'create',
                    name: 'createPost',
                    builder: (context, state) => const CreatePostPage(),
                  ),
                  GoRoute(
                    path: 'post/:postId',
                    name: 'postDetail',
                    builder: (context, state) => PostDetailPage(
                      postId: state.pathParameters['postId'] ?? '',
                      authorUsername:
                          state.uri.queryParameters['author'] ?? '',
                    ),
                  ),
                  GoRoute(
                    path: 'repos',
                    name: 'exploreRepos',
                    builder: (context, state) => ExploreReposScreen(
                      initialQuery: state.uri.queryParameters['q'] ?? '',
                    ),
                  ),
                ],
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/notifications',
                name: 'notifications',
                builder: (context, state) => const NotificationsScreen(),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/settings',
                name: 'settings',
                builder: (context, state) => const SettingsScreen(),
              ),
            ],
          ),
        ],
      ),
      GoRoute(
        path: '/repo/:owner/:name',
        name: 'repoBrowser',
        builder: (context, state) => RepoBrowserScreen(
          owner: state.pathParameters['owner'] ?? '',
          name: state.pathParameters['name'] ?? '',
          branch: state.uri.queryParameters['branch'] ?? 'main',
        ),
      ),
      GoRoute(
        path: '/github-user/:username',
        name: 'githubUser',
        builder: (context, state) => GithubUserPage(
          username: state.pathParameters['username'] ?? '',
        ),
      ),
      GoRoute(
        path: '/call/:roomId',
        name: 'call',
        builder: (context, state) => CallScreen(
          username: state.uri.queryParameters['peer'] ??
              state.pathParameters['roomId'] ??
              '',
          roomId: state.pathParameters['roomId'] ?? '',
          video: state.uri.queryParameters['mode'] == 'video' ||
              state.uri.queryParameters['video'] == 'true',
          jwtToken: 'dummy-jwt-token',
          incoming: state.uri.queryParameters['incoming'] == 'true',
          avatarUrl: ref.read(authNotifierProvider).user?.avatarUrl ?? '',
          peerAvatarUrl: state.uri.queryParameters['avatar'] ?? '',
        ),
      ),
    ],
  );

  final disposeDeepLinks = installGitHubDeepLinks(router);
  ref.listen<AuthState>(authNotifierProvider, (_, next) => notifier.value = next);
  ref.onDispose(() {
    disposeDeepLinks();
    notifier.dispose();
    router.dispose();
  });
  return router;
});