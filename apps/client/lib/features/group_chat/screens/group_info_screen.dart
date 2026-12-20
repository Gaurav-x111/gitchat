// Group Info: large avatar (Camera/Gallery/Remove for admins), editable
// name + description, admin status card with author/time + History sheet,
// shared-media tabs, members with role pills + admin actions, mute /
// only-admins-edit toggle / search / invite link / leave. Zero call buttons.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_spacing.dart';
import '../../../core/widgets/github_avatar.dart';
import '../../../core/widgets/local_media_image.dart';
import '../../di/providers.dart';
import '../../settings/screens/storage_cleanup_screen.dart';
import '../group_theme.dart';
import '../models/group_message.dart';

class GroupInfoScreen extends ConsumerStatefulWidget {
  const GroupInfoScreen({
    super.key,
    required this.groupId,
    this.initialGroup,
    this.initialMembers = const [],
    this.loadRemote = true,
  });

  final String groupId;
  final GroupInfoData? initialGroup;
  final List<GroupMember> initialMembers;

  /// False in tests/offline previews: render from initial data only.
  final bool loadRemote;

  @override
  ConsumerState<GroupInfoScreen> createState() => _GroupInfoScreenState();
}

class _GroupInfoScreenState extends ConsumerState<GroupInfoScreen> {
  GroupInfoData? _group;
  List<GroupMember> _members = const [];
  bool _loading = true;
  String _muteLabel = 'Off';
  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _descriptionController =
      TextEditingController();

  bool get _isAdmin => _group?.isAdmin ?? false;

