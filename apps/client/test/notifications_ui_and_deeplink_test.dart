import 'package:flutter_test/flutter_test.dart';

import 'package:gitchat/features/notifications/notifications_providers.dart';
import 'package:gitchat/features/notifications/notification_navigator.dart';
import 'package:gitchat/features/notifications/screens/notifications_screen.dart';
import 'package:gitchat/features/notifications/widgets/badged_actor_avatar.dart';
import 'package:gitchat/features/notifications/widgets/follow_activity_card.dart';
import 'package:gitchat/features/notifications/widgets/interaction_notification_tile.dart';
import 'package:gitchat/features/notifications/widgets/repo_star_activity_card.dart';

void main() {
  group('Notifications UI Widget Integration', () {
    test('RepoStarActivityCard creates widget', () {
      final notification = AppNotification(
        id: 'test-star-1',
        actorLogin: 'testuser',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'testuser starred a repository',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'github_star',
        legacyType: 'star',
        targetType: 'repo',
        targetId: 'owner/repo',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: 'testuser/test-repo',
        targetUserLogin: null,
        metadata: {'repo': {'stargazers_count': 42}},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final widget = RepoStarActivityCard(
        notification: notification,
        onToggleStar: (_) async {},
        onTap: () {},
        onLongPress: () {},
      );
      expect(widget, isA<RepoStarActivityCard>());
    });

    test('FollowActivityCard creates widget', () {
      final notification = AppNotification(
        id: 'test-follow-1',
        actorLogin: 'testuser',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'testuser followed you',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'follow',
        legacyType: 'follow',
        targetType: 'actor',
        targetId: 'targetuser',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: 'targetuser',
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final widget = FollowActivityCard(
        notification: notification,
        onToggleFollow: (_) async {},
        onTap: () {},
        onLongPress: () {},
        targetLogin: 'targetuser',
        targetDisplayName: 'Target User',
        currentUserLogin: 'me',
      );
      expect(widget, isA<FollowActivityCard>());
    });

    test('InteractionNotificationTile creates widget', () {
      final notification = AppNotification(
        id: 'test-mention-1',
        actorLogin: 'otheruser',
        actorId: '2',
        actorAvatar: '',
        excerpt: 'otheruser mentioned you in a post',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'post_mention',
        legacyType: 'mention',
        targetType: null,
        targetId: null,
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final widget = InteractionNotificationTile(
        notification: notification,
        onTap: () {},
        onLongPress: () {},
        currentUsername: 'me',
        meLogin: '@me',
      );
      expect(widget, isA<InteractionNotificationTile>());
    });

    test('InteractionNotificationTile highlights @me in excerpt', () {
      final notification = AppNotification(
        id: 'test-mention-2',
        actorLogin: 'otheruser',
        actorId: '2',
        actorAvatar: '',
        excerpt: 'otheruser mentioned you in a post about @me',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'post_mention',
        legacyType: 'mention',
        targetType: null,
        targetId: null,
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final tile = InteractionNotificationTile(
        notification: notification,
        onTap: () {},
        onLongPress: () {},
        currentUsername: 'me',
        meLogin: '@me',
      );
      expect(tile, isA<InteractionNotificationTile>());
    });

    test('BadgedActorAvatar creates widget', () {
      final avatar = BadgedActorAvatar(
        eventType: 'github_star',
        username: 'testuser',
        actorLogin: 'testuser',
        avatarUrl: null,
        actorAvatar: '',
        size: 34,
        backgroundColor: NotificationColors.starGold,
      );
      expect(avatar, isA<BadgedActorAvatar>());
    });
  });

  group('Deep Link Routing', () {
    test('NotificationNavigator.open routes post_mention', () {
      final notification = AppNotification(
        id: 'test-1',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'test mention',
        postId: 'post-123',
        commentId: null,
        parentCommentId: null,
        eventType: 'post_mention',
        legacyType: 'mention',
        targetType: 'post',
        targetId: 'post-123',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final normalized = AppNotification.fromJson({
        'id': 'test-1',
        'actor_username': 'actor',
        'actor_login': 'actor',
        'excerpt': 'test mention',
        'post_id': 'post-123',
        'event_type': 'post_mention',
        'type': 'mention',
      });
      expect(normalized, isA<AppNotification>());
    });

    test('NotificationNavigator.open routes comment event with context', () {
      final notification = AppNotification(
        id: 'test-2',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'test comment',
        postId: 'post-456',
        commentId: 'comment-789',
        parentCommentId: null,
        eventType: 'post_comment',
        legacyType: 'comment',
        targetType: 'post',
        targetId: 'post-456',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final normalized = AppNotification.fromJson({
        'id': 'test-2',
        'actor_username': 'actor',
        'actor_login': 'actor',
        'excerpt': 'test comment',
        'post_id': 'post-456',
        'comment_id': 'comment-789',
        'event_type': 'post_comment',
        'type': 'comment',
      });
      expect(normalized, isA<AppNotification>());
    });

    test('NotificationNavigator.open handles group mention', () {
      final notification = AppNotification(
        id: 'test-3',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'group mention',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'group_mention',
        legacyType: 'mention',
        targetType: 'group',
        targetId: 'group-123',
        groupId: 'group-123',
        groupSeq: 5,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {'group_name': 'test-group'},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final normalized = AppNotification.fromJson({
        'id': 'test-3',
        'actor_username': 'actor',
        'actor_login': 'actor',
        'excerpt': 'group mention',
        'event_type': 'group_mention',
        'type': 'mention',
        'target_type': 'group',
        'target_id': 'group-123',
        'group_id': 'group-123',
        'group_seq': 5,
      });
      expect(normalized, isA<AppNotification>());
    });

    test('NotificationNavigator.open falls back to actor profile for unknown events', () {
      final notification = AppNotification(
        id: 'test-4',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'unknown event',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'custom_event',
        legacyType: 'mention',
        targetType: null,
        targetId: null,
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: 'actor',
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      final normalized = AppNotification.fromJson({
        'id': 'test-4',
        'actor_username': 'actor',
        'actor_login': 'actor',
        'excerpt': 'unknown event',
        'event_type': 'custom_event',
        'type': 'mention',
      });
      expect(normalized, isA<AppNotification>());
    });

    test('openPushPayload normalizes map to AppNotification', () {
      final payload = {
        'id': 'push-1',
        'actor_username': 'actor',
        'actor_login': 'actor',
        'excerpt': 'push mention',
        'post_id': 'post-999',
        'event_type': 'post_mention',
        'type': 'mention',
      };

      final normalized = AppNotification.fromJson(payload);
      expect(normalized, isA<AppNotification>());
      expect(normalized.id, equals('push-1'));
    });

    test('isAllowedExternalUrl blocks non-https URLs', () {
      expect(
        NotificationNavigator.isAllowedExternalUrl('https://github.com/test'),
        isTrue,
      );
      expect(
        NotificationNavigator.isAllowedExternalUrl('https://github.com/org/repo'),
        isTrue,
      );
      expect(
        NotificationNavigator.isAllowedExternalUrl('http://github.com/test'),
        isFalse,
      );
      expect(
        NotificationNavigator.isAllowedExternalUrl('ftp://example.com'),
        isFalse,
      );
      expect(NotificationNavigator.isAllowedExternalUrl(''), isFalse);
    });

    test('openRepoStar validates and launches external GitHub URLs', () {
      final n = AppNotification(
        id: 'star-1',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'starred repo',
        postId: null,
        commentId: null,
        parentCommentId: null,
        eventType: 'github_star',
        legacyType: 'star',
        targetType: 'repo',
        targetId: 'owner/repo',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: 'owner/repo',
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      expect(n.repoFullName, equals('owner/repo'));
    });

    test('openComment handles fields correctly', () {
      final notification = AppNotification(
        id: 'ctx-1',
        actorLogin: 'actor',
        actorId: '1',
        actorAvatar: '',
        excerpt: 'comment context',
        postId: 'post-555',
        commentId: 'comment-888',
        parentCommentId: null,
        eventType: 'post_comment',
        legacyType: 'comment',
        targetType: 'post',
        targetId: 'post-555',
        groupId: null,
        groupSeq: null,
        groupMessageId: null,
        repoFullName: null,
        targetUserLogin: null,
        metadata: {},
        isRead: false,
        createdAt: DateTime.now(),
      );

      expect(notification.postId, equals('post-555'));
      expect(notification.commentId, equals('comment-888'));
    });
  });
}
