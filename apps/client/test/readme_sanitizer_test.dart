import 'package:flutter_test/flutter_test.dart';
import 'package:gitchat/features/code/widgets/github_readme_card.dart';

void main() {
  test('strips HTML badges and keeps usable markdown', () {
    const source = '''
<div align="center">
  <img src="https://example.org/gitchat-logo.svg" alt="GitChat Logo" width="120" />
  <svg viewBox="0 0 10 10"><path d="M0 0" /></svg>
  <a href="https://example.org"><img src="https://img.shields.io/badge/ok-yes.svg" alt="ok" /></a>
  <div align="center"><a href="https://flutter.dev">Flutter</a></div>
</div>
''';
    final result = sanitizeReadmeMarkdown(source);
    expect(result, isNot(contains('<div')));
    expect(result, isNot(contains('<svg')));
    expect(result, isNot(contains('<img')));
    expect(result, contains('![GitChat Logo](https://example.org/gitchat-logo.svg)'));
    expect(result,
        contains('[![ok](https://img.shields.io/badge/ok-yes.svg)](https://example.org)'));
    expect(result, contains('[Flutter](https://flutter.dev)'));
  });

  test('drops unsafe links and images', () {
    final result = sanitizeReadmeMarkdown(
      '<a href="javascript:alert(1)">click</a>'
      '<img src="javascript:alert(1)" alt="bad" />',
    );
    expect(result, isNot(contains('javascript:')));
  });
}
