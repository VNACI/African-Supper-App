import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

class ModerationPage extends StatelessWidget {
  const ModerationPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Moderation queue',
      child: PageList(
          api: api,
          path: 'administration/moderation/',
          header: const Note(
              'Oldest 100 open reports. Refresh after resolving items to see the next reports. Actions are audited.'),
          tile: (r, reload) => Card(
              child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${r['target_type']} · ${r['status']}',
                            style: Theme.of(c).textTheme.titleMedium),
                        SelectableText('Target: ${r['target_id']}'),
                        Text('${r['reason']}'),
                        if (obj(api.me['capabilities'])['moderation_change'] ==
                            true)
                          Wrap(children: [
                            for (final action in [
                              'review',
                              'dismiss',
                              if (r['target_type'] == 'post' &&
                                      obj(api.me['capabilities'])[
                                              'hide_posts'] ==
                                          true ||
                                  r['target_type'] == 'listing' &&
                                      obj(api.me['capabilities'])[
                                              'hide_listings'] ==
                                          true)
                                'hide'
                            ])
                              TextButton(
                                  onPressed: () async {
                                    if (await edit(c,
                                        title:
                                            '${action[0].toUpperCase()}${action.substring(1)} report',
                                        action: 'Save decision',
                                        fields: [
                                          Field('reason', 'Decision reason',
                                              max: 1000,
                                              lines: 3,
                                              required: action != 'review')
                                        ], save: (data) async {
                                      await api.request(
                                          'administration/moderation/',
                                          method: 'POST',
                                          data: {
                                            'report_id': r['id'],
                                            'action': action,
                                            'reason': data['reason']
                                          });
                                    })) reload();
                                  },
                                  child: Text(action))
                          ])
                      ])))));
}

class AnalyticsPage extends StatefulWidget {
  const AnalyticsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<AnalyticsPage> createState() => _AnalyticsState();
}

class _AnalyticsState extends State<AnalyticsPage> {
  Json? data;
  String? error;
  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final d = obj(await widget.api.request('analytics/overview/'));
      if (mounted) setState(() => data = d);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Operational overview',
      child: data == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: load, child: Text(error!)))
          : RefreshIndicator(
              onRefresh: load,
              child: ListView(padding: const EdgeInsets.all(24), children: [
                const Note(
                    'Aggregate operational counts. No location or browsing-history tracking.'),
                for (final e in data!.entries)
                  Card(
                      child: ListTile(
                          title: Text(e.key.replaceAll('_', ' ')),
                          trailing: Text('${e.value}',
                              style: Theme.of(c).textTheme.headlineSmall)))
              ])));
}
