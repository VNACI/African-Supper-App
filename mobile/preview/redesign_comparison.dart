import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/io_client.dart';
import 'package:sankofa_connect/api.dart';
import 'package:sankofa_connect/main.dart';
import 'package:sankofa_connect/screens/community.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const isBaseline = bool.fromEnvironment('ECHO_VISUAL_BASELINE');

  testWidgets('render Echo against the same disposable Django fixtures',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    const links = MethodChannel('com.llfbandit.app_links/events');
    const picker = MethodChannel('plugins.flutter.io/image_picker');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(links, (call) async => null);
    String? galleryPhotoPath;
    messenger.setMockMethodCallHandler(picker, (call) async {
      if (call.method == 'pickMultiImage') {
        return galleryPhotoPath == null ? <String>[] : <String>[galleryPhotoPath!];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(links, null));
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));

    final captureKey = GlobalKey();
    late SankofaApi api;
    await tester.runAsync(() async {
      HttpOverrides.global = null;
      api = SankofaApi(
        baseUrl: 'http://localhost:8000/api/v1/',
        client: IOClient(HttpClient()),
      );
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 180, 180),
        ui.Paint()..color = const ui.Color(0xffE0652D),
      );
      canvas.drawCircle(
        const ui.Offset(90, 90),
        58,
        ui.Paint()..color = const ui.Color(0xff1E7A5F),
      );
      final picture = recorder.endRecording();
      final image = await picture.toImage(180, 180);
      final photoBytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final photoFile =
          File('${Directory.systemTemp.path}/echo-marketplace-preview.png');
      await photoFile.writeAsBytes(photoBytes!.buffer.asUint8List());
      galleryPhotoPath = photoFile.path;
      image.dispose();
      picture.dispose();
      final font = File(
          '${Platform.environment['FLUTTER_ROOT']}/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf');
      await (FontLoader('Roboto')
            ..addFont(
                font.readAsBytes().then((bytes) => bytes.buffer.asByteData())))
          .load();
      await (FontLoader('MaterialIcons')
            ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf')))
          .load();
    });

    Future<void> settle() async {
      for (var i = 0; i < 20; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }

    Future<void> popPage() async {
      final navigator = tester.state<NavigatorState>(find.byType(Navigator).first);
      await navigator.maybePop();
      await settle();
    }

    Future<void> capture(String filename) async {
      await settle();
      final boundary = captureKey.currentContext!.findRenderObject()
          as RenderRepaintBoundary;
      await tester.runAsync(() async {
        final snapshot = await boundary.toImage();
        try {
          final bytes =
              await snapshot.toByteData(format: ui.ImageByteFormat.png);
          final directory = Platform.environment['ECHO_SCREENSHOT_DIRECTORY']!;
          await Directory(directory).create(recursive: true);
          await File('$directory/$filename.png')
              .writeAsBytes(bytes!.buffer.asUint8List());
        } finally {
          snapshot.dispose();
        }
      });
    }

    await tester.pumpWidget(
        RepaintBoundary(key: captureKey, child: SankofaApp(api: api)));
    await capture('sign-in');
    await tester.enterText(
        find.byType(TextField).at(0), 'preview1@example.test');
    await tester.enterText(find.byType(TextField).at(1), 'Preview-Only-2026!');
    await tester.tap(find.text('Sign in'));
    await settle();
    expect(api.signedIn, isTrue);
    await capture('chats');
    await tester.tap(find.text('Aminata · Demo').first);
    await capture('conversation');
    await popPage();
    await tester.tap(find.byType(NavigationDestination).at(1));
    await capture('community');
    final firstEcho = tester.getRect(find.byType(PostCard).first);
    debugPrint('390 px first Echo top: ${firstEcho.top.toStringAsFixed(1)}; '
        'height: ${firstEcho.height.toStringAsFixed(1)}');
    tester.view.physicalSize = const Size(320, 844);
    await capture('community-320');
    tester.view.physicalSize = const Size(390, 844);
    await settle();
    await tester.tap(find.byType(NavigationDestination).at(2));
    await capture('marketplace');
    if (!isBaseline &&
        find.text('Handwoven market basket').evaluate().isNotEmpty) {
      await tester.tap(find.text('Handwoven market basket').first);
      await capture('product-details');
      await popPage();
    }
    if (!isBaseline && find.text('Sell something').evaluate().isNotEmpty) {
      await tester.tap(find.text('Sell something').first);
      await settle();
      await capture('listing-create');
      if (find.text('Choose photos').evaluate().isNotEmpty) {
        await tester.tap(find.text('Choose photos'));
        await settle();
        await capture('listing-create-with-images');
        final titleField = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Listing title',
        );
        final descriptionField = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Description',
        );
        final priceField = find.byWidgetPredicate(
          (widget) =>
              widget is TextField &&
              widget.decoration?.labelText == 'Price per item',
        );
        await tester.ensureVisible(titleField);
        await tester.enterText(titleField, 'Preview image listing');
        await tester.ensureVisible(descriptionField);
        await tester.enterText(
          descriptionField,
          'A test listing with a gallery-selected product photograph.',
        );
        await tester.ensureVisible(priceField);
        await tester.enterText(priceField, '125.00');
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pumpAndSettle();
        final visibility = find.byWidgetPredicate(
          (widget) =>
              widget is DropdownButtonFormField<String> &&
              widget.decoration.labelText == 'Visibility',
        );
        final formScrollable = find
            .ancestor(of: visibility, matching: find.byType(Scrollable))
            .first;
        await tester.scrollUntilVisible(
          visibility,
          200,
          scrollable: formScrollable,
          maxScrolls: 5,
        );
        await tester.pumpAndSettle();
        await tester.tap(visibility);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Published · marketplace').last);
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Save'));
        await tester.tap(find.text('Save'));
        await settle();
        debugPrint('LISTING_SAVE_RESULT: ' +
            tester.widgetList<Text>(find.byType(Text)).map((item) => item.data).whereType<String>().join(' | '));
        await capture('listing-save-result');
        // Widget tests run in a fake-async zone. Real HTTP I/O must run
        // through tester.runAsync or the test clock can stall until its
        // global timeout even though the API server is healthy.
        final response = await tester.runAsync<dynamic>(
          () => api.request('marketplace/listings/?page=1'),
        );
        expect(response, isNotNull);
        final resultRows = response is Map
            ? (response['results'] as List? ?? [])
            : response as List;
        final created = resultRows
            .map((item) => Map<String, dynamic>.from(item as Map))
            .firstWhere((item) => item['title'] == 'Preview image listing');
        final detailResponse = await tester.runAsync<dynamic>(
          () => api.request('marketplace/listings/${created['id']}/'),
        );
        expect(detailResponse, isNotNull);
        final detail = Map<String, dynamic>.from(detailResponse as Map);
        expect(detail['images'], hasLength(1));
        await capture('listing-uploaded');
      }
      await popPage();
    }
    await tester.tap(find.byType(NavigationDestination).at(3));
    await capture('groups');
    if (!isBaseline &&
        find.text('Community Creators').evaluate().isNotEmpty) {
      await tester.tap(find.text('Community Creators').first);
      await settle();
      if (find.text('SEE GROUP CHAT').evaluate().isNotEmpty) {
        await capture('group-introduction');
        if (!isBaseline) {
          await tester.tap(find.text('SEE GROUP CHAT'));
          await settle();
          await capture('group-workspace');
        }
        await tester.pageBack();
        await settle();
      } else {
        await tester.pageBack();
        await settle();
      }
    }
    if (!isBaseline &&
        find.text('Create group').evaluate().isNotEmpty) {
      await tester.tap(find.text('Create group').first);
      await settle();
      if (find.text('Choose a group experience').evaluate().isNotEmpty) {
        await capture('group-discovery');
      }
      await popPage();
    }
    await tester.tap(find.byType(NavigationDestination).at(4));
    await capture('you');
    await tester.pumpWidget(const SizedBox.shrink());
    api.dispose();
    // The native WebSocket closes its handshake within five seconds.
    await tester.pump(const Duration(seconds: 5));
  });
}
