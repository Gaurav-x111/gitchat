// Part B regression tests: proportional shields sizing, GIF/video
// detection + sanitizer embeds, camera rotation math, deep-link parsing,
// snippet message shape, profile status model.
import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/core/deep_links/github_deep_links.dart';
import 'package:gitchat/features/call/screens/call_screen.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';
import 'package:gitchat/features/code/widgets/send_snippet_sheet.dart';
import 'package:gitchat/features/profile/widgets/profile_status_sheet.dart';

void main() {
  test('parseSvgSize reads viewBox and proportional badge width is exact', () {
    const svg =
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 118 28" width="118" height="28"><rect width="118" height="28"/></svg>';
    final size = parseSvgSize(svg);
    expect(size, isNotNull);
    expect(size!.w, 118);
    expect(size.h, 28);
    expect(badgeTargetWidth(size.w, size.h), closeTo(118 / 28 * 20, 0.001));
    expect(badgeTargetWidth(0, 0), readmeBadgeHeight * 4);
    expect(badgeTargetWidth(10000, 10), 400); // clamped
    final attrOnly = parseSvgSize('<svg width="120" height="24"></svg>');
    expect(attrOnly?.w, 120);
    expect(parseSvgSize('<div></div>'), isNull);
  });

  test('gif and video URL detection', () {
    expect(isGifImageUrl('https://example.com/a/b.GIF'), isTrue);
    expect(isGifImageUrl('https://img.shields.io/badge/x'), isFalse);
    expect(isVideoUrl('https://example.com/clip.mp4'), isTrue);
    expect(isVideoUrl('https://example.com/clip.webm?x=1'), isTrue);
    expect(
      isVideoUrl('https://github.com/user-attachments/assets/abc-123'),
      isTrue,
    );
    expect(isVideoUrl('https://github.com/owner/repo'), isFalse);
  });

  test('sanitizer converts video tags and bare video URLs to player embeds', () {
    final fromTag = sanitizeReadmeMarkdown(
      '<video src="https://example.com/v.mp4" controls></video>',
    );
    expect(fromTag, contains('![$readmeVideoAltMarker](https://example.com/v.mp4)'));

    final fromBare = sanitizeReadmeMarkdown(
      'https://github.com/user-attachments/assets/xyz',
    );
    expect(fromBare, contains(readmeVideoAltMarker));

    final gifImg = sanitizeReadmeMarkdown(
      '<img src="https://example.com/anim.gif" alt="dance">',
    );
    expect(gifImg, contains('![dance](https://example.com/anim.gif)'));
  });

  test('rear camera quarter turns: portrait rear = 1, front = 0, manual wraps', () {
    expect(
      rearCameraQuarterTurns(isFrontCamera: false, isPortrait: true),
      1,
    );
    expect(
      rearCameraQuarterTurns(isFrontCamera: true, isPortrait: true),
      0,
    );
    expect(
      rearCameraQuarterTurns(isFrontCamera: false, isPortrait: false),
      0,
    );
    expect(
      rearCameraQuarterTurns(
        isFrontCamera: false,
        isPortrait: true,
        manualQuarterTurns: 3,
      ),
      0,
    );
  });

  test('deep link parsing: repo, user, deeper paths, non-github', () {
    final repo = parseGitHubUrl('https://github.com/sudipnext/glasstoys');
    expect(repo, isA<GitHubRepoTarget>());
    expect((repo as GitHubRepoTarget).owner, 'sudipnext');
    expect(repo.repo, 'glasstoys');

    final user = parseGitHubUrl('https://github.com/Gaurav-x111');
    expect(user, isA<GitHubUserTarget>());
    expect((user as GitHubUserTarget).username, 'Gaurav-x111');

    final issues = parseGitHubUrl('https://github.com/o/r/issues/3');
    expect(issues, isA<GitHubRepoTarget>());

    expect(parseGitHubUrl('https://example.com/o/r'), isNull);
    expect(parseGitHubUrl('https://github.com/'), isNull);
  });

  test('snippet message includes repo, path, branch, code', () {
    final msg = buildSnippetMessage(
      repoFullName: 'alice/repo',
      filePath: 'lib/main.dart',
      branch: 'dev',
      code: 'void main() {}',
    );
    expect(msg, contains('alice/repo'));
    expect(msg, contains('lib/main.dart'));
    expect(msg, contains('dev'));
    expect(msg, contains('void main() {}'));
  });

  test('profile status model round-trip + empty logic', () {
    const status = ProfileStatus(
      emoji: '🔥',
      message: 'shipping',
      busy: true,
      clearAfter: '1 hour',
      visibility: 'Followers',
    );
    final restored = ProfileStatus.fromJson(status.toJson());
    expect(restored.emoji, '🔥');
    expect(restored.message, 'shipping');
    expect(restored.busy, isTrue);
    expect(restored.displayText, 'shipping · Busy');
    expect(const ProfileStatus().isEmpty, isTrue);
    expect(const ProfileStatus(busy: true).isEmpty, isFalse);
  });
}
