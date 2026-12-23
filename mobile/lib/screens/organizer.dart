import 'dart:async';
import 'package:flutter/material.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:url_launcher/url_launcher.dart';
import '../api.dart';
import '../connection_route.dart';
import '../language.dart';
import '../ui.dart';
import 'chat.dart';
import 'community.dart' show PostDetailPage;
import 'group_invitations.dart';
import 'market.dart';
import '../push.dart';

class InboxBell extends StatefulWidget {
  const InboxBell({super.key, required this.api});
  final SankofaApi api;
  @override
  State<InboxBell> createState() => _InboxBellState();
}

class _InboxBellState extends State<InboxBell> with WidgetsBindingObserver {
  Timer? timer;
  StreamSubscription<void>? updates;
  StreamSubscription<dynamic>? socketEvents;
  WebSocketChannel? socket;
  final inbox = GlobalKey<_InboxState>();
  int count = 0, revision = 0;
  String? latest;
  bool busy = false,
      resync = false,
      active = true,
      online = false,
      realtime = false,
      hasSynced = false;

  SankofaApi get api => widget.api;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    api.addListener(sessionChanged);
    updates = api.inboxChanges.stream.listen((_) => sync());
    timer = Timer.periodic(const Duration(seconds: 15), (tick) {
      connect();
      if (!realtime || tick.tick % 3 == 0) sync();
    });
    sessionChanged();
  }

  void sessionChanged() {
    if (online == api.signedIn) return;
    online = api.signedIn;
    if (online) {
      connect();
      sync();
    } else {
      disconnect();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) {
      connect();
      sync();
    } else {
      disconnect();
    }
  }

  Future<void> connect() async {
    if (socket != null || !active || !api.signedIn) return;
    try {
      final channel = api.openSocket('notifications');
      socket = channel;
      socketEvents = channel.stream.listen((_) => sync(), onError: (_) {
        if (socket == channel) disconnect();
      }, onDone: () {
        if (socket == channel) disconnect();
      });
      await channel.ready.timeout(const Duration(seconds: 8));
      if (mounted && socket == channel) {
        realtime = true;
        sync();
      }
    } catch (_) {
      disconnect();
    }
  }

  void disconnect() {
    final old = socket;
    socket = null;
    realtime = false;
    socketEvents?.cancel();
    socketEvents = null;
    old?.sink.close();
  }

  Future<void> sync() async {
    if (!mounted || !active || !api.signedIn) return;
    if (busy) {
      resync = true;
      return;
    }
    busy = true;
    final started = revision;
    try {
      final data = obj(await api.request('notifications/unread/',
          responseTimeout: const Duration(seconds: 12)));
      if (!mounted || started != revision) return;
      final next = data['count'] as int;
      final nextLatest = data['latest'] as String?;
      final newActivity = hasSynced &&
          next > count &&
          nextLatest != null &&
          nextLatest != latest;
      if (count != next || latest != data['latest']) {
        setState(() {
          count = next;
          latest = nextLatest;
        });
        unawaited(inbox.currentState?.refresh());
      }
      hasSynced = true;
      if (newActivity) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(
          SnackBar(
            content:
                const Text('New Echo activity. Open Notifications to review.'),
            action: SnackBarAction(
              label: 'View',
              onPressed: () => go(
                context,
                NotificationsPage(key: inbox, api: api, onRead: read),
              ),
            ),
          ),
        );
      }
    } catch (_) {
      // Foreground polling backs up the socket on unstable connections.
    } finally {
      busy = false;
      if (resync) {
        resync = false;
        unawaited(sync());
      }
    }
  }

  void read(int number) {
    if (!mounted) return;
    revision++;
    setState(() => count = (count - number).clamp(0, count).toInt());
    unawaited(sync());
  }

  @override
  void dispose() {
    timer?.cancel();
    updates?.cancel();
    disconnect();
    api.removeListener(sessionChanged);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext c) => IconButton(
      tooltip: 'Notifications',
      onPressed: () async {
        await go(c, NotificationsPage(key: inbox, api: api, onRead: read));
        if (mounted) unawaited(sync());
      },
      icon: Badge(
          label: Text(count > 99 ? '99+' : '$count'),
          isLabelVisible: count > 0,
          child: const Icon(Icons.notifications_outlined)));
}

