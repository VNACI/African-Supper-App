import 'dart:async';
import 'dart:convert';
import 'package:web_socket_channel/web_socket_channel.dart';
import 'package:uuid/uuid.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:file_selector/file_selector.dart';
import 'package:mime/mime.dart';
import 'package:share_plus/share_plus.dart';
import '../api.dart';
import 'package:echo_device/echo_device.dart';
import '../storage/offline_media.dart';
import '../community/gallery.dart' show ZoomPicture;
import '../language.dart';
import 'birthdays.dart';
import 'message_translation.dart';
import '../compact_ui.dart';
import 'groups.dart' show GroupDetails;
import '../ui.dart';
import 'people.dart';
import 'community.dart' show PostDetailPage, report, sharedPostId;
import 'organizer.dart';
import 'voice.dart';
import '../community/clip.dart';
import 'package:flutter/services.dart';
import '../experience.dart';

class ChatsPage extends StatefulWidget {
  const ChatsPage(
      {super.key, required this.api, this.selected = true, this.onUnread});
  final SankofaApi api;
  final bool selected;
  final ValueChanged<int>? onUnread;
  @override
  State<ChatsPage> createState() => _ChatsState();
}

class _ChatsState extends State<ChatsPage> with WidgetsBindingObserver {
  Timer? timer;
  bool active = true;
  bool syncing = false, unreadOnly = false;
  final search = TextEditingController();
  String get query => search.text.trim().toLowerCase();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    timer = Timer.periodic(const Duration(seconds: 10), (_) => sync());
  }

  @override
  void didUpdateWidget(covariant ChatsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected && !oldWidget.selected) {
      WidgetsBinding.instance.addPostFrameCallback((_) => sync());
    }
  }

  Future<void> sync() async {
    if (!mounted ||
        !widget.selected ||
        !active ||
        syncing ||
        !widget.api.signedIn ||
        !(ModalRoute.of(context)?.isCurrent ?? false)) return;
    syncing = true;
    try {
      await list.currentState?.reload(preserveHistory: true);
    } finally {
      syncing = false;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    active = state == AppLifecycleState.resumed;
    if (active) sync();
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Future<void> chatOptions(Json conversation, Json person) async {
    final id = conversation['id'] as String;
    final option = await showModalBottomSheet<String>(
      context: context,
      builder: (context) => SafeArea(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
            leading: const Icon(Icons.add_alarm),
            title: const EchoLabel('Set a reminder'),
            onTap: () => Navigator.pop(context, 'reminder')),
        ListTile(
            leading: const Icon(Icons.delete_outline),
            title: const Text('Delete chat'),
            onTap: () => Navigator.pop(context, 'delete')),
      ])),
    );
    if (!mounted) return;
    if (option == 'reminder') {
      await remindAbout(context, widget.api, 'chat', id);
    } else if (option == 'delete' &&
        await confirm(context, 'Delete chat with ${personName(person)}?',
            'This clears the chat from your account. The other person keeps their copy.')) {
      if (!mounted) return;
      await attempt(context, () async {
        await widget.api
            .request('messaging/conversations/$id/', method: 'DELETE');
        await widget.api
            .removeLocalList('messaging/conversations/$id/messages/');
        await list.currentState?.reload();
      });
    }
  }

  final list = GlobalKey<PageListState>();

  @override
  Widget build(BuildContext c) => Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
          child: LayoutBuilder(builder: (context, constraints) {
            final labelWidth = singleLineTextWidth(
                context, 'New chat', Theme.of(context).textTheme.labelLarge);
            return Row(children: [
              Expanded(
                child: EchoCompactSearch(
                  controller: search,
                  label: 'Search chats',
                  onChanged: (_) => setState(() {}),
                ),
              ),
              const SizedBox(width: EchoSpace.sm),
              EchoPrimaryAction(
                label: 'New chat',
                icon: Icons.chat_bubble_outline,
                showLabel: constraints.maxWidth >= labelWidth + 204,
                onPressed: () async {
                  await go(c, PeoplePage(api: widget.api));
                  list.currentState?.reload();
                },
              ),
            ]);
          }),
        ),
        Align(
          alignment: AlignmentDirectional.centerStart,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: EchoSpace.md),
            child: Wrap(spacing: EchoSpace.sm, children: [
              ChoiceChip(
                label: const EchoLabel('All'),
                selected: !unreadOnly,
                onSelected: (_) => setState(() => unreadOnly = false),
              ),
              ChoiceChip(
                label: const EchoLabel('Unread'),
                selected: unreadOnly,
                onSelected: (_) => setState(() => unreadOnly = true),
              ),
            ]),
          ),
        ),
        Expanded(
            child: PageList(
          key: list,
          api: widget.api,
          path: 'messaging/conversations/?compact=true',
          cacheOnPhone: true,
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
          onItemsLoaded: (conversations) {
            final count = conversations.fold(
                0,
                (total, item) =>
                    total + ((item['unread_count'] as num?)?.toInt() ?? 0));
            widget.onUnread?.call(count);
          },
          itemFilter: !unreadOnly && query.isEmpty
              ? null
              : (chat) {
                  if (unreadOnly && ((chat['unread_count'] as num?) ?? 0) <= 0)
                    return false;
                  final person = obj(chat['other_participant']);
                  return personName(person).toLowerCase().contains(query) ||
                      '${person['username'] ?? ''}'
                          .toLowerCase()
                          .contains(query.replaceFirst('@', ''));
                },
          empty: unreadOnly
              ? 'No unread chats in this list'
              : query.isNotEmpty
                  ? 'No matching chats'
                  : 'Say hello',
          hint: query.isNotEmpty || unreadOnly
              ? 'Load more conversations if available, or change the filter.'
              : 'Start a conversation with someone you know.',
          tile: (p, reload) {
            final person = obj(p['other_participant']);
            final last = obj(p['last_message']);
            return EchoConversationRow(
              api: widget.api,
              person: person,
              title: personName(person),
              titleScale: EchoExperienceScope.maybeOf(c)?.contactNameScale ?? 1,
              preview: messagePreview(last, empty: 'Start a conversation'),
              timestamp: relativeDateLabel(p['last_message_at']),
              unread: (p['unread_count'] as num?)?.toInt() ?? 0,
              muted: p['muted'] == true,
              onOptions: () => chatOptions(p, person),
              onOpen: () async {
                await go(
                    c,
                    ChatPage(
                        api: widget.api,
                        id: p['id'],
                        title: personName(person),
                        person: person));
                reload();
              },
            );
          },
        )),
      ]);
}

class ChatPage extends StatefulWidget {
  const ChatPage(
      {super.key,
      required this.api,
      required this.id,
      required this.title,
      this.group = false,
      this.focusedMessage,
      this.person});
  final SankofaApi api;
  final String id, title;
  final bool group;
  final String? focusedMessage;
  final Json? person;
  @override
  State<ChatPage> createState() => _ChatState();
}

typedef _ChatUpload = ({
  Uint8List bytes,
  String name,
  String mime,
  String kind,
  String? clientId,
  String? caption,
  String? replyTo,
});

class _ChatState extends State<ChatPage> with WidgetsBindingObserver {
  final text = TextEditingController();
  late final draftOwner = widget.api.userId;
  String get draftKey => '${widget.group ? 'group' : 'direct'}:${widget.id}';
  final list = GlobalKey<PageListState>();
  Timer? timer;
  bool sending = false, refreshing = false, foreground = true;
  _ChatUpload? pendingUpload;
  double? uploadProgress;
  bool uploadNeedsVerification = false;
  bool confirmingExit = false;
  String? groupTextId, groupTextBody;
  Json? reply;
  late Json chatPerson = widget.person ?? {};
  Json? peerPresence;
  final submittedReadIds = <String>{};
  bool sendingReceipts = false;

