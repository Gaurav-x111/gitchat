import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/api/dio_client.dart';
import '../../di/providers.dart';

class Mention {
  const Mention({
    required this.id,
    required this.postId,
    required this.mentionedUsername,
    required this.authorUsername,
    required this.isRead,
    required this.createdAt,
  });

  final String id;
  final String postId;
  final String mentionedUsername;
  final String authorUsername;
  final bool isRead;
  final DateTime createdAt;

  factory Mention.fromJson(Map<String, dynamic> json) => Mention(
        id: json['id'] as String? ?? '',
        postId: json['post_id'] as String? ?? '',
        mentionedUsername: json['mentioned_username'] as String? ?? '',
        authorUsername: json['author_username'] as String? ?? '',
        isRead: json['is_read'] as bool? ?? false,
        createdAt: _parseCreatedAt(
          json['created_at'] ?? json['createdAt']),
      );

  static DateTime _parseCreatedAt(dynamic value) {
    if (value == null) return DateTime.now();
    if (value is String) {
      if (value.isEmpty) return DateTime.now();
      try {
        return DateTime.parse(value);
      } on Object {
        return DateTime.now();
      }
    }
    if (value is num) {
      final ms = value.toInt();
      final isSeconds = ms < 1000000000000;
      return DateTime.fromMillisecondsSinceEpoch(isSeconds ? ms * 1000 : ms);
    }
    return DateTime.now();
  }

  Mention copyWith({bool? isRead}) => Mention(
        id: id,
        postId: postId,
        mentionedUsername: mentionedUsername,
        authorUsername: authorUsername,
        isRead: isRead ?? this.isRead,
        createdAt: createdAt,
      );
}

class MentionsState {
  const MentionsState({
    this.mentions = const [],
    this.isLoading = false,
    this.error,
  });

  final List<Mention> mentions;
  final bool isLoading;
  final String? error;

  MentionsState copyWith({
    List<Mention>? mentions,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) =>
      MentionsState(
        mentions: mentions ?? this.mentions,
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
      );
}

class MentionsNotifier extends StateNotifier<MentionsState> {
  MentionsNotifier(this._client, this._ref) : super(const MentionsState()) {
    fetch();
  }

  final DioClient _client;
  final Ref _ref;

  String get _username =>
      _ref.read(authNotifierProvider).user?.username ?? 'devuser';

  Future<void> fetch({bool refresh = false}) async {
    if (state.isLoading) return;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final response = await _client.get<Map<String, dynamic>>(
        '/explore/mentions',
        queryParameters: {'username': _username},
      );
      final raw = (response.data?['mentions'] as List?) ?? const [];
      final mentions = raw
          .whereType<Map>()
          .map((e) => Mention.fromJson(e.cast<String, dynamic>()))
          .toList();
      state = state.copyWith(mentions: mentions, isLoading: false);
      final unread = mentions
          .where((m) => !m.isRead)
          .map((m) => m.id)
          .where((id) => id.isNotEmpty)
          .toList();
      if (unread.isNotEmpty) unawaited(markRead(unread));
    } on Object catch (e) {
      state = state.copyWith(isLoading: false, error: describeApiError(e));
    }
  }

  Future<void> markRead(List<String> mentionIds) async {
    if (mentionIds.isEmpty) return;
    try {
      await _client.post<Map<String, dynamic>>(
        '/explore/mentions/read',
        data: {'mention_ids': mentionIds},
      );
      state = state.copyWith(
        mentions: [
          for (final mention in state.mentions)
            if (mentionIds.contains(mention.id))
              mention.copyWith(isRead: true)
            else
              mention,
        ],
      );
    } on Object catch (_) {}
  }
}

final mentionsProvider =
    StateNotifierProvider<MentionsNotifier, MentionsState>((ref) {
  return MentionsNotifier(ref.watch(dioClientProvider), ref);
});

final exploreUnfurlProvider =
    FutureProvider.family<LinkMeta, String>((ref, url) async {
  final client = ref.watch(dioClientProvider);
  final response = await client.post<Map<String, dynamic>>(
    '/explore/unfurl',
    data: {'url': url},
  );
  final data = response.data ?? const <String, dynamic>{};
  final image = (data['image'] as String?) ?? (data['image_url'] as String?);
  return LinkMeta(
    url: (data['url'] as String?) ?? url,
    title: (data['title'] as String?) ?? '',
    description: data['description'] as String?,
    imageUrl: (image == null || image.isEmpty) ? null : image,
  );
});

const String tenorApiKey = String.fromEnvironment('TENOR_API_KEY');

const List<String> devGifUrls = [
  'https://media.giphy.com/media/3o7aTCP2FZ9V2jRZ1i/giphy.gif',
  'https://media.giphy.com/media/l0HlHFRbmaZtBRhXG/giphy.gif',
  'https://media.giphy.com/media/xT9IgG50Fb7Mi0prBC/giphy.gif',
  'https://media.giphy.com/media/26BRv0ThflsHCqDrG/giphy.gif',
  'https://media.giphy.com/media/3o6ZsYcBuShWIydUt6/giphy.gif',
  'https://media.giphy.com/media/5yLgoc7NuyKA9go0k3i/giphy.gif',
  'https://media.giphy.com/media/d2ZbJs8pQicJgaNe/giphy.gif',
  'https://media.giphy.com/media/12yR7Zm3X8GYj8mBtS/giphy.gif',
];

String get gifPickerLabel => tenorApiKey.isEmpty
    ? 'Dev GIFs (set TENOR_API_KEY for live Tenor)'
    : 'Trending on Tenor';

final gifPickerProvider = FutureProvider<List<String>>((ref) async {
  if (tenorApiKey.isEmpty) return devGifUrls;
  try {
    final response = await ref.watch(dioClientProvider).raw.get<dynamic>(
          'https://tenor.googleapis.com/v2/search',
          queryParameters: {
            'q': 'developer code',
            'key': tenorApiKey,
            'limit': 12,
            'media_filter': 'gif',
          },
        );
    final results = (response.data?['results'] as List?) ?? const [];
    final urls = results
        .whereType<Map>()
        .map((r) => (r['media_formats'] as Map?)?['gif'] as Map?)
        .map((gif) => gif?['url'] as String?)
        .where((url) => url != null && url.isNotEmpty)
        .cast<String>()
        .toList();
    return urls.isEmpty ? devGifUrls : urls;
  } on Object catch (_) {
    return devGifUrls;
  }
});
