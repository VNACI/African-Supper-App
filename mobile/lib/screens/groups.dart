import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:file_selector/file_selector.dart';
import 'package:mime/mime.dart';
import 'package:share_plus/share_plus.dart';
import '../api.dart';
import '../community/save_video_native.dart';
import '../language.dart';
import '../compact_ui.dart';
import '../ui.dart';
import 'chat.dart';
import 'group_invitations.dart';
import 'people.dart';
import 'organizer.dart';
import 'group_voice_room.dart';

final _inviteId = RegExp(
  r'^[a-f0-9]{8}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{4}-[a-f0-9]{12}$',
  caseSensitive: false,
);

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

Color groupTemplateAccent(String templateId, ColorScheme scheme) =>
    switch (templateId) {
      'religious' || 'church' || 'family' || 'sports' => scheme.tertiary,
      'osusu' || 'business' || 'community' || 'events' => scheme.secondary,
      'academic' || 'association' || 'project' => scheme.primary,
      _ => scheme.primary,
    };

Future<bool> createGroupFlow(BuildContext context, SankofaApi api) async {
  final response = obj(await api.request('groups/templates/'));
  final templates =
      (response['results'] as List? ?? []).map((item) => obj(item)).toList();
  if (!context.mounted || templates.isEmpty) return false;

  final templatePage = ValueNotifier<int>(0);
  final selected = await showModalBottomSheet<Json>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
    ),
    builder: (sheetContext) => SafeArea(
      child: FractionallySizedBox(
        heightFactor: 0.88,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 14, 22, 8),
              child: Text(
                'Choose a group experience',
                style: Theme.of(sheetContext).textTheme.headlineSmall,
              ),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 22),
              child: Text(
                'Swipe through the group spaces. Each template is tailored to the way your members work together.',
                style: Theme.of(sheetContext).textTheme.bodyMedium,
              ),
            ),
            const SizedBox(height: EchoSpace.md),
            Expanded(
              child: Column(
                children: [
                  Expanded(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final cardWidth = (constraints.maxWidth * 0.82)
                            .clamp(280.0, 360.0)
                            .toDouble();
                        return NotificationListener<ScrollNotification>(
                          onNotification: (notification) {
                            if (notification is ScrollUpdateNotification) {
                              final next = (notification.metrics.pixels /
                                      (cardWidth + EchoSpace.md))
                                  .round()
                                  .clamp(0, templates.length - 1)
                                  .toInt();
                              if (templatePage.value != next) {
                                templatePage.value = next;
                              }
                            }
                            return false;
                          },
                          child: ListView.separated(
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.fromLTRB(18, 4, 18, 18),
                            itemCount: templates.length,
                            separatorBuilder: (_, __) =>
                                const SizedBox(width: EchoSpace.md),
                            itemBuilder: (context, index) {
                              final item = templates[index];
                              final features =
                                  (item['enabled_features'] as List? ?? [])
                                      .take(5)
                                      .map((feature) => '$feature')
                                      .toList();
                              final scheme = Theme.of(context).colorScheme;
                              final accent = groupTemplateAccent(
                                '${item['id']}',
                                scheme,
                              );
                              return SizedBox(
                                width: cardWidth,
                                child: Card(
                                  clipBehavior: Clip.antiAlias,
                                  elevation: 0,
                                  color: scheme.surfaceContainerLow,
                                  shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(26),
                                    side: BorderSide(
                                      color: accent.withOpacity(.38),
                                    ),
                                  ),
                                  child: InkWell(
                                    onTap: () =>
                                        Navigator.pop(sheetContext, item),
                                    child: Padding(
                                      padding: const EdgeInsets.all(22),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Container(
                                            width: 68,
                                            height: 68,
                                            decoration: BoxDecoration(
                                              color: accent.withOpacity(.14),
                                              borderRadius:
                                                  BorderRadius.circular(22),
                                            ),
                                            child: Icon(
                                              groupTemplateIcon(
                                                '${item['id']}',
                                              ),
                                              size: 34,
                                              color: accent,
                                            ),
                                          ),
                                          const Spacer(),
                                          Text(
                                            '${item['name'] ?? 'Group'}',
                                            style: Theme.of(context)
                                                .textTheme
                                                .headlineSmall
                                                ?.copyWith(
                                                  fontWeight: FontWeight.w700,
                                                ),
                                          ),
                                          const SizedBox(height: EchoSpace.sm),
                                          Text(
                                            '${item['description'] ?? ''}',
                                            maxLines: 4,
                                            overflow: TextOverflow.ellipsis,
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodyMedium,
                                          ),
                                          const SizedBox(height: EchoSpace.md),
                                          Wrap(
                                            spacing: EchoSpace.xs,
                                            runSpacing: EchoSpace.xs,
                                            children: [
                                              for (final feature in features)
                                                Chip(
                                                  label: Text(
                                                    feature,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  backgroundColor:
                                                      scheme.secondaryContainer,
                                                  side: BorderSide.none,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(height: EchoSpace.md),
                                          SizedBox(
                                            width: double.infinity,
                                            child: FilledButton.icon(
                                              onPressed: () => Navigator.pop(
                                                sheetContext,
                                                item,
                                              ),
                                              icon: const Icon(
                                                Icons.arrow_forward,
                                              ),
                                              label: const Text(
                                                'Use this template',
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        );
                      },
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(bottom: EchoSpace.md),
                    child: ValueListenableBuilder<int>(
                      valueListenable: templatePage,
                      builder: (context, active, _) {
                        final scheme = Theme.of(context).colorScheme;
                        return Semantics(
                          label:
                              'Template ${active + 1} of ${templates.length}',
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              for (var index = 0;
                                  index < templates.length;
                                  index++)
                                AnimatedContainer(
                                  duration: EchoMotion.duration(context),
                                  width: active == index ? 18 : 6,
                                  height: 6,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: active == index
                                        ? scheme.primary
                                        : scheme.outlineVariant,
                                    borderRadius: BorderRadius.circular(99),
                                  ),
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
          ],
        ),
      ),
    ),
  );
  templatePage.dispose();
  if (selected == null || !context.mounted) return false;

  final features = (selected['enabled_features'] as List? ?? []).join(', ');
  String? createdGroupId;
  final created = await edit(
    context,
    title: 'Create ${selected['name'] ?? 'group'}',
    description:
        '${selected['description'] ?? ''}\\n\\nYour initial workspace includes: $features. You can configure optional sections later.',
    fields: [
      const Field('name', 'Group name', max: 100),
      const Field(
        'description',
        'Description',
        max: 500,
        required: false,
        lines: 3,
      ),
      const Field(
        'visibility',
        'Who can find this group?',
        options: {
          'private': 'Private · invitation only',
          'invite_only': 'Invite link only',
        },
      ),
      const Field(
        'admins_only_posting',
        'Who can post?',
        options: {'false': 'All members', 'true': 'Administrators only'},
      ),
    ],
    save: (data) async {
      final group = obj(
        await api.request(
          'groups/',
          method: 'POST',
          data: {
            ...data,
            'group_type': selected['id'],
            'admins_only_posting': data['admins_only_posting'] == 'true',
          },
        ),
      );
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
          'You can add this now or skip it and update the group later.',
        ),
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
      notice(
        context,
        'Choose a ${artwork['label']} under ${artwork['limit']} MB.',
      );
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
      final group = obj(
        await widget.api.request(
          'groups/join-link/',
          method: 'POST',
          data: {'token': token},
        ),
      );
      if (!mounted) return;
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(builder: (_) => groupChat(widget.api, group)),
      );
    } on ApiException catch (e) {
      if (mounted)
        notice(
          context,
          e.status == 404
              ? 'This invitation has expired or is unavailable. Ask an admin for a new link.'
              : e,
        );
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Join a group',
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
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
                'A group administrator invited you to join. Your ${EchoBrand.name} profile will be visible to other members according to your privacy settings.',
              ),
            const SizedBox(height: 16),
            FilledButton(
              onPressed: busy ? null : join,
              child: Text(busy ? 'Joining…' : 'Join group'),
            ),
          ],
        ),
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.info_outline),
              title: const EchoLabel('Group details'),
              onTap: () => Navigator.pop(context, 'details'),
            ),
            ListTile(
              leading: const Icon(Icons.alarm_outlined),
              title: const EchoLabel('Set a reminder'),
              onTap: () => Navigator.pop(context, 'reminder'),
            ),
          ],
        ),
      ),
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
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: EchoSpace.sm),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final labelWidth = singleLineTextWidth(
                context,
                'Create group',
                Theme.of(context).textTheme.labelLarge,
              );
              return Row(
                children: [
                  IconButton(
                    tooltip: 'Join with link',
                    icon: const Icon(Icons.link),
                    onPressed: () async {
                      await go(c, JoinGroupPage(api: widget.api));
                      await list.currentState?.reload();
                    },
                  ),
                  IconButton(
                    tooltip: 'Group invitations',
                    icon: const Icon(Icons.mail_outline),
                    onPressed: () async {
                      await go(c, InvitationsPage(api: widget.api));
                      await list.currentState?.reload();
                    },
                  ),
                  const Spacer(),
                  IconButton(
                    tooltip:
                        showSearch ? 'Close group search' : 'Search groups',
                    icon: Icon(showSearch ? Icons.close : Icons.search),
                    onPressed: () => setState(() {
                      showSearch = !showSearch;
                      if (!showSearch) search.clear();
                    }),
                  ),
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
                    },
                  ),
                ],
              );
            },
          ),
        ),
        if (showSearch)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
            child: EchoCompactSearch(
              controller: search,
              label: 'Search loaded groups',
              onChanged: (_) => setState(() {}),
            ),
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
            empty: query.isEmpty
                ? 'Bring your people together'
                : 'No matching groups',
            hint: query.isEmpty
                ? 'Create a group or accept an invitation.'
                : 'Load more groups if available, or change the search.',
            tile: (group, reload) {
              final message = obj(group['last_message']);
              final sender = obj(message['creator']);
              final preview = messagePreview(
                message,
                empty: switch (group['role']) {
                  'owner' => 'Group owner',
                  'admin' => 'Admin',
                  _ => 'Member',
                },
              );
              return EchoConversationRow(
                api: widget.api,
                person: {...group, 'display_name': group['name']},
                title: '${group['name']}',
                preview: sender.isEmpty
                    ? preview
                    : '${personName(sender)}: $preview',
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
                    builder: (_) =>
                        GroupIntroductionSheet(api: widget.api, group: group),
                  );
                  reload();
                },
              );
            },
          ),
        ),
      ],
    );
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
      if (mounted)
        setState(() {
          overview = data;
          admins = memberRows
              .where(
                (member) =>
                    member['role'] == 'owner' || member['role'] == 'admin',
              )
              .toList();
          coverBytes = coverUrl == null ? null : widget.api.download(coverUrl);
          loading = false;
          loadError = null;
        });
    } catch (error) {
      if (mounted)
        setState(() {
          loading = false;
          loadError = '$error';
        });
    }
  }

  void openWorkspace(String title, String suffix) {
    go(
      context,
      _GroupWorkspacePage(
        api: widget.api,
        title: title,
        path: 'groups/${widget.group['id']}/$suffix',
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final group =
        obj(overview['group']).isEmpty ? widget.group : obj(overview['group']);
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
    final legacyDefaults =
        enabled.isEmpty && ['church', 'general'].contains(group['group_type']);
    // Each template exposes its own vocabulary and workflow entry points.
    // Existing secure group APIs are reused only where the underlying action
    // is semantically equivalent. Unsupported specialist tools are shown as
    // clearly marked upcoming work rather than being wired to a misleading API.
    final templateWorkflows = <String, List<Map<String, dynamic>>>{
      'religious': [
        {
          'key': 'announcements',
          'label': 'Notices',
          'title': 'Noticeboard',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'prayer_requests',
          'label': 'Prayer requests',
          'title': 'Prayer requests',
          'path': 'announcements/',
          'icon': Icons.volunteer_activism_outlined,
        },
        {
          'key': 'events',
          'label': 'Worship & gatherings',
          'title': 'Religious group events',
          'path': 'events/',
          'icon': Icons.event,
        },
        {
          'key': 'attendance',
          'label': 'Attendance',
          'title': 'Gathering attendance',
          'path': 'events/',
          'icon': Icons.fact_check_outlined,
        },
        {
          'key': 'polls',
          'label': 'Group decisions',
          'title': 'Group polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
        {
          'key': 'library',
          'label': 'Study resources',
          'title': 'Religious library',
          'path': 'library/',
          'icon': Icons.menu_book_outlined,
        },
        {
          'key': 'audio_rooms',
          'label': 'Audio rooms',
          'icon': Icons.headphones_outlined,
          'comingSoon': true,
        },
        {
          'key': 'community_projects',
          'label': 'Outreach projects',
          'icon': Icons.volunteer_activism,
          'comingSoon': true,
        },
      ],
      'academic': [
        {
          'key': 'assignments',
          'label': 'Assignments',
          'title': 'Assignments',
          'path': 'tasks/',
          'icon': Icons.assignment_outlined,
        },
        {
          'key': 'research',
          'label': 'Research library',
          'title': 'Research resources',
          'path': 'library/',
          'icon': Icons.science_outlined,
        },
        {
          'key': 'study_schedules',
          'label': 'Study schedule',
          'title': 'Study sessions',
          'path': 'events/',
          'icon': Icons.calendar_month_outlined,
        },
        {
          'key': 'polls',
          'label': 'Class polls',
          'title': 'Class polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
        {
          'key': 'tasks',
          'label': 'Team tasks',
          'title': 'Academic tasks',
          'path': 'tasks/',
          'icon': Icons.task_alt_outlined,
        },
        {
          'key': 'library',
          'label': 'Shared materials',
          'title': 'Academic library',
          'path': 'library/',
          'icon': Icons.library_books_outlined,
        },
        {
          'key': 'voice_discussions',
          'label': 'Voice discussions',
          'icon': Icons.record_voice_over_outlined,
          'comingSoon': true,
        },
      ],
      'osusu': [
        {
          'key': 'contributions',
          'label': 'Contributions',
          'icon': Icons.payments_outlined,
          'comingSoon': true,
        },
        {
          'key': 'savings_schedules',
          'label': 'Savings schedule',
          'icon': Icons.calendar_month_outlined,
          'comingSoon': true,
        },
        {
          'key': 'member_records',
          'label': 'Member records',
          'icon': Icons.people_outline,
          'comingSoon': true,
        },
        {
          'key': 'payment_confirmations',
          'label': 'Payment confirmations',
          'icon': Icons.verified_outlined,
          'comingSoon': true,
        },
        {
          'key': 'financial_summaries',
          'label': 'Financial summaries',
          'icon': Icons.analytics_outlined,
          'comingSoon': true,
        },
        {
          'key': 'polls',
          'label': 'Group decisions',
          'title': 'Osusu group polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
        {
          'key': 'history',
          'label': 'Contribution history',
          'icon': Icons.history,
          'comingSoon': true,
        },
      ],
      'business': [
        {
          'key': 'announcements',
          'label': 'Staff notices',
          'title': 'Business notices',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'tasks',
          'label': 'Work assignments',
          'title': 'Business tasks',
          'path': 'tasks/',
          'icon': Icons.task_alt_outlined,
        },
        {
          'key': 'meetings',
          'label': 'Meetings',
          'title': 'Business meetings',
          'path': 'events/',
          'icon': Icons.meeting_room_outlined,
        },
        {
          'key': 'documents',
          'label': 'Business documents',
          'title': 'Business documents',
          'path': 'library/',
          'icon': Icons.folder_outlined,
        },
        {
          'key': 'sales_targets',
          'label': 'Sales targets',
          'title': 'Sales target tasks',
          'path': 'tasks/',
          'icon': Icons.track_changes_outlined,
        },
        {
          'key': 'polls',
          'label': 'Team decisions',
          'title': 'Business polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
        {
          'key': 'updates',
          'label': 'Operations updates',
          'title': 'Operations updates',
          'path': 'announcements/',
          'icon': Icons.update,
        },
      ],
      'family': [
        {
          'key': 'announcements',
          'label': 'Family notices',
          'title': 'Family noticeboard',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'birthdays',
          'label': 'Birthdays',
          'title': 'Family birthdays',
          'path': 'events/',
          'icon': Icons.cake_outlined,
        },
        {
          'key': 'calendar',
          'label': 'Family calendar',
          'title': 'Family calendar',
          'path': 'events/',
          'icon': Icons.calendar_month_outlined,
        },
        {
          'key': 'responsibilities',
          'label': 'Responsibilities',
          'title': 'Family responsibilities',
          'path': 'tasks/',
          'icon': Icons.checklist_outlined,
        },
        {
          'key': 'events',
          'label': 'Family events',
          'title': 'Family events',
          'path': 'events/',
          'icon': Icons.celebration_outlined,
        },
        {
          'key': 'polls',
          'label': 'Family decisions',
          'title': 'Family polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
      ],
      'community': [
        {
          'key': 'announcements',
          'label': 'Community notices',
          'title': 'Community noticeboard',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'projects',
          'label': 'Local projects',
          'title': 'Community projects',
          'path': 'tasks/',
          'icon': Icons.handyman_outlined,
        },
        {
          'key': 'volunteers',
          'label': 'Volunteer coordination',
          'title': 'Volunteer tasks',
          'path': 'tasks/',
          'icon': Icons.volunteer_activism_outlined,
        },
        {
          'key': 'events',
          'label': 'Community events',
          'title': 'Community events',
          'path': 'events/',
          'icon': Icons.event,
        },
        {
          'key': 'fundraising',
          'label': 'Fundraising',
          'icon': Icons.favorite_border,
          'comingSoon': true,
        },
        {
          'key': 'tasks',
          'label': 'Action list',
          'title': 'Community tasks',
          'path': 'tasks/',
          'icon': Icons.task_alt_outlined,
        },
        {
          'key': 'polls',
          'label': 'Community polls',
          'title': 'Community polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
        {
          'key': 'library',
          'label': 'Shared resources',
          'title': 'Community library',
          'path': 'library/',
          'icon': Icons.library_books_outlined,
        },
        {
          'key': 'audio_rooms',
          'label': 'Audio rooms',
          'icon': Icons.headphones_outlined,
          'comingSoon': true,
        },
      ],
      'association': [
        {
          'key': 'membership',
          'label': 'Membership register',
          'icon': Icons.people_outline,
          'comingSoon': true,
        },
        {
          'key': 'applications',
          'label': 'Membership applications',
          'icon': Icons.person_add_alt,
          'comingSoon': true,
        },
        {
          'key': 'announcements',
          'label': 'Official notices',
          'title': 'Association notices',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'elections',
          'label': 'Elections',
          'title': 'Association elections',
          'path': 'polls/',
          'icon': Icons.how_to_vote_outlined,
        },
        {
          'key': 'candidate_profiles',
          'label': 'Candidate profiles',
          'icon': Icons.badge_outlined,
          'comingSoon': true,
        },
        {
          'key': 'voting',
          'label': 'Member voting',
          'title': 'Association voting',
          'path': 'polls/',
          'icon': Icons.how_to_vote_outlined,
        },
        {
          'key': 'resolutions',
          'label': 'Resolutions',
          'title': 'Association resolutions',
          'path': 'announcements/',
          'icon': Icons.gavel_outlined,
        },
        {
          'key': 'polls',
          'label': 'General polls',
          'title': 'Association polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
      ],
      'project': [
        {
          'key': 'milestones',
          'label': 'Milestones',
          'title': 'Project milestones',
          'path': 'tasks/',
          'icon': Icons.flag_outlined,
        },
        {
          'key': 'tasks',
          'label': 'Assigned tasks',
          'title': 'Project tasks',
          'path': 'tasks/',
          'icon': Icons.task_alt_outlined,
        },
        {
          'key': 'deliverables',
          'label': 'Deliverables',
          'title': 'Project deliverables',
          'path': 'library/',
          'icon': Icons.inventory_2_outlined,
        },
        {
          'key': 'progress_updates',
          'label': 'Progress updates',
          'title': 'Project updates',
          'path': 'announcements/',
          'icon': Icons.trending_up,
        },
        {
          'key': 'documents',
          'label': 'Project documents',
          'title': 'Project documents',
          'path': 'library/',
          'icon': Icons.folder_outlined,
        },
        {
          'key': 'deadlines',
          'label': 'Deadlines',
          'title': 'Project deadlines',
          'path': 'tasks/',
          'icon': Icons.alarm_outlined,
        },
        {
          'key': 'polls',
          'label': 'Team decisions',
          'title': 'Project polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
      ],
      'sports': [
        {
          'key': 'fixtures',
          'label': 'Fixtures',
          'title': 'Team fixtures',
          'path': 'events/',
          'icon': Icons.sports_soccer,
        },
        {
          'key': 'training',
          'label': 'Training sessions',
          'title': 'Training schedule',
          'path': 'events/',
          'icon': Icons.fitness_center,
        },
        {
          'key': 'announcements',
          'label': 'Team notices',
          'title': 'Sports team notices',
          'path': 'announcements/',
          'icon': Icons.campaign_outlined,
        },
        {
          'key': 'attendance',
          'label': 'Training attendance',
          'title': 'Team attendance',
          'path': 'events/',
          'icon': Icons.fact_check_outlined,
        },
        {
          'key': 'competitions',
          'label': 'Competitions',
          'title': 'Competitions',
          'path': 'events/',
          'icon': Icons.emoji_events_outlined,
        },
        {
          'key': 'player_coordination',
          'label': 'Player coordination',
          'icon': Icons.groups_outlined,
          'comingSoon': true,
        },
        {
          'key': 'team_polls',
          'label': 'Team selection polls',
          'title': 'Team polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
      ],
      'events': [
        {
          'key': 'event_schedule',
          'label': 'Event schedule',
          'title': 'Event schedule',
          'path': 'events/',
          'icon': Icons.event,
        },
        {
          'key': 'tasks',
          'label': 'Planning tasks',
          'title': 'Event planning tasks',
          'path': 'tasks/',
          'icon': Icons.task_alt_outlined,
        },
        {
          'key': 'budget',
          'label': 'Budget',
          'icon': Icons.account_balance_wallet_outlined,
          'comingSoon': true,
        },
        {
          'key': 'attendance',
          'label': 'Guest attendance',
          'title': 'Event attendance',
          'path': 'events/',
          'icon': Icons.fact_check_outlined,
        },
        {
          'key': 'venue_selection',
          'label': 'Venue selection',
          'title': 'Venue selection poll',
          'path': 'polls/',
          'icon': Icons.place_outlined,
        },
        {
          'key': 'responsibilities',
          'label': 'Responsibilities',
          'title': 'Event responsibilities',
          'path': 'tasks/',
          'icon': Icons.checklist_outlined,
        },
        {
          'key': 'polls',
          'label': 'Planning polls',
          'title': 'Event polls',
          'path': 'polls/',
          'icon': Icons.poll_outlined,
        },
      ],
    };
    final rawTemplateId =
        '${template['id'] ?? group['group_type'] ?? 'community'}';
    final templateId = switch (rawTemplateId) {
      'church' => 'religious',
      'general' => 'community',
      _ => rawTemplateId,
    };
    final configured =
        templateWorkflows[templateId] ?? templateWorkflows['community']!;
    final visibleActions = configured.where((item) {
      return legacyDefaults || enabled.contains(item['key']);
    }).toList();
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
                                  color: Theme.of(
                                    context,
                                  ).colorScheme.surfaceContainerHighest,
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
                              Text(
                                '${group['name'] ?? 'Echo Group'}',
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                templateName,
                                style: Theme.of(context).textTheme.labelLarge,
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '$visibilityLabel group · $memberCount members',
                              ),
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
                  Text(
                    'Your group workspace',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: visibleActions
                        .map(
                          (item) => ActionChip(
                            avatar: Icon(
                              item['icon'] as IconData,
                              size: 18,
                              color: item['comingSoon'] == true
                                  ? Theme.of(
                                      context,
                                    ).colorScheme.onSurfaceVariant
                                  : null,
                            ),
                            label: Text(
                              item['comingSoon'] == true
                                  ? '${item['label']} · Coming soon'
                                  : item['label'] as String,
                            ),
                            onPressed: item['comingSoon'] == true
                                ? () => notice(
                                      context,
                                      '${item['label']} is planned for this group template and is not active yet.',
                                    )
                                : () => openWorkspace(
                                      item['title'] as String,
                                      item['path'] as String,
                                    ),
                          ),
                        )
                        .toList(),
                  ),
                  if (recentMessages != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        '$recentMessages messages in the last 7 days',
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  if (loading) ...[
                    const SizedBox(height: 14),
                    const LinearProgressIndicator(),
                  ],
                  if (loadError != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(
                        'Some group activity could not be loaded.',
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  if (announcement.isNotEmpty ||
                      event.isNotEmpty ||
                      task.isNotEmpty) ...[
                    const SizedBox(height: 20),
                    Text(
                      'Group activity',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    if (announcement.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.campaign_outlined),
                        title: Text(
                          '${announcement['title'] ?? 'Announcement'}',
                        ),
                        subtitle: Text(
                          '${announcement['body'] ?? ''}',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    if (event.isNotEmpty)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: const Icon(Icons.event),
                        title: Text('${event['title'] ?? 'Upcoming event'}'),
                        subtitle: Text(
                          '${event['location'] ?? ''} · ${dateLabel(event['start_at'])}',
                        ),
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
                    navigator.push(
                      MaterialPageRoute<void>(
                        builder: (_) => groupChat(widget.api, group),
                      ),
                    );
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

class GroupIntroductionsPage extends StatefulWidget {
  const GroupIntroductionsPage({
    super.key,
    required this.api,
    required this.group,
  });
  final SankofaApi api;
  final Json group;

  @override
  State<GroupIntroductionsPage> createState() => _GroupIntroductionsPageState();
}

class _GroupIntroductionsPageState extends State<GroupIntroductionsPage> {
  late Future<List<Json>> introductions = load();
  bool saving = false;

  Future<List<Json>> load() async {
    final response = obj(
      await widget.api.request('groups/${widget.group['id']}/introductions/'),
    );
    return (response['results'] as List? ?? [])
        .map((value) => obj(value))
        .toList();
  }

  Future<void> introduce([Json? current]) async {
    if (saving) return;
    await edit(
      context,
      title:
          current == null ? 'Introduce yourself' : 'Update your introduction',
      fields: [
        Field(
          'headline',
          'Headline',
          initial: '${current?['headline'] ?? ''}',
          max: 100,
        ),
        Field(
          'introduction',
          'A little about you',
          initial: '${current?['introduction'] ?? ''}',
          max: 1000,
          lines: 4,
        ),
        Field(
          'interests',
          'Interests',
          initial: '${current?['interests'] ?? ''}',
          max: 500,
        ),
      ],
      save: (values) async {
        setState(() => saving = true);
        try {
          await widget.api.request(
            'groups/${widget.group['id']}/introductions/',
            method: 'POST',
            data: values,
          );
          if (mounted) setState(() => introductions = load());
        } finally {
          if (mounted) setState(() => saving = false);
        }
      },
    );
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Member introductions',
        child: FutureBuilder<List<Json>>(
          future: introductions,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(() => introductions = load()),
                  child: const Text('Could not load introductions. Retry'),
                ),
              );
            }
            final rows = snapshot.data ?? const <Json>[];
            return RefreshIndicator(
              onRefresh: () async => setState(() => introductions = load()),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'Get to know the people in this group. Your introduction is visible only to group members.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: saving
                        ? null
                        : () {
                            final mine = rows.where(
                              (row) => row['is_mine'] == true,
                            );
                            introduce(mine.isEmpty ? null : mine.first);
                          },
                    icon: const Icon(Icons.person_add_alt_1),
                    label: Text(
                      rows.any((row) => row['is_mine'] == true)
                          ? 'Edit my introduction'
                          : 'Introduce yourself',
                    ),
                  ),
                  const SizedBox(height: 12),
                  if (rows.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                        'No introductions yet. Be the first to say hello.',
                      ),
                    ),
                  ...rows.map(
                    (row) => Card(
                      child: ListTile(
                        contentPadding: const EdgeInsets.all(12),
                        title: Text(personName(row)),
                        subtitle: Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if ('${row['headline'] ?? ''}'.isNotEmpty)
                                Text(
                                  '${row['headline']}',
                                  style: Theme.of(context).textTheme.labelLarge,
                                ),
                              const SizedBox(height: 4),
                              Text('${row['introduction'] ?? ''}'),
                              if ('${row['interests'] ?? ''}'.isNotEmpty) ...[
                                const SizedBox(height: 6),
                                Text('Interests: ${row['interests']}'),
                              ],
                            ],
                          ),
                        ),
                        trailing: row['is_mine'] == true
                            ? const Icon(Icons.edit_outlined)
                            : null,
                        onTap: row['is_mine'] == true
                            ? () => introduce(row)
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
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
      final changed = obj(
        await widget.api.request(
          key == 'muted' ? '${path}preferences/' : path,
          method: 'PATCH',
          data: {key: value},
        ),
      );
      if (mounted) setState(() => group = {...group, ...changed});
    });
    if (mounted) setState(() => savingPreferences = false);
  }

  Future<void> updateWorkspaceFeature(String feature, bool enabled) async {
    if (savingPreferences) return;
    final sections =
        (group['enabled_sections'] as List? ?? []).cast<String>().toSet();
    if (enabled) {
      sections.add(feature);
    } else {
      sections.remove(feature);
    }
    setState(() => savingPreferences = true);
    await attempt(context, () async {
      final changed = obj(
        await widget.api.request(
          path,
          method: 'PATCH',
          data: {'enabled_sections': sections.toList()},
        ),
      );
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
        updated = obj(
          await widget.api.request('${path}avatar/', method: 'DELETE'),
        );
      } else {
        final file = await ImagePicker().pickImage(
          source: ImageSource.gallery,
          maxWidth: 720,
          maxHeight: 720,
          imageQuality: 82,
        );
        if (file == null || !mounted) return;
        if (await file.length() > 5 * 1024 * 1024) {
          throw ApiException('Choose a group photo under 5 MB.');
        }
        updated = obj(
          await widget.api.upload(
            '${path}avatar/',
            await file.readAsBytes(),
            'group-photo',
            'application/octet-stream',
            field: 'avatar',
          ),
        );
      }
      if (mounted) setState(() => group = updated);
    });
    if (mounted) setState(() => savingPhoto = false);
  }

  Future<void> manageMember(
    String action,
    Json member,
    VoidCallback reload,
  ) async {
    final memberPath = '${path}members/${member['user_id']}/';
    if (action == 'remove') {
      if (!await confirm(
            context,
            'Remove ${personName(member)}?',
            'They will lose access to the group and its voice messages.',
            action: 'Remove member',
            destructive: true,
          ) ||
          !mounted) return;
      await attempt(context, () async {
        await widget.api.request(memberPath, method: 'DELETE');
        reload();
      });
    } else {
      await attempt(context, () async {
        await widget.api.request(
          memberPath,
          method: 'PATCH',
          data: {'is_admin': action == 'promote'},
        );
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
    go(context, _GroupWorkspacePage(api: widget.api, title: label, path: path));
  }

  @override
  Widget build(BuildContext c) {
    final templateConfig = obj(group['template_config']);
    final optionalFeatures =
        (templateConfig['optional_features'] as List? ?? [])
            .where(
              (feature) => [
                'polls',
                'audio_rooms',
                'voice_discussions',
              ].contains(feature),
            )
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
        header: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Card(
              color: Theme.of(c).colorScheme.secondaryContainer,
              child: Padding(
                padding: const EdgeInsets.all(EchoSpace.lg),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        PhotoAvatar(
                          api: widget.api,
                          person: {...group, 'display_name': group['name']},
                          size: 56,
                        ),
                        const SizedBox(width: EchoSpace.md),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${group['name']}',
                                style: Theme.of(c).textTheme.headlineSmall,
                              ),
                              Text(
                                owner
                                    ? 'Group owner'
                                    : admin
                                        ? 'Admin'
                                        : 'Member',
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    if ('${group['description'] ?? ''}'.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: EchoSpace.md),
                        child: Text('${group['description']}'),
                      ),
                  ],
                ),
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
                _workspaceAction(
                  icon: Icons.waving_hand_outlined,
                  label: 'Introductions',
                  onTap: () => go(
                    c,
                    GroupIntroductionsPage(api: widget.api, group: group),
                  ),
                ),
                if (enabledSections.contains('audio_rooms') ||
                    enabledSections.contains('voice_discussions'))
                  _workspaceAction(
                    icon: Icons.mic_none,
                    label: 'Voice rooms',
                    onTap: () => go(
                      c,
                      GroupVoiceRoomsPage(api: widget.api, group: group),
                    ),
                  ),
                if (legacyDefaults || enabledSections.contains('announcements'))
                  _workspaceAction(
                    icon: Icons.campaign_outlined,
                    label: 'Noticeboard',
                    onTap: () =>
                        openWorkspace('Noticeboard', '${path}announcements/'),
                  ),
                if (legacyDefaults ||
                    enabledSections.contains('tasks') ||
                    enabledSections.contains('assignments'))
                  _workspaceAction(
                    icon: Icons.task_alt_outlined,
                    label: 'Tasks',
                    onTap: () => openWorkspace('Tasks', '${path}tasks/'),
                  ),
                if (legacyDefaults ||
                    enabledSections.contains('polls') ||
                    enabledSections.contains('team_polls'))
                  _workspaceAction(
                    icon: Icons.poll_outlined,
                    label: 'Polls',
                    onTap: () => openWorkspace('Polls', '${path}polls/'),
                  ),
                if (legacyDefaults ||
                    enabledSections.contains('events') ||
                    enabledSections.contains('event_schedule'))
                  _workspaceAction(
                    icon: Icons.event,
                    label: 'Events',
                    onTap: () => openWorkspace('Events', '${path}events/'),
                  ),
                if (legacyDefaults ||
                    enabledSections.contains('library') ||
                    enabledSections.contains('documents'))
                  _workspaceAction(
                    icon: Icons.library_books_outlined,
                    label: 'Library',
                    onTap: () => openWorkspace('Library', '${path}library/'),
                  ),
              ],
            ),
            const SizedBox(height: EchoSpace.md),
            const _GroupSectionTitle('Notifications'),
            SwitchListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 2),
              title: const Text('Mute group notifications'),
              subtitle: const Text(
                'Messages remain available in the group chat.',
              ),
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
                      subtitle: Text(relativeDateLabel(message['created_at'])),
                      onTap: message['attachment'] is Map
                          ? () => go(
                                c,
                                AttachmentPage(
                                  api: widget.api,
                                  attachment: obj(message['attachment']),
                                ),
                              )
                          : null,
                    ),
                  ),
                ),
              ),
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
                ...optionalFeatures.map(
                  (feature) => CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(
                      feature
                          .split('_')
                          .map(
                            (part) => part.isEmpty
                                ? part
                                : '${part[0].toUpperCase()}${part.substring(1)}',
                          )
                          .join(' '),
                    ),
                    value: enabledSections.contains(feature),
                    onChanged: savingPreferences
                        ? null
                        : (value) =>
                            updateWorkspaceFeature(feature, value == true),
                  ),
                ),
              ],
              SwitchListTile(
                contentPadding: const EdgeInsets.symmetric(vertical: 2),
                title: const Text('Only admins can send messages'),
                subtitle: const Text(
                  'Members can still read messages in this group.',
                ),
                value: group['admins_only_posting'] == true,
                onChanged: savingPreferences
                    ? null
                    : (value) => updatePreference('admins_only_posting', value),
              ),
              Wrap(
                spacing: 8,
                children: [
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
                ],
              ),
              TextButton.icon(
                onPressed: () => go(
                  c,
                  PeoplePage(
                    api: widget.api,
                    select: (p) async {
                      await widget.api.request(
                        '${path}invite/',
                        method: 'POST',
                        data: {'user_id': p['user_id']},
                      );
                      list.currentState?.reload();
                    },
                  ),
                ),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Invite a person'),
              ),
              TextButton.icon(
                onPressed: () => go(
                  c,
                  GroupLinkPage(
                    api: widget.api,
                    groupId: group['id'] as String,
                  ),
                ),
                icon: const Icon(Icons.link),
                label: const Text('Manage invitation link'),
              ),
              TextButton(
                onPressed: () => edit(
                  c,
                  title: 'Edit group information',
                  fields: [
                    Field(
                      'name',
                      'Group name',
                      max: 100,
                      initial: group['name'] as String,
                    ),
                    Field(
                      'description',
                      'Description',
                      max: 500,
                      lines: 3,
                      required: false,
                      initial: '${group['description'] ?? ''}',
                    ),
                  ],
                  save: (data) async {
                    final changed = obj(
                      await widget.api.request(
                        path,
                        method: 'PATCH',
                        data: data,
                      ),
                    );
                    if (mounted) setState(() => group = changed);
                  },
                ),
                child: const Text('Edit group information'),
              ),
            ],
            TextButton(
              style: TextButton.styleFrom(
                foregroundColor: Theme.of(c).colorScheme.error,
              ),
              onPressed: () async {
                if (!await confirm(
                      c,
                      owner ? 'Delete group?' : 'Leave group?',
                      owner
                          ? 'The group and its messages will be removed.'
                          : 'You will need an invitation to rejoin.',
                      action: owner ? 'Delete group' : 'Leave group',
                      destructive: true,
                    ) ||
                    !c.mounted) return;
                await attempt(c, () async {
                  await widget.api.request(
                    owner ? path : '${path}leave/',
                    method: owner ? 'DELETE' : 'POST',
                  );
                  await widget.api.removeLocalList(
                    '${path}messages/?chronological=true',
                  );
                  if (c.mounted) Navigator.pop(c);
                });
              },
              child: Text(owner ? 'Delete group' : 'Leave group'),
            ),
            const _GroupSectionTitle('Members and administrators'),
          ],
        ),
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
            subtitle: Text(
              m['accepted'] != true
                  ? 'Invited'
                  : switch (role) {
                      'owner' => 'Owner',
                      'admin' => 'Admin',
                      _ => 'Member',
                    },
            ),
            trailing: changeRole || remove
                ? PopupMenuButton<String>(
                    tooltip: 'Manage ${personName(m)}',
                    onSelected: (action) => manageMember(action, m, reload),
                    itemBuilder: (_) => [
                      if (changeRole)
                        PopupMenuItem(
                          value: role == 'admin' ? 'demote' : 'promote',
                          child: Text(
                            role == 'admin'
                                ? 'Remove admin role'
                                : 'Make admin',
                          ),
                        ),
                      if (remove)
                        const PopupMenuItem(
                          value: 'remove',
                          child: Text('Remove member'),
                        ),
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
          child: Text(title, style: Theme.of(context).textTheme.titleSmall),
        ),
      );
}

class _GroupWorkspacePage extends StatefulWidget {
  const _GroupWorkspacePage({
    required this.api,
    required this.title,
    required this.path,
  });
  final SankofaApi api;
  final String title;
  final String path;
  @override
  State<_GroupWorkspacePage> createState() => _GroupWorkspacePageState();
}

class _GroupWorkspacePageState extends State<_GroupWorkspacePage> {
  List<Json> items = [];
  bool loading = true;
  bool saving = false;
  String? error;

  String get kind {
    final segments =
        widget.path.split('/').where((part) => part.isNotEmpty).toList();
    return segments.length > 2 ? segments[2].split('?').first : '';
  }

  String get groupPath {
    final segments =
        widget.path.split('/').where((part) => part.isNotEmpty).toList();
    return segments.length > 1 ? 'groups/${segments[1]}/' : '';
  }

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    if (items.isEmpty && mounted) setState(() => loading = true);
    try {
      final response = await widget.api.request(widget.path);
      if (!mounted) return;
      setState(() {
        items = rows(response);
        loading = false;
        error = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        loading = false;
        error = '$e';
      });
    }
  }

  Future<void> createItem() async {
    final title = TextEditingController();
    final description = TextEditingController();
    final extra = TextEditingController();
    final options = TextEditingController();
    final date = TextEditingController(
      text: kind == 'polls'
          ? ''
          : DateTime.now().add(const Duration(days: 1)).toIso8601String(),
    );
    XFile? libraryFile;
    final selectedAssignees = <String>{};
    List<Json> groupMembers = [];
    if (kind == 'tasks') {
      try {
        groupMembers = rows(await widget.api.request('${groupPath}members/'));
      } catch (_) {
        // The server still validates any submitted assignee IDs.
      }
    }
    String mode = 'single';
    bool anonymous = false;
    bool pinNotice = true;
    bool allowNoticeComments = true;
    final accepted = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: kind == 'announcements'
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: Theme.of(
                          dialogContext,
                        ).colorScheme.primaryContainer,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: Icon(
                        Icons.campaign_rounded,
                        color: Theme.of(
                          dialogContext,
                        ).colorScheme.onPrimaryContainer,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('New notice'),
                          const SizedBox(height: 3),
                          Text(
                            'Share an important update with your group.',
                            style: Theme.of(dialogContext).textTheme.bodySmall,
                          ),
                        ],
                      ),
                    ),
                  ],
                )
              : Text(switch (kind) {
                  'tasks' => 'Create task',
                  'polls' => 'Create poll',
                  'events' => 'Create event',
                  'library' => 'Add resource',
                  _ => 'Create item',
                }),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: title,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: kind == 'polls'
                        ? 'Question'
                        : kind == 'library'
                            ? 'Resource title'
                            : 'Title',
                  ),
                ),
                if (kind != 'polls')
                  TextField(
                    controller: description,
                    minLines: 2,
                    maxLines: 4,
                    decoration: InputDecoration(
                      labelText: kind == 'announcements'
                          ? 'Announcement'
                          : 'Description',
                    ),
                  ),
                if (kind == 'announcements') ...[
                  TextField(
                    controller: extra,
                    keyboardType: TextInputType.url,
                    decoration: const InputDecoration(
                      labelText: 'Add a link (optional)',
                      prefixIcon: Icon(Icons.link_rounded),
                      filled: true,
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    decoration: BoxDecoration(
                      color: Theme.of(
                        dialogContext,
                      ).colorScheme.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(16),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                    child: Column(
                      children: [
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          secondary: const Icon(Icons.push_pin_outlined),
                          title: const Text('Pin this notice'),
                          subtitle: const Text(
                            'Keep it at the top of the noticeboard',
                          ),
                          value: pinNotice,
                          onChanged: (value) =>
                              refreshDialog(() => pinNotice = value),
                        ),
                        const Divider(height: 1),
                        SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          secondary: const Icon(Icons.forum_outlined),
                          title: const Text('Allow comments'),
                          subtitle: const Text(
                            'Let members discuss this notice',
                          ),
                          value: allowNoticeComments,
                          onChanged: (value) =>
                              refreshDialog(() => allowNoticeComments = value),
                        ),
                      ],
                    ),
                  ),
                ],
                if (kind == 'tasks') ...[
                  TextField(
                    controller: extra,
                    decoration: const InputDecoration(
                      labelText: 'Priority (low, normal, high, urgent)',
                      hintText: 'normal',
                    ),
                  ),
                  TextField(
                    controller: date,
                    decoration: const InputDecoration(
                      labelText: 'Due date and time (ISO 8601, optional)',
                    ),
                  ),
                ],
                if (kind == 'polls') ...[
                  TextField(
                    controller: options,
                    minLines: 3,
                    maxLines: 6,
                    decoration: const InputDecoration(
                      labelText: 'Options (one per line)',
                    ),
                  ),
                  TextField(
                    controller: date,
                    decoration: const InputDecoration(
                      labelText: 'Poll deadline (ISO 8601, optional)',
                      hintText: '2027-01-15T10:00:00Z',
                    ),
                  ),
                  DropdownButtonFormField<String>(
                    value: mode,
                    decoration: const InputDecoration(labelText: 'Voting type'),
                    items: const [
                      DropdownMenuItem(
                        value: 'single',
                        child: Text('Single choice'),
                      ),
                      DropdownMenuItem(
                        value: 'multiple',
                        child: Text('Multiple choice'),
                      ),
                    ],
                    onChanged: (value) =>
                        refreshDialog(() => mode = value ?? 'single'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Anonymous voting'),
                    value: anonymous,
                    onChanged: (value) =>
                        refreshDialog(() => anonymous = value),
                  ),
                ],
                if (kind == 'events') ...[
                  TextField(
                    controller: date,
                    decoration: const InputDecoration(
                      labelText: 'Start date and time (ISO 8601)',
                      hintText: '2027-01-15T10:00:00Z',
                    ),
                  ),
                  TextField(
                    controller: extra,
                    decoration: const InputDecoration(
                      labelText: 'Location or venue',
                    ),
                  ),
                ],
                if (kind == 'library') ...[
                  TextField(
                    controller: extra,
                    decoration: const InputDecoration(
                      labelText:
                          'External document link (optional if uploading)',
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final picked = await openFile();
                      if (picked != null)
                        refreshDialog(() => libraryFile = picked);
                    },
                    icon: const Icon(Icons.attach_file),
                    label: Text(
                      libraryFile == null
                          ? 'Choose document'
                          : libraryFile!.name,
                    ),
                  ),
                ],
                if (kind == 'tasks' && groupMembers.isNotEmpty) ...[
                  const Align(
                    alignment: AlignmentDirectional.centerStart,
                    child: Text('Assign to members'),
                  ),
                  ...groupMembers.map((member) {
                    final id = '${member['user_id'] ?? member['id']}';
                    return CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: selectedAssignees.contains(id),
                      title: Text(personName(member)),
                      onChanged: (checked) => refreshDialog(() {
                        if (checked == true) {
                          selectedAssignees.add(id);
                        } else {
                          selectedAssignees.remove(id);
                        }
                      }),
                    );
                  }),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext, false),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(dialogContext, true),
              child: const Text('Create'),
            ),
          ],
        ),
      ),
    );
    if (accepted != true || !mounted) {
      title.dispose();
      description.dispose();
      extra.dispose();
      options.dispose();
      date.dispose();
      return;
    }
    final headline = title.text.trim();
    final descriptionValue = description.text.trim();
    if (headline.isEmpty) {
      notice(context, 'Enter a title or question.');
      title.dispose();
      description.dispose();
      extra.dispose();
      options.dispose();
      date.dispose();
      return;
    }
    final body = <String, dynamic>{};
    switch (kind) {
      case 'announcements':
        body.addAll({
          'title': headline,
          'body': description.text.trim(),
          'link': extra.text.trim(),
          'pinned': pinNotice,
          'comments_enabled': allowNoticeComments,
        });
        break;
      case 'tasks':
        final priority =
            extra.text.trim().isEmpty ? 'normal' : extra.text.trim();
        if (!['low', 'normal', 'high', 'urgent'].contains(priority)) {
          notice(context, 'Choose low, normal, high or urgent priority.');
          break;
        }
        body.addAll({
          'title': headline,
          'description': description.text.trim(),
          'priority': priority,
          if (date.text.trim().isNotEmpty) 'due_at': date.text.trim(),
          'assignee_ids': selectedAssignees.toList(),
        });
        break;
      case 'polls':
        final choices = options.text
            .split('\n')
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .toList();
        if (choices.length < 2) {
          notice(context, 'A poll needs at least two options.');
          break;
        }
        body.addAll({
          'question': headline,
          'options': choices,
          'mode': mode,
          'anonymous': anonymous,
          if (date.text.trim().isNotEmpty) 'ends_at': date.text.trim(),
        });
        break;
      case 'events':
        final startsAt = DateTime.tryParse(date.text.trim());
        if (startsAt == null) {
          notice(context, 'Enter a valid event start date and time.');
          break;
        }
        body.addAll({
          'title': headline,
          'description': description.text.trim(),
          'start_at': startsAt.toIso8601String(),
          'location': extra.text.trim(),
        });
        break;
      case 'library':
        if (extra.text.trim().isEmpty && libraryFile == null) {
          notice(context, 'Choose a document or add an external link.');
          break;
        }
        body.addAll({
          'title': headline,
          'description': description.text.trim(),
          if (extra.text.trim().isNotEmpty) 'external_link': extra.text.trim(),
        });
        break;
    }
    title.dispose();
    description.dispose();
    extra.dispose();
    options.dispose();
    date.dispose();
    if (body.isEmpty || !mounted) return;
    setState(() => saving = true);
    try {
      if (kind == 'library' && libraryFile != null) {
        final bytes = await libraryFile!.readAsBytes();
        if (bytes.length > 25 * 1024 * 1024) {
          throw ApiException('Library files must be under 25 MB.');
        }
        final mime = lookupMimeType(
              libraryFile!.name,
              headerBytes: bytes.take(32).toList(),
            ) ??
            'application/octet-stream';
        await widget.api.upload(
          '${groupPath}library/',
          bytes,
          libraryFile!.name,
          mime,
          field: 'file',
          fields: {'title': headline, 'description': descriptionValue},
        );
      } else {
        await widget.api.request(
          '${groupPath}${kind}/',
          method: 'POST',
          data: body,
        );
      }
      if (mounted) {
        notice(context, 'Added successfully.');
        await load();
      }
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => saving = false);
    }
  }

  Future<void> vote(Json poll) async {
    final choices =
        (poll['options'] as List? ?? []).map((v) => obj(v)).toList();
    final selected = <String>{};
    final chosen = await showDialog<List<String>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (dialogContext, refreshDialog) => AlertDialog(
          title: Text('${poll['question'] ?? 'Vote'}'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: choices.map((option) {
              final id = '${option['id']}';
              return CheckboxListTile(
                value: selected.contains(id),
                title: Text('${option['label'] ?? ''}'),
                onChanged: (checked) => refreshDialog(() {
                  if (poll['mode'] == 'single') selected.clear();
                  if (checked == true) {
                    selected.add(id);
                  } else {
                    selected.remove(id);
                  }
                }),
              );
            }).toList(),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialogContext),
              child: const Text('Cancel'),
            ),
            FilledButton(
              onPressed: selected.isEmpty
                  ? null
                  : () => Navigator.pop(dialogContext, selected.toList()),
              child: const Text('Submit vote'),
            ),
          ],
        ),
      ),
    );
    if (chosen == null || chosen.isEmpty) return;
    try {
      await widget.api.request(
        '${groupPath}polls/${poll['id']}/vote/',
        method: 'POST',
        data: {'option_ids': chosen},
      );
      if (mounted) {
        notice(context, 'Your vote was recorded.');
        await load();
      }
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Future<void> respondToEvent(Json event, String status) async {
    try {
      await widget.api.request(
        '${groupPath}events/${event['id']}/attendance/',
        method: 'POST',
        data: {'status': status},
      );
      if (mounted) {
        notice(context, 'Your response was saved.');
        await load();
      }
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Future<void> acknowledge(Json announcement) async {
    try {
      await widget.api.request(
        '${groupPath}announcements/${announcement['id']}/acknowledge/',
        method: 'POST',
      );
      if (mounted) {
        notice(context, 'Acknowledgement recorded.');
        await load();
      }
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Future<void> updateTask(Json task, String status) async {
    try {
      await widget.api.request(
        '${groupPath}tasks/${task['id']}/',
        method: 'PATCH',
        data: {'status': status},
      );
      if (mounted) await load();
    } catch (e) {
      if (mounted) notice(context, e);
    }
  }

  Widget itemCard(Json item) {
    final title = '${item['title'] ?? item['question'] ?? 'Group item'}';
    final description =
        '${item['description'] ?? item['body'] ?? item['location'] ?? ''}';
    if (kind == 'polls') {
      final options =
          (item['options'] as List? ?? []).map((v) => obj(v)).toList();
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (description.isNotEmpty) Text(description),
              const SizedBox(height: 8),
              ...options.map(
                (option) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 3),
                  child: Row(
                    children: [
                      Expanded(child: Text('${option['label'] ?? ''}')),
                      Text('${option['votes'] ?? 0}'),
                    ],
                  ),
                ),
              ),
              if (item['has_voted'] == true)
                const Align(
                  alignment: Alignment.centerRight,
                  child: Chip(label: Text('Voted')),
                )
              else if (item['is_closed'] != true)
                Align(
                  alignment: Alignment.centerRight,
                  child: FilledButton.tonal(
                    onPressed: () => vote(item),
                    child: const Text('Vote'),
                  ),
                ),
              Text(
                '${item['participation'] ?? 0} participants${item['anonymous'] == true ? ' · Anonymous' : ''}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
      );
    }
    if (kind == 'events') {
      final attendance = obj(item['attendance']);
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: Theme.of(context).textTheme.titleMedium),
              if (description.isNotEmpty) Text(description),
              Text(
                '${dateLabel(item['start_at'])} · ${item['location'] ?? 'Location not set'}',
              ),
              Text(
                'Going ${attendance['going'] ?? 0} · Maybe ${attendance['maybe'] ?? 0} · Not going ${attendance['not_going'] ?? 0}',
              ),
              Wrap(
                spacing: 8,
                children: [
                  TextButton(
                    onPressed: () => respondToEvent(item, 'going'),
                    child: const Text('Going'),
                  ),
                  TextButton(
                    onPressed: () => respondToEvent(item, 'maybe'),
                    child: const Text('Maybe'),
                  ),
                  TextButton(
                    onPressed: () => respondToEvent(item, 'not_going'),
                    child: const Text('Can’t go'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }
    if (kind == 'tasks') {
      final status = '${item['status'] ?? 'pending'}';
      return Card(
        child: ListTile(
          leading: const Icon(Icons.task_alt_outlined),
          title: Text(title),
          subtitle: Text(
            [
              if (description.isNotEmpty) description,
              'Priority: ${item['priority'] ?? 'normal'} · Status: $status',
              if (item['due_at'] != null) 'Due ${dateLabel(item['due_at'])}',
            ].join('\n'),
          ),
          isThreeLine: description.isNotEmpty,
          trailing: PopupMenuButton<String>(
            tooltip: 'Update task',
            onSelected: (value) => updateTask(item, value),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'accepted', child: Text('Accept')),
              PopupMenuItem(value: 'in_progress', child: Text('Start')),
              PopupMenuItem(value: 'completed', child: Text('Complete')),
            ],
          ),
        ),
      );
    }
    if (kind == 'announcements') {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.campaign_outlined),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      title,
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  if (item['pinned'] == true)
                    const Icon(Icons.push_pin_outlined, size: 18),
                ],
              ),
              if (description.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(description),
                ),
              if ('${item['link'] ?? ''}'.isNotEmpty)
                SelectableText('${item['link']}'),
              Align(
                alignment: Alignment.centerRight,
                child: item['acknowledged_by_me'] == true
                    ? const Chip(label: Text('Acknowledged'))
                    : TextButton(
                        onPressed: () => acknowledge(item),
                        child: const Text('Acknowledge'),
                      ),
              ),
            ],
          ),
        ),
      );
    }
    return Card(
      child: ListTile(
        leading: const Icon(Icons.library_books_outlined),
        title: Text(title),
        subtitle: description.isEmpty ? null : Text(description),
        trailing: Wrap(
          children: [
            if (item['external_link'] != null)
              IconButton(
                tooltip: 'Copy resource link',
                icon: const Icon(Icons.link_outlined),
                onPressed: () async {
                  await Clipboard.setData(
                    ClipboardData(text: '${item['external_link']}'),
                  );
                  if (mounted) notice(context, 'Resource link copied.');
                },
              ),
            if (item['download_url'] != null)
              IconButton(
                tooltip: 'Download document',
                icon: const Icon(Icons.download_outlined),
                onPressed: () async {
                  await attempt(context, () async {
                    final bytes = await widget.api.download(
                      '${groupPath}library/${item['id']}/download/',
                    );
                    final saved = await saveMedia(
                      bytes,
                      '${item['title'] ?? 'Echo-document'}',
                      'application/octet-stream',
                    );
                    if (saved && mounted) notice(context, 'Document saved.');
                  });
                },
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: widget.title,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                        switch (kind) {
                          'announcements' =>
                            'Important notices for this group.',
                          'tasks' =>
                            'Work assigned and progress shared by members.',
                          'polls' =>
                            'Share a question and collect group decisions.',
                          'events' =>
                            'Upcoming activities and member attendance.',
                          'library' =>
                            'Documents and useful resources shared with the group.',
                          _ => 'Group workspace',
                        },
                        style: Theme.of(context).textTheme.bodySmall),
                  ),
                  FilledButton.tonalIcon(
                    onPressed: saving ? null : createItem,
                    icon: saving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.add),
                    label: const Text('Create'),
                  ),
                ],
              ),
            ),
            if (loading) const LinearProgressIndicator(),
            if (error != null)
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  children: [
                    Text(error!),
                    TextButton(onPressed: load, child: const Text('Try again')),
                  ],
                ),
              ),
            Expanded(
              child: RefreshIndicator(
                onRefresh: load,
                child: items.isEmpty && !loading
                    ? ListView(
                        physics: const AlwaysScrollableScrollPhysics(),
                        children: const [
                          SizedBox(height: 100),
                          Center(child: Text('Nothing here yet')),
                          SizedBox(height: 8),
                          Center(
                            child:
                                Text('Create the first item for this group.'),
                          ),
                        ],
                      )
                    : ListView.separated(
                        physics: const AlwaysScrollableScrollPhysics(),
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
                        itemCount: items.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 4),
                        itemBuilder: (_, index) => itemCard(items[index]),
                      ),
              ),
            ),
          ],
        ),
      );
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
      final data = obj(
        await widget.api.request(
          'groups/${widget.groupId}/invite-link/',
          method: method,
        ),
      );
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
      child: ListView(
        padding: const EdgeInsets.all(24),
        children: [
          const Note(
            'Anyone with the link can join after confirming in the app. Share it with people you trust. Links expire after seven days.',
          ),
          if (busy) const LinearProgressIndicator(),
          if (error != null) ...[
            Text(error!),
            TextButton(
              onPressed: busy ? null : () => load('GET'),
              child: const Text('Try again'),
            ),
          ],
          if (url != null) ...[
            SelectableText(url),
            Text('Expires ${dateLabel(invitation?['expires_at'])}'),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.copy),
                  label: const Text('Copy link'),
                  onPressed: busy
                      ? null
                      : () async {
                          await Clipboard.setData(ClipboardData(text: url));
                          if (context.mounted) notice(context, 'Link copied.');
                        },
                ),
                TextButton.icon(
                  icon: const Icon(Icons.share_outlined),
                  label: const Text('Share link'),
                  onPressed: busy
                      ? null
                      : () => attempt(context, () async {
                            final box =
                                context.findRenderObject() as RenderBox?;
                            await Share.share(
                              url,
                              sharePositionOrigin: box == null
                                  ? null
                                  : box.localToGlobal(Offset.zero) & box.size,
                            );
                          }),
                ),
              ],
            ),
            OutlinedButton(
              onPressed: busy
                  ? null
                  : () async {
                      if (await confirm(
                            context,
                            'Revoke the link?',
                            'People will need a new link to join. Current members can still access the group.',
                          ) &&
                          mounted) {
                        await load('DELETE');
                      }
                    },
              child: const Text('Revoke link'),
            ),
          ] else if (invitation != null)
            FilledButton(
              onPressed: busy ? null : () => load('POST'),
              child: const Text('Create link'),
            ),
        ],
      ),
    );
  }
}
