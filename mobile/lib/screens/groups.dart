import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:share_plus/share_plus.dart';
import '../api.dart';
import '../language.dart';
import '../compact_ui.dart';
import '../ui.dart';
import 'chat.dart';
import 'group_invitations.dart';
import 'people.dart';
import 'organizer.dart';

final _inviteId = RegExp(
    r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
    caseSensitive: false);

String? groupInviteToken(Uri uri, SankofaApi api) {
  String? token;
  if (uri.scheme == 'sankofa' &&
      uri.host == 'group' &&
      uri.pathSegments.length == 1) {
    token = uri.pathSegments.single;
  } else if ((uri.scheme == 'https' || uri.scheme == 'http') &&
      uri.hasAuthority &&
      uri.userInfo.isEmpty &&
      uri.origin == api.resolve('').origin &&
      uri.path == '/groups/join/') {
    token = uri.fragment;
  }
  return token != null && _inviteId.hasMatch(token)
      ? token.toLowerCase()
      : null;
}

String groupInviteUrl(SankofaApi api, String token) =>
    api.resolve('').replace(path: '/groups/join/', fragment: token).toString();

ChatPage groupChat(SankofaApi api, Json group) => ChatPage(
      api: api,
      id: group['id'] as String,
      title: group['name'] as String,
      group: true,
      person: {...group, 'display_name': group['name']},
    );

IconData groupTemplateIcon(String templateId) => switch (templateId) {
      'religious' || 'church' => Icons.volunteer_activism,
      'academic' => Icons.school,
      'osusu' => Icons.savings,
      'business' => Icons.business_center,
      'family' => Icons.family_restroom,
      'community' => Icons.groups,
      'association' => Icons.account_balance,
      'project' => Icons.assignment,
      'sports' => Icons.sports_soccer,
      'events' => Icons.event,
      _ => Icons.groups_outlined,
    };

Future<bool> createGroupFlow(BuildContext context, SankofaApi api) async {
  final response = obj(await api.request('groups/templates/'));
  final templates = (response['results'] as List? ?? [])
      .map((item) => obj(item))
      .toList();
  if (!context.mounted || templates.isEmpty) return false;

  final selected = await showModalBottomSheet<Json>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (sheetContext) => SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.82,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Text('Choose a group experience',
                  style: Theme.of(sheetContext).textTheme.titleLarge),
            ),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 20),
              child: Text(
                  'Every Echo group uses the same secure group engine, with a workspace shaped around its purpose.'),
            ),
            Expanded(
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                itemCount: templates.length,
                separatorBuilder: (_, __) => const SizedBox(height: 8),
                itemBuilder: (context, index) {
                  final item = templates[index];
                  final features =
                      (item['enabled_features'] as List? ?? []).take(4).join(' · ');
                  return Card(
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor:
                            Theme.of(context).colorScheme.primaryContainer,
                        child: Icon(groupTemplateIcon('${item['id']}')),
                      ),
                      title: Text('${item['name'] ?? 'Group'}'),
                      subtitle: Text(
                        '${item['description'] ?? ''}${features.isEmpty ? '' : '\\n$features'}',
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                      ),
                      isThreeLine: true,
                      trailing: const Icon(Icons.chevron_right),
                      onTap: () => Navigator.pop(sheetContext, item),
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
  if (selected == null || !context.mounted) return false;

  final features =
      (selected['enabled_features'] as List? ?? []).join(', ');
  String? createdGroupId;
  final created = await edit(
    context,
    title: 'Create ${selected['name'] ?? 'group'}',
    description:
        '${selected['description'] ?? ''}\\n\\nYour initial workspace includes: $features. You can configure optional sections later.',
    fields: [
      const Field('name', 'Group name', max: 100),
      const Field('description', 'Description', max: 500,
          required: false, lines: 3),
      const Field('visibility', 'Who can find this group?', options: {
        'private': 'Private · invitation only',
        'invite_only': 'Invite link only',
      }),
      const Field('admins_only_posting', 'Who can post?', options: {
        'false': 'All members',
        'true': 'Administrators only',
      }),
    ],
    save: (data) async {
      final group = obj(await api.request('groups/', method: 'POST', data: {
        ...data,
        'group_type': selected['id'],
        'admins_only_posting': data['admins_only_posting'] == 'true',
      }));
      createdGroupId = group['id'] as String?;
    },
  );
  if (!created || createdGroupId == null || !context.mounted) return created;

  for (final artwork in [
    {'label': 'group logo', 'path': 'avatar', 'limit': 5},
    {'label': 'group cover', 'path': 'cover', 'limit': 8},
  ]) {
    final addArtwork = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text('Add a ${artwork['label']}?'),
        content: const Text(
            'You can add this now or skip it and update the group later.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Skip'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Choose image'),
          ),
        ],
      ),
    );
    if (addArtwork != true || !context.mounted) continue;
    final file = await ImagePicker().pickImage(
      source: ImageSource.gallery,
      maxWidth: artwork['path'] == 'cover' ? 1600.0 : 720.0,
      maxHeight: artwork['path'] == 'cover' ? 900.0 : 720.0,
      imageQuality: 82,
    );
    if (file == null || !context.mounted) continue;
    if (await file.length() > (artwork['limit'] as int) * 1024 * 1024) {
      notice(context, 'Choose a ${artwork['label']} under ${artwork['limit']} MB.');
      continue;
    }
    try {
      await api.upload(
        'groups/$createdGroupId/${artwork['path']}/',
        await file.readAsBytes(),
        'group-${artwork['path']}',
        'application/octet-stream',
        field: artwork['path'] as String,
      );
    } on ApiException catch (error) {
      if (context.mounted) notice(context, error);
    }
  }
  return true;
}

class JoinGroupPage extends StatefulWidget {
  const JoinGroupPage({super.key, required this.api, this.token});
  final SankofaApi api;
  final String? token;

