import 'dart:async';
import 'dart:convert';
import 'connection_route.dart';
import 'dart:math';
import 'session_store.dart';
import 'socket_transport.dart';
import 'echo_brand.g.dart';
import 'storage/local_files.dart';
import 'storage/offline_media.dart';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:echo_device/echo_device.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

typedef Json = Map<String, dynamic>;
Json obj(dynamic value) => value is Map ? Map<String, dynamic>.from(value) : {};
List<Json> rows(dynamic value) =>
    (value is List ? value : obj(value)['results'] ?? [])
        .map<Json>((v) => obj(v))
        .toList();

class ApiException implements Exception {
  ApiException(this.message, [this.status]);
  final String message;
  final int? status;
  bool get isConnectionIssue =>
      this is ApiConnectionException ||
      SankofaApi.transientStatus.contains(status);
  @override
  String toString() => message;
}

class ApiConnectionException extends ApiException {
  ApiConnectionException(super.message);
}

class _UploadRequest extends http.MultipartRequest {
  _UploadRequest(Uri uri, this.progress) : super('POST', uri);
  final ValueChanged<double?>? progress;

  @override
  http.ByteStream finalize() {
    final length = contentLength;
    final chunks = super.finalize();
    if (progress == null || kIsWeb || length <= 0) return chunks;
    var transferred = 0;
    var reported = 0.0;
    return http.ByteStream(chunks.map((chunk) {
      transferred += chunk.length;
      final value = (transferred / length).clamp(0.0, 1.0).toDouble();
      if (value - reported >= .025 || value == 1) {
        reported = value;
        progress!(value);
      }
      return chunk;
    }));
  }
}

/// Access tokens stay in memory. Saved credentials use the secure session store.
class SankofaApi extends ChangeNotifier {
  bool dataSaver = false;
  bool autoplay = true;
  SankofaApi(
      {String? baseUrl,
      http.Client? client,
      SessionStore? sessionStore,
      LocalFiles Function(String, Uint8List?)? localFiles,
      this.enableOffline = false})
      : baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL'),
        _client = client ?? http.Client(),
        _store = sessionStore ?? MemorySessionStore(),
        _files = localFiles ??
            ((scope, key) => LocalFiles(scope, protectionKey: key));
  final String baseUrl;
  final http.Client _client;
  late final _route = EchoConnectionRoute(_client,
      preferWebsite:
          kIsWeb && Uri.base.host == EchoConnectionRoute.website.host);
  bool get _production => resolve('') == EchoConnectionRoute.direct;
  final bool enableOffline;
  final LocalFiles Function(String, Uint8List?) _files;
  LocalFiles? _local;
  String? _offlineKey, _offlineAccount;
  Future<OfflineMedia>? _offlineMedia;
  Future<void> _draftWrites = Future.value();
  Future<void>? _restoring;
  final _downloads = <String, Future<Uint8List>>{};
  bool _clearingDownloads = false;
  DateTime? _lastDownloadCheck;
  Future<void> _feedWrites = Future.value();
  static const feedMaxAge = Duration(hours: 24);
  final inboxChanges = StreamController<void>.broadcast();
  bool get canOpenOffline => _offlineKey != null && _offlineAccount == userId;
  String get _snapshotKey => '$_storageKey.offline';

  String _accountKey(String id) => 'echo.offline.v2.${resolve("")}.$id';

  void _useOffline(Json snapshot) {
    final account = snapshot['id'] as String;
    final key = snapshot['key'] as String;
    if (_offlineAccount != account || _offlineKey != key) {
      _local?.lock();
      _offlineMedia = null;
      _local = _files('$_storageKey.$key', null);
    }
    _offlineAccount = account;
    _offlineKey = key;
  }

  Future<void> _saveOfflineIdentity() async {
    if (!enableOffline || kIsWeb || !signedIn) return;
    final generation = _sessionGeneration;
    final account = userId;
    final recoveryKey = '${_accountKey(account)}.legacy';
    final operation = _storageQueue.then((_) async {
      final key = _offlineAccount == account ? _offlineKey : null;
      final recovered = key ?? await _store.read(recoveryKey);
      if (generation != _sessionGeneration) return;
      final snapshot = {
        'key': recovered ?? const Uuid().v4(),
        'id': account,
        'device_id': deviceId,
      };
      await _store.write(_snapshotKey, jsonEncode(snapshot));
      await _store.write(recoveryKey, snapshot['key']!);
      if (generation != _sessionGeneration) return;
      _useOffline(snapshot);
      notifyListeners();
    });
    _storageQueue = operation.catchError((Object _) {});
    try {
      await operation;
    } catch (_) {
      // Secure storage failures do not interrupt a valid online sign-in.
    }
  }

  Future<OfflineMedia>? _mediaStore() {
    final local = _local;
    final account = _offlineAccount;
    if (local == null || account == null || account != userId || kIsWeb)
      return null;
    if (_offlineMedia case final current?) return current;
    final generation = _sessionGeneration;
    final keyName = '${_accountKey(account)}.key';
    final next = _storageQueue.then((_) async {
      if (generation != _sessionGeneration)
        throw ApiException('Your session ended.');
      final existing = await _store.read(keyName);
      final Uint8List key;
      if (existing == null) {
        final random = Random.secure();
        key = Uint8List.fromList(List.generate(32, (_) => random.nextInt(256)));
        await _store.write(keyName, base64Encode(key));
      } else {
        key = base64Decode(existing);
        if (key.length != 32)
          throw ApiException('Offline storage is unavailable.');
      }
      if (generation != _sessionGeneration)
        throw ApiException('Your session ended.');
      return OfflineMedia(
          _files(_accountKey(account), key), local, account, resolve);
    });
    _storageQueue =
        next.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    _offlineMedia = next;
    unawaited(next.then<void>((_) {}, onError: (Object _, StackTrace __) {
      if (identical(_offlineMedia, next)) _offlineMedia = null;
    }));
    return next;
  }

  String deviceId = const Uuid().v4();
  final SessionStore _store;
  Future<void> _storageQueue = Future.value();
  bool _profileSetupPending = false;
  bool get profileSetupPending => _profileSetupPending;

  Future<void> finishProfileSetup() async {
    final generation = _sessionGeneration;
    _profileSetupPending = false;
    try {
      await _saveSession();
    } catch (_) {
      if (generation == _sessionGeneration) _profileSetupPending = true;
      rethrow;
    }
    if (generation == _sessionGeneration) notifyListeners();
  }