  bool get isActiveChat =>
      mounted &&
      foreground &&
      widget.api.signedIn &&
      (ModalRoute.of(context)?.isCurrent ?? false);

  String get chatTitle => widget.group
      ? chatPerson['name'] as String? ?? widget.title
      : chatPerson['user_id'] == null
          ? widget.title
          : personName(chatPerson);

  void queueReceipts() {
    if (!mounted) return;
    WidgetsBinding.instance
        .addPostFrameCallback((_) => unawaited(markVisibleRead()));
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> markVisibleRead() async {
    if (!isActiveChat || sendingReceipts) return;
    final items = list.currentState?.items ?? [];
    final ids = items
        .where((item) =>
            (widget.group
                ? item['author'] != widget.api.userId
                : item['is_mine'] == false) &&
            item['is_deleted'] != true &&
            (widget.focusedMessage == null ||
                item['id'] == widget.focusedMessage))
        .map((item) => item['id'])
        .whereType<String>()
        .where((id) => !submittedReadIds.contains(id))
        .take(100)
        .toList();
    if (ids.isEmpty) return;
    sendingReceipts = true;
    try {
      await widget.api.request(
          widget.group
              ? '${path}read/'
              : 'messaging/conversations/${widget.id}/read/',
          method: 'POST',
          data: {'message_ids': ids},
          replayable: true);
      if (!widget.api.inboxChanges.isClosed) widget.api.inboxChanges.add(null);
      submittedReadIds.addAll(ids);
      queueReceipts();
    } catch (_) {
      // Keep the IDs eligible for retry on the next successful refresh.
    } finally {
      sendingReceipts = false;
    }
  }

  Future<void> loadPeer() async {
    if (!isActiveChat) return;
    if (widget.group) {
      if (chatPerson['role'] != null) return;
      try {
        final group = obj(await widget.api.request('groups/${widget.id}/'));
        if (mounted)
          setState(
              () => chatPerson = {...group, 'display_name': group['name']});
      } catch (_) {}
      return;
    }
    try {
      if (chatPerson['user_id'] == null) {
        final conversation = obj(
            await widget.api.request('messaging/conversations/${widget.id}/'));
        if (!mounted) return;
        setState(() => chatPerson = obj(conversation['other_participant']));
      }
      final id = chatPerson['user_id'];
      if (id == null) return;
      final profile = obj(await widget.api.request('profiles/$id/'));
      if (mounted) setState(() => peerPresence = profile);
    } catch (_) {
      if (mounted) setState(() => peerPresence = {});
    }
  }

  WebSocketChannel? socket;
  StreamSubscription<dynamic>? socketSubscription;
  bool connecting = false, connected = false, peerTyping = false;
  Timer? typingExpiry;
  DateTime lastTyping = DateTime.fromMillisecondsSinceEpoch(0);

  Future<void> connectSocket() async {
    if (widget.group ||
        widget.focusedMessage != null ||
        !foreground ||
        connecting ||
        socket != null ||
        !widget.api.signedIn) return;
    connecting = true;
    try {
      final channel = widget.api.openSocket('messaging');
      socket = channel;
      socketSubscription = channel.stream.listen((raw) {
        if (!mounted || !foreground) return;
        try {
          final event = obj(jsonDecode(raw as String));
          final payload = obj(event['payload']);
          if (event['type'] == 'chat.joined') {
            setState(() => connected = true);
          } else if (event['type'] == 'chat.typing' &&
              payload['user_id'] != widget.api.userId) {
            setState(() => peerTyping = payload['is_typing'] == true);
            typingExpiry?.cancel();
            typingExpiry = Timer(const Duration(seconds: 5), () {
              if (mounted) setState(() => peerTyping = false);
            });
          } else {
            list.currentState?.messageEvent('${event['type']}', payload);
            if (event['type'] == 'chat.message' && isActiveChat)
              queueReceipts();
          }
        } catch (_) {
          /* Ignore malformed frames without logging private data. */
        }
      }, onError: (_) => closeSocket(), onDone: closeSocket);
      await channel.ready.timeout(const Duration(seconds: 10));
      if (socket == channel && mounted && foreground)
        channel.sink.add(jsonEncode(
            {'action': 'join_conversation', 'conversation_id': widget.id}));
    } catch (_) {
      closeSocket();
    } finally {
      connecting = false;
    }
  }

  void closeSocket() {
    final old = socket;
    socket = null;
    socketSubscription?.cancel();
    socketSubscription = null;
    old?.sink.close();
    if (mounted && connected)
      setState(() {
        connected = false;
        peerTyping = false;
      });
  }

  void typing(String value) {
    if (!connected || DateTime.now().difference(lastTyping).inSeconds < 3)
      return;
    lastTyping = DateTime.now();
    socket?.sink.add(jsonEncode({
      'action': 'typing',
      'conversation_id': widget.id,
      'is_typing': value.isNotEmpty
    }));
  }

  String get messageListPath {
    final focus = widget.focusedMessage;
    if (focus != null) return '$path?focus=${Uri.encodeQueryComponent(focus)}';
    return widget.group ? '$path?chronological=true' : path;
  }

  bool get canSend =>
      chatPerson['admins_only_posting'] != true ||
      ['admin', 'owner'].contains(chatPerson['role']);

  String get path => widget.group
      ? 'groups/${widget.id}/messages/'
      : 'messaging/conversations/${widget.id}/messages/';
  @override
  void initState() {
    super.initState();
    if (draftOwner.isNotEmpty && widget.focusedMessage == null) {
      final draft = widget.api.conversationDrafts.remove(draftKey);
      if (draft != null) {
        text.text = draft['body'] as String;
        reply = draft['reply'] as Json?;
        directDraftId = draft['direct_id'] as String?;
        directDraftHash = draft['direct_hash'] as String?;
        groupTextId = draft['group_id'] as String?;
        groupTextBody = draft['group_body'] as String?;
      }
    }
    WidgetsBinding.instance.addObserver(this);
    connectSocket();
    WidgetsBinding.instance.addPostFrameCallback((_) => unawaited(loadPeer()));
    timer = Timer.periodic(const Duration(seconds: 10), (tick) {
      if (!connected || tick.tick % 3 == 0) refresh();
    });
  }

  @override
  void dispose() {
    timer?.cancel();
    typingExpiry?.cancel();
    connected = false;
    closeSocket();
    WidgetsBinding.instance.removeObserver(this);
    if (draftOwner.isNotEmpty &&
        widget.api.userId == draftOwner &&
        widget.focusedMessage == null &&
        text.text.trim().isNotEmpty &&
        (!sending || pendingUpload == null)) {
      final drafts = widget.api.conversationDrafts;
      if (drafts.length >= 30) drafts.remove(drafts.keys.first);
      drafts[draftKey] = {
        'body': text.text,
        'reply': reply,
        'direct_id': directDraftId,
        'direct_hash': directDraftHash,
        'group_id': groupTextId,
        'group_body': groupTextBody,
      };
    }
    text.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    foreground = state == AppLifecycleState.resumed;
    if (foreground) {
      connectSocket();
      refresh();
    } else {
      closeSocket();
    }
  }

  Future<void> refresh() async {
    if (foreground && mounted && (ModalRoute.of(context)?.isCurrent ?? false))
      connectSocket();
    if (refreshing ||
        !foreground ||
        !mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        !widget.api.signedIn) return;
    refreshing = true;
    try {
      await list.currentState?.reload(preserveHistory: true);
      await loadPeer();
    } finally {
      refreshing = false;
    }
  }

  String? sendIssue;
  String? directDraftHash, directDraftId;
  bool get safeDirectRetry =>
      obj(widget.api.me['features'])['direct_send_replay'] == true;

  Future<void> send() async {
    if (sending || pendingUpload != null || text.text.trim().isEmpty) return;
    setState(() {
      sending = true;
      sendIssue = null;
    });
    try {
      final body = text.text.trim();
      final key = '${reply?['id'] ?? ''}\u0000$body';
      if (!widget.group && safeDirectRetry && key != directDraftHash) {
        directDraftId = const Uuid().v4();
        directDraftHash = key;
      }
      if (widget.group && body != groupTextBody) {
        groupTextId = const Uuid().v4();
        groupTextBody = body;
      }
      await widget.api.request(path, method: 'POST', data: {
        'body': body,
        if (widget.group || safeDirectRetry)
          'client_id': widget.group ? groupTextId : directDraftId,
        if (reply != null && !widget.group) 'reply_to': reply!['id']
      });
      if (!mounted) return;
      text.clear();
      groupTextId = groupTextBody = directDraftId = directDraftHash = null;
      setState(() => reply = null);
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (mounted)
        setState(() => sendIssue = e is ApiException && e.isConnectionIssue
            ? (widget.group || safeDirectRetry
                ? 'Send could not be confirmed. Tap Send again when the connection returns.'
                : 'Send could not be confirmed. Check the conversation before resending.')
            : '$e');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> voice() async {
    if (sending || pendingUpload != null) return;
    final bytes = await go<Uint8List>(context, const VoiceRecorderPage());
    if (bytes == null || !mounted) return;
    await sendUpload((
      bytes: bytes,
      name: 'voice-message.wav',
      mime: 'audio/wav',
      kind: 'voice_note',
      clientId: newUploadId(),
      caption: null,
      replyTo: null,
    ));
  }

  String? newUploadId() =>
      widget.group || safeDirectRetry ? const Uuid().v4() : null;

  Future<void> retryUpload() async {
    final upload = pendingUpload;
    if (sending || !canSend || upload == null) return;
    if (uploadNeedsVerification &&
        !await confirm(context, 'Send this attachment again?',
            'Check the conversation first. If the previous attempt went through, sending again can create a second message.',
            action: 'Send again')) return;
    if (mounted && !sending && upload == pendingUpload) {
      await sendUpload(upload);
    }
  }

  Future<void> sendUpload(_ChatUpload upload) async {
    setState(() {
      sending = true;
      pendingUpload = upload;
      uploadProgress = null;
      uploadNeedsVerification = false;
      sendIssue = null;
    });
    try {
      await widget.api.upload(
        '${path}attachment/',
        upload.bytes,
        upload.name,
        upload.mime,
        responseTimeout: const Duration(seconds: 120),
        onProgress: (fraction) {
          if (mounted && sending && pendingUpload == upload) {
            setState(() => uploadProgress = fraction == 1 ? null : fraction);
          }
        },
        fields: {
          'message_type': upload.kind,
          if (upload.clientId != null) 'client_id': upload.clientId,
          if (upload.caption != null) 'body': upload.caption,
          if (upload.replyTo != null) 'reply_to': upload.replyTo,
        },
      );
      if (!mounted) return;
      if (upload.caption != null) text.clear();
      setState(() {
        pendingUpload = null;
        if (upload.caption != null) reply = null;
      });
      await list.currentState?.reload(preserveHistory: true);
    } catch (e) {
      if (!mounted) return;
      final interrupted = e is ApiException && e.isConnectionIssue;
      setState(() {
        uploadNeedsVerification = upload.clientId == null && interrupted;
        sendIssue = interrupted
            ? (uploadNeedsVerification
                ? 'Send could not be confirmed. Check the conversation before retrying.'
                : 'Upload interrupted. Retry when your connection returns.')
            : '$e';
      });
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> emoji() async {
    final chosen = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
            child: Padding(
                padding: const EdgeInsets.all(20),
                child: Wrap(spacing: 10, children: [
                  for (final e in [
                    '😀',
                    '😂',
                    '😍',
                    '🥰',
                    '😊',
                    '😢',
                    '🙏',
                    '👍',
                    '❤️',
                    '🎉',
                    '🔥',
                    '💪',
                    '👏',
                    '✅',
                    '🇸🇱',
                    '🌍'
                  ])
                    TextButton(
                        onPressed: () => Navigator.pop(c, e),
                        child: Text(e, style: const TextStyle(fontSize: 28)))
                ]))));
    if (chosen != null && mounted) {
      final selection = text.selection;
      final start = selection.isValid ? selection.start : text.text.length;
      final end = selection.isValid ? selection.end : text.text.length;
      text.value = TextEditingValue(
          text: text.text.replaceRange(start, end, chosen),
          selection: TextSelection.collapsed(offset: start + chosen.length));
    }
  }

  Future<void> attach() async {
    if (sending || pendingUpload != null) return;
    final kind = await showModalBottomSheet<String>(
        context: context,
        builder: (c) => SafeArea(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
              for (final e in {
                'image': 'Photo · 8 MB',
                'video': 'Video · 50 MB',
                'document': 'Document · 20 MB',
                'voice_note': 'Audio file · 10 MB'
              }.entries)
                ListTile(
                    title: Text(e.value), onTap: () => Navigator.pop(c, e.key))
            ])));
    if (kind == null || !mounted) return;
    setState(() => sending = true);
    try {
      final file = await openFile();
      if (file == null) return;
      final max = {
            'image': 8,
            'video': 50,
            'document': 20,
            'voice_note': 10
          }[kind]! *
          1024 *
          1024;
      if (await file.length() > max)
        throw ApiException('File exceeds the limit for this attachment type.');
      final bytes = await file.readAsBytes();
      final mime =
          lookupMimeType(file.name, headerBytes: bytes.take(32).toList()) ??
              'application/octet-stream';
      if (!mounted) return;
      final approved = kind == 'image'
          ? await showDialog<bool>(
                  context: context,
                  builder: (c) => AlertDialog(
                        title: const Text('Send photo?'),
                        content:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          ConstrainedBox(
                              constraints: const BoxConstraints(maxHeight: 300),
                              child: Image.memory(bytes,
                                  cacheWidth: 800,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) => const Text(
                                      'Cannot preview this image.'))),
                          const SizedBox(height: 12),
                          const Text(
                              'Photos are compressed and location metadata is removed before sharing.'),
                        ]),
                        actions: [
                          TextButton(
                              onPressed: () => Navigator.pop(c, false),
                              child: const EchoLabel('Cancel')),
                          FilledButton(
                              onPressed: () => Navigator.pop(c, true),
                              child: const Text('Send photo')),
                        ],
                      )) ??
              false
          : await confirm(context, 'Send ${file.name}?',
              'This file will be shared with this conversation.',
              action: 'Send file');
      if (!approved || !mounted) return;
      await sendUpload((
        bytes: bytes,
        name: file.name,
        mime: mime,
        kind: kind,
        clientId: newUploadId(),
        caption: text.text.trim(),
        replyTo: reply?['id'] as String?,
      ));
    } catch (e) {
      if (mounted) notice(context, e);
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> action(String v, Json m) async {
    final endpoint = 'messaging/messages/${m['id']}/';
    if (v == 'report') {
      await report(context, widget.api, 'message', m['id'] as String);
      return;
    }
    if (v == 'reminder') {
      await remindAbout(context, widget.api,
          widget.group ? 'group_message' : 'message', m['id']);
      return;
    }
    if (v == 'translate') {
      await showMessageTranslation(context, m['body'] as String);
      return;
    }
    if (v == 'publish_group_message') {
      if (!await confirm(
          context,
          'Publish to Community?',
          'Your message will be shared with your followers, with the group name shown as its source.',
          action: 'Publish message') || !mounted) return;
      await attempt(context, () async {
        await widget.api.request(
          'groups/${widget.id}/publish-message/',
          method: 'POST',
          data: {
            'message_id': m['id'],
            'audience': 'followers',
            'publish_key': newUploadId(),
          },
        );
        if (mounted) notice(context, 'Message published to Community.');
      });
      return;
    }
    if (v == 'copy') {
      await Clipboard.setData(ClipboardData(text: '${m['body'] ?? ''}'));
      return;
    }
    if (v == 'reply') {
      if (!sending && pendingUpload == null) setState(() => reply = m);
      return;
    }
    if (v == 'edit') {
      await edit(context, title: 'Edit message', fields: [
        Field('body', 'Message', initial: '${m['body']}', max: 4000, lines: 4)
      ], save: (d) async {
        await widget.api.request(endpoint, method: 'PATCH', data: d);
      });
    } else if (v == 'forward') {
      final sent = await go<bool>(
          context,
          ForwardMessagePage(
              api: widget.api,
              message: m,
              sourceGroup: widget.group ? widget.id : null));
      if (sent == true && mounted) notice(context, 'Message forwarded.');
      return;
    } else if (v == 'remove_group') {
      if (!await confirm(context, 'Remove group message?',
          'This removes the message for all members.',
          action: 'Remove message', destructive: true)) return;
      await widget.api.request('$path${m['id']}/', method: 'DELETE');
    } else if (v.startsWith('delete')) {
      if (!await confirm(
          context,
          v == 'delete_all' ? 'Delete for everyone?' : 'Delete for you?',
          v == 'delete_all'
              ? 'The message and attachment will be removed.'
              : 'The other person keeps their copy.',
          action: 'Delete message',
          destructive: true)) return;
      await widget.api.request(
          '$endpoint${v == 'delete_me' ? '?for_me=true' : ''}',
          method: 'DELETE');
    } else {
      await widget.api
          .request('${endpoint}reactions/', method: 'POST', data: {'emoji': v});
    }
    await list.currentState?.reload();
  }

  List<PopupMenuItem<String>> messageActions(Json m) => [
        if (m['is_deleted'] != true) ...[
          const PopupMenuItem(
              value: 'reminder', child: Text('Remind me about this')),
          const PopupMenuItem(value: 'copy', child: EchoLabel('Copy text')),
          if (canTranslateMessages &&
              m['body'] is String &&
              (m['body'] as String).trim().isNotEmpty)
            const PopupMenuItem(
                value: 'translate', child: EchoLabel('Translate to my language')),
          const PopupMenuItem(value: 'forward', child: EchoLabel('Forward')),
          if (widget.group &&
              m['author'] == widget.api.userId &&
              m['message_type'] == 'text' &&
              (m['body'] as String? ?? '').trim().isNotEmpty)
            const PopupMenuItem(
                value: 'publish_group_message',
                child: EchoLabel('Publish to Community')),

          if (widget.group &&
              (m['author'] == widget.api.userId ||
                  ['admin', 'owner'].contains(chatPerson['role'])))
            const PopupMenuItem(
                value: 'remove_group', child: Text('Remove from group')),
          if (!widget.group) ...[
            if (m['is_mine'] != true)
              const PopupMenuItem(
                  value: 'report', child: Text('Report message')),
            if (!sending && pendingUpload == null)
              const PopupMenuItem(value: 'reply', child: EchoLabel('Reply')),
            const PopupMenuItem(value: '👍', child: Text('React 👍')),
            const PopupMenuItem(value: '❤️', child: Text('React ❤️')),
            if (m['is_mine'] == true && m['message_type'] == 'text')
              const PopupMenuItem(value: 'edit', child: EchoLabel('Edit')),
            if (m['is_mine'] == true)
              const PopupMenuItem(
                  value: 'delete_all', child: Text('Delete for everyone')),
          ],
        ],
        if (!widget.group)
          const PopupMenuItem(value: 'delete_me', child: Text('Delete for me')),
      ];

  Future<void> showMessageActions(Json message) async {
    final actions = messageActions(message);
    if (actions.isEmpty) return;
    final value = await showModalBottomSheet<String>(
      context: context,
      builder: (c) => SafeArea(
          child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final item in actions)
            ListTile(
                title: item.child, onTap: () => Navigator.pop(c, item.value)),
        ]),
      )),
    );
    if (value != null && mounted)
      await attempt(context, () => action(value, message));
  }

  Widget bubble(Json m, VoidCallback reload, [Json? previous]) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final experience = EchoExperienceScope.maybeOf(context);
    final mine =
        widget.group ? m['author'] == widget.api.userId : m['is_mine'] == true;
    final deleted = m['is_deleted'] == true;
    final sent = DateTime.tryParse('${m['created_at']}')?.toLocal();
    final prior = DateTime.tryParse('${previous?['created_at']}')?.toLocal();
    final dayBreak =
        sent != null && (prior == null || !DateUtils.isSameDay(sent, prior));
    final senderField = widget.group ? 'author' : 'is_mine';
    final grouped = !dayBreak &&
        sent != null &&
        prior != null &&
        sent.difference(prior).inMinutes < 4 &&
        previous?[senderField] == m[senderField];
    final showSender = widget.group && !mine && !grouped;
    final sender = obj(m['creator']);
    final time =
        sent == null ? '' : TimeOfDay.fromDateTime(sent).format(context);
    final status = switch (m['status']) {
      'read' => 'Read',
      'delivered' => 'Delivered',
      _ => 'Sent',
    };
    final sourceAttachment = obj(m['attachment']);
    final attachment = sourceAttachment.isEmpty
        ? sourceAttachment
        : {
            ...sourceAttachment,
            'conversation_id': widget.id,
            'conversation_title': widget.title,
            if (m['message_type'] == 'voice_note') 'media_kind': 'voice',
          };
    final link = Uri.tryParse('${m['body'] ?? ''}'.trim());
    final postId = link != null && !deleted && link.hasAuthority
        ? sharedPostId(link, widget.api)
        : null;

    final actions = messageActions(m);
    return Column(children: [
      if (dayBreak)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: EchoSpace.sm),
          child: Semantics(
              header: true,
              child: Text(
                MaterialLocalizations.of(context).formatMediumDate(sent),
                style: theme.textTheme.labelMedium,
              )),
        ),
      Align(
        alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
        child: FractionallySizedBox(
          widthFactor: .88,
          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
          child: Align(
            alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
            child: Semantics(
              customSemanticsActions: actions.isEmpty
                  ? null
                  : {
                      const CustomSemanticsAction(label: 'Message actions'):
                          () => showMessageActions(m),
                    },
              child: GestureDetector(
                onLongPress:
                    actions.isEmpty ? null : () => showMessageActions(m),
                child: Container(
                  margin: EdgeInsets.only(
                      top: grouped ? 2 : EchoSpace.xs, bottom: 1),
                  padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                  decoration: BoxDecoration(
                      color: m['id'] == widget.focusedMessage
                          ? Theme.of(context).colorScheme.secondaryContainer
                          : mine
                              ? scheme.secondaryContainer
                              : AppTheme.warmPanel(context),
                      borderRadius: BorderRadius.only(
                        topLeft: Radius.circular(grouped && !mine ? 7 : 17),
                        topRight: Radius.circular(grouped && mine ? 7 : 17),
                        bottomLeft: Radius.circular(mine ? 17 : 6),
                        bottomRight: Radius.circular(mine ? 6 : 17),
                      )),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (m['id'] == widget.focusedMessage)
                          const Text('Linked message',
                              style: TextStyle(fontWeight: FontWeight.bold)),
                        if (m['is_forwarded'] == true)
                          const Text('Forwarded',
                              style: TextStyle(
                                  fontSize: 11, fontStyle: FontStyle.italic)),
                        if (postId != null)
                          TextButton.icon(
                              onPressed: () => go(context,
                                  PostDetailPage(api: widget.api, id: postId)),
                              icon: const Icon(Icons.link),
                              label: const Text('Open shared Echo')),
                        if (showSender)
                          Row(mainAxisSize: MainAxisSize.min, children: [
                            PhotoAvatar(
                                api: widget.api, person: sender, size: 20),
                            const SizedBox(width: EchoSpace.xs),
                            Flexible(
                                child: Text(
                              personName(sender),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: scheme.secondary,
                                fontSize:
                                    (theme.textTheme.labelMedium?.fontSize ??
                                            12) *
                                        (experience?.contactNameScale ?? 1),
                              ),
                            )),
                          ]),
                        if (!deleted && m['reply_to'] != null)
                          Container(
                            margin: const EdgeInsets.only(
                                top: EchoSpace.xs, bottom: EchoSpace.xs),
                            padding: const EdgeInsets.all(EchoSpace.xs),
                            decoration: BoxDecoration(
                              border: Border(
                                  left: BorderSide(
                                      width: 2, color: scheme.secondary)),
                            ),
                            child: Text(
                                obj(m['reply_to'])['deleted'] == true
                                    ? 'Original message deleted'
                                    : messagePreview(obj(m['reply_to']),
                                        empty: 'Attachment'),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: theme.textTheme.bodySmall),
                          ),
                        if (!deleted && attachment.isNotEmpty)
                          OutlinedButton.icon(
                              onPressed: () => go(
                                  context,
                                  AttachmentPage(
                                      api: widget.api, attachment: attachment)),
                              icon: Icon(m['message_type'] == 'voice_note'
                                  ? Icons.play_circle_outline
                                  : Icons.attach_file),
                              label: Text('${attachment['file_name']}',
                                  overflow: TextOverflow.ellipsis)),
                        if (deleted || '${m['body'] ?? ''}'.isNotEmpty)
                          Text(
                              deleted
                                  ? 'This message was deleted'
                                  : '${m['body'] ?? ''}',
                              style: TextStyle(
                                  fontSize:
                                      15 * (experience?.chatTextScale ?? 1),
                                  height: 1.32,
                                  fontStyle: deleted
                                      ? FontStyle.italic
                                      : FontStyle.normal)),
                        const SizedBox(height: 2),
                        Wrap(
                            spacing: EchoSpace.sm,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                  '$time${m['edited_at'] != null ? ' · Edited' : ''}',
                                  style: theme.textTheme.bodySmall),
                              if (mine && !deleted)
                                Tooltip(
                                  message: status,
                                  child: Icon(
                                    status == 'Sent'
                                        ? Icons.done
                                        : Icons.done_all,
                                    size: 15,
                                    color: status == 'Read'
                                        ? scheme.secondary
                                        : scheme.onSurfaceVariant,
                                    semanticLabel: status,
                                  ),
                                ),
                            ]),
                        if (!deleted)
                          Wrap(children: [
                            for (final r in rows(m['reactions']))
                              TextButton(
                                  onPressed: () => attempt(context, () async {
                                        await widget.api.request(
                                            'messaging/messages/${m['id']}/reactions/',
                                            method: r['reacted_by_me'] == true ? 'DELETE' : 'POST',
                                            data: {'emoji': r['emoji']});
                                        reload();
                                      }),
                                  child: Text('${r['emoji']} ${r['count']}'))
                          ])
                      ]),
                ),
              ),
            ),
          ),
        ),
      ),
    ]);
  }

  @override
  Widget build(BuildContext c) => PopScope(
        canPop: pendingUpload == null && !sending,
        onPopInvokedWithResult: (popped, _) async {
          if (popped || pendingUpload == null || confirmingExit) return;
          confirmingExit = true;
          final leave = await confirm(
            c,
            'Leave this conversation?',
            sending
                ? 'The attachment may still be sent. Check the conversation when you return.'
                : 'The pending attachment will be discarded from this screen.',
            action: 'Leave conversation',
            destructive: true,
          );
          confirmingExit = false;
          if (leave && c.mounted) Navigator.of(c).pop();
        },
        child: _chatFrame(c),
      );

  Widget _chatFrame(BuildContext c) => Frame(
      title: chatTitle,
      appBarColor: AppTheme.warmCanvas(c),
      titleWidget: Row(children: [
        PhotoAvatar(
            api: widget.api,
            person: {
              ...chatPerson,
              if (peerPresence != null)
                'avatar_url': peerPresence?['avatar_url'],
            },
            size: 34),
        const SizedBox(width: EchoSpace.sm),
        Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
              Text(
                chatTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(c).textTheme.titleLarge?.copyWith(
                      fontSize: (Theme.of(c).textTheme.titleLarge?.fontSize ??
                              20) *
                          (EchoExperienceScope.maybeOf(c)?.contactNameScale ??
                              1),
                    ),
              ),
              if (!widget.group &&
                  (peerTyping ||
                      peerPresence?['is_online'] == true ||
                      peerPresence?['last_seen_at'] != null))
                Text(
                    peerTyping
                        ? 'Typing…'
                        : peerPresence?['is_online'] == true
                            ? 'Online'
                            : 'Last seen ${relativeDateLabel(peerPresence?['last_seen_at'])}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(c).textTheme.bodySmall),
            ])),
      ]),
      actions: [
        PopupMenuButton<String>(
          tooltip: tr(c, 'Conversation options'),
          onSelected: (value) async {
            switch (value) {
              case 'birthdays':
                final posted = await go<bool>(
                    c, GroupBirthdaysPage(api: widget.api, group: widget.id));
                if (posted == true && c.mounted) {
                  await list.currentState?.reload(preserveHistory: true);
                  if (c.mounted) notice(c, tr(c, 'Birthday wish posted'));
                }
              case 'reminder':
                await remindAbout(
                    c, widget.api, widget.group ? 'group' : 'chat', widget.id);
              case 'group':
                await go(c, GroupDetails(api: widget.api, group: chatPerson));
                if (mounted) {
                  setState(() => chatPerson = {...chatPerson}..remove('role'));
                  await loadPeer();
                }
              case 'profile':
                await go(
                    c, PersonPage(api: widget.api, id: chatPerson['user_id']));
              case 'search':
                await go(
                    c,
                    MessageSearchPage(
                        api: widget.api, conversation: widget.id));
            }
          },
          itemBuilder: (_) => [
            const PopupMenuItem(
                value: 'reminder', child: Text('Remind me to follow up')),
            if (widget.group)
              const PopupMenuItem(
                  value: 'birthdays', child: EchoLabel('Birthdays')),
            if (widget.group && chatPerson['id'] != null)
              const PopupMenuItem(
                  value: 'group', child: EchoLabel('Group details')),
            if (!widget.group && chatPerson['user_id'] is String)
              const PopupMenuItem(
                  value: 'profile', child: EchoLabel('View profile')),
            if (!widget.group)
              const PopupMenuItem(
                  value: 'search', child: EchoLabel('Search messages')),
          ],
        ),
      ],
      child: Column(children: [
        Expanded(
            child: PageList(
                key: list,
                api: widget.api,
                path: messageListPath,
                cacheOnPhone: widget.focusedMessage == null,
                olderFirst: true,
                padding: const EdgeInsets.symmetric(
                    horizontal: EchoSpace.sm, vertical: EchoSpace.xs),
                empty: tr(c, 'Start with hello'),
                hint: tr(c, 'Messages will appear here.'),
                tile: bubble,
                tileWithPrevious: (item, previous, reload) =>
                    bubble(item, reload, previous),
                latestAtBottom: true,
                onItemsLoaded: (items) {
                  queueReceipts();
                  if (widget.focusedMessage == null) {
                    unawaited(widget.api
                        .autoDownloadChat(items, widget.id, automaticallyTried,
                            () => isActiveChat)
                        .catchError((Object _) {}));
                  }
                })),
        if (widget.focusedMessage != null)
          TextButton.icon(
              icon: const Icon(Icons.chat_outlined),
              label: const Text('Open full chat'),
              onPressed: () => Navigator.of(c).pushReplacement(
                  MaterialPageRoute<void>(
                      builder: (_) => ChatPage(
                          api: widget.api,
                          id: widget.id,
                          title: widget.title,
                          group: widget.group,
                          person: chatPerson)))),
        if (widget.focusedMessage == null && pendingUpload != null)
          ListTile(
            leading: Icon(pendingUpload?.kind == 'voice_note'
                ? Icons.mic_none
                : Icons.attach_file),
            title: Text(pendingUpload!.name,
                maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: sending ? const Text('Sending attachment…') : null,
            trailing: sending
                ? null
                : Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                        tooltip: 'Retry attachment',
                        onPressed: canSend ? retryUpload : null,
                        icon: const Icon(Icons.refresh)),
                    IconButton(
                      tooltip: 'Discard attachment',
                      onPressed: () => setState(() {
                        pendingUpload = null;
                        sendIssue = null;
                      }),
                      icon: const Icon(Icons.close),
                    ),
                  ]),
          ),
        if (reply != null)
          ListTile(
              title: Text('Replying: ${reply!['body']}',
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: IconButton(
                  tooltip: 'Cancel reply',
                  onPressed: sending || pendingUpload != null
                      ? null
                      : () => setState(() => reply = null),
                  icon: const Icon(Icons.close))),
        if (widget.focusedMessage == null && !canSend)
          const Note('Only admins can send messages in this group.'),
        if (widget.focusedMessage == null && sending)
          LinearProgressIndicator(
              value: pendingUpload == null ? null : uploadProgress,
              semanticsLabel: pendingUpload == null
                  ? 'Sending message'
                  : 'Sending attachment'),
        if (widget.focusedMessage == null && sendIssue != null)
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: EchoSpace.md),
              child: Note(sendIssue!, tone: NoteTone.warning)),
        if (widget.focusedMessage == null && canSend) _composer(c),
      ]));

  final automaticallyTried = <String>{};

  Widget _composer(BuildContext context) {
    final enabled = !sending && pendingUpload == null;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 5, 4, 8),
      child: LayoutBuilder(builder: (context, constraints) {
        final useMenu = constraints.maxWidth < 305 ||
            MediaQuery.textScalerOf(context).scale(14) > 21;
        return Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            if (useMenu)
              PopupMenuButton<String>(
                enabled: enabled,
                tooltip: 'Attachments and emoji',
                icon: const Icon(Icons.add_circle_outline),
                itemBuilder: (_) => [
                  if (!widget.group)
                    const PopupMenuItem(
                        value: 'attach', child: Text('Attach a file')),
                  const PopupMenuItem(
                      value: 'emoji', child: Text('Choose emoji')),
                ],
                onSelected: (choice) => choice == 'attach' ? attach() : emoji(),
              )
            else ...[
              if (!widget.group)
                IconButton(
                    tooltip: 'Attach a file',
                    onPressed: enabled ? attach : null,
                    icon: const Icon(Icons.attach_file, size: 20)),
              IconButton(
                  tooltip: 'Choose emoji',
                  onPressed: enabled ? emoji : null,
                  icon: const Icon(Icons.emoji_emotions_outlined, size: 20)),
            ],
            Expanded(
                child: ConstrainedBox(
              constraints: BoxConstraints(
                  maxHeight: (constraints.maxHeight * .55)
                      .clamp(48.0, 116.0)
                      .toDouble()),
              child: TextField(
                controller: text,
                onChanged: typing,
                enabled: enabled,
                minLines: 1,
                maxLines: 4,
                maxLength: 4000,
                decoration: InputDecoration(
                  hintText: tr(context, 'Write a message'),
                  counterText: '',
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(
                      horizontal: EchoSpace.sm, vertical: 13),
                ),
              ),
            )),
            IconButton(
                tooltip: 'Record voice message',
                onPressed: enabled ? () => attempt(context, voice) : null,
                icon: const Icon(Icons.mic_none, size: 20)),
            IconButton.filled(
                tooltip: tr(context, 'Send message'),
                onPressed: enabled ? send : null,
                icon: const Icon(Icons.send, size: 20)),
          ],
        );
      }),
    );
  }
}

