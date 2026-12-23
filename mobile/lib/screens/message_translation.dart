import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:google_mlkit_translation/google_mlkit_translation.dart';

import '../language.dart';

bool get canTranslateMessages =>
    !kIsWeb &&
    (defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS);

Future<void> showMessageTranslation(BuildContext context, String body) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _TranslationSheet(body: body),
    );

class _TranslationSheet extends StatefulWidget {
  const _TranslationSheet({required this.body});
  final String body;

  @override
  State<_TranslationSheet> createState() => _TranslationSheetState();
}

class _TranslationSheetState extends State<_TranslationSheet> {
  bool busy = false;
  bool mobileData = false;
  bool failed = false;
  String? translated;

  Future<void> translate(
      TranslateLanguage source, TranslateLanguage target) async {
    if (busy) return;
    setState(() {
      busy = true;
      failed = false;
      translated = null;
    });
    final translator =
        OnDeviceTranslator(sourceLanguage: source, targetLanguage: target);
    try {
      final models = OnDeviceTranslatorModelManager();
      for (final language in [source, target]) {
        final code = language.bcpCode;
        if (!await models.isModelDownloaded(code) &&
            !await models.downloadModel(code, isWifiRequired: !mobileData)) {
          throw StateError('Language files unavailable.');
        }
      }
      final result = await translator.translateText(widget.body);
      if (mounted) setState(() => translated = result);
    } catch (_) {
      if (mounted) setState(() => failed = true);
    } finally {
      try {
        await translator.close();
      } catch (_) {
        // The native translator may have exited before loading.
      }
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> translateToMyLanguage() {
    final language = Localizations.localeOf(context).languageCode.toLowerCase();
    return language == 'fr'
        ? translate(TranslateLanguage.english, TranslateLanguage.french)
        : translate(TranslateLanguage.french, TranslateLanguage.english);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
        child: ConstrainedBox(
          constraints:
              BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .8),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            children: [
              Text(tr(context, 'Translation'),
                  style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 8),
              const EchoLabel(
                  'The first translation downloads language files. Your message stays on this device.'),
              SwitchListTile(
                value: mobileData,
                onChanged:
                    busy ? null : (value) => setState(() => mobileData = value),
                title: const EchoLabel('Allow mobile data for the download'),
              ),
              FilledButton.icon(
                onPressed: busy ? null : translateToMyLanguage,
                icon: const Icon(Icons.translate),
                label: const EchoLabel('Translate to my language'),
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const EchoLabel('Choose translation direction'),
                children: [
                  Wrap(spacing: 8, runSpacing: 8, children: [
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => translate(
                              TranslateLanguage.english, TranslateLanguage.french),
                      child: const EchoLabel('English to French'),
                    ),
                    OutlinedButton(
                      onPressed: busy
                          ? null
                          : () => translate(
                              TranslateLanguage.french, TranslateLanguage.english),
                      child: const EchoLabel('French to English'),
                    ),
                  ]),
                ],
              ),
              if (busy) ...[
                const LinearProgressIndicator(),
                const EchoLabel('Preparing translation…'),
              ],
              if (failed)
                const EchoLabel(
                    'Translation unavailable. Check your connection and try again.'),
              if (translated case final result?) ...[
                const SizedBox(height: 12),
                const EchoLabel('Automatic translation'),
                SelectableText(result),
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Row(children: [
                    const EchoLabel('Translated by'),
                    const SizedBox(width: 4),
                    DecoratedBox(
                      decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(3)),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 3, vertical: 2),
                        child: Image.asset(
                            'assets/translation/google-wordmark.png',
                            width: 58,
                            height: 19,
                            semanticLabel: 'Google Translate'),
                      ),
                    ),
                  ]),
                ),
              ],
              if (translated != null) ...[
                const Divider(),
                const EchoLabel('Original message'),
                SelectableText(widget.body),
              ],
            ],
          ),
        ),
      );
}