  @override
  State<JoinGroupPage> createState() => _JoinGroupState();
}

class _JoinGroupState extends State<JoinGroupPage> {
  final input = TextEditingController();
  bool busy = false;

  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  Future<void> join() async {
    if (busy) return;
    final text = input.text.trim();
    final uri = Uri.tryParse(text);
    final token = widget.token ??
        (_inviteId.hasMatch(text)
            ? text.toLowerCase()
            : uri == null
                ? null
                : groupInviteToken(uri, widget.api));
    if (token == null) {
      notice(context, 'Paste a ${EchoBrand.name} group invitation link.');
      return;
    }
    setState(() => busy = true);
    try {
      final group = obj(await widget.api.request('groups/join-link/',
          method: 'POST', data: {'token': token}));
      if (!mounted) return;
      Navigator.of(context).pushReplacement(MaterialPageRoute<void>(
        builder: (_) => groupChat(widget.api, group),
      ));
    } on ApiException catch (e) {
      if (mounted)
        notice(
            context,
            e.status == 404
                ? 'This invitation has expired or is unavailable. Ask an admin for a new link.'
                : e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Join a group',
        child: ListView(padding: const EdgeInsets.all(24), children: [
          if (widget.token == null)
            TextField(
              controller: input,
              enabled: !busy,
              decoration: const InputDecoration(labelText: 'Invitation link'),
              autocorrect: false,
              enableSuggestions: false,
              onSubmitted: (_) => join(),
            )
          else
            const Text(
                'A group administrator invited you to join. Your ${EchoBrand.name} profile will be visible to other members according to your privacy settings.'),
          const SizedBox(height: 16),
          FilledButton(
              onPressed: busy ? null : join,
              child: Text(busy ? 'Joining…' : 'Join group')),
        ]),
      );
}

class GroupsPage extends StatefulWidget {
  const GroupsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<GroupsPage> createState() => _GroupsState();
}

class _GroupsState extends State<GroupsPage> {
  final list = GlobalKey<PageListState>();
  final search = TextEditingController();
  bool showSearch = false;

  @override
  void dispose() {
    search.dispose();
    super.dispose();
  }

  Future<void> groupOptions(BuildContext c, Json group) async {
    final action = await showModalBottomSheet<String>(
      context: c,
      builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.info_outline),
            title: const EchoLabel('Group details'),
            onTap: () => Navigator.pop(context, 'details')),
        ListTile(
            leading: const Icon(Icons.alarm_outlined),
            title: const EchoLabel('Set a reminder'),
            onTap: () => Navigator.pop(context, 'reminder')),
      ])),
    );
    if (!c.mounted) return;
    if (action == 'details') {
      await go(c, GroupDetails(api: widget.api, group: group));
      await list.currentState?.reload();
    }
    if (action == 'reminder')
      await remindAbout(c, widget.api, 'group', group['id']);
  }

  @override
  Widget build(BuildContext c) {
    final query = search.text.trim().toLowerCase();
    return Column(children: [
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: EchoSpace.sm),
        child: LayoutBuilder(builder: (context, constraints) {
          final labelWidth = singleLineTextWidth(
              context, 'Create group', Theme.of(context).textTheme.labelLarge);
          return Row(children: [
            IconButton(
                tooltip: 'Join with link',
                icon: const Icon(Icons.link),
                onPressed: () async {
                  await go(c, JoinGroupPage(api: widget.api));
                  await list.currentState?.reload();
                }),
            IconButton(
                tooltip: 'Group invitations',
                icon: const Icon(Icons.mail_outline),
                onPressed: () async {
                  await go(c, InvitationsPage(api: widget.api));
                  await list.currentState?.reload();
                }),
            const Spacer(),
            IconButton(
                tooltip: showSearch ? 'Close group search' : 'Search groups',
                icon: Icon(showSearch ? Icons.close : Icons.search),
                onPressed: () => setState(() {
                      showSearch = !showSearch;
                      if (!showSearch) search.clear();
                    })),
            EchoPrimaryAction(
                label: 'Create group',
                showLabel: constraints.maxWidth >= labelWidth + 200,
                icon: Icons.group_add_outlined,
                onPressed: () async {
                  try {
                    if (await createGroupFlow(c, widget.api)) {
                      list.currentState?.reload();
                    }
                  } on ApiException catch (error) {
                    if (c.mounted) notice(c, error);
                  }
                }),
          ]);
        }),
      ),
      if (showSearch)
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: EchoCompactSearch(
              controller: search,
              label: 'Search loaded groups',
              onChanged: (_) => setState(() {})),
        ),
      Expanded(
          child: PageList(
        key: list,
        api: widget.api,
        path: 'groups/',
        cacheOnPhone: true,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
        itemFilter: query.isEmpty
            ? null
            : (group) => '${group['name']}'.toLowerCase().contains(query),
        empty:
            query.isEmpty ? 'Bring your people together' : 'No matching groups',
        hint: query.isEmpty
            ? 'Create a group or accept an invitation.'
            : 'Load more groups if available, or change the search.',
        tile: (group, reload) {
          final message = obj(group['last_message']);
          final sender = obj(message['creator']);
          final preview = messagePreview(message,
              empty: switch (group['role']) {
                'owner' => 'Group owner',
                'admin' => 'Admin',
                _ => 'Member',
              });
          return EchoConversationRow(
            api: widget.api,
            person: {...group, 'display_name': group['name']},
            title: '${group['name']}',
            preview:
                sender.isEmpty ? preview : '${personName(sender)}: $preview',
            timestamp: relativeDateLabel(group['last_message_at']),
            unread: (group['unread_count'] as num?)?.toInt() ?? 0,
            muted: group['muted'] == true,
            onOptions: () => groupOptions(c, group),
            onOpen: () async {
              await showModalBottomSheet<void>(
                context: c,
                isScrollControlled: true,
                useSafeArea: true,
                backgroundColor: Theme.of(c).colorScheme.surface,
                showDragHandle: true,
                builder: (_) => GroupIntroductionSheet(
                  api: widget.api,
                  group: group,
                ),
              );
              reload();
            },
          );
        },
      )),
    ]);
  }
}

