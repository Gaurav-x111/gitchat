// apps/client/lib/features/chat/screens/chat_screen.dart
import 'package:material_ui/material_ui.dart';

import '../widgets/chat_pane.dart';

class ChatScreen extends StatelessWidget {
  const ChatScreen({
    super.key,
    required this.username,
    this.initialCommand = '',
  });

  final String username;
  final String initialCommand;

  @override
  Widget build(BuildContext context) => ChatPane(
        username: username,
        initialCommand: initialCommand,
      );
}
