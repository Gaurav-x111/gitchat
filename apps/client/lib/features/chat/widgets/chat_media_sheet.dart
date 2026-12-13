// apps/client/lib/features/chat/widgets/chat_media_sheet.dart
// "Media, links & docs" sheet for a conversation: shared images, URLs
// found in messages (tappable, GitHub links open in-app), and code
// snippets / long text messages.
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/utils/chat_links.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../../data/database/app_database.dart';

List<String> extractChatMediaUris(List<DbMessage> messages) {
  final pattern = RegExp(r'data:image/[A-Za-z0-9.+-]+;base64,[A-Za-z0-9+/=]+');
  final seen = <String>{};
  final out = <String>[];
  for (final message in messages) {
    for (final match in pattern.allMatches(message.content)) {
      final uri = match.group(0)!;
      if (seen.add(uri)) out.add(uri);
    }
  }
  return out;
}

List<String> extractChatUrls(List<DbMessage> messages) {
  final seen = <String>{};
  final out = <String>[];
  for (final message in messages) {
    for (final match in findChatUrls(message.content)) {
      if (seen.add(match.url)) out.add(match.url);
    }
  }
  return out;
}

List<DbMessage> extractChatDocs(List<DbMessage> messages) {
  return messages
      .where((m) =>
          m.content.contains('```') ||
          m.content.length > 500 ||
          m.content.contains('\n'))
      .toList();
}

Future<void> showChatMediaSheet(
    BuildContext context, List<DbMessage> messages) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _ChatMediaSheet(messages: messages),
  );
}

class _ChatMediaSheet extends StatelessWidget {
  const _ChatMediaSheet({required this.messages});

  final List<DbMessage> messages;

  @override
  Widget build(BuildContext context) {
    final media = extractChatMediaUris(messages);
    final urls = extractChatUrls(messages);
    final docs = extractChatDocs(messages);
    return DefaultTabController(
      length: 3,
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.7,
        child: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: 'Media (${media.length})'),
                Tab(text: 'Links (${urls.length})'),
                Tab(text: 'Code snippets (${docs.length})'),
              ],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  media.isEmpty
                      ? const _Empty('No shared media yet')
                      : GridView.builder(
                          padding: const EdgeInsets.all(AppSpacing.md),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: AppSpacing.sm,
                            mainAxisSpacing: AppSpacing.sm,
                          ),
                          itemCount: media.length,
                          itemBuilder: (context, index) => ClipRRect(
                            borderRadius:
                                BorderRadius.circular(AppSpacing.xs),
                            child: LocalMediaImage(
                              source: media[index],
                              width: 120,
                              height: 120,
                            ),
                          ),
                        ),
                  urls.isEmpty
                      ? const _Empty('No links shared yet')
                      : ListView.builder(
                          itemCount: urls.length,
                          itemBuilder: (context, index) {
                            final url = urls[index];
                            return ListTile(
                              leading: const Icon(Icons.link_outlined),
                              title: Text(
                                url,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: () => openChatUrl(context, url),
                            );
                          },
                        ),
                  docs.isEmpty
                      ? const _Empty('No code snippets or long messages yet')
                      : ListView.builder(
                          itemCount: docs.length,
                          itemBuilder: (context, index) {
                            final doc = docs[index];
                            final preview = doc.content.length > 280
                                ? '${doc.content.substring(0, 280)}…'
                                : doc.content;
                            return ListTile(
                              leading: const Icon(Icons.code_outlined),
                              title: Text(
                                preview,
                                maxLines: 4,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontFamily: 'JetBrains Mono', fontSize: 12),
                              ),
                            );
                          },
                        ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text);
  final String text;

  @override
  Widget build(BuildContext context) =>
      Center(child: Text(text, style: Theme.of(context).textTheme.bodyMedium));
}