class PrivateImage extends StatefulWidget {
  const PrivateImage(
      {super.key, required this.api, required this.url, this.attachment});
  final SankofaApi api;
  final String url;
  final Json? attachment;
  @override
  State<PrivateImage> createState() => _ImageState();
}

class _ImageState extends State<PrivateImage> {
  late Future<Uint8List> bytes;
  Future<Uint8List> load() => widget.attachment == null
      ? widget.api.download(widget.url)
      : widget.api
          .downloadChatAttachment(widget.url, attachment: widget.attachment);
  @override
  void initState() {
    super.initState();
    bytes = load();
  }

  @override
  void didUpdateWidget(covariant PrivateImage old) {
    super.didUpdateWidget(old);
    if (old.url != widget.url) bytes = load();
  }

  @override
  Widget build(BuildContext c) => FutureBuilder<Uint8List>(
      future: bytes,
      builder: (c, s) => s.hasData
          ? Image.memory(s.data!,
              fit: BoxFit.contain,
              cacheWidth: 800,
              errorBuilder: (_, __, ___) => const Text('Image unavailable'))
          : s.hasError
              ? TextButton(
                  onPressed: () => setState(() => bytes = load()),
                  child: const Text('Image unavailable · Retry'))
              : const Center(child: CircularProgressIndicator()));
}