  String get _storageKey => 'sankofa.session.v1.${resolve("")}';

  Future<void> _saveSession() {
    final value = _refresh == null
        ? null
        : jsonEncode({
            "refresh": _refresh,
            "device_id": deviceId,
            if (_profileSetupPending) "profile_setup_pending": true,
            if (_refreshRequestId != null)
              "refresh_request_id": _refreshRequestId,
          });
    final operation = _storageQueue.then((_) => value == null
        ? _store.delete(_storageKey)
        : _store.write(_storageKey, value));
    _storageQueue = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> restoreSession() =>
      _restoring ??= _restoreSession().whenComplete(() {
        _restoring = null;
      });

  Future<void> _restoreSession() async {
    if (signedIn) return;
    final generation = _sessionGeneration;
    final saved = await _store.read(_storageKey);
    if (generation != _sessionGeneration || saved == null) return;
    try {
      final data = obj(jsonDecode(saved));
      if (data["refresh"] is! String ||
          (data["refresh"] as String).isEmpty ||
          data["device_id"] is! String ||
          (data["device_id"] as String).isEmpty) {
        throw const FormatException();
      }
      _profileSetupPending = data["profile_setup_pending"] == true;
      _refresh = data["refresh"];
      deviceId = data["device_id"];
      _refreshRequestId = data["refresh_request_id"] is String
          ? data["refresh_request_id"]
          : null;
      if (enableOffline) {
        try {
          final snapshot =
              obj(jsonDecode(await _store.read(_snapshotKey) ?? '{}'));
          if (generation != _sessionGeneration) return;
          if (snapshot['device_id'] == deviceId &&
              snapshot['id'] is String &&
              snapshot['key'] is String) {
            _useOffline(snapshot);
            me = {'id': snapshot['id']};
            notifyListeners();
          }
        } catch (_) {
          // Older installations and unavailable storage still use online restore.
        }
      }
    } on FormatException {
      await clear(preserveOffline: true);
      return;
    }
    try {
      final snapshot = await _rotate(includeUser: true);
      final profile = snapshot ?? obj(await request("auth/me/"));
      if (generation != _sessionGeneration) return;
      if (canOpenOffline && profile['id'] != userId) {
        await clear(preserveOffline: true);
        return;
      }
      me = profile;
      notifyListeners();
      await _saveOfflineIdentity();
    } on ApiException catch (e) {
      if (generation != _sessionGeneration) return;
      _access = null;
      if ([400, 401, 403].contains(e.status)) {
        await clear(preserveOffline: true);
        return;
      }
      rethrow; // Keep the saved credential when offline or the server is asleep.
    }
  }

  String? _access, _refresh, _refreshRequestId;
  Future<Json?>? _refreshing;
  int _sessionGeneration = 0;
  final conversationDrafts = <String, Json>{};
  Json me = {};
  List<Json> countries = [];
  bool get signedIn => _access != null && me.isNotEmpty;
  bool get hasPendingSession => !signedIn && _refresh != null;
  String get userId => '${me['id'] ?? ''}';
  Json get device => {
        'device_id': deviceId,
        'device_name': EchoBrand.name,
        'platform': kIsWeb
            ? 'web'
            : defaultTargetPlatform == TargetPlatform.iOS
                ? 'ios'
                : 'android'
      };
  Uri resolve(String path) {
    final base = Uri.tryParse(baseUrl.endsWith('/') ? baseUrl : '$baseUrl/');
    final local = base != null &&
        kDebugMode &&
        ['localhost', '127.0.0.1', '10.0.2.2'].contains(base.host);
    if (base == null ||
        base.host.isEmpty ||
        base.userInfo.isNotEmpty ||
        (base.scheme != 'https' && !(local && base.scheme == 'http')))
      throw ApiException(
          'A secure server URL must be configured for this build.');
    final uri = base.resolve(path);
    if (uri.origin != base.origin ||
        !uri.path.startsWith(base.path) ||
        uri.userInfo.isNotEmpty)
      throw ApiException('Unsafe resource address returned by the server.');
    return uri;
  }

  String errorText(dynamic data) {
    if (data is Map && data['errors'] is Map) return errorText(data['errors']);
    if (data is Map)
      return data.entries
          .where((e) => e.key != 'code')
          .map((e) => ['detail', 'non_field_errors'].contains(e.key)
              ? errorText(e.value)
              : '${e.key.toString().replaceAll('_', ' ')}: ${errorText(e.value)}')
          .join('\n');
    if (data is List) return data.map(errorText).join(' ');
    return data?.toString() ?? 'Request could not be completed.';
  }

  // A sleeping API can take over a minute to accept the first account request.
  static const _accountResponseTimeout = Duration(seconds: 90);
  static const transientStatus = {502, 503, 504};

  Future<http.Response> _transmit(
    http.BaseRequest Function() build,
    http.BaseRequest initially,
    Duration timeout, {
    required bool allowRetry,
    required bool Function() stillCurrent,
    ValueChanged<double?>? receiveProgress,
  }) async {
    Future<http.Response> deliver(
        http.BaseRequest request, Duration deadline) async {
      final response = await _client.send(request).timeout(deadline);
      if (receiveProgress == null || kIsWeb || response.statusCode != 200) {
        return http.Response.fromStream(response).timeout(deadline);
      }
      final length = response.contentLength;
      var transferred = 0;
      var reported = 0.0;
      final stream = response.stream.map((chunk) {
        transferred += chunk.length;
        if (stillCurrent() && length != null && length > 0) {
          final value = (transferred / length).clamp(0.0, 1.0).toDouble();
          if (value - reported >= .025 || value == 1) {
            reported = value;
            receiveProgress(value);
          }
        }
        return chunk;
      });
      return http.Response.fromStream(http.StreamedResponse(
        stream,
        response.statusCode,
        headers: response.headers,
        request: response.request,
        contentLength: length,
      )).timeout(deadline);
    }

    http.Response? first;
    try {
      first = await deliver(initially, timeout);
      if (!allowRetry || !transientStatus.contains(first.statusCode))
        return first;
    } on TimeoutException {
      if (!allowRetry) rethrow;
    } on http.ClientException {
      if (!allowRetry) rethrow;
    }
    final delaySeconds = int.tryParse(first?.headers['retry-after'] ?? '') ?? 1;
    await Future<void>.delayed(
        Duration(seconds: delaySeconds.clamp(1, 4).toInt()));
    if (!stillCurrent())
      throw ApiException('Your session changed. Please sign in again.');
    return deliver(build(), const Duration(seconds: 65));
  }

  Future<http.Response> _send(String path, http.BaseRequest Function(Uri) make,
      {bool auth = true,
      bool retry = true,
      bool replayable = false,
      bool? retryTransport,
      Duration requestTimeout = const Duration(seconds: 45),
      ValueChanged<double?>? receiveProgress}) async {
    if (auth && _access == null && canOpenOffline) {
      throw ApiConnectionException(
          'Reconnecting. Downloaded items are available on this phone.');
    }
    final generation = _sessionGeneration;
    final sentAccess = _access;
    final canonical = resolve(path);
    final accountRequest = canonical.path.startsWith('/api/v1/auth/');
    if (_production && accountRequest) {
      try {
        await _route.select();
      } on TimeoutException {
        throw ApiConnectionException(
            'Echo’s server could not be reached. Please try again.');
      }
      if (generation != _sessionGeneration)
        throw ApiException('Your session changed.');
    }
    final uri = _route.transport(canonical);
    var expired = false;
    http.BaseRequest build() {
      final request = make(uri)..followRedirects = false;
      request.headers['Accept'] = 'application/json';
      if (auth && sentAccess != null)
        request.headers['Authorization'] = 'Bearer $sentAccess';
      return request;
    }

    final request = build();
    try {
      final sending = _transmit(
        build,
        request,
        requestTimeout,
        allowRetry: retryTransport ??
            (replayable ||
                (retry && const {'GET', 'HEAD'}.contains(request.method))),
        stillCurrent: () => !expired && generation == _sessionGeneration,
        receiveProgress: receiveProgress,
      );
      final response = accountRequest
          ? await sending.timeout(requestTimeout, onTimeout: () {
              expired = true;
              throw TimeoutException('Account request timed out');
            })
          : await sending;
      if (transientStatus.contains(response.statusCode)) _route.failed(uri);
      if (auth && generation != _sessionGeneration) {
        throw ApiException("Your session changed. Please sign in again.");
      }
      if (response.statusCode == 401 && auth && retry && _refresh != null) {
        if (sentAccess != _access) {
          return _send(path, make,
              auth: auth,
              retry: false,
              requestTimeout: requestTimeout,
              receiveProgress: receiveProgress);
        }
        _refreshing ??= _rotate();
        try {
          await _refreshing;
        } finally {
          _refreshing = null;
        }
        if (generation != _sessionGeneration)
          throw ApiException("Your session ended.");
        return _send(path, make,
            auth: auth,
            retry: false,
            requestTimeout: requestTimeout,
            receiveProgress: receiveProgress);
      }
      if (response.statusCode == 401 && auth)
        await clear(preserveOffline: true);
      if (response.statusCode >= 300) {
        dynamic data;
        try {
          data = jsonDecode(utf8.decode(response.bodyBytes));
        } catch (_) {}
        throw ApiException(
            data == null
                ? '${EchoBrand.name} is temporarily unavailable. Try again shortly.'
                : errorText(data),
            response.statusCode);
      }
      return response;
    } on ApiException {
      rethrow;
    } on TimeoutException {
      _route.failed(uri);
      throw ApiConnectionException(
          '${EchoBrand.name} took too long to respond. Try again in a moment.');
    } on http.ClientException {
      _route.failed(uri);
      throw ApiConnectionException(
          '${EchoBrand.name} could not be reached. Try again in a moment.');
    } catch (_) {
      throw ApiException(
          'Could not complete the request. Try again in a moment.');
    }
  }

  Future<dynamic> request(String path,
      {String method = 'GET',
      Json? data,
      bool auth = true,
      bool retry = true,
      bool replayable = false,
      Duration responseTimeout = const Duration(seconds: 45)}) async {
    final response = await _send(path, (uri) {
      final r = http.Request(method, uri);
      r.headers['Content-Type'] = 'application/json';
      if (data != null) r.body = jsonEncode(data);
      return r;
    },
        auth: auth,
        retry: retry,
        replayable: replayable,
        requestTimeout: responseTimeout);
    if (response.body.isEmpty) return null;
    try {
      return jsonDecode(utf8.decode(response.bodyBytes));
    } catch (_) {
      throw ApiException('Unexpected server response.');
    }
  }

  Json? _sessionUser(dynamic response) {
    final user = obj(obj(response)['user']);
    return user['id'] is String && user['capabilities'] is Map ? user : null;
  }

  void _readTokens(Json data) {
    final access = data['access'];
    final refresh = data['refresh'];
    if (access is! String ||
        access.isEmpty ||
        refresh is! String ||
        refresh.isEmpty) {
      throw ApiConnectionException(
          'The server response was incomplete. Please try again.');
    }
    _access = access;
    _refresh = refresh;
    _refreshRequestId = null;
  }

  Future<Json?> _rotate({bool includeUser = false}) async {
    final generation = _sessionGeneration;
    try {
      _refreshRequestId ??= const Uuid().v4();
      await _saveSession();
      if (generation != _sessionGeneration)
        throw ApiException("Your session ended.");
      final data = obj(await request('auth/token/refresh/',
          method: 'POST',
          data: {
            'refresh': _refresh,
            'request_id': _refreshRequestId,
            if (includeUser) 'include_user': true,
          },
          auth: false,
          retry: false,
          replayable: true,
          responseTimeout: _accountResponseTimeout));
      if (generation != _sessionGeneration)
        throw ApiException("Your session ended.");
      _readTokens(data);
      await _saveSession();
      return _sessionUser(data);
    } on ApiException catch (e) {
      if (generation == _sessionGeneration &&
          [400, 401, 403].contains(e.status))
        await clear(preserveOffline: true);
      rethrow;
    }
  }

  Future<void> warmUp() async {
    try {
      if (_production) {
        await _route.select();
        return;
      }
      await request('health/',
          method: 'HEAD',
          auth: false,
          retry: false,
          responseTimeout: const Duration(seconds: 25));
    } catch (_) {
      // Warming the server is optional and must not block or change the form.
    }
  }

  Future<void> authenticate(String path, Json fields,
      {bool newAccount = false}) async {
    final started = _sessionGeneration;
    final register = newAccount && fields['request_id'] is String;
    final data = obj(await request(path,
        method: 'POST',
        data: {...fields, ...device},
        auth: false,
        replayable: register,
        responseTimeout: _accountResponseTimeout));
    if (started != _sessionGeneration)
      throw ApiException('Your session ended.');
    final profileFromResponse = _sessionUser(data);
    final keepIdentity = canOpenOffline && profileFromResponse?['id'] == userId;
    final generation = ++_sessionGeneration;
    conversationDrafts.clear();
    _downloads.clear();
    _lastDownloadCheck = null;
    _profileSetupPending = newAccount;
    try {
      if (!keepIdentity && enableOffline && !kIsWeb) {
        _local?.lock();
        unawaited(_offlineMedia
            ?.then<void>((value) => value.files.lock())
            .catchError((Object _) {}));
        _offlineMedia = null;
        _local = null;
        _offlineKey = null;
        _offlineAccount = null;
        me = {};
        // Do not pair a new session with the previous account's device snapshot
        // if the app stops before the account refresh below can finish.
        final invalidated =
            _storageQueue.then((_) => _store.delete(_snapshotKey));
        _storageQueue = invalidated.catchError((Object _) {});
        await invalidated;
        if (generation != _sessionGeneration)
          throw ApiException('Your session ended.');
      }
      _readTokens(data);
      await _saveSession();
    } catch (_) {
      if (generation == _sessionGeneration) await clear(preserveOffline: true);
      rethrow;
    }
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    // The new server includes the authorized account snapshot with its tokens.
    // Older servers only need the profile call after the credentials are saved.
    final profile = profileFromResponse ?? obj(await request('auth/me/'));
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    if (profile['id'] is! String) {
      throw ApiConnectionException(
          'The account details are taking longer to load. Please try again.');
    }
    me = profile;
    notifyListeners();
    await _saveOfflineIdentity();
  }

  Future<void> logout() async {
    try {
      if (_refresh != null)
        await request('auth/logout/',
            method: 'POST', data: {'refresh': _refresh}, retry: false);
    } finally {
      await clear();
    }
  }

  Future<void> clear({bool preserveOffline = false}) {
    _sessionGeneration++;
    conversationDrafts.clear();
    final local = _local;
    final account = _offlineAccount;
    final legacyScope = _offlineKey;
    final media = _offlineMedia;
    _local = null;
    _offlineKey = null;
    _offlineAccount = null;
    _offlineMedia = null;
    local?.lock();
    _downloads.clear();
    _lastDownloadCheck = null;
    _access = null;
    _refresh = null;
    _refreshRequestId = null;
    _profileSetupPending = false;
    me = {};
    countries = [];
    final deleted = _saveSession();
    final cleared = enableOffline
        ? _storageQueue.then((_) async {
            if (preserveOffline && account != null && legacyScope != null) {
              // Keep the old files recoverable after this account signs in again.
              await _store
                  .write('${_accountKey(account)}.legacy', legacyScope)
                  .catchError((Object _) {});
            }
            await _store.delete(_snapshotKey);
            if (media != null) {
              try {
                final active = await media;
                active.files.lock();
              } catch (_) {}
            }
            if (account != null && !preserveOffline) {
              await _store.delete('${_accountKey(account)}.key');
              await _store.delete('${_accountKey(account)}.legacy');
              await Future.wait([
                if (local != null) local.purge().catchError((Object _) {}),
                _files(_accountKey(account), null)
                    .purge()
                    .catchError((Object _) {}),
              ]);
            }
          })
        : deleted;
    _storageQueue = cleared.catchError((Object _) {});
    notifyListeners();
    return Future.wait<void>([deleted, cleared]).then<void>((_) {});
  }

  Future<List<Json>> allCountries() async {
    if (countries.isNotEmpty) return countries;
    final generation = _sessionGeneration;
    const index = 'countries';
    final store = await _mediaStore();
    String? next = 'countries/';
    final found = <Json>[];
    try {
      while (next != null) {
        final page = await request(next);
        found.addAll(rows(page));
        next = obj(page)['next'];
      }
      if (generation != _sessionGeneration)
        throw ApiException('Your session ended.');
      try {
        await store?.legacy
            .write('feed', index, utf8.encode(jsonEncode(found)));
      } catch (_) {}
      return countries = found;
    } on ApiException catch (error) {
      if (generation != _sessionGeneration || !error.isConnectionIssue) rethrow;
      final saved = await store?.legacy
          .read('feed', index, maxAge: const Duration(days: 7));
      if (saved == null) rethrow;
      return countries = rows(jsonDecode(utf8.decode(saved)));
    }
  }

  Future<Json> listingDraft(String scope) async {
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    final raw = await store?.files.read('listing-drafts', scope);
    if (raw == null || generation != _sessionGeneration) return {};
    return obj(jsonDecode(utf8.decode(raw)));
  }

  Future<void> saveListingDraft(String scope, Json data) =>
      _writeDraft((store) => store.files
          .write('listing-drafts', scope, utf8.encode(jsonEncode(data))));

  Future<void> removeListingDraft(String scope) =>
      _writeDraft((store) => store.files.remove('listing-drafts', scope));

  String currency(dynamic id) {
    for (final c in countries) {
      final cur = obj(c['default_currency']);
      if (cur['id'] == id) return '${cur['code']}';
    }
    return 'Currency unavailable';
  }

  Future<dynamic> upload(String path, Uint8List bytes, String name, String mime,
      {String field = 'file',
      Json fields = const {},
      Uint8List? videoCover,
      ValueChanged<double?>? onProgress,
      Duration responseTimeout = const Duration(seconds: 30)}) async {
    final response = await _send(
        path,
        (uri) => _UploadRequest(uri, onProgress)
          ..fields.addAll(fields.map((k, v) => MapEntry(k, '$v')))
          ..files.add(http.MultipartFile.fromBytes(field, bytes,
              filename: name, contentType: MediaType.parse(mime)))
          ..files.addAll([
            if (videoCover != null)
              http.MultipartFile.fromBytes('cover', videoCover,
                  filename: 'cover.jpg',
                  contentType: MediaType('image', 'jpeg')),
          ]),
        requestTimeout: responseTimeout);
    return jsonDecode(utf8.decode(response.bodyBytes));
  }

  Future<Uri> messagingSocket() async => socketAddress('messaging');

  WebSocketChannel openSocket(String service) =>
      connectEchoSocket(_socketEndpoint(service), _access!,
          allowHeader: obj(me['features'])['socket_auth_header'] == true);

  Uri socketAddress(String service) =>
      _socketEndpoint(service).replace(queryParameters: {'token': _access!});

  Uri _socketEndpoint(String service) {
    if (!signedIn)
      throw ApiConnectionException('Connecting to ${EchoBrand.name}.');

    // Browser WebSocket auth can use a URL token, so sockets stay on the original host.
    final base = resolve('');
    return base.replace(
        scheme: base.scheme == 'https' ? 'wss' : 'ws',
        path: '/ws/$service/',
        query: '',
        fragment: '');
  }

  String _birthdayGiftKey(String intent) =>
      '$_storageKey.birthday-gift.$userId.$intent';

  /// Persist the request ID before charging. A lost reply can be retried after reopening.
  Future<String> birthdayGiftRequestId(String intent) {
    if (!signedIn) throw ApiConnectionException('Sign in to use your wallet.');
    final generation = _sessionGeneration;
    final storageKey = _birthdayGiftKey(intent);
    final next = _storageQueue.then((_) async {
      final saved = await _store.read(storageKey);
      final id = saved ?? const Uuid().v4();
      if (saved == null) await _store.write(storageKey, id);
      if (generation != _sessionGeneration)
        throw ApiConnectionException('Your session has changed.');
      return id;
    });
    _storageQueue = next.then<void>((_) {}, onError: (Object _) {});
    return next;
  }

  Future<void> clearBirthdayGiftRequest(String intent, String id) async {
    final storageKey = _birthdayGiftKey(intent);
    final next = _storageQueue.then((_) async {
      if (await _store.read(storageKey) == id) await _store.delete(storageKey);
    });
    _storageQueue = next.catchError((Object _) {});
    await _storageQueue;
  }

  Future<Uint8List> download(String path,
          {Duration timeout = const Duration(seconds: 45),
          ValueChanged<double?>? onProgress}) async =>
      (await _send(path, (uri) => http.Request('GET', uri),
              requestTimeout: timeout, receiveProgress: onProgress))
          .bodyBytes;

  /// Only public Echo media is eligible for temporary offline access.
  /// Downloadable copies always use [download] and a fresh authorization check.
  Future<Uint8List?> savedCommunityMedia(String path) async {
    final local = canOpenOffline ? _local : null;
    final result = await local
        ?.read('feed', resolve(path).toString(), maxAge: feedMaxAge)
        .catchError((Object _) => null);
    return identical(local, _local) ? result : null;
  }

  ({Uri uri, Map<String, String> headers}) playbackAddress(String path) {
    if (!signedIn)
      throw ApiConnectionException('Reconnect to play this video.');
    return (
      uri: _route.transport(resolve(path)),
      headers: {'Authorization': 'Bearer $_access'}
    );
  }

  Future<Uint8List> communityMedia(String path, {required bool public}) async {
    final local = canOpenOffline ? _local : null;
    if (local == null || !public) return download(path);
    final key = resolve(path).toString();
    final cached = await local
        .read('feed', key, maxAge: feedMaxAge)
        .catchError((Object _) => null);
    if (!identical(_local, local)) throw ApiException('Your session ended.');
    if (cached != null) return cached;
    final data = await download(path);
    if (!identical(_local, local)) throw ApiException('Your session ended.');
    _feedWrites = _feedWrites.then((_) async {
      if (!identical(_local, local)) return;
      await local.write('feed', key, data);
      await local.trimFeed(bytes: 64 * 1024 * 1024, maxAge: feedMaxAge);
    }).catchError((Object _) {});
    return data;
  }

  Future<Uint8List?> localList(String path, {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return null;
    final local = _local;
    try {
      final data = await local?.read(
          publicOnly ? 'feed' : 'history', resolve(path).toString(),
          maxAge: publicOnly ? feedMaxAge : null);
      return identical(local, _local) ? data : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> saveLocalList(String path, dynamic data,
      {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return;
    final local = _local;
    try {
      await local?.write(publicOnly ? 'feed' : 'history',
          resolve(path).toString(), utf8.encode(jsonEncode(data)));
    } catch (_) {
      // Full or unavailable phone storage does not interrupt chat sync.
    }
  }

  Future<void> removeLocalList(String path, {bool publicOnly = false}) async {
    if (!canOpenOffline || !enableOffline) return;
    try {
      await _local?.remove(
          publicOnly ? 'feed' : 'history', resolve(path).toString());
    } catch (_) {}
  }

  bool get canSaveEchoDrafts => canOpenOffline && !kIsWeb;

  Future<List<Json>> _draftIndex(OfflineMedia store) async {
    final raw = await store.files.read('drafts', 'index');
    final previous = await store.legacy.read('drafts', 'index');
    final current = raw == null ? <Json>[] : rows(jsonDecode(utf8.decode(raw)));
    final old =
        previous == null ? <Json>[] : rows(jsonDecode(utf8.decode(previous)));
    final known = current.map((entry) => entry['id']).toSet();
    return [...current, ...old.where((entry) => !known.contains(entry['id']))];
  }

  Future<List<Json>> echoDrafts() async {
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    final entries = store == null ? <Json>[] : await _draftIndex(store);
    return generation != _sessionGeneration
        ? []
        : entries.where((entry) => entry['status'] != 'deleted').toList();
  }

  Future<Json> readEchoDraft(String id) async {
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    if (store == null) throw ApiException('Echo draft unavailable.');
    final bytes = await store.files.read('drafts', id) ??
        await store.legacy.read('drafts', id);
    if (bytes == null || generation != _sessionGeneration)
      throw ApiException('Echo draft unavailable.');
    final draft = obj(jsonDecode(utf8.decode(bytes)));
    final restored = <Json>[];
    for (final item in rows(draft['attachments'])) {
      final asset = item['asset'];
      if (asset is! String) {
        restored.add(item);
        continue;
      }
      final data = await store.files.read('draft-attachments', '$id.$asset');
      if (data == null)
        throw ApiException('A draft attachment is unavailable.');
      final cover = item['cover'];
      final coverBytes = cover is String
          ? await store.files.read('draft-attachments', '$id.$cover')
          : null;
      if (cover != null && coverBytes == null)
        throw ApiException('The draft video cover is unavailable.');
      restored.add({
        ...item,
        'bytes': data,
        'trim': {
          ...obj(item['trim']),
          if (coverBytes != null) 'cover_bytes': coverBytes
        }
      });
    }
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    return {...draft, 'attachments': restored};
  }

  Future<void> _writeDraft(Future<void> Function(OfflineMedia) work) {
    final generation = _sessionGeneration;
    final store = _mediaStore();
    final operation = _draftWrites.then((_) async {
      final active = await store;
      if (active == null || generation != _sessionGeneration)
        throw ApiException('Draft storage is unavailable.');
      await work(active);
    });
    _draftWrites = operation.catchError((Object _) {});
    return operation;
  }

  Set<String> _draftAssets(Json draft) => {
        for (final item in rows(draft['attachments'])) ...[
          if (item['asset'] is String) item['asset'] as String,
          if (item['cover'] is String) item['cover'] as String,
        ],
      };

  Future<void> saveEchoDraft(String id, Json draft,
          {Map<String, Uint8List> data = const {}}) =>
      _writeDraft((store) async {
        final entries = await _draftIndex(store);
        if (entries.where((item) => item['status'] != 'deleted').length >= 10 &&
            !entries.any(
                (item) => item['id'] == id && item['status'] != 'deleted')) {
          throw ApiException(
              'You can keep up to ten Echo drafts on this device.');
        }
        final previous = await store.files.read('drafts', id);
        final obsolete = previous == null
            ? <String>{}
            : _draftAssets(obj(jsonDecode(utf8.decode(previous))))
                .difference(_draftAssets(draft));
        for (final entry in data.entries) {
          final key = '$id.${entry.key}';
          if (!await store.files.exists('draft-attachments', key)) {
            await store.files.write('draft-attachments', key, entry.value);
          }
        }
        await store.files
            .write('drafts', id, utf8.encode(jsonEncode({...draft, 'id': id})));
        entries.removeWhere((item) => item['id'] == id);
        await store.files.write(
            'drafts',
            'index',
            utf8.encode(jsonEncode([
              {
                'id': id,
                'body': draft['body'],
                'status': draft['status'],
                'updated_at': DateTime.now().toUtc().toIso8601String()
              },
              ...entries,
            ])));
        await store.legacy.remove('drafts', id);
        for (final asset in obsolete) {
          await store.files.remove('draft-attachments', '$id.$asset');
        }
      });

  Future<void> deleteEchoDraft(String id) => _writeDraft((store) async {
        final entries = await _draftIndex(store);
        final stored = await store.files.read('drafts', id);
        final assets = stored == null
            ? <String>{}
            : _draftAssets(obj(jsonDecode(utf8.decode(stored))));
        await store.legacy.remove('drafts', id);
        final legacyIndex = await store.legacy.read('drafts', 'index');
        if (legacyIndex != null) {
          final legacy = rows(jsonDecode(utf8.decode(legacyIndex)))
              .where((entry) => entry['id'] != id)
              .toList();
          await store.legacy
              .write('drafts', 'index', utf8.encode(jsonEncode(legacy)));
        }
        await store.files.write(
            'drafts',
            'index',
            utf8.encode(jsonEncode(
                entries.where((entry) => entry['id'] != id).toList())));
        await store.files.remove('drafts', id);
        for (final asset in assets) {
          await store.files.remove('draft-attachments', '$id.$asset');
        }
      });

  Future<Uint8List> downloadChatAttachment(String path,
      {Json? attachment,
      ValueChanged<double?>? onProgress,
      DownloadControl? control}) {
    if (attachment == null) return download(path, onProgress: onProgress);
    return _retainDownload(path, attachment, onProgress, control);
  }

  Future<Uint8List> keepEchoMedia(String path, Json record,
          {ValueChanged<double?>? onProgress, DownloadControl? control}) =>
      _retainDownload(path, record, onProgress, control);

  Future<void> keepEchoCard(String path, Json record, Uint8List bytes) async {
    if (!signedIn)
      throw ApiConnectionException('Reconnect to save the Echo Card.');
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    final item = store?.describe(path, record);
    if (store == null || item == null)
      throw ApiException('Offline storage is unavailable.');
    _checkDownload(generation, null);
    final id = item['id'] as String;
    await _downloads.putIfAbsent(id, () async {
      try {
        // The Card source endpoint enforces the creator's current sharing choice.
        await request(path);
        await store.migrate();
        _checkDownload(generation, null);
        await store.put(item, bytes);
        _checkDownload(generation, null);
        return bytes;
      } finally {
        if (generation == _sessionGeneration) _downloads.remove(id);
      }
    });
  }

  Future<Uint8List> _retainDownload(String path, Json attachment,
      ValueChanged<double?>? onProgress, DownloadControl? control) async {
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    _checkDownload(generation, control);
    final record = store?.describe(path, attachment);
    if (store == null || record == null) {
      if (canOpenOffline && !signedIn)
        throw ApiConnectionException('This file is not available offline.');
      return download(path, onProgress: onProgress);
    }
    final id = record['id'] as String;
    return _downloads.putIfAbsent(id, () async {
      try {
        return await _openOrDownload(
            store, record, path, generation, onProgress, control);
      } finally {
        if (generation == _sessionGeneration) _downloads.remove(id);
      }
    });
  }

  void _checkDownload(int generation, DownloadControl? control) {
    if (generation != _sessionGeneration)
      throw ApiException('Your session ended.');
    if (_clearingDownloads)
      throw ApiException('Wait for downloads to finish clearing.');
    if (control?.paused == true) throw const DownloadPaused();
  }

  Future<Uint8List> _openOrDownload(
      OfflineMedia store,
      Json record,
      String legacyPath,
      int generation,
      ValueChanged<double?>? progress,
      DownloadControl? control) async {
    final id = record['id'] as String;
    final path = record['file_url'] as String;
    var saved = await store.entry(id);
    // Recover an old payload when the index write was interrupted and a
    // previously loaded message can still establish the attachment's identity.
    if (saved == null && id.startsWith('chat:')) {
      final bytes =
          await store.legacy.read('media', resolve(legacyPath).toString());
      if (bytes != null &&
          bytes.isNotEmpty &&
          bytes.length == record['original_size'] &&
          bytes.length <= OfflineMedia.maxBytes) {
        final stamp = await store.legacy
            .modifiedAt('media', resolve(legacyPath).toString());
        if (stamp != null) {
          _checkDownload(generation, control);
          await store.put(record, bytes, authorizedAt: stamp);
          saved = await store.entry(id);
        }
      }
    }
    _checkDownload(generation, control);
    if (saved?['status'] == 'revoked' && !signedIn)
      throw ApiException('This file is no longer available.', 404);
    final cached = saved == null ? null : await store.read(saved);
    final device = await EchoDeviceStatus.read();
    final online = signedIn && device.connection != EchoConnection.offline;
    http.Response? head;
    if (online) {
      try {
        head = await _send(path, (uri) => http.Request('HEAD', uri),
            requestTimeout: const Duration(seconds: 8), retryTransport: false);
      } on ApiException catch (error) {
        if (error.status == 403 || error.status == 404 || error.status == 410) {
          await store.remove(id, revoked: true);
          rethrow;
        }
        if (!error.isConnectionIssue && error.status != 405) rethrow;
        if (error.isConnectionIssue &&
            saved != null &&
            cached != null &&
            store.validLease(saved)) {
          _checkDownload(generation, control);
          await store.accessed(id, online: false);
          _checkDownload(generation, control);
          return cached;
        }
        // A slow HEAD must not prevent a manual request for the file. The GET
        // still checks authorization. Automatic downloads need a known size.
        if (error.isConnectionIssue && record['auto_limit'] != null) rethrow;
      }
    }
    if (saved != null &&
        cached != null &&
        (head != null || (store.validLease(saved) && !online))) {
      final receivedSize = int.tryParse(head?.headers['content-length'] ?? '');
      final receivedVersion = head?.headers['etag'];
      final matchesVersion = receivedVersion == null ||
          saved['etag'] == null ||
          receivedVersion == saved['etag'];
      if ((id.startsWith('card:') ||
              receivedSize == null ||
              receivedSize == 0 ||
              receivedSize == cached.length) &&
          matchesVersion) {
        _checkDownload(generation, control);
        await store.accessed(id, online: head != null);
        _checkDownload(generation, control);
        return cached;
      }
    }
    _checkDownload(generation, control);
    if (!online) {
      throw ApiConnectionException(cached == null
          ? 'Waiting for connection. This file is not available offline yet.'
          : 'Reconnect to check access to this file.');
    }
    if (id.startsWith('card:'))
      throw ApiException('This saved Echo Card is unavailable.');
    final length = int.tryParse(head?.headers['content-length'] ?? '');
    final etag = head?.headers['etag'];
    final automaticLimit = record['auto_limit'] as int?;
    if (automaticLimit != null &&
        (length == null || length <= 0 || length > automaticLimit)) {
      throw ApiException('This file exceeds the automatic download limit.');
    }
    if (length != null && length > OfflineMedia.maxBytes)
      throw ApiException('This file is too large to save in Echo.');
    if (device.freeBytes case final available?) {
      if (available <
          (length ?? (record['original_size'] as num?)?.toInt() ?? 0) * 2 +
              8 * 1024 * 1024)
        throw ApiException('Insufficient storage. Free some space and retry.');
    }
    try {
      await store.mark(record, 'incomplete');
      final bytes = length != null &&
              length > OfflineMedia.partSize &&
              etag != null &&
              head?.headers['accept-ranges'] == 'bytes'
          ? await _downloadParts(
              store, id, path, length, etag, generation, progress, control,
              autoNetwork: record['network'] as String?)
          : await download(path, onProgress: progress);
      _checkDownload(generation, control);
      if (length != null && length > 0 && bytes.length != length) {
        throw ApiException('The download was incomplete. Tap to retry.');
      }
      await store.put({...record, 'etag': etag}, bytes);
      await store.clearPartial(id);
      _checkDownload(generation, control);
      return bytes;
    } on ApiException catch (error) {
      if ([403, 404, 410].contains(error.status)) {
        await store.remove(id, revoked: true);
      } else {
        await store.mark(
            record, error.isConnectionIssue ? 'waiting' : 'failed');
      }
      rethrow;
    } on DownloadPaused {
      await store.mark(record, 'paused');
      rethrow;
    } catch (_) {
      await store.mark(record, 'failed');
      throw ApiException(
          'Could not save the file. Check available storage and retry.');
    }
  }

  Future<Uint8List> _downloadParts(
      OfflineMedia store,
      String id,
      String path,
      int total,
      String etag,
      int generation,
      ValueChanged<double?>? progress,
      DownloadControl? control,
      {String? autoNetwork}) async {
    final existing = await store.partial(id);
    var offset = existing?['next'] as int? ?? 0;
    if (existing?['etag'] != etag ||
        existing?['total'] != total ||
        offset < 0 ||
        offset > total ||
        (offset != total && offset % OfflineMedia.partSize != 0)) {
      await store.clearPartial(id);
      offset = 0;
    }
    for (var start = 0; start < offset; start += OfflineMedia.partSize) {
      if ((await store.readPart(id, start))?.length !=
          min(OfflineMedia.partSize, total - start)) {
        await store.clearPartial(id);
        offset = 0;
        break;
      }
    }
    progress?.call(offset / total);
    while (offset < total) {
      _checkDownload(generation, control);
      if (autoNetwork != null) {
        final connection = await EchoDeviceStatus.read();
        if (dataSaver ||
            connection.restricted ||
            connection.connection.name != autoNetwork) {
          throw ApiConnectionException(
              'Waiting for the selected download connection.');
        }
      }
      final end = min(offset + OfflineMedia.partSize, total) - 1;
      final response = await _send(
          path,
          (uri) => http.Request('GET', uri)
            ..headers['Range'] = 'bytes=$offset-$end'
            ..headers['If-Range'] = etag);
      if (response.statusCode == 200) {
        if (response.bodyBytes.length != total) {
          await store.clearPartial(id);
          throw ApiException('This file changed. Try downloading it again.');
        }
        return response.bodyBytes;
      }
      if (response.statusCode != 206 ||
          response.headers['content-range'] != 'bytes $offset-$end/$total' ||
          response.headers['etag'] != etag ||
          response.bodyBytes.length != end - offset + 1) {
        throw ApiException('The downloaded part was incomplete. Tap to retry.');
      }
      await store.savePart(id, offset, response.bodyBytes,
          total: total, etag: etag);
      offset = end + 1;
      progress?.call(offset / total);
    }
    final bytes = BytesBuilder(copy: false);
    for (var start = 0; start < total; start += OfflineMedia.partSize) {
      final part = await store.readPart(id, start);
      if (part == null ||
          part.length != min(OfflineMedia.partSize, total - start))
        throw ApiException('A saved part was unavailable. Tap to retry.');
      bytes.add(part);
    }
    return bytes.takeBytes();
  }

  Future<List<Json>> downloadedAttachments() async {
    final generation = _sessionGeneration;
    final store = await _mediaStore();
    final items = await store?.items() ?? [];
    if (generation != _sessionGeneration) return [];
    return items;
  }

  Future<void> recheckSavedMedia() async {
    if (!signedIn || !canOpenOffline || dataSaver) return;
    final generation = _sessionGeneration;
    final now = DateTime.now().toUtc();
    final lastCheck = _lastDownloadCheck;
    if (lastCheck != null && now.difference(lastCheck).inHours < 1) return;
    _lastDownloadCheck = now;
    try {
      final device = await EchoDeviceStatus.read();
      if (device.connection != EchoConnection.wifi || device.restricted) return;
      _checkDownload(generation, null);
      final store = await _mediaStore();
      if (store == null) return;
      final entries = (await store.items()).where((item) {
        final checked = DateTime.tryParse('${item['authorized_at']}');
        return item['status'] == 'available' &&
            !_downloads.containsKey(item['id']) &&
            (checked == null || now.difference(checked).inDays >= 1);
      });
      for (final entry in entries.take(4)) {
        _checkDownload(generation, null);
        final id = entry['id'] as String;
        try {
          final head = await _send(
              entry['file_url'] as String, (uri) => http.Request('HEAD', uri),
              requestTimeout: const Duration(seconds: 8),
              retryTransport: false);
          _checkDownload(generation, null);
          final etag = head.headers['etag'];
          if (etag == null || entry['etag'] == null || entry['etag'] == etag) {
            await store.accessed(id, online: true, opened: false);
          } else {
            await store.remove(id, revoked: true);
          }
        } on ApiException catch (error) {
          _checkDownload(generation, null);
          if (![403, 404, 410].contains(error.status)) return;
          await store.remove(id, revoked: true);
        }
      }
    } catch (_) {
      // Foreground revalidation is opportunistic. Opening a file still checks it.
    }
  }

  Future<Uint8List> openDownloadedMedia(Json item,
          {ValueChanged<double?>? onProgress, DownloadControl? control}) =>
      _retainDownload(
          item['file_url'] as String,
          {...item}
            ..remove('auto_limit')
            ..remove('network'),
          onProgress,
          control);

  Future<Json> autoDownloadSettings() async {
    final store = await _mediaStore();
    final bytes = await store?.files.read('media-settings', 'auto');
    return bytes == null ? {} : obj(jsonDecode(utf8.decode(bytes)));
  }

  Future<void> setAutoDownloadSettings(Json values) async {
    final store = await _mediaStore();
    if (store == null) throw ApiException('Offline storage is unavailable.');
    await store.files
        .write('media-settings', 'auto', utf8.encode(jsonEncode(values)));
  }

  bool _autoDownloading = false;
  Future<void> autoDownloadChat(List<Json> messages, String conversation,
      Set<String> attempted, bool Function() active) async {
    if (!canOpenOffline ||
        !signedIn ||
        dataSaver ||
        _autoDownloading ||
        !active()) return;
    _autoDownloading = true;
    try {
      final settings = await autoDownloadSettings();
      if (settings.isEmpty) return;
      final device = await EchoDeviceStatus.read();
      if (device.restricted ||
          !['wifi', 'mobile', 'roaming'].contains(device.connection.name))
        return;
      final choice = obj(settings[device.connection.name]);
      final kinds =
          (choice['kinds'] as List?)?.whereType<String>().toSet() ?? {};
      final limit = (choice['limit'] as int? ?? 1).clamp(1, 24) * 1024 * 1024;
      if (kinds.isEmpty) return;
      final store = await _mediaStore();
      if (store == null) return;
      var remaining = 2;
      for (final message in messages.reversed.take(12)) {
        if (!active() || !signedIn || dataSaver || remaining == 0) return;
        if (message['is_deleted'] == true) continue;
        final attachment = obj(message['attachment']);
        final url = attachment['file_url'];
        if (url is! String) continue;
        final mime = '${attachment['content_type']}';
        final kind = message['message_type'] == 'voice_note'
            ? 'voice'
            : mime.split('/').first;
        final type = const {'image', 'video', 'audio', 'voice'}.contains(kind)
            ? kind
            : 'document';
        final size = attachment['file_size'] as num? ??
            (kind == 'voice' ? 2 * 1024 * 1024 : null);
        final item = store.describe(url, attachment);
        if (size == null ||
            size > limit ||
            !kinds.contains(type) ||
            item == null) continue;
        final id = item['id'] as String;
        if (!attempted.add(id) || await store.entry(id) != null) continue;
        final connection = await EchoDeviceStatus.read();
        if (!active() ||
            connection.restricted ||
            connection.connection != device.connection) return;
        remaining--;
        try {
          await downloadChatAttachment(url, attachment: {
            ...attachment,
            'conversation_id': conversation,
            'auto_limit': limit,
            'network': device.connection.name,
            'media_kind': type
          });
        } catch (_) {
          // Manual retry is available in Chat downloads.
        }
      }
    } finally {
      _autoDownloading = false;
    }
  }

  Future<void> removeDownloadedMedia(String id) async {
    final store = await _mediaStore();
    if (_downloads.containsKey(id))
      throw ApiException('Pause this download before removing it.');
    await store?.remove(id);
    notifyListeners();
  }

  Future<void> clearMediaCache() async {
    final store = await _mediaStore();
    await _feedWrites;
    await store?.clearTemporary();
    notifyListeners();
  }

  Future<({int permanent, int temporary, int incomplete})>
      offlineStorageSizes() async {
    final store = await _mediaStore();
    return (
      permanent: await store?.permanentBytes() ?? 0,
      temporary: await store?.temporaryBytes() ?? 0,
      incomplete: await store?.partialBytes() ?? 0
    );
  }

  Future<void> clearDownloadedMedia() async {
    if (_downloads.isNotEmpty || _clearingDownloads)
      throw ApiException('Wait for active downloads before clearing them.');
    _clearingDownloads = true;
    try {
      final store = await _mediaStore();
      await store?.clearDownloads();
    } finally {
      _clearingDownloads = false;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    inboxChanges.close();
    _client.close();
    super.dispose();
  }
}