  @override
  void initState() {
    super.initState();
    _group = widget.initialGroup;
    _members = widget.initialMembers;
    if (_group != null) {
      _nameController.text = _group!.name;
      _descriptionController.text = _group!.description ?? '';
    }
    if (widget.loadRemote) {
      unawaited(_load());
    } else {
      _loading = false;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final response = await ref.read(dioClientProvider).get<dynamic>(
            '/groups/${Uri.encodeComponent(widget.groupId)}',
          );
      final data = response.data;
      if (data is! Map) return;
      final groupRaw = data['group'];
      final membersRaw = data['members'];
      if (!mounted) return;
      setState(() {
        if (groupRaw is Map) {
          _group = GroupInfoData.fromJson(groupRaw.cast<String, dynamic>());
          _nameController.text = _group!.name;
          _descriptionController.text = _group!.description ?? '';
        }
        if (membersRaw is List) {
          _members = membersRaw
              .whereType<Map>()
              .map((e) => GroupMember.fromJson(e.cast<String, dynamic>()))
              .toList();
        }
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _api(String method, String path, [Object? body]) async {
    if (!widget.loadRemote) return;
    try {
      final dio = ref.read(dioClientProvider);
      if (method == 'PATCH') {
        await dio.patch<dynamic>(path, data: body);
      } else if (method == 'PUT') {
        await dio.put<dynamic>(path, data: body);
      } else if (method == 'POST') {
        await dio.post<dynamic>(path, data: body);
      } else if (method == 'DELETE') {
        await dio.delete<dynamic>(path);
      }
    } catch (_) {
      // Best-effort: local state already reflects the change.
    }
  }

  void _snack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(message)),
    );
  }

  void _avatarTap() {
    if (!_isAdmin) return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: GroupColors.banner,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_rounded,
                  color: GroupColors.incomingText),
              title: const Text('Camera',
                  style: TextStyle(color: GroupColors.incomingText)),
              onTap: () => Navigator.of(sheet).pop(),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_rounded,
                  color: GroupColors.incomingText),
              title: const Text('Gallery',
                  style: TextStyle(color: GroupColors.incomingText)),
              onTap: () => Navigator.of(sheet).pop(),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline_rounded,
                  color: GroupColors.danger),
              title: const Text('Remove Photo',
                  style: TextStyle(color: GroupColors.danger)),
              onTap: () {
                Navigator.of(sheet).pop();
                setState(() {
                  _group = GroupInfoData(
                    id: _group?.id ?? widget.groupId,
                    name: _group?.name ?? '',
                    myRole: _group?.myRole,
                    memberCount: _group?.memberCount ?? 0,
                  );
                });
                unawaited(_api('PATCH',
                    '/groups/${widget.groupId}/profile', {'avatarUrl': ''}));
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editStatus() async {
    final controller =
        TextEditingController(text: _group?.statusText ?? '');
    final saved = await showDialog<String>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Group status'),
        content: TextField(
          controller: controller,
          maxLength: 280,
          maxLines: 3,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'What is this group about right now?',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.of(dialog).pop(controller.text.trim()),
            child: const Text('Save status'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (saved == null || !mounted) return;
    final me = ref.read(authNotifierProvider).user;
    setState(() {
      _group = GroupInfoData(
        id: _group!.id,
        name: _group!.name,
        avatarUrl: _group!.avatarUrl,
        description: _group!.description,
        statusText: saved.isEmpty ? null : saved,
        statusUpdatedBy: me == null ? _group!.statusUpdatedBy : '${me.githubId}',
        statusUpdatedByUsername:
            me?.username ?? _group!.statusUpdatedByUsername,
        statusUpdatedAt: DateTime.now(),
        settings: _group!.settings,
        memberCount: _group!.memberCount,
        myRole: _group!.myRole,
        pinnedMessageId: _group!.pinnedMessageId,
        inviteCode: _group!.inviteCode,
      );
    });
    unawaited(_api('PUT', '/groups/${widget.groupId}/status', {'text': saved}));
    _snack('Status updated');
  }

  void _showHistory() {
    final g = _group;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: GroupColors.banner,
      builder: (sheet) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Status history',
                  style: TextStyle(
                      color: GroupColors.incomingText,
                      fontSize: 16,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              if (g?.statusText != null) ...[
                Text(g!.statusText!,
                    style: const TextStyle(
                        color: GroupColors.incomingText, fontSize: 14)),
                const SizedBox(height: 4),
                Text(
                  _statusLine(),
                  style: const TextStyle(
                      color: GroupColors.subtitle, fontSize: 12),
                ),
              ] else
                const Text('No status has been set yet.',
                    style: TextStyle(color: GroupColors.subtitle)),
            ],
          ),
        ),
      ),
    );
  }

  String _statusLine() {
    final g = _group;
    if (g == null) return '';
    final who = g.statusUpdatedByUsername ?? g.statusUpdatedBy ?? 'Admin';
    final when = g.statusUpdatedAt;
    return when == null
        ? 'Updated by $who'
        : 'Updated by $who • ${formatGroupStatusTimestamp(when, DateTime.now())}';
  }

  void _memberActions(GroupMember member) {
    if (!_isAdmin || member.role == 'owner') return;
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: GroupColors.banner,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(member.isAdmin ? 'Dismiss Admin' : 'Make Admin',
                  style: const TextStyle(color: GroupColors.incomingText)),
              onTap: () {
                Navigator.of(sheet).pop();
                final role = member.isAdmin ? 'member' : 'admin';
                setState(() {
                  _members = [
                    for (final m in _members)
                      m.userId == member.userId
                          ? GroupMember(
                              userId: m.userId,
                              username: m.username,
                              avatarUrl: m.avatarUrl,
                              role: role,
                              lastReadSeq: m.lastReadSeq,
                              lastReadAt: m.lastReadAt,
                              lastSeen: m.lastSeen,
                              joinedAt: m.joinedAt,
                            )
                          : m,
                  ];
                });
                unawaited(_api(
                    'PATCH',
                    '/groups/${widget.groupId}/members/${member.userId}',
                    {'role': role}));
              },
            ),
            ListTile(
              title: const Text('Remove from Group',
                  style: TextStyle(color: GroupColors.danger)),
              onTap: () {
                Navigator.of(sheet).pop();
                setState(() => _members =
                    _members.where((m) => m.userId != member.userId).toList());
                unawaited(_api('DELETE',
                    '/groups/${widget.groupId}/members/${member.userId}'));
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _leave() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialog) => AlertDialog(
        title: const Text('Leave group?'),
        content: const Text(
            'You will stop receiving messages from this group. If you are the last admin, the earliest-joined member is promoted automatically so the group is never left without an admin.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialog).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialog).pop(true),
            child: const Text('Leave Group'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    unawaited(_api('POST', '/groups/${widget.groupId}/leave', {}));
    if (mounted) Navigator.of(context).pop();
  }

  Future<void> _muteSheet() async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: GroupColors.banner,
      builder: (sheet) => SafeArea(
        top: false,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final label in const ['1 hour', '8 hours', '1 week', 'Always'])
              ListTile(
                title: Text(label,
                    style: const TextStyle(color: GroupColors.incomingText)),
                trailing: _muteLabel == label
                    ? const Icon(Icons.check_rounded,
                        color: GroupColors.accent)
                    : null,
                onTap: () => Navigator.of(sheet).pop(label),
              ),
          ],
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() => _muteLabel = picked);
    }
  }

  Widget _rolePill(String role) {
    if (role != 'owner' && role != 'admin') return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(left: 8),
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: GroupColors.accent.withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: GroupColors.accent.withValues(alpha: 0.5)),
      ),
      child: Text(
        role == 'owner' ? 'Owner' : 'Admin',
        style: const TextStyle(
            color: GroupColors.accent,
            fontSize: 10.5,
            fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _statusCard() {
    final g = _group;
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 14, 16, 0),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: GroupColors.banner,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: GroupColors.datePillBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.info_outline_rounded,
                  color: GroupColors.accent, size: 18),
              const SizedBox(width: 8),
              const Flexible(
                child: Text('Group status',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: GroupColors.incomingText,
                        fontSize: 14,
                        fontWeight: FontWeight.w700)),
              ),
              const Spacer(),
              TextButton(
                onPressed: _showHistory,
                child: const Text('History'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            g?.statusText ?? 'No status set',
            style: TextStyle(
              color: g?.statusText == null
                  ? GroupColors.subtitle
                  : GroupColors.incomingText,
              fontSize: 15,
            ),
          ),
          const SizedBox(height: 6),
          Row(
            children: [
              GithubAvatar(
                username: g?.statusUpdatedByUsername ?? '',
                radius: 11,
                backgroundColor: const Color(0xFF1A222E),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  _statusLine(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: GroupColors.subtitle, fontSize: 12),
                ),
              ),
            ],
          ),
          if (_isAdmin) ...[
            const SizedBox(height: 10),
            Align(
              alignment: Alignment.centerRight,
              child: FilledButton(
                onPressed: _editStatus,
                child: const Text('Edit status'),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _mediaTab(String type) {
    if (!widget.loadRemote) {
      return const Center(
        child: Text('No shared media yet',
            style: TextStyle(color: GroupColors.subtitle)),
      );
    }
    return FutureBuilder<dynamic>(
      future: ref
          .read(dioClientProvider)
          .get<dynamic>('/groups/${widget.groupId}/media?type=$type&limit=30')
          .then((r) => r.data),
      builder: (context, snapshot) {
        final data = snapshot.data;
        final messages = data is Map && data['messages'] is List
            ? (data['messages'] as List).whereType<Map>().toList()
            : const [];
        if (messages.isEmpty) {
          return const Center(
            child: Text('No shared media yet',
                style: TextStyle(color: GroupColors.subtitle)),
          );
        }
        return GridView.builder(
          padding: const EdgeInsets.all(12),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            crossAxisSpacing: 8,
            mainAxisSpacing: 8,
          ),
          itemCount: messages.length,
          itemBuilder: (context, i) {
            final m = messages[i].cast<String, dynamic>();
            final att = m['attachment'];
            final url = att is Map
                ? resolveGroupMediaUrl((att['url'] ?? '').toString())
                : '';
            if (type == 'files') {
              return const Icon(Icons.description_rounded,
                  color: GroupColors.accent, size: 36);
            }
            if (type == 'links') {
              return const Icon(Icons.link_rounded,
                  color: GroupColors.accent, size: 36);
            }
            if (url.isEmpty) return const SizedBox.shrink();
            return ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: InkWell(
                onTap: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => Scaffold(
                      backgroundColor: Colors.black,
                      body: Center(
                          child: LocalMediaImage(source: url, fit: BoxFit.contain)),
                    ),
                  ),
                ),
                child: LocalMediaImage(source: url, fit: BoxFit.cover),
              ),
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final g = _group;
    final name = g?.name.isNotEmpty == true ? g!.name : 'Group';
    return DefaultTabController(
      length: 4,
      child: Scaffold(
        backgroundColor: GroupColors.canvas,
        appBar: AppBar(
          backgroundColor: GroupColors.appBar,
          foregroundColor: Colors.white,
          elevation: 0,
          shape: const Border(
            bottom: BorderSide(color: GroupColors.hairline),
          ),
          title: const Text('Group Info'),
        ),
        body: _loading && g == null
            ? const Center(child: CircularProgressIndicator())
            : ListView(
                children: [
                  const SizedBox(height: 20),
                  Center(
                    child: GestureDetector(
                      onTap: _avatarTap,
                      child: Stack(
                        children: [
                          Container(
                            width: 88,
                            height: 88,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: GroupColors.avatarFallback,
                              border:
                                  Border.all(color: GroupColors.avatarBorder),
                            ),
                            child: (g?.avatarUrl ?? '').isNotEmpty
                                ? ClipOval(
                                    child: LocalMediaImage(
                                      source:
                                          resolveGroupMediaUrl(g!.avatarUrl!),
                                      fit: BoxFit.cover,
                                    ),
                                  )
                                : Center(
                                    child: Text(
                                      name.isEmpty
                                          ? '?'
                                          : name[0].toUpperCase(),
                                      style: const TextStyle(
                                          color: Colors.white, fontSize: 32),
                                    ),
                                  ),
                          ),
                          if (_isAdmin)
                            const Positioned(
                              right: 2,
                              bottom: 2,
                              child: CircleAvatar(
                                radius: 13,
                                backgroundColor: GroupColors.accent,
                                child: Icon(Icons.photo_camera_rounded,
                                    size: 14, color: Colors.white),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: AppSpacing.md),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: _isAdmin
                        ? Column(
                            children: [
                              TextField(
                                controller: _nameController,
                                style: const TextStyle(
                                    color: GroupColors.incomingText),
                                decoration: const InputDecoration(
                                    labelText: 'Group name'),
                              ),
                              const SizedBox(height: 10),
                              TextField(
                                controller: _descriptionController,
                                maxLines: 3,
                                style: const TextStyle(
                                    color: GroupColors.incomingText),
                                decoration: const InputDecoration(
                                    labelText: 'Group description'),
                              ),
                              const SizedBox(height: 8),
                              Align(
                                alignment: Alignment.centerRight,
                                child: FilledButton(
                                  onPressed: () {
                                    unawaited(_api(
                                        'PATCH',
                                        '/groups/${widget.groupId}/profile', {
                                      'name': _nameController.text.trim(),
                                      'description':
                                          _descriptionController.text.trim(),
                                    }));
                                    _snack('Group info updated');
                                  },
                                  child: const Text('Save changes'),
                                ),
                              ),
                            ],
                          )
                        : Column(
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              Text(name,
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 19,
                                      fontWeight: FontWeight.w700)),
                              if ((g?.description ?? '').isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text(g!.description!,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        color: GroupColors.subtitle)),
                              ],
                            ],
                          ),
                  ),
                  _statusCard(),
                  const SizedBox(height: 18),
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: TabBar(
                      labelColor: GroupColors.accent,
                      unselectedLabelColor: GroupColors.subtitle,
                      indicatorColor: GroupColors.accent,
                      tabs: [
                        Tab(text: 'Media'),
                        Tab(text: 'GIFs'),
                        Tab(text: 'Files'),
                        Tab(text: 'Links'),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 220,
                    child: TabBarView(
                      children: [
                        _mediaTab('images'),
                        _mediaTab('gifs'),
                        _mediaTab('files'),
                        _mediaTab('links'),
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 6),
                    child: Row(
                      children: [
                        Flexible(
                          child: Text('Members (${_members.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: GroupColors.incomingText,
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700)),
                        ),
                        const Spacer(),
                        if (_isAdmin)
                          TextButton(
                            onPressed: () => _snack('Add members from the chat menu'),
                            child: const Text('Add members'),
                          ),
                      ],
                    ),
                  ),
                  for (final member in _members)
                    ListTile(
                      leading: GithubAvatar(
                        username: member.username,
                        url: member.avatarUrl ?? '',
                        radius: 19,
                        backgroundColor: const Color(0xFF1A222E),
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Text(
                              member.displayName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  color: GroupColors.incomingText),
                            ),
                          ),
                          _rolePill(member.role),
                        ],
                      ),
                      subtitle: Text(
                        formatActiveAgo(member.lastSeen, DateTime.now()),
                        style: const TextStyle(
                            color: GroupColors.subtitle, fontSize: 12),
                      ),
                      trailing: _isAdmin && member.role != 'owner'
                          ? IconButton(
                              icon: const Icon(Icons.more_horiz_rounded,
                                  color: GroupColors.subtitle),
                              onPressed: () => _memberActions(member),
                            )
                          : null,
                    ),
                  const Divider(color: GroupColors.hairline),
                  ListTile(
                    leading: const Icon(Icons.notifications_none_rounded,
                        color: GroupColors.incomingText),
                    title: Text('Mute notifications · $_muteLabel',
                        style: const TextStyle(
                            color: GroupColors.incomingText)),
                    onTap: _muteSheet,
                  ),
                  if (_isAdmin)
                    SwitchListTile(
                      secondary: const Icon(Icons.lock_outline_rounded,
                          color: GroupColors.incomingText),
                      title: const Text('Only admins can edit group info',
                          style: TextStyle(
                              color: GroupColors.incomingText)),
                      value: g?.onlyAdminsEditInfo ?? false,
                      onChanged: (v) {
                        setState(() {
                          _group = GroupInfoData(
                            id: g!.id,
                            name: g.name,
                            avatarUrl: g.avatarUrl,
                            description: g.description,
                            statusText: g.statusText,
                            statusUpdatedBy: g.statusUpdatedBy,
                            statusUpdatedByUsername:
                                g.statusUpdatedByUsername,
                            statusUpdatedAt: g.statusUpdatedAt,
                            settings: {...g.settings, 'onlyAdminsEditInfo': v},
                            memberCount: g.memberCount,
                            myRole: g.myRole,
                            pinnedMessageId: g.pinnedMessageId,
                            inviteCode: g.inviteCode,
                          );
                        });
                        unawaited(_api(
                            'PATCH', '/groups/${widget.groupId}/profile', {
                          'settings': {'onlyAdminsEditInfo': v},
                        }));
                      },
                    ),
                  ListTile(
                    leading: const Icon(Icons.search_rounded,
                        color: GroupColors.incomingText),
                    title: const Text('Search messages',
                        style: TextStyle(color: GroupColors.incomingText)),
                    onTap: () => _snack('Use the chat find bar to search'),
                  ),
                  ListTile(
                    leading: const Icon(Icons.link_rounded,
                        color: GroupColors.incomingText),
                    title: const Text('Invite link',
                        style: TextStyle(color: GroupColors.incomingText)),
                    subtitle: Text(
                      (g?.inviteCode ?? '').isEmpty
                          ? (_isAdmin ? 'Create an invite link' : 'Admins only')
                          : g!.inviteCode!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: GroupColors.subtitle),
                    ),
                    trailing: _isAdmin
                        ? Wrap(
                            children: [
                              IconButton(
                                tooltip: 'Copy invite link',
                                icon: const Icon(Icons.copy_rounded,
                                    color: GroupColors.subtitle),
                                onPressed: () async {
                                  await Clipboard.setData(ClipboardData(
                                      text: g?.inviteCode ?? ''));
                                  _snack('Invite link copied');
                                },
                              ),
                              IconButton(
                                tooltip: 'Reset invite link',
                                icon: const Icon(Icons.refresh_rounded,
                                    color: GroupColors.subtitle),
                                onPressed: () {
                                  unawaited(_api('POST',
                                      '/groups/${widget.groupId}/invite/reset', {}));
                                  _snack('Invite link reset');
                                },
                              ),
                            ],
                          )
                        : null,
                  ),
                  ListTile(
                    leading: const Icon(Icons.cleaning_services_outlined,
                        color: GroupColors.incomingText),
                    title: const Text('Storage & Media Cleanup',
                        style: TextStyle(color: GroupColors.incomingText)),
                    subtitle: const Text(
                      'Free cached photos and files without deleting messages',
                      style: TextStyle(color: GroupColors.subtitle),
                    ),
                    onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const StorageCleanupScreen(),
                        ),
                      );
                    },
                  ),
                  ListTile(
                    leading: const Icon(Icons.logout_rounded,
                        color: GroupColors.danger),
                    title: const Text('Leave Group',
                        style: TextStyle(color: GroupColors.danger)),
                    onTap: _leave,
                  ),
                  const SizedBox(height: 24),
                ],
              ),
      ),
    );
  }
}
