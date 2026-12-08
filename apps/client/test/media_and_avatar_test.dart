import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:gitchat/core/utils/github_avatar_url.dart';
import 'package:gitchat/core/utils/local_media.dart';

void main() {
  test('avatar URL uses the username-based GitHub endpoint', () {
    expect(
      githubAvatarUrl('Gaurav-x111'),
      'https://github.com/Gaurav-x111.png?size=80',
    );
    expect(githubAvatarUrl('@octocat', size: 120),
        'https://github.com/octocat.png?size=120');
    expect(githubAvatarUrl(''), '');
  });

  test('local media data URIs decode back to the original bytes', () {
    final bytes = utf8.encode('gif-bytes');
    final uri = 'data:image/gif;base64,${base64.encode(bytes)}';
    expect(isDataImage(uri), isTrue);
    expect(decodeDataImage(uri), bytes);
    expect(decodeDataImage('https://example.com/a.png'), isNull);
  });
}
