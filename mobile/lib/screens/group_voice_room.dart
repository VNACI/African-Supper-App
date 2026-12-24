import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import '../api.dart';
import '../ui.dart';

class GroupVoiceRoomsPage extends StatefulWidget {
  const GroupVoiceRoomsPage({
    super.key,
    required this.api,
    required this.group,
  });

  final SankofaApi api;
  final Json group;

  @override
  State<GroupVoiceRoomsPage> createState() => _GroupVoiceRoomsPageState();
}

class _GroupVoiceRoomsPageState extends State<GroupVoiceRoomsPage> {
  late Future<List<Json>> rooms = loadRooms();
  bool busy = false;

  String get groupPath => 'groups/${widget.group['id']}/';

  Future<List<Json>> loadRooms() async {
    final data = obj(await widget.api.request('${groupPath}voice-rooms/'));
    return (data['results'] as List? ?? []).map((value) => obj(value)).toList();
  }

  Future<void> createRoom() async {
    if (busy) return;
    final controller = TextEditingController();
    final title = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('Start a voice room'),
        content: TextField(
          controller: controller,
          autofocus: true,
          maxLength: 160,
          decoration: const InputDecoration(
            labelText: 'Room topic',
            hintText: 'e.g. Sunday planning',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () =>
                Navigator.pop(dialogContext, controller.text.trim()),
            child: const Text('Start room'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (title == null || title.trim().isEmpty || !mounted) return;
    setState(() => busy = true);
    try {
      final room = obj(await widget.api.request(
        '${groupPath}voice-rooms/',
        method: 'POST',
        data: {'title': title.trim(), 'max_participants': 4},
      ));
      if (!mounted) return;
      await enterRoom(room);
    } catch (error) {
      if (mounted) notice(context, error);
    } finally {
      if (mounted)
        setState(() {
          busy = false;
          rooms = loadRooms();
        });
    }
  }

  Future<void> enterRoom(Json room) async {
    if (busy && room['id'] == null) return;
    final joined = obj(await widget.api.request(
      '${groupPath}voice-rooms/${room['id']}/join/',
      method: 'POST',
    ));
    if (!mounted) return;
    await go<void>(
      context,
      GroupVoiceRoomCallPage(
        api: widget.api,
        group: widget.group,
        room: room,
        participantIds: (joined['participant_ids'] as List? ?? [])
            .map((value) => '$value')
            .toList(),
      ),
    );
    if (mounted) setState(() => rooms = loadRooms());
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Group voice rooms',
        child: FutureBuilder<List<Json>>(
          future: rooms,
          builder: (context, snapshot) {
            if (snapshot.connectionState == ConnectionState.waiting) {
              return const Center(child: CircularProgressIndicator());
            }
            if (snapshot.hasError) {
              return Center(
                child: TextButton(
                  onPressed: () => setState(() => rooms = loadRooms()),
                  child: const Text('Could not load voice rooms. Retry'),
                ),
              );
            }
            final active = snapshot.data ?? const <Json>[];
            return RefreshIndicator(
              onRefresh: () async => setState(() => rooms = loadRooms()),
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  const Text(
                    'Talk live with members of this group. Rooms support up to four people in this first peer-to-peer release.',
                  ),
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: busy ? null : createRoom,
                    icon: const Icon(Icons.mic),
                    label: const Text('Start a voice room'),
                  ),
                  const SizedBox(height: 12),
                  if (active.isEmpty)
                    const Padding(
                      padding: EdgeInsets.all(24),
                      child: Text(
                          'No active voice rooms. Start one when your group is ready.'),
                    ),
                  ...active.map((room) => Card(
                        child: ListTile(
                          leading:
                              const CircleAvatar(child: Icon(Icons.graphic_eq)),
                          title: Text('${room['title'] ?? 'Group voice room'}'),
                          subtitle: Text(
                            '${room['participant_count'] ?? 0} of ${room['max_participants'] ?? 4} members',
                          ),
                          trailing:
                              const Icon(Icons.arrow_forward_ios, size: 16),
                          onTap: busy ? null : () => enterRoom(room),
                        ),
                      )),
                ],
              ),
            );
          },
        ),
      );
}

class GroupVoiceRoomCallPage extends StatefulWidget {
  const GroupVoiceRoomCallPage({
    super.key,
    required this.api,
    required this.group,
    required this.room,
    required this.participantIds,
  });

  final SankofaApi api;
  final Json group;
  final Json room;
  final List<String> participantIds;

