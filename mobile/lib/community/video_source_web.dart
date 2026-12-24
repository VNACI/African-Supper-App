// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:html' as html;
import 'dart:typed_data';

import 'package:video_player/video_player.dart';

class VideoSource {
  VideoSource(this.controller, this.url);
  final VideoPlayerController controller;
  final String url;

  static VideoSource stream(Uri uri, Map<String, String> headers) =>
      throw UnsupportedError("Use authorized bytes on web.");

  static Future<VideoSource> fromBytes(Uint8List bytes) async {
    final url =
        html.Url.createObjectUrlFromBlob(html.Blob([bytes], 'video/mp4'));
    return VideoSource(VideoPlayerController.networkUrl(Uri.parse(url)), url);
  }

  Future<void> dispose() async {
    await controller.dispose();
    html.Url.revokeObjectUrl(url);
  }
}
