import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_file_dialog/flutter_file_dialog.dart';

Future<bool> saveVideo(Uint8List bytes, String filename) =>
    saveMedia(bytes, filename, 'video/mp4');

Future<bool> saveMedia(Uint8List bytes, String filename, String mime) async {
  if (defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS) {
    return await FlutterFileDialog.saveFile(
          params: SaveFileDialogParams(data: bytes, fileName: filename),
        ) !=
        null;
  }
  final target = await getSaveLocation(suggestedName: filename);
  if (target == null) return false;
  await XFile.fromData(bytes, mimeType: mime, name: filename)
      .saveTo(target.path);
  return true;
}