class NotificationsPage extends StatefulWidget {
  const NotificationsPage({super.key, required this.api, this.onRead});
  final SankofaApi api;
  final ValueChanged<int>? onRead;
  @override
  State<NotificationsPage> createState() => _InboxState();
}

class _InboxState extends State<NotificationsPage> {
  final list = GlobalKey<PageListState>();
  final opening = <String>{};
  bool markingAll = false;
  String category = 'all';
  bool get filters =>
      obj(widget.api.me['features'])['organizer_filters'] == true;
  SankofaApi get api => widget.api;
  Future<void> refresh() async {
    await list.currentState?.reload(preserveHistory: true);
  }

  Future<void> select(Json item, {required bool open}) async {
    final id = item['id'] as String;
    if (markingAll || !opening.add(id)) return;
    setState(() {});
    await attempt(context, () async {
      Json target = {};
      if (item['read_at'] == null) {
        final result = obj(await api.request('notifications/$id/read/',
            method: 'POST', replayable: true, data: {'open': open}));
        if (!mounted) return;
        list.currentState?.notificationRead(
            id, result['read_at'] ?? DateTime.now().toIso8601String());
        widget.onRead?.call(result['marked_read'] == false ? 0 : 1);
        target = obj(result['target']);
      } else if (open && item['target_id'] != null) {
        target = obj(
            obj(await api.request('notifications/$id/destination/'))['target']);
      }
      if (open && mounted) await openDestination(item, target);
    });
    if (mounted) setState(() => opening.remove(id));
  }