  @override
  State<GroupVoiceRoomCallPage> createState() => _GroupVoiceRoomCallPageState();
}

class _GroupVoiceRoomCallPageState extends State<GroupVoiceRoomCallPage> {
  WebSocketChannel? socket;
  StreamSubscription<dynamic>? socketSubscription;
  MediaStream? localStream;
  final peers = <String, RTCPeerConnection>{};
  final pendingCandidates = <String, List<RTCIceCandidate>>{};
  final participants = <String>{};
  bool muted = false, connecting = true, leaving = false;
  String? failure;

  String get roomId => '${widget.room['id']}';
  String get groupPath => 'groups/${widget.group['id']}/';
  String get myId => widget.api.userId;

  Map<String, dynamic> get iceConfiguration {
    final servers = <Map<String, dynamic>>[
      {'urls': 'stun:stun.l.google.com:19302'},
    ];
    const turnUrl = String.fromEnvironment('ECHO_TURN_URL');
    const turnUser = String.fromEnvironment('ECHO_TURN_USERNAME');
    const turnCredential = String.fromEnvironment('ECHO_TURN_CREDENTIAL');
    if (turnUrl.isNotEmpty &&
        turnUser.isNotEmpty &&
        turnCredential.isNotEmpty) {
      servers.add({
        'urls': turnUrl,
        'username': turnUser,
        'credential': turnCredential,
      });
    }
    return {'iceServers': servers, 'sdpSemantics': 'unified-plan'};
  }

  @override
  void initState() {
    super.initState();
    participants.addAll(widget.participantIds.where((id) => id != myId));
    unawaited(connect());
  }

  void send(Map<String, dynamic> value) {
    try {
      socket?.sink.add(jsonEncode(value));
    } catch (_) {
      // Connection state is surfaced separately; do not report a false send.
    }
  }

  Future<void> connect() async {
    try {
      localStream = await navigator.mediaDevices.getUserMedia({
        'audio': true,
        'video': false,
      });
      if (!mounted) return;
      socket = widget.api.openSocket('messaging');
      socketSubscription = socket!.stream.listen(
        (event) {
          try {
            final decoded = jsonDecode('$event');
            if (decoded is Map) unawaited(handleEvent(obj(decoded)));
          } catch (_) {
            // Ignore malformed frames; the server validates every signal.
          }
        },
        onError: (_) => setStateIfMounted(
            () => failure = 'Voice connection lost. Rejoin the room.'),
        onDone: () =>
            setStateIfMounted(() => failure = 'Voice connection closed.'),
      );
      send({'action': 'join_group_voice_room', 'room_id': roomId});
      await Future<void>.delayed(const Duration(milliseconds: 250));
      for (final peerId in participants.toList()) {
        if (myId.compareTo(peerId) < 0) await createOffer(peerId);
      }
      if (mounted) setState(() => connecting = false);
    } catch (error) {
      if (mounted)
        setState(() {
          failure = 'Could not access the microphone or connect to the room.';
          connecting = false;
        });
      await leaveServer();
      if (mounted) notice(context, error);
    }
  }

  void sendSignal(
      String targetId, String signalType, Map<String, dynamic> signal) {
    send({
      'action': 'group_voice_signal',
      'room_id': roomId,
      'target_user_id': targetId,
      'signal_type': signalType,
      'signal': signal,
    });
  }

  void setStateIfMounted(VoidCallback callback) {
    if (mounted) setState(callback);
  }

