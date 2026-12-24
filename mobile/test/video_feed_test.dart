import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/community/video_feed.dart';

void main() {
  testWidgets('swipe up and down to navigate videos in feed order',
      (tester) async {
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((_) async => http.Response('', 403)),
    );
    Json video(String id, String title) => {
          'id': id,
          'body': title,
          'media': [
            {'kind': 'video', 'path': 'media/$id/'},
          ],
        };

    await tester.pumpWidget(MaterialApp(
      home: VideoFeedPage(
        api: api,
        posts: [
          video('first', 'First clip'),
          {'id': 'photo', 'body': 'Photo post'},
          video('second', 'Second clip'),
        ],
        startId: 'first',
      ),
    ));
    await tester.pumpAndSettle();
    expect(find.text('First clip'), findsOneWidget);

    await tester.fling(find.byType(PageView), const Offset(0, -320), 1200);
    await tester.pumpAndSettle();
    expect(find.text('Second clip'), findsOneWidget);
    expect(find.text('Photo post'), findsNothing);

    await tester.fling(find.byType(PageView), const Offset(0, 320), 1200);
    await tester.pumpAndSettle();
    expect(find.text('First clip'), findsOneWidget);

    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });

  testWidgets(
      'actions target the active video and follow and download honor permissions',
      (tester) async {
    var liked = false;
    var followed = false;
    var downloadAttempts = 0;
    String? selectedAction;
    final api = SankofaApi(
      baseUrl: 'https://sankofa.test/api/v1/',
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/follow/creator/')) {
          if (request.method == 'POST') followed = true;
          return http.Response(
              jsonEncode({'can_follow': true, 'following': followed}), 200);
        }
        if (path.endsWith('/posts/clip/like/')) {
          liked = request.method == 'POST';
          return http.Response(jsonEncode({'count': liked ? 1 : 0}), 200);
        }
        if (path.endsWith('/posts/clip/')) {
          return http.Response(jsonEncode({'comment_count': 1}), 200);
        }
        if (path.endsWith('/download/')) {
          downloadAttempts++;
          return http.Response('{}', 404);
        }
        if (path.endsWith('/follow/private-creator/')) {
          return http.Response(
              jsonEncode({'can_follow': false, 'following': false}), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    await tester.pumpWidget(MaterialApp(
        home: VideoFeedPage(
      api: api,
      startId: 'clip',
      posts: [
        {
          'id': 'clip',
          'author': 'creator',
          'audience': 'public',
          'creator': {'display_name': 'Video creator'},
          'media': [
            {
              'kind': 'video',
              'path': 'media/clip/',
              'download_path': 'media/clip/download/'
            },
          ],
        },
        {
          'id': 'locked',
          'author': 'private-creator',
          'audience': 'private',
          'creator': {'display_name': 'Private creator'},
          'media': [
            {'kind': 'video', 'path': 'media/locked/'},
          ],
        },
      ],
      onComments: (_, post) async {
        selectedAction = 'comment:${post['id']}';
      },
      onShare: (_, post) async {
        selectedAction = 'share:${post['id']}';
      },
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Like'));
    await tester.pumpAndSettle();
    expect(liked, true);
    expect(find.byTooltip('Unlike'), findsOneWidget);
    await tester.tap(find.byTooltip('Comments'));
    await tester.pumpAndSettle();
    expect(selectedAction, 'comment:clip');
    await tester.tap(find.byTooltip('Share video'));
    await tester.pumpAndSettle();
    expect(selectedAction, 'share:clip');
    await tester.tap(find.text('Follow'));
    await tester.pumpAndSettle();
    expect(followed, true);
    expect(find.text('Unfollow'), findsOneWidget);
    await tester.tap(find.byTooltip('Download video'));
    await tester.pumpAndSettle();
    expect(downloadAttempts, 1);
    expect(find.byTooltip('Download video'), findsNothing);

    await tester.tap(find.byTooltip('Next video'));
    await tester.pumpAndSettle();
    expect(find.text('Private creator'), findsOneWidget);
    expect(find.text('Follow'), findsNothing);
    expect(find.byTooltip('Download video'), findsNothing);
    expect(find.byTooltip('Share video'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    api.dispose();
  });
}