Future<void> shareBytes(
    BuildContext c, Uint8List bytes, String name, String mime) async {
  final box = c.findRenderObject() as RenderBox?;
  await Share.shareXFiles([XFile.fromData(bytes, name: name, mimeType: mime)],
      fileNameOverrides: [name],
      sharePositionOrigin:
          box == null ? null : box.localToGlobal(Offset.zero) & box.size);
}

class AttachmentPage extends StatefulWidget {
  const AttachmentPage(
      {super.key, required this.api, required this.attachment});
  final SankofaApi api;
  final Json attachment;
  @override
  State<AttachmentPage> createState() => _AttachmentState();
}

class _AttachmentState extends State<AttachmentPage> {
  bool busy = false, available = false;
  double? progress;
  String? downloadIssue;
  DownloadControl? transfer;
  String get url => widget.attachment['file_url'] as String;
  String get mime => widget.attachment['content_type'] as String;

  Future<Uint8List> retained() async {
    final bytes = await widget.api.downloadChatAttachment(url,
        attachment: widget.attachment, control: transfer, onProgress: (value) {
      if (mounted && busy) setState(() => progress = value);
    });
    if (mounted && widget.api.canOpenOffline) setState(() => available = true);
    return bytes;
  }

  Future<void> keep() async {
    if (busy) return;
    setState(() {
      busy = true;
      progress = null;
      downloadIssue = null;
      transfer = DownloadControl();
    });
    try {
      await retained();
    } catch (error) {
      if (mounted) setState(() => downloadIssue = '$error');
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          transfer = null;
        });
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Attachment',
      child: ListView(padding: const EdgeInsets.all(24), children: [
        Text('${widget.attachment['file_name']}',
            style: Theme.of(c).textTheme.titleLarge),
        Text(
            '${widget.attachment['content_type']} · ${((widget.attachment['file_size'] ?? 0) / 1024).ceil()} KB'),
        const SizedBox(height: 24),
        if (mime.startsWith('audio/'))
          VoicePlayback(
            load: retained,
            mime: mime,
            seconds: (widget.attachment['duration_seconds'] as num?)?.toInt(),
          ),
        if ('${widget.attachment['content_type']}'.startsWith('image/'))
          InkWell(
            onTap: () => go(
                c,
                Frame(
                    title: 'Picture',
                    child: ZoomPicture(
                        onZoom: (_) {},
                        child: PrivateImage(
                            api: widget.api,
                            url: url,
                            attachment: widget.attachment)))),
            child: PrivateImage(
                api: widget.api, url: url, attachment: widget.attachment),
          ),
        if (mime.startsWith('video/'))
          OutlinedButton.icon(
              icon: const Icon(Icons.play_circle_outline),
              label: const Text('Play video'),
              onPressed: () => go(c, ClipPage(load: retained))),
        if (widget.api.canOpenOffline) ...[
          if (busy && transfer != null) ...[
            LinearProgressIndicator(
                value: progress, semanticsLabel: 'Downloading attachment'),
            Text(progress == null
                ? 'Preparing download…'
                : 'Downloading ${(progress! * 100).round()}%'),
            TextButton(
                onPressed: transfer!.pause,
                child: const Text('Pause download')),
          ],
          if (available) const Text('Available offline'),
          if (downloadIssue != null)
            Note(downloadIssue!, tone: NoteTone.warning),
          if (!available && !busy)
            OutlinedButton.icon(
                onPressed: keep,
                icon: const Icon(Icons.download_outlined),
                label: Text(downloadIssue == null
                    ? 'Keep offline'
                    : 'Resume or retry download')),
          const SizedBox(height: EchoSpace.sm),
        ],
        FilledButton.icon(
            onPressed: busy ||
                    (widget.attachment['id'] as String? ?? '')
                        .startsWith('card:')
                ? null
                : () async {
                    setState(() => busy = true);
                    await attempt(c, () async {
                      final bytes = (widget.attachment['id'] as String? ?? '')
                              .startsWith('echo:')
                          ? await widget.api.download(url)
                          : await retained();
                      if (c.mounted)
                        await shareBytes(
                            c,
                            bytes,
                            '${widget.attachment['file_name']}',
                            '${widget.attachment['content_type']}');
                    });
                    if (mounted) setState(() => busy = false);
                  },
            icon: const Icon(Icons.ios_share),
            label: Text(busy ? 'Preparing…' : 'Save or open a copy'))
      ]));
}

