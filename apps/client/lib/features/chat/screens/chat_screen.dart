// apps/client/lib/features/chat/screens/chat_screen.dart
import 'package:material_ui/material_ui.dart';

import '../widgets/chat_pane.dart';

class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.username,
  });

  final String username;

  @override
  Widget build(BuildContext context) => ChatPane(username: username);
}