class GroupIntroductionSheet extends StatefulWidget {
  const GroupIntroductionSheet({
    super.key,
    required this.api,
    required this.group,
  });

  final SankofaApi api;
  final Json group;

  @override
  State<GroupIntroductionSheet> createState() => _GroupIntroductionSheetState();
}

class _GroupIntroductionSheetState extends State<GroupIntroductionSheet> {
  Json overview = {};
  List<Json> admins = [];
  Future<Uint8List>? coverBytes;
  bool loading = true;
  String? loadError;

  @override
  void initState() {
    super.initState();
    loadOverview();
  }

  Future<void> loadOverview() async {
    try {
      final responses = await Future.wait([
        widget.api.request('groups/${widget.group['id']}/overview/'),
        widget.api.request('groups/${widget.group['id']}/members/'),
      ]);
      final data = obj(responses[0]);
      final memberRows = (obj(responses[1])['results'] as List? ?? [])
          .map((item) => obj(item))
          .toList();
      final group = obj(data['group']);
      final coverUrl = group['cover_url'] as String?;
      if (mounted) setState(() {
        overview = data;
        admins = memberRows
            .where((member) =>
                member['role'] == 'owner' || member['role'] == 'admin')
            .toList();
        coverBytes = coverUrl == null ? null : widget.api.download(coverUrl);
        loading = false;
        loadError = null;
      });
    } catch (error) {
      if (mounted) setState(() {
        loading = false;
        loadError = '$error';
      });
    }
  }

  void openWorkspace(String title, String suffix) {
    go(context, _GroupWorkspacePage(
      api: widget.api,
      title: title,
      path: 'groups/${widget.group['id']}/$suffix',
    ));
  }