class DownloadedAttachmentsPage extends StatefulWidget {
  const DownloadedAttachmentsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<DownloadedAttachmentsPage> createState() =>
      _DownloadedAttachmentsState();
}

class _DownloadedAttachmentsState extends State<DownloadedAttachmentsPage> {
  late var saved = load();
  String type = 'All media';
  String? conversation;
  bool largestFirst = false;

  Future<
      ({
        List<Json> files,
        int permanent,
        int temporary,
        int incomplete,
        int? free
      })> load() async {
    final api = widget.api;
    final files = await api.downloadedAttachments();
    final sizes = await api.offlineStorageSizes();
    final device = await EchoDeviceStatus.read();
    return (
      files: files,
      permanent: sizes.permanent,
      temporary: sizes.temporary,
      incomplete: sizes.incomplete,
      free: device.freeBytes
    );
  }

  void refresh() => setState(() => saved = load());

  String kind(Json item) {
    final id = item['id'] as String;
    final mime = '${item['content_type']}';
    if (id.startsWith('card:')) return 'Echo Cards';
    if (id.startsWith('group:') || item['media_kind'] == 'voice')
      return 'Voice notes';
    if (mime.startsWith('image/')) return 'Pictures';
    if (mime.startsWith('video/')) return 'Videos';
    if (mime.startsWith('audio/')) return 'Audio';
    return 'Documents';
  }

