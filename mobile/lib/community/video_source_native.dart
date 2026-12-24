import 'dart:io';
import 'dart:typed_data';

import 'package:video_player/video_player.dart';

class VideoSource {
  VideoSource(this.controller, this.directory);
  final VideoPlayerController controller;
  final Directory? directory;

  static VideoSource stream(Uri uri, Map<String, String> headers) =>
      VideoSource(
          VideoPlayerController.networkUrl(uri, httpHeaders: headers), null);

  static Future<VideoSource> fromBytes(Uint8List bytes) async {
    final directory = await Directory.systemTemp.createTemp('sankofa-video-');
    try {
      final file = await File('${directory.path}/clip.mp4').writeAsBytes(bytes);
      return VideoSource(VideoPlayerController.file(file), directory);
    } catch (_) {
      await directory.delete(recursive: true);
      rethrow;
    }
  }

  Future<void> dispose() async {
    await controller.dispose();
    await directory?.delete(recursive: true);
  }
}