  @override
  Widget build(BuildContext context) {
    final group = obj(overview['group']).isEmpty
        ? widget.group
        : obj(overview['group']);
    final template = obj(group['template_config']);
    final templateName = '${template['name'] ?? switch (group['group_type']) {
      'church' => 'Religious Groups',
      'academic' => 'Academic Groups',
      'osusu' => 'Osusu Groups',
      'business' => 'Business Groups',
      'family' => 'Family Groups',
      'community' => 'Community Groups',
      'association' => 'Association Groups',
      'project' => 'Project Groups',
      'sports' => 'Sports Groups',
      'events' => 'Events & Planning Groups',
      _ => 'Echo Group',
    }}';
    final enabled = (group['enabled_sections'] as List? ?? []).cast<String>();
    final legacyDefaults = enabled.isEmpty &&
        ['church', 'general'].contains(group['group_type']);
    final actions = <Map<String, dynamic>>[
      {'key': 'announcements', 'label': 'Announcements', 'icon': Icons.campaign_outlined, 'title': 'Noticeboard', 'path': 'announcements/'},
      {'key': 'tasks', 'label': 'Tasks', 'icon': Icons.task_alt_outlined, 'title': 'Tasks', 'path': 'tasks/?mine=true'},
      {'key': 'polls', 'label': 'Polls', 'icon': Icons.poll_outlined, 'title': 'Polls', 'path': 'polls/'},
      {'key': 'events', 'label': 'Events', 'icon': Icons.event, 'title': 'Events', 'path': 'events/'},
      {'key': 'library', 'label': 'Documents', 'icon': Icons.library_books_outlined, 'title': 'Library', 'path': 'library/'},
    ];
    final visibleActions = actions.where((item) =>
        legacyDefaults || enabled.contains(item['key'])).toList();
    final memberCount = overview['member_count'] ?? 0;
    final recentMessages = (overview['recent_message_count'] as num?)?.toInt();
    final visibilityLabel = switch (group['visibility']) {
      'public' => 'Public',
      'invite_only' => 'Invite link only',
      _ => 'Private',
    };
    final announcement = obj(overview['pinned_announcement']);
    final event = obj(overview['upcoming_event']);
    final task = obj(overview['outstanding_task']);

    return SizedBox(
      height: MediaQuery.sizeOf(context).height * 0.84,
      child: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                children: [
                  if (coverBytes != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: FutureBuilder<Uint8List>(
                          future: coverBytes,
                          builder: (context, snapshot) => snapshot.hasData
                              ? Image.memory(
                                  snapshot.data!,
                                  height: 116,
                                  width: double.infinity,
                                  fit: BoxFit.cover,
                                  cacheWidth: 900,
                                )
                              : Container(
                                  height: 72,
                                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                                  alignment: Alignment.center,
                                  child: const Icon(Icons.image_outlined),
                                ),
                        ),
                      ),
                    ),
                  Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Row(
                      children: [
                        PhotoAvatar(
                          api: widget.api,
                          person: {...group, 'display_name': group['name']},
                          size: 68,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${group['name'] ?? 'Echo Group'}',
                                  style: Theme.of(context).textTheme.titleLarge),
                              const SizedBox(height: 4),
                              Text(templateName,
                                  style: Theme.of(context).textTheme.labelLarge),
                              const SizedBox(height: 4),
                              Text('$visibilityLabel group · $memberCount members'),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  if ('${group['description'] ?? ''}'.trim().isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 14),
                      child: Text('${group['description']}'),
                    ),
                  if (admins.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        'Administrators: ${admins.map(personName).join(', ')}',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  const SizedBox(height: 18),
                  Text('Your group workspace',
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: visibleActions.map((item) => ActionChip(
                      avatar: Icon(item['icon'] as IconData, size: 18),
                      label: Text(item['label'] as String),
                      onPressed: () => openWorkspace(
                        item['title'] as String,
                        item['path'] as String,
                      ),
                    )).toList(),
                  ),
                  if (recentMessages != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text('$recentMessages messages in the last 7 days',
                          style: Theme.of(context).textTheme.bodySmall),
                    ),
                  if (loading) ...[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(),
                  ],
                  if (loadError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text('Some group activity could not be loaded.',
                          style: TextStyle(color: Theme.of(context).colorScheme.error)),
                    ),
                  if (announcement.isNotEmpty || event.isNotEmpty || task.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text('Group activity', style: Theme.of(context).textTheme.titleMedium),
                    if (announcement.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.campaign_outlined),
                        title: Text('${announcement['title'] ?? 'Announcement'}'),
                        subtitle: Text('${announcement['body'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      ),
                    if (event.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event),
                        title: Text('${event['title'] ?? 'Upcoming event'}'),
                        subtitle: Text('${event['location'] ?? ''} · ${dateLabel(event['start_at'])}'),
                      ),
                    if (task.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.task_alt_outlined),
                        title: Text('${task['title'] ?? 'Outstanding task'}'),
                        subtitle: Text('${task['status'] ?? 'Open'}'),
                      ),
                  ],
                  const SizedBox(height: 12),
                  Text(
                    '${group['role'] == 'owner' ? 'You are the group owner.' : group['role'] == 'admin' ? 'You are a group administrator.' : 'You are a group member.'}',
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 18),
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('SEE GROUP CHAT'),
                  onPressed: () {
                    final navigator = Navigator.of(context);
                    navigator.pop();
                    navigator.push(MaterialPageRoute<void>(
                      builder: (_) => groupChat(widget.api, group),
                    ));
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class GroupDetails extends StatefulWidget {
  const GroupDetails({super.key, required this.api, required this.group});
  final SankofaApi api;
  final Json group;
  @override
  State<GroupDetails> createState() => _GroupDetailsState();
}

class _GroupDetailsState extends State<GroupDetails> {
  late Json group = widget.group;
  final list = GlobalKey<PageListState>();
  bool get owner => group['owner'] == widget.api.userId;
  bool get admin => owner || group['role'] == 'admin';
  String get path => 'groups/${group['id']}/';
  bool savingPhoto = false, savingPreferences = false;

  Future<void> updatePreference(String key, bool value) async {
    if (savingPreferences) return;
    setState(() => savingPreferences = true);
    await attempt(context, () async {
      final changed = obj(await widget.api.request(
        key == 'muted' ? '${path}preferences/' : path,
        method: 'PATCH',
        data: {key: value},
      ));
      if (mounted) setState(() => group = {...group, ...changed});
    });
    if (mounted) setState(() => savingPreferences = false);
  }

  Future<void> updateWorkspaceFeature(String feature, bool enabled) async {
    if (savingPreferences) return;
    final sections = (group['enabled_sections'] as List? ?? []).cast<String>().toSet();
    if (enabled) {
      sections.add(feature);
    } else {
      sections.remove(feature);
    }
    setState(() => savingPreferences = true);
    await attempt(context, () async {
      final changed = obj(await widget.api.request(
        path,
        method: 'PATCH',
        data: {'enabled_sections': sections.toList()},
      ));
      if (mounted) setState(() => group = {...group, ...changed});
    });
    if (mounted) setState(() => savingPreferences = false);
  }

  Future<void> photo({bool remove = false}) async {
    if (savingPhoto) return;
    setState(() => savingPhoto = true);
    await attempt(context, () async {
      Json updated;
      if (remove) {
        updated =
            obj(await widget.api.request('${path}avatar/', method: 'DELETE'));
      } else {
        final file = await ImagePicker().pickImage(
            source: ImageSource.gallery,
            maxWidth: 720,
            maxHeight: 720,
            imageQuality: 82);
        if (file == null || !mounted) return;
        if (await file.length() > 5 * 1024 * 1024) {
          throw ApiException('Choose a group photo under 5 MB.');
        }
        updated = obj(await widget.api.upload('${path}avatar/',
            await file.readAsBytes(), 'group-photo', 'application/octet-stream',
            field: 'avatar'));
      }
      if (mounted) setState(() => group = updated);
    });
    if (mounted) setState(() => savingPhoto = false);
  }

  Future<void> manageMember(
      String action, Json member, VoidCallback reload) async {
    final memberPath = '${path}members/${member['user_id']}/';
    if (action == 'remove') {
      if (!await confirm(context, 'Remove ${personName(member)}?',
              'They will lose access to the group and its voice messages.',
              action: 'Remove member', destructive: true) ||
          !mounted) return;
      await attempt(context, () async {
        await widget.api.request(memberPath, method: 'DELETE');
        reload();
      });
    } else {
      await attempt(context, () async {
        await widget.api.request(memberPath,
            method: 'PATCH', data: {'is_admin': action == 'promote'});
        reload();
      });
    }
  }

  Widget _workspaceAction({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) =>
      ActionChip(
        avatar: Icon(icon, size: 18),
        label: Text(label),
        onPressed: onTap,
      );

  void openWorkspace(String label, String path) {
    go(
      context,
      _GroupWorkspacePage(
        api: widget.api,
        title: label,
        path: path,
        groupPath: this.path,
      ),
    );
  }

  @override
  Widget build(BuildContext c) {
    final templateConfig = obj(group['template_config']);
    final optionalFeatures =
        (templateConfig['optional_features'] as List? ?? [])
            .where((feature) => feature == 'polls')
            .cast<String>()
            .toList();
    final enabledSections =
        (group['enabled_sections'] as List? ?? []).cast<String>().toSet();
    final legacyDefaults = enabledSections.isEmpty &&
        ['church', 'general'].contains(group['group_type']);
    return Frame(
        title: 'Group details',
        child: PageList(
          key: list,
          api: widget.api,
          path: '${path}members/',
          header:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Card(
              color: Theme.of(c).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(EchoSpace.lg),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        PhotoAvatar(
                            api: widget.api,
                            person: {...group, 'display_name': group['name']},
                            size: 56),
                        const SizedBox(width: EchoSpace.md),
                        Expanded(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              Text('${group['name']}',
                                  style: Theme.of(c).textTheme.headlineSmall),
                              Text(owner
                                  ? 'Group owner'
                                  : admin
                                      ? 'Admin'
                                      : 'Member'),
                            ])),
                      ]),
                      if ('${group['description'] ?? ''}'.isNotEmpty)
                        Padding(
                            padding: const EdgeInsets.only(top: EchoSpace.md),
                            child: Text('${group['description']}')),
                    ]),
              ),
            ),
            const SizedBox(height: EchoSpace.md),
            const _GroupSectionTitle('Group workspace'),
            Wrap(
              spacing: EchoSpace.sm,
              runSpacing: EchoSpace.xs,
              children: [
                _workspaceAction(
                  icon: Icons.chat_bubble_outline,
                  label: 'Chat',
                  onTap: () => go(c, groupChat(widget.api, group)),
                ),
                if (legacyDefaults || enabledSections.contains('announcements'))
                  _workspaceAction(
                    icon: Icons.campaign_outlined,
                  label: 'Noticeboard',
                  onTap: () => openWorkspace(
                    'Noticeboard',
                    '${path}announcements/',
                  ),
                ),
                if (legacyDefaults || enabledSections.contains('tasks') || enabledSections.contains('assignments'))
                  _workspaceAction(
                    icon: Icons.task_alt_outlined,
                  label: 'Tasks',
                  onTap: () => openWorkspace(
                    'Tasks',
                    '${path}tasks/',
                  ),
                ),
                if (legacyDefaults || enabledSections.contains('polls') || enabledSections.contains('team_polls'))
                  _workspaceAction(
                    icon: Icons.poll_outlined,
                  label: 'Polls',
                  onTap: () => openWorkspace(
                    'Polls',
                    '${path}polls/',
                  ),
                ),
                if (legacyDefaults || enabledSections.contains('events') || enabledSections.contains('event_schedule'))
                  _workspaceAction(
                    icon: Icons.event,
                  label: 'Events',
                  onTap: () => openWorkspace(
                    'Events',
                    '${path}events/',
                  ),
                ),
                if (legacyDefaults || enabledSections.contains('library') || enabledSections.contains('documents'))
                  _workspaceAction(
                    icon: Icons.library_books_outlined,
                  label: 'Library',
                  onTap: () => openWorkspace(
                    'Library',
                    '${path}library/',
                  ),
                ),
              ],
            ),
            const SizedBox(height: EchoSpace.md),
            const _GroupSectionTitle('Notifications'),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 2),
              title: const Text('Mute group notifications'),
              subtitle:
                  const Text('Messages remain available in the group chat.'),
              value: group['muted'] == true,
              onChanged: savingPreferences
                  ? null
                  : (value) => updatePreference('muted', value),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.library_music_outlined),
              title: const Text('Shared voice messages'),
              onTap: () => go(
                  c,
                  Frame(
                    title: 'Shared voice messages',
                    child: PageList(
                      api: widget.api,
                      path: '${path}messages/?media=voice',
                      empty: 'No shared voice messages',
                      hint: 'Voice messages from this group will appear here.',
                      tile: (message, _) => ListTile(
                        leading: const Icon(Icons.play_circle_outline),
                        title: Text(personName(obj(message['creator']))),
                        subtitle:
                            Text(relativeDateLabel(message['created_at'])),
                        onTap: message['attachment'] is Map
                            ? () => go(
                                c,
                                AttachmentPage(
                                    api: widget.api,
                                    attachment: obj(message['attachment'])))
                            : null,
                      ),
                    ),
                  )),
            ),
            ListTile(
              dense: true,
              leading: const Icon(Icons.alarm_outlined),
              title: const Text('Set group reminder'),
              onTap: () => remindAbout(c, widget.api, 'group', group['id']),
            ),
            if (admin) ...[
              const _GroupSectionTitle('Group permissions'),
              if (optionalFeatures.isNotEmpty) ...[
                const _GroupSectionTitle('Optional workspace sections'),
                ...optionalFeatures.map((feature) => CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(feature
                          .split('_')
                          .map((part) => part.isEmpty
                              ? part
                              : '${part[0].toUpperCase()}${part.substring(1)}')
                          .join(' ')),
                      value: enabledSections.contains(feature),
                      onChanged: savingPreferences
                          ? null
                          : (value) => updateWorkspaceFeature(
                              feature, value == true),
                    )),
              ],
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 2),
                title: const Text('Only admins can send messages'),
                subtitle: const Text(
                    'Members can still read messages in this group.'),
                value: group['admins_only_posting'] == true,
                onChanged: savingPreferences
                    ? null
                    : (value) => updatePreference('admins_only_posting', value),
              ),
              Wrap(spacing: 8, children: [
                TextButton.icon(
                  onPressed: savingPhoto ? null : photo,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text('Change group photo'),
                ),
                if (group['avatar_url'] != null)
                  TextButton(
                    onPressed: savingPhoto ? null : () => photo(remove: true),
                    child: const Text('Remove photo'),
                  ),
              ]),
              TextButton.icon(
                onPressed: () => go(
                    c,
                    PeoplePage(
                        api: widget.api,
                        select: (p) async {
                          await widget.api.request('${path}invite/',
                              method: 'POST', data: {'user_id': p['user_id']});
                          list.currentState?.reload();
                        })),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Invite a person'),
              ),
              TextButton.icon(
                onPressed: () => go(
                    c,
                    GroupLinkPage(
                        api: widget.api, groupId: group['id'] as String)),
                icon: const Icon(Icons.link),
                label: const Text('Manage invitation link'),
              ),
              TextButton(
                onPressed: () =>
                    edit(c, title: 'Edit group information', fields: [
                  Field('name', 'Group name',
                      max: 100, initial: group['name'] as String),
                  Field('description', 'Description',
                      max: 500,
                      lines: 3,
                      required: false,
                      initial: '${group['description'] ?? ''}'),
                ], save: (data) async {
                  final changed = obj(await widget.api
                      .request(path, method: 'PATCH', data: data));
                  if (mounted) setState(() => group = changed);
                }),
                child: const Text('Edit group information'),
              ),
            ],
            TextButton(
              style: TextButton.styleFrom(
                  foregroundColor: Theme.of(c).colorScheme.error),
              onPressed: () async {
                if (!await confirm(
                        c,
                        owner ? 'Delete group?' : 'Leave group?',
                        owner
                            ? 'The group and its messages will be removed.'
                            : 'You will need an invitation to rejoin.',
                        action: owner ? 'Delete group' : 'Leave group',
                        destructive: true) ||
                    !c.mounted) return;
                await attempt(c, () async {
                  await widget.api.request(owner ? path : '${path}leave/',
                      method: owner ? 'DELETE' : 'POST');
                  await widget.api
                      .removeLocalList('${path}messages/?chronological=true');
                  if (c.mounted) Navigator.pop(c);
                });
              },
              child: Text(owner ? 'Delete group' : 'Leave group'),
            ),
            const _GroupSectionTitle('Members and administrators'),
          ]),
          tile: (m, reload) {
            final role = m['role'];
            final other = m['user_id'] != widget.api.userId && role != 'owner';
            final changeRole = admin &&
                other &&
                m['accepted'] == true &&
                (owner || role != 'admin');
            final remove = admin && other && (owner || role != 'admin');
            return ListTile(
              leading: PhotoAvatar(api: widget.api, person: m),
              title: Text(personName(m)),
              subtitle: Text(m['accepted'] != true
                  ? 'Invited'
                  : switch (role) {
                      'owner' => 'Owner',
                      'admin' => 'Admin',
                      _ => 'Member',
                    }),
              trailing: changeRole || remove
                  ? PopupMenuButton<String>(
                      tooltip: 'Manage ${personName(m)}',
                      onSelected: (action) => manageMember(action, m, reload),
                      itemBuilder: (_) => [
                        if (changeRole)
                          PopupMenuItem(
                            value: role == 'admin' ? 'demote' : 'promote',
                            child: Text(role == 'admin'
                                ? 'Remove admin role'
                                : 'Make admin'),
                          ),
                        if (remove)
                          const PopupMenuItem(
                              value: 'remove', child: Text('Remove member')),
                      ],
                    )
                  : null,
            );
          },
        ),
      );
  }
}