  String size(num bytes) => bytes < 1024
      ? '${bytes.toInt()} B'
      : bytes < 1048576
          ? '${(bytes / 1024).toStringAsFixed(1)} KB'
          : '${(bytes / 1048576).toStringAsFixed(1)} MB';

  Future<void> remove(Json item) async {
    if (!await confirm(context, 'Remove this offline file?',
            'The copy on this phone will be deleted.',
            action: 'Remove', destructive: true) ||
        !mounted) return;
    await attempt(context, () async {
      await widget.api.removeDownloadedMedia(item['id'] as String);
      if (mounted) refresh();
    });
  }

  Future<void> clear({required bool permanent}) async {
    if (permanent &&
        !await confirm(context, 'Clear all downloads?',
            'This removes the offline copies saved by this account on this phone.',
            action: 'Clear downloads', destructive: true)) return;
    if (!mounted) return;
    await attempt(context, () async {
      if (permanent) {
        await widget.api.clearDownloadedMedia();
      } else {
        await widget.api.clearMediaCache();
      }
      if (mounted) refresh();
    });
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Chat downloads',
        child: FutureBuilder(
          future: saved,
          builder: (c, snapshot) {
            if (snapshot.hasError) {
              return Center(
                  child: TextButton(
                      onPressed: refresh,
                      child: const Text('Retry loading downloads')));
            }
            final state = snapshot.data;
            if (state == null)
              return const Center(child: CircularProgressIndicator());
            final conversations = <String, String>{
              for (final item in state.files)
                if (item['conversation_id'] is String &&
                    item['conversation_title'] is String)
                  item['conversation_id'] as String:
                      item['conversation_title'] as String,
            };
            final filtered = state.files
                .where((item) =>
                    (type == 'All media' || kind(item) == type) &&
                    (conversation == null ||
                        item['conversation_id'] == conversation))
                .toList();
            if (largestFirst)
              filtered.sort((a, b) => ((b['file_size'] as num?) ?? 0)
                  .compareTo((a['file_size'] as num?) ?? 0));
            final duplicateCounts = <String, int>{};
            for (final item in state.files) {
              if (item['sha256'] case final String fingerprint) {
                duplicateCounts.update(fingerprint, (count) => count + 1,
                    ifAbsent: () => 1);
              }
            }
            return RefreshIndicator(
              onRefresh: () async {
                refresh();
                await saved;
              },
              child: ListView.builder(
                padding: const EdgeInsets.symmetric(
                    horizontal: EchoSpace.md, vertical: EchoSpace.sm),
                physics: const AlwaysScrollableScrollPhysics(),
                itemCount: filtered.length + 1,
                itemBuilder: (context, index) {
                  if (index == 0) {
                    return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('On this phone',
                              style: Theme.of(c).textTheme.titleMedium),
                          const SizedBox(height: EchoSpace.xs),
                          Text(
                              '${size(state.permanent)} downloads · ${size(state.temporary)} temporary · ${size(state.incomplete)} incomplete'),
                          if (state.free case final bytes?)
                            Text('${size(bytes)} free on this device'),
                          Wrap(spacing: EchoSpace.sm, children: [
                            TextButton(
                                onPressed: () => clear(permanent: false),
                                child: const Text('Clear temporary cache')),
                            TextButton(
                                onPressed: state.files.isEmpty
                                    ? null
                                    : () => clear(permanent: true),
                                child: const Text('Clear downloads')),
                          ]),
                          const Note(
                              'Downloads are kept in Echo. Clearing all app data or uninstalling Echo may remove them.'),
                          if (state.files.isNotEmpty) ...[
                            DropdownButtonFormField<String>(
                              value: type,
                              isExpanded: true,
                              decoration: const InputDecoration(
                                  labelText: 'Media type'),
                              items: [
                                for (final label in [
                                  'All media',
                                  'Pictures',
                                  'Videos',
                                  'Voice notes',
                                  'Audio',
                                  'Documents',
                                  'Echo Cards'
                                ])
                                  DropdownMenuItem(
                                      value: label, child: Text(label))
                              ],
                              onChanged: (label) =>
                                  setState(() => type = label!),
                            ),
                            if (conversations.isNotEmpty) ...[
                              const SizedBox(height: EchoSpace.sm),
                              DropdownButtonFormField<String>(
                                value: conversations.containsKey(conversation)
                                    ? conversation
                                    : '',
                                isExpanded: true,
                                decoration: const InputDecoration(
                                    labelText: 'Conversation'),
                                items: [
                                  const DropdownMenuItem(
                                      value: '',
                                      child: Text('All conversations')),
                                  for (final entry in conversations.entries)
                                    DropdownMenuItem(
                                        value: entry.key,
                                        child: Text(entry.value,
                                            overflow: TextOverflow.ellipsis))
                                ],
                                onChanged: (id) => setState(
                                    () => conversation = id == '' ? null : id),
                              ),
                            ],
                            FilterChip(
                                label: const Text('Largest first'),
                                selected: largestFirst,
                                onSelected: (value) =>
                                    setState(() => largestFirst = value)),
                          ],
                          if (filtered.isEmpty)
                            const Empty('No downloads yet',
                                'Open an attachment or save authorized media to keep it here.'),
                        ]);
                  }
                  final item = filtered[index - 1];
                  final status = switch (item['status']) {
                    'available' => 'Available offline',
                    'revoked' => 'File unavailable',
                    'paused' => 'Download paused',
                    'waiting' => 'Waiting for connection',
                    'failed' => 'Download failed',
                    _ => 'Incomplete · tap to retry',
                  };
                  return ListTile(
                    leading: Icon(switch (kind(item)) {
                      'Pictures' || 'Echo Cards' => Icons.image_outlined,
                      'Videos' => Icons.videocam_outlined,
                      'Voice notes' || 'Audio' => Icons.mic_none,
                      _ => Icons.attach_file,
                    }),
                    title: Text('${item['file_name']}',
                        maxLines: 2, overflow: TextOverflow.ellipsis),
                    subtitle: Text([
                      status,
                      if (item['file_size'] is num)
                        size(item['file_size'] as num),
                      if ((duplicateCounts[item['sha256']] ?? 0) > 1)
                        'Same bytes as another file',
                    ].join(' · ')),
                    trailing: IconButton(
                        tooltip: 'Remove offline file',
                        icon: const Icon(Icons.delete_outline),
                        onPressed: () => remove(item)),
                    onTap: item['status'] == 'revoked'
                        ? null
                        : () async {
                            await go(
                                c,
                                AttachmentPage(
                                    api: widget.api, attachment: item));
                            if (mounted) refresh();
                          },
                  );
                },
              ),
            );
          },
        ),
      );
}

