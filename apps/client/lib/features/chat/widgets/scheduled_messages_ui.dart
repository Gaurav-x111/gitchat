// apps/client/lib/features/chat/widgets/scheduled_messages_ui.dart
import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../../core/storage/local_db.dart';
import '../scheduled_message_service.dart';

/// Long-press Send: pick date then time. Returns null when cancelled.
Future<DateTime?> showScheduleMessagePicker(
  BuildContext context, {
  DateTime? initial,
}) async {
  final now = initial ?? DateTime.now();
  final date = await showDatePicker(
    context: context,
    initialDate: now,
    firstDate: DateTime(now.year, now.month, now.day),
    lastDate: now.add(const Duration(days: 365)),
  );
  if (date == null || !context.mounted) return null;
  final time = await showTimePicker(
    context: context,
    initialTime: TimeOfDay.fromDateTime(now),
  );
  if (time == null) return null;
  return DateTime(date.year, date.month, date.day, time.hour, time.minute);
}

/// Small composer pill showing scheduled message count; opens the manage
/// sheet with Send now / Reschedule / Cancel.
class ScheduledCountPill extends StatelessWidget {
  const ScheduledCountPill({
    super.key,
    required this.count,
    required this.onTap,
  });

  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return const SizedBox.shrink();
    return InkWell(
      key: const Key('scheduled-count-pill'),
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: const Color(0xFF1E2530),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: const Color(0xFF263854)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.schedule_rounded,
                size: 12, color: Color(0xFF5CAEFF)),
            const SizedBox(width: 5),
            Text(
              '$count scheduled',
              style: const TextStyle(
                  fontSize: 11, color: Color(0xFF5CAEFF)),
            ),
          ],
        ),
      ),
    );
  }
}

Future<void> showScheduledMessagesSheet(
  BuildContext context,
  ScheduledMessageService service, {
  required String conversationType,
  required String conversationId,
  VoidCallback? onChanged,
}) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheetContext) => ScheduledMessagesSheet(
      service: service,
      conversationType: conversationType,
      conversationId: conversationId,
      onChanged: onChanged,
    ),
  );
}

class ScheduledMessagesSheet extends StatefulWidget {
  const ScheduledMessagesSheet({
    super.key,
    required this.service,
    required this.conversationType,
    required this.conversationId,
    this.onChanged,
  });

  final ScheduledMessageService service;
  final String conversationType;
  final String conversationId;
  final VoidCallback? onChanged;

  @override
  State<ScheduledMessagesSheet> createState() => _ScheduledMessagesSheetState();
}

class _ScheduledMessagesSheetState extends State<ScheduledMessagesSheet> {
  void _changed() {
    widget.onChanged?.call();
    if (mounted) setState(() {});
  }

  Future<void> _reschedule(ScheduledMessage m) async {
    final when = await showScheduleMessagePicker(
      context,
      initial: m.scheduledFor.isAfter(DateTime.now())
          ? m.scheduledFor
          : DateTime.now().add(const Duration(minutes: 5)),
    );
    if (when == null) return;
    widget.service.reschedule(m.id, when);
    _changed();
  }

  String _label(DateTime dt) {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${dt.year}-${two(dt.month)}-${two(dt.day)} '
        '${two(dt.hour)}:${two(dt.minute)}';
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.service.pendingFor(
      widget.conversationType,
      widget.conversationId,
    );
    return SafeArea(
      key: const Key('scheduled-messages-sheet'),
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text('Scheduled messages',
                style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 4),
            const Text(
              kScheduledMessageNotice,
              style: TextStyle(fontSize: 11, color: Color(0xFF8B949E)),
            ),
            const SizedBox(height: 8),
            if (items.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 20),
                child: Text('No scheduled messages in this chat',
                    textAlign: TextAlign.center),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: items.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (context, index) {
                    final m = items[index];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        m.body.isEmpty ? 'Attachment' : m.body,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                      subtitle: Text(_label(m.scheduledFor)),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TextButton(
                            onPressed: () async {
                              await widget.service.sendNow(m.id);
                              _changed();
                            },
                            child: const Text('Send now'),
                          ),
                          PopupMenuButton<String>(
                            onSelected: (value) {
                              if (value == 'reschedule') {
                                unawaited(_reschedule(m));
                              } else if (value == 'cancel') {
                                widget.service.cancel(m.id);
                                _changed();
                              }
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'reschedule',
                                child: Text('Reschedule'),
                              ),
                              PopupMenuItem(
                                value: 'cancel',
                                child: Text('Cancel'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