class _GroupSectionTitle extends StatelessWidget {
  const _GroupSectionTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: EchoSpace.md, bottom: EchoSpace.xs),
        child: Semantics(
            header: true,
            child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
      );
}

class _GroupWorkspacePage extends StatefulWidget {
  const _GroupWorkspacePage({
    required this.api,
    required this.title,
    required this.path,
    required this.groupPath,
  });
  final SankofaApi api;
  final String title, path, groupPath;
  @override
  State<_GroupWorkspacePage> createState() => _GroupWorkspacePageState();
}

class _GroupWorkspacePageState extends State<_GroupWorkspacePage> {
  final list = GlobalKey<PageListState>();
  bool saving = false;
  String get endpoint => widget.path.split('?').first;
  IconData get workspaceIcon => switch (widget.title) {
    'Noticeboard' => Icons.campaign_outlined,
    'Tasks' => Icons.task_alt_outlined,
    'Polls' => Icons.poll_outlined,
    'Events' => Icons.event,
    'Library' => Icons.library_books_outlined,
    _ => Icons.folder_outlined,
  };

  Future<void> createItem() async {
    if (saving) return;
    final title = TextEditingController();
    final details = TextEditingController();
    final options = TextEditingController(text: 'Option 1\nOption 2');
    final location = TextEditingController();
    final startAt = TextEditingController(
      text: DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String(),
    );
    final pollEndsAt = TextEditingController();
    var pollMode = 'single';
    var pollAnonymous = false;
    final selectedAssignees = <String>{};
    List<Json> members = [];
    final isPoll = widget.title == 'Polls';
    final isEvent = widget.title == 'Events';
    final isLibrary = widget.title == 'Library';
    try {
      if (widget.title == 'Tasks') {
        try {
          members = rows(await widget.api.request('${widget.groupPath}members/'));
        } catch (error) {
          if (mounted) notice(context, error);
          return;
        }
      }
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, refreshDialog) => AlertDialog(
            title: Text(switch (widget.title) {
              'Noticeboard' => 'New announcement',
              'Tasks' => 'Create task',
              'Polls' => 'Create poll',
              'Events' => 'Create event',
              'Library' => 'Add resource link',
              _ => 'Create item',
            }),
            content: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: isPoll ? 'Question' : isLibrary ? 'Resource title' : 'Title',
                  ),
                ),
                if (!isPoll && !isLibrary)
                  TextField(
                    controller: details,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Description'),
                  ),
                if (widget.title == 'Tasks' && members.isNotEmpty) ...[
                  const Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: EdgeInsets.only(top: 12, bottom: 4),
                      child: Text('Assign to members'),
                    ),
                  ),
                  ...members.map((member) {
                    final userId = '${member['user_id']}';
                    return CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selectedAssignees.contains(userId),
                      title: Text(personName(member)),
                      onChanged: (checked) => refreshDialog(() {
                        if (checked == true) {
                          selectedAssignees.add(userId);
                        } else {
                          selectedAssignees.remove(userId);
                        }
                      }),
                    );
                  }),
                ],
                if (isPoll) ...[
                  TextField(
                    controller: details,
                    maxLines: 3,
                    decoration: const InputDecoration(labelText: 'Description (optional)'),
                  ),
                  TextField(
                    controller: options,
                    maxLines: 4,
                    decoration: const InputDecoration(
                      labelText: 'Options, one per line',
                      helperText: 'At least two options are required.',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: pollMode,
                    decoration: const InputDecoration(labelText: 'Voting type'),
                    items: const [
                      DropdownMenuItem(value: 'single', child: Text('Choose one')),
                      DropdownMenuItem(value: 'multiple', child: Text('Choose multiple')),
                    ],
                    onChanged: (value) => refreshDialog(() => pollMode = value ?? 'single'),
                  ),
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: pollAnonymous,
                    title: const Text('Anonymous voting'),
                    onChanged: (value) => refreshDialog(
                      () => pollAnonymous = value ?? false,
                    ),
                  ),
                  TextField(
                    controller: pollEndsAt,
                    decoration: const InputDecoration(
                      labelText: 'Deadline (ISO format, optional)',
                      helperText: 'Example: 2027-01-15T10:00:00Z',
                    ),
                  ),
                ],
                if (isEvent) ...[
                  TextField(
                    controller: startAt,
                    decoration: const InputDecoration(
                      labelText: 'Start date and time (ISO format)',
                      helperText: 'Example: 2027-01-15T10:00:00Z',
                    ),
                  ),
                  TextField(
                    controller: location,
                    decoration: const InputDecoration(labelText: 'Location'),
                  ),
                ],
                if (isLibrary)
                  TextField(
                    controller: details,
                    decoration: const InputDecoration(labelText: 'HTTPS resource link'),
                  ),
              ]),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(dialogContext, false), child: const Text('Cancel')),
              FilledButton(onPressed: () => Navigator.pop(dialogContext, true), child: const Text('Create')),
            ],
          ),
        ),
      );
      if (confirmed != true || !mounted) return;
      final name = title.text.trim();
      if (name.isEmpty) {
        notice(context, 'Enter a title first.');
        return;
      }
      final Map<String, dynamic> data;
      if (isPoll) {
        final values = options.text.split('\n').map((v) => v.trim()).where((v) => v.isNotEmpty).toList();
        if (values.length < 2) {
          notice(context, 'A poll needs at least two options.');
          return;
        }
        final deadlineText = pollEndsAt.text.trim();
        final deadline = deadlineText.isEmpty ? null : DateTime.tryParse(deadlineText);
        if (deadlineText.isNotEmpty && deadline == null) {
          notice(context, 'Enter a valid poll deadline.');
          return;
        }
        data = {
          'question': name,
          'description': details.text.trim(),
          'options': values,
          'mode': pollMode,
          'anonymous': pollAnonymous,
          if (deadline != null) 'ends_at': deadline.toUtc().toIso8601String(),
        };
      } else if (isEvent) {
        final parsed = DateTime.tryParse(startAt.text.trim());
        if (parsed == null) {
          notice(context, 'Enter a valid event date and time.');
          return;
        }
        data = {'title': name, 'description': details.text.trim(), 'start_at': parsed.toUtc().toIso8601String(), 'location': location.text.trim()};
      } else if (isLibrary) {
        final uri = Uri.tryParse(details.text.trim());
        if (uri == null || !['http', 'https'].contains(uri.scheme) || uri.host.isEmpty) {
          notice(context, 'Enter a valid resource link.');
          return;
        }
        data = {'title': name, 'external_link': uri.toString()};
      } else {
        data = {
          'title': name,
          if (widget.title == 'Noticeboard') 'body': details.text.trim(),
          if (widget.title == 'Tasks') ...{
            'description': details.text.trim(),
            'assignee_ids': selectedAssignees.toList(),
          },
        };
      }
      setState(() => saving = true);
      await attempt(context, () async {
        await widget.api.request(endpoint, method: 'POST', data: data);
        await list.currentState?.reload();
        if (mounted) notice(context, 'Published successfully.');
      });
    } finally {
      title.dispose();
      details.dispose();
      options.dispose();
      location.dispose();
      startAt.dispose();
      pollEndsAt.dispose();
      if (mounted && saving) setState(() => saving = false);
    }
  }

  Future<void> vote(Json poll) async {
    final values = (poll['options'] as List? ?? []).map((v) => obj(v)).toList();
    final selected = <String>{};
    final multiple = poll['mode'] == 'multiple';
    final result = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: Text('${poll['question']}'),
          content: Column(mainAxisSize: MainAxisSize.min, children: values.map((option) {
            final id = '${option['id']}';
            return CheckboxListTile(
              value: selected.contains(id),
              title: Text('${option['label']}'),
              onChanged: (checked) => refreshDialog(() {
                if (!multiple) selected.clear();
                if (checked == true) { selected.add(id); } else { selected.remove(id); }
              }),
            );
          }).toList()),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            FilledButton(
              onPressed: selected.isEmpty ? null : () => Navigator.pop(dialogContext, selected.toList()),
              child: const Text('Submit vote'),
            ),
          ],
        ),
      ),
    );
    if (result == null || !mounted) return;
    await attempt(context, () async {
      await widget.api.request('${endpoint}${poll['id']}/vote/', method: 'POST', data: {'option_ids': result});
      await list.currentState?.reload();
    });
  }

  Future<void> updateTask(Json task) async {
    await attempt(context, () async {
      await widget.api.request('${endpoint}${task['id']}/', method: 'PATCH', data: {'status': 'completed'});
      await list.currentState?.reload();
    });
  }

  Future<void> respondToEvent(Json event, String status) async {
    await attempt(context, () async {
      await widget.api.request(
        '${endpoint}${event['id']}/attendance/',
        method: 'POST',
        data: {'status': status},
      );
      await list.currentState?.reload();
    });
  }

  Future<void> acknowledge(Json announcement) async {
    await attempt(context, () async {
      await widget.api.request(
        '${endpoint}${announcement['id']}/acknowledge/',
        method: 'POST',
      );
      await list.currentState?.reload();
    });
  }

  @override
  Widget build(BuildContext context) {
    final canCreate = ['Noticeboard', 'Tasks', 'Polls', 'Events', 'Library'].contains(widget.title);
    return Frame(
      title: widget.title,
      fab: canCreate ? FloatingActionButton.extended(
        onPressed: saving ? null : createItem,
        icon: saving ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)) : const Icon(Icons.add),
        label: const Text('Add'),
      ) : null,
      child: PageList(
        key: list,
        api: widget.api,
        path: widget.path,
        empty: 'Nothing here yet',
        hint: 'New items shared with this group will appear here.',
        tile: (item, _) {
          final itemTitle = '${item['title'] ?? item['question'] ?? 'Group item'}';
          final description = '${item['description'] ?? item['body'] ?? item['location'] ?? ''}';
          final pollResults = widget.title == 'Polls'
              ? (item['options'] as List? ?? [])
                  .map((value) {
                    final option = obj(value);
                    return '${option['label']}: ${option['votes'] ?? 0}';
                  })
                  .join(' · ')
              : '';
          final details = [
            description,
            if (pollResults.isNotEmpty) pollResults,
            if (widget.title == 'Polls')
              '${item['participation'] ?? 0} participating',
          ].where((value) => value.isNotEmpty).join('\n');
          Widget? trailing;
          if (widget.title == 'Noticeboard' &&
              item['acknowledged_by_me'] != true) {
            trailing = TextButton(
              onPressed: () => acknowledge(item),
              child: const Text('Acknowledge'),
            );
          } else if (widget.title == 'Polls') {
            trailing = item['has_voted'] == true
                ? const Chip(label: Text('Voted'))
                : IconButton(tooltip: 'Vote', onPressed: () => vote(item), icon: const Icon(Icons.how_to_vote_outlined));
          } else if (widget.title == 'Tasks' && item['status'] != 'completed') {
            trailing = IconButton(tooltip: 'Mark complete', onPressed: () => updateTask(item), icon: const Icon(Icons.check_circle_outline));
          } else if (widget.title == 'Events' && item['attendance_enabled'] == true) {
            trailing = PopupMenuButton<String>(
              tooltip: 'Respond to event',
              onSelected: (value) => respondToEvent(item, value),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'going', child: Text('Going')),
                PopupMenuItem(value: 'maybe', child: Text('Maybe')),
                PopupMenuItem(value: 'not_going', child: Text('Not going')),
              ],
              child: Padding(
                padding: const EdgeInsets.all(8),
                child: Text(item['my_status'] == null ? 'RSVP' : '${item['my_status']}'),
              ),
            );
          } else if (widget.title == 'Library' && '${item['external_link'] ?? ''}'.isNotEmpty) {
            trailing = IconButton(
              tooltip: 'Copy resource link',
              onPressed: () async {
                await Clipboard.setData(ClipboardData(text: '${item['external_link']}'));
                if (context.mounted) notice(context, 'Resource link copied.');
              },
              icon: const Icon(Icons.copy_outlined),
            );
          }
          return Card(
            child: ListTile(
              leading: Icon(workspaceIcon),
              title: Text(itemTitle),
              subtitle: details.isEmpty ? null : Text(details),
              trailing: trailing,
            ),
          );
        },
      ),
    );
  }
}