  Future<void> openDestination(Json item, Json target) async {
    if (item['kind'] == 'app_update') {
      await launchUrl(
        EchoConnectionRoute.website.replace(path: '/', query: null, fragment: 'download'),
        mode: LaunchMode.externalApplication,
      );
      return;
    }
    final id = target['id'] as String?;
    final type = target['type'];
    Widget? page;
    if (id != null) {
      switch (type) {
        case 'chat':
        case 'group':
          page = ChatPage(
              api: api,
              id: id,
              title: target['title'],
              group: type == 'group',
              focusedMessage: target['message_id'] as String?);
        case 'group_invitation':
          page = InvitationsPage(api: api);
        case 'post':
          page = PostDetailPage(api: api, id: id);
        case 'story':
          page = PostDetailPage(api: api, id: id, story: true);
        case 'listing':
          page = ListingPage(api: api, id: id);
        case 'order':
          page = OrdersPage(api: api, orderId: id);
        case 'appeal':
          page = MarketplaceAppealsPage(api: api, appealId: id);
        case 'reminder':
          final reminder = obj(await api.request('reminders/$id/'));
          page = ReminderEditor(api: api, reminder: reminder);
      }
    } else if (item['target_id'] == null) {
      page = switch (item['kind']) {
        'reminder' => RemindersPage(api: api),
        'order' || 'rating' => OrdersPage(api: api),
        'marketplace_appeal' => MarketplaceAppealsPage(api: api),
        'chat' => ChatsPage(api: api),
        _ => null,
      };
    }
    if (!mounted) return;
    if (page != null) {
      await go(context, page);
    } else {
      await go(
          context,
          Frame(
              title: 'Notification',
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('${item['text']}',
                          style: Theme.of(context).textTheme.titleMedium),
                      Text(dateLabel(item['created_at'])),
                      if (item['target_id'] != null)
                        const Note('The linked item is unavailable.'),
                    ]),
              )));
    }
  }

  Future<void> markAll() async {
    setState(() => markingAll = true);
    await attempt(context, () async {
      final result =
          obj(await api.request('notifications/read-all/', method: 'POST'));
      if (!mounted) return;
      widget.onRead?.call(result['marked_read'] as int? ?? 0);
      await list.currentState?.reload();
    });
    if (mounted) setState(() => markingAll = false);
  }

  IconData iconFor(Json item) => switch (item['kind']) {
        'chat' => Icons.chat_bubble_outline,
        'group_chat' => Icons.groups_outlined,
        'group_announcement' => Icons.campaign_outlined,
        'group_task' => Icons.task_alt_outlined,
        'group_poll' => Icons.poll_outlined,
        'group_event' => Icons.event_outlined,
        'group_library' => Icons.library_books_outlined,
        'group_member' || 'group_invitation' => Icons.group_add_outlined,
        'reminder' => Icons.alarm_outlined,
        'app_update' => Icons.system_update_alt_outlined,
        'birthday' || 'group_birthday' => Icons.cake_outlined,
        'birthday_gift' => Icons.redeem_outlined,
        'story_reaction' => Icons.favorite_outline,
        'repost' || 'repost_milestone' => Icons.repeat_rounded,
        'order' ||
        'rating' ||
        'marketplace_appeal' =>
          Icons.storefront_outlined,
        _ => Icons.notifications_outlined,
      };

  @override
  Widget build(BuildContext c) => Frame(
        title: 'Notifications',
        actions: [
          IconButton(
            tooltip: 'Enable Echo device notifications',
            onPressed: () => attempt(c, () => ReminderPush.enable(c, api)),
            icon: const Icon(Icons.notifications_active_outlined),
          ),
          TextButton(
              onPressed: markingAll || opening.isNotEmpty ? null : markAll,
              child: const Text('Mark all read'))
        ],
        child: Column(children: [
          if (filters)
            Padding(
              padding: const EdgeInsets.fromLTRB(
                  EchoSpace.lg, EchoSpace.sm, EchoSpace.lg, 0),
              child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(children: [
                    for (final (key, label) in [
                      ('all', 'All'),
                      ('likes', 'Likes'),
                      ('comments', 'Comments'),
                      ('reechoes', 'ReEchoes'),
                      ('followers', 'Followers'),
                      ('mentions', 'Mentions'),
                      ('messages', 'Messages'),
                      ('system', 'System')
                    ])
                      Padding(
                          padding: const EdgeInsets.only(right: EchoSpace.sm),
                          child: ChoiceChip(
                              label: Text(label),
                              selected: category == key,
                              onSelected: (_) =>
                                  setState(() => category = key))),
                  ])),
            ),
          Expanded(
              child: PageList(
                  api: api,
                  key: list,
                  path: category == 'all'
                      ? 'notifications/'
                      : 'notifications/?category=$category',
                  empty: 'You’re all caught up',
                  hint: 'Your in-app updates appear here.',
                  tile: (item, _) {
                    final unread = item['read_at'] == null;
                    final waiting = opening.contains(item['id']);
                    return Card(
                        color: unread
                            ? Theme.of(c).colorScheme.secondaryContainer
                            : null,
                        child: ListTile(
                          leading: Badge(
                              isLabelVisible: unread,
                              child: item['actor_profile'] is Map
                                  ? PhotoAvatar(
                                      api: api,
                                      person: obj(item['actor_profile']),
                                      size: 38)
                                  : Icon(iconFor(item))),
                          title: Text(tr(c, '${item['text']}'),
                              style: TextStyle(
                                  fontWeight: unread
                                      ? FontWeight.w600
                                      : FontWeight.normal)),
                          subtitle: Text(relativeDateLabel(item['created_at'])),
                          onTap: waiting || markingAll
                              ? null
                              : () => select(item, open: true),
                          trailing: waiting
                              ? const SizedBox.square(
                                  dimension: 18,
                                  child:
                                      CircularProgressIndicator(strokeWidth: 2))
                              : unread
                                  ? IconButton(
                                      tooltip: 'Mark as read',
                                      icon: const Icon(Icons.done),
                                      onPressed: markingAll
                                          ? null
                                          : () => select(item, open: false),
                                    )
                                  : const Icon(Icons.chevron_right),
                        ));
                  })),
        ]),
      );
}

class RemindersPage extends StatefulWidget {
  const RemindersPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<RemindersPage> createState() => _RemindersState();
}

