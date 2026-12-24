import 'package:flutter/material.dart';
import '../api.dart';
import '../ui.dart';

class FamilyPage extends StatefulWidget {
  const FamilyPage({super.key, required this.api});
  final SankofaApi api;
  @override
  State<FamilyPage> createState() => _FamilyState();
}

class _FamilyState extends State<FamilyPage> {
  final list = GlobalKey<PageListState>();
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Family safety',
      actions: [
        IconButton(
            tooltip: 'Invite child account',
            icon: const Icon(Icons.person_add_alt),
            onPressed: () async {
              if (await edit(c,
                  title: 'Invite child account',
                  description:
                      'Only invite a child you are responsible for. They must accept on their own account. This does not verify legal guardianship or give access to private messages.',
                  fields: const [
                    Field('username', 'Child’s username', max: 20)
                  ], save: (d) async {
                await widget.api.request('family/', method: 'POST', data: d);
              })) list.currentState?.reload();
            })
      ],
      child: PageList(
          key: list,
          api: widget.api,
          path: 'family/',
          empty: 'No family links',
          hint: 'Family linking requires both accounts to agree.',
          header: const Note(
              'Controls apply only inside ${EchoBrand.name}. Guardians cannot read private chats through this feature. Either person can decline or end a link. This is not a device-wide parental lock.'),
          tile: (r, reload) {
            final guardian = r['guardian'] == widget.api.userId;
            return Card(
                child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(children: [
                      ListTile(
                          title: Text(
                              '${guardian ? r['child_name'] : r['guardian_name']}'),
                          subtitle: Text(r['accepted'] == true
                              ? 'Active family link'
                              : 'Invitation pending')),
                      if (!guardian && r['accepted'] != true)
                        FilledButton(
                            onPressed: () => attempt(c, () async {
                                  if (await confirm(c, 'Accept family link?',
                                      'This person can restrict your chats to contacts, group access and purchases inside ${EchoBrand.name}. They cannot read your messages. You can end the link.')) {
                                    await widget.api.request(
                                        'family/${r['id']}/accept/',
                                        method: 'POST');
                                    reload();
                                  }
                                }),
                            child: const Text('Accept link')),
                      if (r['accepted'] == true) ...[
                        for (final field in {
                          'contacts_only': 'Messages and calls: contacts only',
                          'groups_allowed': 'Allow groups',
                          'purchases_allowed': 'Allow purchases and transfers'
                        }.entries)
                          SwitchListTile(
                              title: Text(field.value),
                              value: r[field.key] == true,
                              onChanged: !guardian
                                  ? null
                                  : (v) => attempt(c, () async {
                                        await widget.api.request(
                                            'family/${r['id']}/',
                                            method: 'PATCH',
                                            data: {field.key: v});
                                        reload();
                                      })),
                      ],
                      TextButton(
                          onPressed: () => attempt(c, () async {
                                if (await confirm(c, 'End this family link?',
                                    'The linked family controls will stop applying.')) {
                                  await widget.api.request('family/${r['id']}/',
                                      method: 'DELETE');
                                  reload();
                                }
                              }),
                          child: Text(r['accepted'] == true
                              ? 'End link'
                              : 'Cancel / decline')),
                    ])));
          }));
}