class ForwardMessagePage extends StatefulWidget {
  const ForwardMessagePage(
      {super.key, required this.api, required this.message, this.sourceGroup});
  final SankofaApi api;
  final Json message;
  final String? sourceGroup;

  @override
  State<ForwardMessagePage> createState() => _ForwardMessageState();
}

class _ForwardMessageState extends State<ForwardMessagePage> {
  bool busy = false;
  final clientId = const Uuid().v4();
  bool get supportsGroup =>
      widget.sourceGroup != null ||
      const ['text', 'voice_note'].contains(widget.message['message_type']);

  Future<void> toPerson(Json person) async {
    final userId = person['user_id'];
    final source = widget.sourceGroup;
    final message = widget.message['id'];
    if (source != null) {
      await widget.api.request('groups/$source/messages/$message/forward/',
          method: 'POST', data: {'recipient_user_id': userId});
      return;
    }
    final result = obj(await widget.api
        .request('messaging/messages/$message/forward/', method: 'POST', data: {
      'recipient_user_ids': [userId]
    }));
    if (rows(result['forwarded']).isEmpty) {
      throw ApiException('This person cannot receive the message.');
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Forward message',
      child: PageList(
        api: widget.api,
        path: 'groups/',
        header: ListTile(
            leading: const Icon(Icons.person_outline),
            title: const Text('Send to a person'),
            onTap: busy
                ? null
                : () async {
                    final sent = await go<bool>(
                        c, PeoplePage(api: widget.api, select: toPerson));
                    if (sent == true && c.mounted) Navigator.pop(c, true);
                  }),
        empty: 'No groups to forward to',
        hint: 'Choose a person above to forward to a private chat.',
        tile: (g, _) => ListTile(
            leading: const Icon(Icons.groups_outlined),
            title: Text('${g['name']}'),
            enabled: !busy &&
                supportsGroup &&
                (g['admins_only_posting'] != true ||
                    ['admin', 'owner'].contains(g['role'])),
            onTap: () async {
              setState(() => busy = true);
              await attempt(c, () async {
                await widget.api.request('groups/${g['id']}/messages/forward/',
                    method: 'POST',
                    replayable: true,
                    data: {
                      'client_id': clientId,
                      'source_id': widget.message['id'],
                      'source_kind':
                          widget.sourceGroup == null ? 'direct' : 'group',
                      if (widget.sourceGroup != null)
                        'source_group': widget.sourceGroup
                    });
                if (c.mounted) Navigator.pop(c, true);
              });
              if (mounted) setState(() => busy = false);
            }),
      ));
}

class MessageSearchPage extends StatefulWidget {
  const MessageSearchPage(
      {super.key, required this.api, required this.conversation});
  final SankofaApi api;
  final String conversation;
  @override
  State<MessageSearchPage> createState() => _SearchState();
}

class _SearchState extends State<MessageSearchPage> {
  String query = '';
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Search this chat',
      child: Column(children: [
        Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
                decoration: const InputDecoration(
                    labelText: 'Search messages',
                    suffixIcon: Icon(Icons.search)),
                onSubmitted: (v) => setState(() => query = v.trim()))),
        Expanded(
            child: query.length < 2
                ? const Empty('Find a message',
                    'Enter at least two characters, then press search.')
                : PageList(
                    api: widget.api,
                    path:
                        'messaging/search/?q=${Uri.encodeQueryComponent(query)}&conversation_id=${widget.conversation}',
                    empty: 'No matches',
                    hint: 'Try another word.',
                    tile: (m, _) => Card(
                        child: ListTile(
                            title: Text('${m['body']}'),
                            subtitle: Text(dateLabel(m['created_at']))))))
      ]));
}