class GroupLinkPage extends StatefulWidget {
  const GroupLinkPage({super.key, required this.api, required this.groupId});
  final SankofaApi api;
  final String groupId;

  @override
  State<GroupLinkPage> createState() => _GroupLinkState();
}

class _GroupLinkState extends State<GroupLinkPage> {
  Json? invitation;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    load('GET');
  }

  Future<void> load(String method) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final data = obj(await widget.api
          .request('groups/${widget.groupId}/invite-link/', method: method));
      if (mounted) setState(() => invitation = data);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final token = invitation?['token'] as String?;
    final url = token == null ? null : groupInviteUrl(widget.api, token);
    return Frame(
      title: 'Invitation link',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note(
            'Anyone with the link can join after confirming in the app. Share it with people you trust. Links expire after seven days.'),
        if (busy) const LinearProgressIndicator(),
        if (error != null) ...[
          Text(error!),
          TextButton(
              onPressed: busy ? null : () => load('GET'),
              child: const Text('Try again')),
        ],
        if (url != null) ...[
          SelectableText(url),
          Text('Expires ${dateLabel(invitation?['expires_at'])}'),
          Wrap(spacing: 8, children: [
            TextButton.icon(
                icon: const Icon(Icons.copy),
                label: const Text('Copy link'),
                onPressed: busy
                    ? null
                    : () async {
                        await Clipboard.setData(ClipboardData(text: url));
                        if (context.mounted) notice(context, 'Link copied.');
                      }),
            TextButton.icon(
                icon: const Icon(Icons.share_outlined),
                label: const Text('Share link'),
                onPressed: busy
                    ? null
                    : () => attempt(context, () async {
                          final box = context.findRenderObject() as RenderBox?;
                          await Share.share(url,
                              sharePositionOrigin: box == null
                                  ? null
                                  : box.localToGlobal(Offset.zero) & box.size);
                        })),
          ]),
          OutlinedButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await confirm(context, 'Revoke the link?',
                              'People will need a new link to join. Current members can still access the group.') &&
                          mounted) {
                        await load('DELETE');
                      }
                    },
              child: const Text('Revoke link')),
        ] else if (invitation != null)
          FilledButton(
              onPressed: busy ? null : () => load('POST'),
              child: const Text('Create link')),
      ]),
    );
  }
}