class _RemindersState extends State<RemindersPage> {
  String filter = 'all';
  final list = GlobalKey<PageListState>();
  Future<void> form([Json? r]) async {
    if (await go<bool>(context, ReminderEditor(api: widget.api, reminder: r)) ==
        true) list.currentState?.reload();
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Afri Remind',
      fab: FloatingActionButton.extended(
          onPressed: () => form(),
          icon: const Icon(Icons.add_alarm),
          label: const Text('Set reminder')),
      child: PageList(
          key: list,
          api: widget.api,
          path: filter == 'all' ? 'reminders/' : 'reminders/?state=$filter',
          header: Column(children: [
            if (obj(widget.api.me['features'])['organizer_filters'] == true)
              Wrap(spacing: EchoSpace.sm, children: [
                for (final (key, label) in [
                  ('all', 'All'),
                  ('active', 'Upcoming & due'),
                  ('completed', 'Completed')
                ])
                  ChoiceChip(
                      label: Text(label),
                      selected: filter == key,
                      onSelected: (_) => setState(() => filter = key)),
              ]),
            TextButton.icon(
                icon: const Icon(Icons.group_outlined),
                label: const Text('Shared reminders and invitations'),
                onPressed: () => go(c, SharedRemindersPage(api: widget.api))),
            const Note(
                'Times use your device’s local timezone. Reminders appear in your inbox when the server delivery job runs. Phone alerts require your permission and a configured notification service.'),
            TextButton.icon(
                icon: const Icon(Icons.notifications_active_outlined),
                label: const Text('Enable phone alerts'),
                onPressed: () =>
                    attempt(c, () => ReminderPush.enable(c, widget.api))),
            TextButton(
                onPressed: () => attempt(c, () async {
                      await ReminderPush.disable(widget.api);
                      if (c.mounted)
                        notice(c, 'Phone alerts disabled for this session');
                    }),
                child: const Text('Disable phone alerts')),
          ]),
          empty: 'Make time for what matters',
          hint:
              'Plan an activity, a call, or something you don’t want to forget.',
          tile: (r, reload) => Card(
              child: ListTile(
                  leading: Icon(
                      r['completed_at'] == null
                          ? Icons.alarm_outlined
                          : Icons.check_circle_outline,
                      color: Theme.of(c).colorScheme.secondary),
                  title: Text('${r['title']}'),
                  subtitle: Text(
                      '${dateLabel(r['due_at'])}${r['completed_at'] != null ? ' · Completed' : r['delivered_at'] != null ? ' · Delivered' : ''}'),
                  onTap: () => form(r),
                  trailing: IconButton(
                      tooltip: 'Delete reminder',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(c, 'Delete reminder?',
                                'This reminder will be removed.') &&
                            c.mounted)
                          await attempt(c, () async {
                            await widget.api.request('reminders/${r['id']}/',
                                method: 'DELETE');
                            reload();
                          });
                      })))));
}

class ReminderEditor extends StatefulWidget {
  const ReminderEditor(
      {super.key,
      required this.api,
      this.reminder,
      this.targetType,
      this.targetId});
  final SankofaApi api;
  final Json? reminder;
  final String? targetType, targetId;
  @override
  State<ReminderEditor> createState() => _ReminderEditorState();
}

class _ReminderEditorState extends State<ReminderEditor> {
  late final title = TextEditingController(
      text: widget.reminder?['title'] ??
          (widget.targetType != null ? 'Follow up' : ''));
  late DateTime due =
      DateTime.tryParse('${widget.reminder?['due_at']}')?.toLocal() ??
          DateTime.now().add(const Duration(hours: 1));
  bool busy = false, shared = false;
  String? error;
  @override
  void dispose() {
    title.dispose();
    super.dispose();
  }

  Future<void> pick() async {
    final now = DateTime.now();
    final day = await showDatePicker(
        context: context,
        initialDate: due.isBefore(now) ? now : due,
        firstDate: now,
        lastDate: now.add(const Duration(days: 3650)));
    if (day == null || !mounted) return;
    final time = await showTimePicker(
        context: context, initialTime: TimeOfDay.fromDateTime(due));
    if (time != null && mounted)
      setState(() =>
          due = DateTime(day.year, day.month, day.day, time.hour, time.minute));
  }

