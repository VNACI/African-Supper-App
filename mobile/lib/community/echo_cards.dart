import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';

import '../api.dart';
import '../ui.dart';
import 'save_video.dart';

import 'echo_card_style.dart';
import 'echo_card_native.dart' if (dart.library.html) 'echo_card_browser.dart';

export 'echo_card_style.dart';
export 'echo_card_native.dart' if (dart.library.html) 'echo_card_browser.dart';

bool canShareWrittenEcho(SankofaApi api, Json echo) {
  final body = echo['body'];
  return body is String &&
      body.trim().isNotEmpty &&
      (echo['author'] == api.userId || echo['allow_card_exports'] == true);
}

Future<Json> _writtenEcho(SankofaApi api, String id) async {
  final source = obj(await api.request('social/posts/$id/card/'));
  final body = source['body'];
  if (body is! String || body.trim().isEmpty) {
    throw ApiException('This Echo has no written text to share.');
  }
  return source;
}

Rect? echoShareOrigin(BuildContext context) {
  final box = context.findRenderObject();
  if (box is! RenderBox || !box.hasSize) return null;
  return box.localToGlobal(Offset.zero) & box.size;
}

Future<ShareResult?> shareWrittenEcho(
    BuildContext context, SankofaApi api, String id) async {
  final source = await _writtenEcho(api, id);
  if (!context.mounted) return null;
  return Share.share(source['body'] as String,
      sharePositionOrigin: echoShareOrigin(context));
}

class EchoCardPage extends StatefulWidget {
  const EchoCardPage({
    super.key,
    required this.api,
    required this.id,
    required this.link,
    required this.openOriginal,
  });

  final SankofaApi api;
  final String id;
  final String? link;
  final Future<void> Function(BuildContext) openOriginal;

  @override
  State<EchoCardPage> createState() => _CardState();
}

enum _CardAction { shareText, copyText, copyLink, original }

class _CardState extends State<EchoCardPage> {
  EchoCardDesign design = EchoCardDesign.cream;
  EchoCardFont font = EchoCardFont.clean;
  EchoCardTemplate template = EchoCardTemplate.classic;
  bool date = true, busy = false;
  int index = 0;
  final pager = PageController();
  late Future<List<Uint8List>> preview = load();

  Future<List<Uint8List>> load() async {
    final currentDesign = design;
    final currentDate = date;
    final currentFont = font;
    final currentTemplate = template;
    final source = await _writtenEcho(widget.api, widget.id);
    final url = obj(source['creator'])['avatar_url'];
    Uint8List? avatar;
    if (url is String) {
      try {
        avatar = await widget.api.download(url);
      } catch (_) {
        // The original author still appears with an initial if the avatar is unavailable.
      }
    }
    return renderEchoCards(source, currentDesign,
        includeDate: currentDate,
        avatar: avatar,
        font: currentFont,
        template: currentTemplate);
  }

  void refresh() {
    if (pager.hasClients) pager.jumpToPage(0);
    setState(() {
      index = 0;
      preview = load();
    });
  }

  Future<void> perform(Future<void> Function() operation) async {
    if (busy) return;
    setState(() => busy = true);
    await attempt(context, operation);
    if (mounted) setState(() => busy = false);
  }

  Future<void> exportCard({required bool share, bool offline = false}) =>
      perform(() async {
        final current = index;
        // Recheck permission and use the author's latest text when exporting.
        final cards = await load();
        if (!mounted || cards.isEmpty) return;
        String filename(int i) => 'echo-${widget.id}-card-${i + 1}.png';
        if (share) {
          await Share.shareXFiles([
            for (var i = 0; i < cards.length; i++)
              XFile.fromData(cards[i],
                  name: filename(i), mimeType: 'image/png'),
          ],
              fileNameOverrides: List.generate(cards.length, filename),
              sharePositionOrigin: echoShareOrigin(context));
        } else {
          final page = current.clamp(0, cards.length - 1).toInt();
          if (offline) {
            await widget.api.keepEchoCard(
                'social/posts/${widget.id}/card/',
                {
                  'file_name': filename(page),
                  'content_type': 'image/png',
                  'card_page':
                      '${design.name}-${font.name}-${template.name}-$date-$page',
                },
                cards[page]);
            if (mounted)
              notice(context, 'Echo Card available offline in Chat downloads.');
            return;
          }
          final saved =
              await saveMedia(cards[page], filename(page), 'image/png');
          if (saved && mounted) notice(context, 'Echo Card saved.');
        }
      });

