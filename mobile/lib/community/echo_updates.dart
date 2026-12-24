import 'dart:async';
import 'dart:convert';

import 'package:web_socket_channel/web_socket_channel.dart';

import '../api.dart';

/// Subscribe only to Echoes loaded by this screen. The server rechecks visibility.
class EchoUpdates {
  EchoUpdates(this.api, this.onChanged) {
    api.addListener(_sessionChanged);
    _retry = Timer.periodic(const Duration(seconds: 20), (_) => _connect());
  }

  final SankofaApi api;
  final void Function(String) onChanged;
  WebSocketChannel? _socket;
  StreamSubscription<dynamic>? _events;
  Timer? _retry;
  Set<String> _ids = {};
  bool _ready = false;
  bool _closed = false;

  void watch(Iterable<Json> items) {
    final ids =
        items.map((item) => item['id']).whereType<String>().take(30).toSet();
    if (_ids.length == ids.length && _ids.containsAll(ids)) return;
    _ids = ids;
    if (_ready) {
      _sendSelection();
    } else {
      unawaited(_connect());
    }
  }

  void _sendSelection() {
    _socket?.sink.add(jsonEncode({'type': 'echo.watch', 'ids': _ids.toList()}));
  }

  void _sessionChanged() {
    if (!api.signedIn) {
      _disconnect();
    } else {
      unawaited(_connect());
    }
  }

  Future<void> _connect() async {
    if (_closed || _ids.isEmpty || !api.signedIn || _socket != null) return;
    final socket = api.openSocket('notifications');
    _socket = socket;
    void disconnect() {
      if (_socket == socket) _disconnect();
    }

    _events = socket.stream.listen((raw) {
      try {
        final event = obj(jsonDecode(raw as String));
        final id = event['id'];
        if (event['type'] == 'echo.changed' &&
            id is String &&
            _ids.contains(id)) {
          onChanged(id);
        }
      } on FormatException {
        // Ignore unexpected events from older servers.
      }
    }, onDone: disconnect, onError: (Object _) => disconnect());
    try {
      await socket.ready.timeout(const Duration(seconds: 8));
      if (identical(_socket, socket)) {
        _ready = true;
        _sendSelection();
      }
    } catch (_) {
      disconnect();
    }
  }

  void _disconnect() {
    final socket = _socket;
    _socket = null;
    _ready = false;
    unawaited(_events?.cancel());
    _events = null;
    socket?.sink.close();
  }

  void dispose() {
    _closed = true;
    api.removeListener(_sessionChanged);
    _retry?.cancel();
    _disconnect();
  }
}