  Future<void> save() async {
    if (title.text.trim().isEmpty || !due.isAfter(DateTime.now())) {
      setState(() => error = 'Add a title and choose a future time.');
      return;
    }
    setState(() => busy = true);
    try {
      await widget.api.request(
          shared
              ? 'shared-reminders/'
              : 'reminders/${widget.reminder == null ? '' : '${widget.reminder!['id']}/'}',
          method: widget.reminder == null ? 'POST' : 'PATCH',
          data: {
            'title': title.text.trim(),
            'due_at': due.toUtc().toIso8601String(),
            if (widget.reminder == null && widget.targetType != null)
              'target_type': widget.targetType,
            if (widget.reminder == null && widget.targetId != null)
              'target_id': widget.targetId
          });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Your reminder',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        const Note(
            'Message text is not copied. Shared reminders invite the conversation’s current members; each person chooses whether to accept.'),
        if (widget.reminder == null &&
            ['chat', 'group'].contains(widget.targetType))
          SwitchListTile(
              title: const Text('Invite everyone in this conversation'),
              value: shared,
              onChanged: busy ? null : (v) => setState(() => shared = v)),
        if (widget.reminder?['target_type'] != null &&
            widget.reminder?['target_type'] != '')
          TextButton.icon(
              icon: const Icon(Icons.open_in_new),
              label: Text(widget.reminder?['target'] == null
                  ? 'Original item unavailable'
                  : 'Open linked conversation or item'),
              onPressed: widget.reminder?['target'] == null
                  ? null
                  : () {
                      final t = obj(widget.reminder!['target']);
                      go(
                          c,
                          t['type'] == 'listing'
                              ? ListingPage(api: widget.api, id: t['id'])
                              : ChatPage(
                                  api: widget.api,
                                  id: t['id'],
                                  title: t['title'],
                                  group: t['type'] == 'group',
                                  focusedMessage: t['message_id']));
                    }),
        Wrap(spacing: 8, children: [
          for (final hours in [1, 24, 168])
            ActionChip(
                label: Text(hours == 1
                    ? 'In one hour'
                    : hours == 24
                        ? 'Tomorrow'
                        : 'Next week'),
                onPressed: busy
                    ? null
                    : () => setState(
                        () => due = DateTime.now().add(Duration(hours: hours))))
        ]),
        TextField(
            controller: title,
            enabled: !busy,
            maxLength: 200,
            decoration: const InputDecoration(
                labelText: 'What would you like to remember?')),
        ListTile(
            leading: const Icon(Icons.calendar_month),
            title: Text(dateLabel(due.toIso8601String())),
            subtitle: Text('Local time · ${due.timeZoneName}'),
            onTap: busy ? null : pick),
        if (widget.reminder != null && widget.reminder!['completed_at'] == null)
          TextButton(
              onPressed: busy
                  ? null
                  : () => attempt(c, () async {
                        setState(() => busy = true);
                        try {
                          await widget.api.request(
                              'reminders/${widget.reminder!['id']}/complete/',
                              method: 'POST');
                          if (c.mounted) Navigator.pop(c, true);
                        } finally {
                          if (mounted) setState(() => busy = false);
                        }
                      }),
              child: const Text('Mark completed')),
        if (error != null) Note(error!),
        FilledButton(
            onPressed: busy ? null : save,
            child: Text(busy ? 'Saving…' : 'Save reminder'))
      ]));
}

Future<void> remindAbout(
    BuildContext c, SankofaApi api, String type, String id) async {
  if (await go<bool>(
              c, ReminderEditor(api: api, targetType: type, targetId: id)) ==
          true &&
      c.mounted) {
    notice(c, 'Private reminder saved');
  }
}

class SharedRemindersPage extends StatelessWidget {
  const SharedRemindersPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Shared reminders',
      child: PageList(
          api: api,
          path: 'shared-reminders/',
          empty: 'No shared reminders',
          hint: 'Create one from a chat’s reminder button.',
          tile: (r, reload) => Card(
              child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${r['title']}',
                            style: Theme.of(c).textTheme.titleMedium),
                        Text(
                            '${dateLabel(r['due_at'])} · ${r['cancelled'] == true ? 'Cancelled' : r['my_status']}'),
                        if (r['cancelled'] != true &&
                            r['my_status'] == 'pending')
                          Wrap(children: [
                            for (final accept in [true, false])
                              TextButton(
                                  onPressed: () => attempt(c, () async {
                                        await api.request(
                                            'shared-reminders/${r['id']}/respond/',
                                            method: 'POST',
                                            data: {'accept': accept});
                                        reload();
                                      }),
                                  child: Text(
                                      accept ? 'Accept reminder' : 'Decline'))
                          ]),
                        if (r['cancelled'] != true && r['owner'] == api.userId)
                          TextButton(
                              onPressed: () => attempt(c, () async {
                                    if (await confirm(c, 'Cancel for everyone?',
                                        'Accepted reminders will also be removed.')) {
                                      await api.request(
                                          'shared-reminders/${r['id']}/',
                                          method: 'DELETE');
                                      reload();
                                    }
                                  }),
                              child: const Text('Cancel for everyone')),
                      ])))));
}