  Future<void> runOption(_CardAction action) => perform(() async {
        switch (action) {
          case _CardAction.shareText:
            await shareWrittenEcho(context, widget.api, widget.id);
          case _CardAction.copyText:
            final source = await _writtenEcho(widget.api, widget.id);
            if (!mounted) return;
            await Clipboard.setData(
                ClipboardData(text: source['body'] as String));
            if (mounted) notice(context, 'Original text copied.');
          case _CardAction.copyLink:
            final link = widget.link;
            if (link == null) return;
            await _writtenEcho(widget.api, widget.id);
            if (!mounted) return;
            await Clipboard.setData(ClipboardData(text: link));
            if (mounted) notice(context, 'Echo link copied.');
          case _CardAction.original:
            await widget.openOriginal(context);
        }
      });

  @override
  void dispose() {
    pager.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Frame(
      title: 'Echo Card',
      actions: [
        if (widget.api.canOpenOffline)
          IconButton(
            tooltip: 'Keep Echo Card offline',
            icon: const Icon(Icons.offline_pin_outlined),
            onPressed:
                busy ? null : () => exportCard(share: false, offline: true),
          ),
        PopupMenuButton<_CardAction>(
          tooltip: 'More options',
          enabled: !busy,
          onSelected: runOption,
          itemBuilder: (_) => [
            const PopupMenuItem(
                value: _CardAction.shareText,
                child: Text('Share written text')),
            const PopupMenuItem(
                value: _CardAction.copyText, child: Text('Copy Original Text')),
            if (widget.link != null)
              const PopupMenuItem(
                  value: _CardAction.copyLink,
                  child: Text(EchoWords.copyEchoLink)),
            const PopupMenuItem(
                value: _CardAction.original,
                child: Text(EchoWords.viewOriginal)),
          ],
        ),
      ],
      child: Column(children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 10),
          child: Wrap(
            spacing: 10,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.center,
            children: [
              PopupMenuButton<EchoCardDesign>(
                tooltip: 'Select Card Design',
                enabled: !busy,
                initialValue: design,
                onSelected: (value) {
                  design = value;
                  refresh();
                },
                itemBuilder: (_) => [
                  for (final option in EchoCardDesign.values)
                    PopupMenuItem(value: option, child: Text(option.label)),
                ],
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                  child: Text('${design.label} design',
                      style: theme.textTheme.labelLarge),
                ),
              ),
              PopupMenuButton<EchoCardFont>(
                tooltip: 'Select Card Font',
                enabled: !busy,
                initialValue: font,
                onSelected: (value) {
                  font = value;
                  refresh();
                },
                itemBuilder: (_) => [
                  for (final option in EchoCardFont.values)
                    PopupMenuItem(value: option, child: Text(option.label)),
                ],
                child: Padding(
                    padding: const EdgeInsets.all(EchoSpace.md),
                    child: Text(font.label)),
              ),
              PopupMenuButton<EchoCardTemplate>(
                tooltip: 'Select Card Template',
                enabled: !busy,
                initialValue: template,
                onSelected: (value) {
                  template = value;
                  refresh();
                },
                itemBuilder: (_) => [
                  for (final option in EchoCardTemplate.values)
                    PopupMenuItem(value: option, child: Text(option.label)),
                ],
                child: Padding(
                    padding: const EdgeInsets.all(EchoSpace.md),
                    child: Text(template.label)),
              ),
              FilterChip(
                label: const Text('Show date'),
                selected: date,
                onSelected: busy
                    ? null
                    : (value) {
                        date = value;
                        refresh();
                      },
              ),
            ],
          ),
        ),
        if (busy) const LinearProgressIndicator(),
        Expanded(
          child: FutureBuilder<List<Uint8List>>(
            future: preview,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(
                    child: CircularProgressIndicator.adaptive());
              }
              final cards = snapshot.data;
              if (cards == null || cards.isEmpty) {
                return Center(
                  child: TextButton(
                    onPressed: refresh,
                    child: const Text('Echo Card unavailable · Retry'),
                  ),
                );
              }
              return Column(children: [
                Expanded(
                  child: PageView.builder(
                    controller: pager,
                    itemCount: cards.length,
                    onPageChanged: (value) => setState(() => index = value),
                    itemBuilder: (_, page) => Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      child: Image.memory(
                        cards[page],
                        fit: BoxFit.contain,
                        semanticLabel:
                            'Echo Card ${page + 1} of ${cards.length}',
                      ),
                    ),
                  ),
                ),
                if (cards.length > 1)
                  Text('${index + 1} of ${cards.length} cards',
                      style: theme.textTheme.bodySmall),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 8, 12, 14),
                  child: Wrap(
                    alignment: WrapAlignment.center,
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      FilledButton.icon(
                        onPressed: busy ? null : () => exportCard(share: true),
                        icon: const Icon(Icons.share_outlined),
                        label: Text(cards.length > 1
                            ? 'Share all cards'
                            : 'Share card'),
                      ),
                      OutlinedButton.icon(
                        onPressed: busy ? null : () => exportCard(share: false),
                        icon: const Icon(Icons.download_outlined),
                        label: const Text('Download card'),
                      ),
                    ],
                  ),
                ),
              ]);
            },
          ),
        ),
      ]),
    );
  }
}
