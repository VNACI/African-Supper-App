import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../ui.dart';

class AboutEchoPage extends StatelessWidget {
  const AboutEchoPage({super.key});

  @override
  Widget build(BuildContext context) => Frame(
        title: 'About ${EchoBrand.name}',
        child: ListView(padding: const EdgeInsets.all(24), children: [
          const Center(child: EchoLogo(size: 168, wordmark: true)),
          const SizedBox(height: 16),
          Text(EchoBrand.tagline,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 24),
          const Text(
              'Echo is a place to share your voice, find community and stay connected.'),
          for (final (document, title) in [
            ('privacy', 'Privacy Policy'),
            ('terms', 'Terms and Conditions')
          ])
            ListTile(
                title: Text(title),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => go(
                    context, EchoPolicyPage(document: document, title: title))),
        ]),
      );
}

class EchoPolicyPage extends StatelessWidget {
  const EchoPolicyPage(
      {super.key, required this.document, required this.title});
  final String document, title;

  @override
  Widget build(BuildContext context) => Frame(
        title: title,
        child: FutureBuilder<String>(
            future: rootBundle.loadString('assets/branding/policies.json'),
            builder: (context, snapshot) {
              if (snapshot.hasError)
                return const Center(child: Text('Unable to load this policy.'));
              if (!snapshot.hasData)
                return const Center(
                    child: CircularProgressIndicator.adaptive());
              final sections =
                  jsonDecode(snapshot.data!)[document]['sections'] as List;
              return ListView(padding: const EdgeInsets.all(24), children: [
                for (final section in sections) ...[
                  Text(section[0] as String,
                      style: Theme.of(context).textTheme.titleMedium),
                  const SizedBox(height: 8),
                  SelectableText(section[1] as String),
                  const SizedBox(height: 20),
                ],
              ]);
            }),
      );
}