  Future<RTCPeerConnection> peerFor(String userId) async {
    final existing = peers[userId];
    if (existing != null) return existing;
    final peer = await createPeerConnection(iceConfiguration);
    peers[userId] = peer;
    for (final track in localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      await peer.addTrack(track, localStream!);
    }
    peer.onIceCandidate = (candidate) {
      if (candidate.candidate != null && candidate.candidate!.isNotEmpty) {
        sendSignal(userId, 'ice_candidate', candidate.toMap());
      }
    };
    peer.onConnectionState = (state) {
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        setStateIfMounted(() => failure =
            'A member could not be reached. Check the network or TURN connection.');
      }
    };
    return peer;
  }

  Future<void> createOffer(String userId) async {
    final peer = await peerFor(userId);
    final offer = await peer
        .createOffer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': 0});
    await peer.setLocalDescription(offer);
    sendSignal(userId, 'offer', {'sdp': offer.sdp, 'type': offer.type});
  }

  Future<void> handleEvent(Json event) async {
    final type = event['type'];
    final payload = obj(event['payload']);
    if (payload['room_id'] != roomId) return;
    if (type == 'group.voice.participant') {
      final userId = '${payload['user_id'] ?? ''}';
      if (userId.isEmpty || userId == myId) return;
      if (payload['state'] == 'left') {
        participants.remove(userId);
        final peer = peers.remove(userId);
        await peer?.close();
      } else if (payload['state'] == 'joined') {
        participants.add(userId);
        if (myId.compareTo(userId) < 0) await createOffer(userId);
      }
      if (mounted) setState(() {});
      return;
    }
    if (type != 'group.voice.signal') return;
    final senderId = '${payload['sender_id'] ?? ''}';
    if (senderId.isEmpty ||
        senderId == myId ||
        payload['target_user_id'] != myId) return;
    final signal = obj(payload['signal']);
    final peer = await peerFor(senderId);
    switch (payload['signal_type']) {
      case 'offer':
        await peer.setRemoteDescription(RTCSessionDescription(
          signal['sdp'] as String?,
          signal['type'] as String?,
        ));
        await flushCandidates(senderId, peer);
        final answer = await peer
            .createAnswer({'offerToReceiveAudio': 1, 'offerToReceiveVideo': 0});
        await peer.setLocalDescription(answer);
        sendSignal(
            senderId, 'answer', {'sdp': answer.sdp, 'type': answer.type});
        break;
      case 'answer':
        await peer.setRemoteDescription(RTCSessionDescription(
          signal['sdp'] as String?,
          signal['type'] as String?,
        ));
        await flushCandidates(senderId, peer);
        break;
      case 'ice_candidate':
        final candidate = RTCIceCandidate(
          signal['candidate'] as String?,
          signal['sdpMid'] as String?,
          (signal['sdpMLineIndex'] as num?)?.toInt(),
        );
        if (await peer.getRemoteDescription() == null) {
          pendingCandidates.putIfAbsent(senderId, () => []).add(candidate);
        } else {
          await peer.addCandidate(candidate);
        }
        break;
    }
  }

  Future<void> flushCandidates(String userId, RTCPeerConnection peer) async {
    for (final candidate
        in pendingCandidates.remove(userId) ?? const <RTCIceCandidate>[]) {
      await peer.addCandidate(candidate);
    }
  }

  Future<void> toggleMute() async {
    muted = !muted;
    for (final track in localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
    if (mounted) setState(() {});
  }

  Future<void> leaveServer() async {
    send({'action': 'leave_group_voice_room', 'room_id': roomId});
    try {
      await widget.api.request(
        '${groupPath}voice-rooms/$roomId/leave/',
        method: 'POST',
      );
    } catch (_) {
      // The socket disconnect also marks the participant as left.
    }
  }

  Future<void> leave() async {
    if (leaving) return;
    setState(() => leaving = true);
    await leaveServer();
    if (mounted) Navigator.of(context).pop();
  }

  @override
  void dispose() {
    unawaited(leaveServer());
    unawaited(socketSubscription?.cancel());
    unawaited(socket?.sink.close());
    for (final peer in peers.values) {
      unawaited(peer.close());
    }
    unawaited(localStream?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: '${widget.room['title'] ?? 'Group voice room'}',
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const Spacer(),
              CircleAvatar(
                radius: 52,
                child: Icon(Icons.graphic_eq,
                    size: 52, color: Theme.of(context).colorScheme.primary),
              ),
              const SizedBox(height: 20),
              Text(
                '${participants.length + 1} people in this room',
                textAlign: TextAlign.center,
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 8),
              Text(
                connecting
                    ? 'Connecting microphone and room…'
                    : failure ?? 'You are connected. Speak naturally.',
                textAlign: TextAlign.center,
              ),
              if (failure != null) ...[
                const SizedBox(height: 10),
                const Text(
                  'Some networks require a TURN relay. The room supports a TURN server configured by the app operator.',
                  textAlign: TextAlign.center,
                ),
              ],
              const Spacer(),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: connecting ? null : toggleMute,
                    icon: Icon(muted ? Icons.mic_off : Icons.mic),
                    label: Text(muted ? 'Unmute' : 'Mute'),
                  ),
                  FilledButton.icon(
                    style: FilledButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.error),
                    onPressed: leaving ? null : leave,
                    icon: const Icon(Icons.call_end),
                    label: const Text('Leave room'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
}
