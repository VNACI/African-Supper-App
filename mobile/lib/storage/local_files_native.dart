import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

String _hash(String value) => sha256.convert(utf8.encode(value)).toString();

/// The operating system protects this directory from other apps.
class LocalFiles {
  LocalFiles(String scope,
      {Future<Directory> Function()? supportDirectory,
      Uint8List? protectionKey})
      : _scope = _hash(scope),
        _secret = protectionKey == null ? null : SecretKey(protectionKey),
        _supportDirectory = supportDirectory ?? getApplicationSupportDirectory;

  final String _scope;
  final SecretKey? _secret;
  static final _cipher = AesGcm.with256bits();
  final Future<Directory> Function() _supportDirectory;
  bool _closed = false;
  int _mediaVersion = 0;

  Future<Directory> _root() async {
    final support = await _supportDirectory();
    return Directory('${support.path}/sankofa-local/$_scope');
  }

  Future<File> _file(String category, String key) async =>
      File('${(await _root()).path}/$category/${_hash(key)}');

  String objectPath(String category, String key) => '$category/${_hash(key)}';

  List<int> _context(String category, String key) =>
      utf8.encode('echo-local:1:$_scope:$category:$key');

  Future<Uint8List?> read(String category, String key,
      {Duration? maxAge}) async {
    if (_closed) return null;
    try {
      final file = await _file(category, key);
      if (maxAge != null &&
          DateTime.now().difference(await file.lastModified()) > maxAge) {
        await file.delete();
        return null;
      }
      var bytes = await file.readAsBytes();
      if (_secret != null) {
        if (bytes.length < 29 || bytes.first != 1) return null;
        final sealed = SecretBox.fromConcatenation(
            Uint8List.sublistView(bytes, 1),
            nonceLength: 12,
            macLength: 16);
        bytes = Uint8List.fromList(await _cipher.decrypt(sealed,
            secretKey: _secret, aad: _context(category, key)));
      }
      return _closed ? null : bytes;
    } on FileSystemException {
      return null;
    } on SecretBoxAuthenticationError {
      return null;
    }
  }

  Future<void> write(String category, String key, Uint8List data) async {
    final version = _mediaVersion;
    bool allowed() =>
        !_closed && (category != 'media' || version == _mediaVersion);
    if (_secret != null && _closed)
      throw StateError('Offline storage is locked.');
    if (!allowed()) return;
    final file = await _file(category, key);
    if (!allowed()) return;
    final temporary = File('${file.path}.${const Uuid().v4()}.part');
    try {
      await file.parent.create(recursive: true);
      if (!allowed()) return;
      var bytes = data;
      if (_secret != null) {
        final sealed = (await _cipher.encrypt(data,
                secretKey: _secret, aad: _context(category, key)))
            .concatenation();
        bytes = Uint8List(1 + sealed.length)
          ..[0] = 1
          ..setRange(1, sealed.length + 1, sealed);
      }
      await temporary.writeAsBytes(bytes, flush: true);
      if (allowed()) {
        await temporary.rename(file.path);
      } else if (_secret != null) {
        throw StateError('Offline storage is locked.');
      }
    } finally {
      if (await temporary.exists()) await temporary.delete();
    }
  }

  Future<void> trimFeed({required int bytes, required Duration maxAge}) async {
    final dir = Directory('${(await _root()).path}/feed');
    if (!await dir.exists()) return;
    final entries = <(File, FileStat)>[];
    await for (final entry in dir.list(followLinks: false)) {
      if (entry is File && !entry.path.endsWith('.part'))
        entries.add((entry, await entry.stat()));
    }
    entries.sort((a, b) => b.$2.modified.compareTo(a.$2.modified));
    var total = 0;
    for (final (file, stat) in entries) {
      total += stat.size;
      if (total > bytes || DateTime.now().difference(stat.modified) > maxAge) {
        if (await file.exists()) await file.delete();
      }
    }
  }

  Future<bool> exists(String category, String key) async =>
      !_closed && await (await _file(category, key)).exists();

  Future<void> remove(String category, String key) async {
    final file = await _file(category, key);
    if (await file.exists()) await file.delete();
  }

  Future<void> clearMedia() async {
    _mediaVersion++;
    final dir = Directory('${(await _root()).path}/media');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<void> clearCategory(String category) async {
    final dir = Directory('${(await _root()).path}/$category');
    if (await dir.exists()) await dir.delete(recursive: true);
  }

  Future<DateTime?> modifiedAt(String category, String key) async {
    if (_closed) return null;
    try {
      return (await (await _file(category, key)).lastModified()).toUtc();
    } on FileSystemException {
      return null;
    }
  }

  Future<int> categoryBytes(String category) async {
    final dir = Directory('${(await _root()).path}/$category');
    if (!await dir.exists()) return 0;
    var size = 0;
    await for (final entry in dir.list(followLinks: false, recursive: true)) {
      if (entry is File) size += (await entry.stat()).size;
    }
    return size;
  }

  void lock() => _closed = true;

  Future<void> purge() async {
    _closed = true;
    final dir = await _root();
    if (await dir.exists()) await dir.delete(recursive: true);
  }
}
