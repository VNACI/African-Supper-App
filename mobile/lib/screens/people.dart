import 'dart:async';
import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';
import '../api.dart';
import '../ui.dart';
import 'chat.dart';
import 'community.dart';
import 'phone_contacts.dart';

Future<void> startChat(BuildContext c, SankofaApi api, Json p) =>
    attempt(c, () async {
      final conv = obj(await api.request('messaging/conversations/',
          method: 'POST', data: {'user_id': p['user_id']}));
      if (c.mounted)
        await go(
            c,
            ChatPage(
                api: api, id: conv['id'], title: personName(p), person: p));
    });

class PeoplePage extends StatefulWidget {
  const PeoplePage({super.key, required this.api, this.select});
  final SankofaApi api;
  final Future<void> Function(Json)? select;
  @override
  State<PeoplePage> createState() => _PeopleState();
}

class _PeopleState extends State<PeoplePage> {
  final query = TextEditingController();
  String path = 'contacts/';
  List<Json>? savedMatches;
  bool matching = false;
  Timer? debounce;
  final recent = <String>[];

  @override
  void dispose() {
    debounce?.cancel();
    query.dispose();
    super.dispose();
  }

  void search({bool remember = false}) {
    debounce?.cancel();
    final term = query.text.trim();
    // Keep username searches only, for this screen. Never retain phone numbers.
    if (remember && RegExp(r'^@?[a-zA-Z][a-zA-Z0-9_.]{1,30}$').hasMatch(term)) {
      recent.remove(term);
      recent.insert(0, term);
      if (recent.length > 5) recent.removeLast();
    }
    setState(() {
      savedMatches = null;
      path = term.isEmpty
          ? 'contacts/'
          : 'profiles/search/?q=${Uri.encodeQueryComponent(term)}';
    });
  }

  void changeQuery(String value) {
    debounce?.cancel();
    if (matching) return;
    if (value.trim().isEmpty) {
      search();
    } else if (RegExp(r'^@?[a-zA-Z][a-zA-Z0-9_.]{1,30}$')
        .hasMatch(value.trim())) {
      debounce = Timer(const Duration(milliseconds: 400), search);
    }
  }

  Future<void> findSaved() async {
    setState(() => matching = true);
    await attempt(context, () async {
      final matches = await findPhoneContacts(context, widget.api);
      if (mounted && matches != null) setState(() => savedMatches = matches);
    });
    if (mounted) setState(() => matching = false);
  }

  Widget personTile(BuildContext c, Json p, VoidCallback reload,
          {bool phoneMatch = false}) =>
      Card(
        child: ListTile(
          leading: PhotoAvatar(api: widget.api, person: p),
          title: Text(personName(p)),
          subtitle: Text('@${p['username']}'),
          trailing: Icon(
              phoneMatch ? Icons.chat_bubble_outline : Icons.chevron_right),
          onTap: () async {
            if (widget.select != null) {
              await attempt(c, () async {
                await widget.select!(p);
                if (c.mounted) Navigator.pop(c, true);
              });
            } else if (phoneMatch) {
              await startChat(c, widget.api, p);
            } else {
              await go(c, PersonPage(api: widget.api, id: p['user_id']));
              reload();
            }
          },
        ),
      );

  @override
  Widget build(BuildContext c) => Frame(
        title: widget.select == null ? 'New chat' : 'Choose a person',
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: query,
              enabled: !matching,
              textInputAction: TextInputAction.search,
              onChanged: changeQuery,
              decoration: InputDecoration(
                  labelText: 'Username or full phone number',
                  prefixIcon: const Icon(Icons.person_search_outlined),
                  suffixIcon: IconButton(
                      tooltip: 'Search',
                      onPressed: matching ? null : () => search(remember: true),
                      icon: const Icon(Icons.search))),
              onSubmitted: matching ? null : (_) => search(remember: true),
            ),
          ),
          if (recent.isNotEmpty && query.text.trim().isEmpty && !matching)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: EchoSpace.lg),
              child: Column(children: [
                Row(children: [
                  const Expanded(child: Text('Recent searches')),
                  TextButton(
                      onPressed: () => setState(recent.clear),
                      child: const Text('Clear history')),
                ]),
                Wrap(spacing: EchoSpace.sm, children: [
                  for (final term in recent)
                    ActionChip(
                        label: Text(term),
                        onPressed: () {
                          query.text = term;
                          search(remember: true);
                        }),
                ]),
              ]),
            ),
          if (supportsPhoneContacts)
            TextButton.icon(
              onPressed: matching ? null : findSaved,
              icon: const Icon(Icons.contacts_outlined),
              label: Text(matching
                  ? 'Checking saved contacts…'
                  : 'Find saved phone contacts'),
            ),
          if (matching) const LinearProgressIndicator(),
          if (savedMatches case final List<Json> matches)
            Expanded(
                child: ListView(padding: const EdgeInsets.all(16), children: [
              Row(children: [
                const Expanded(
                    child: Text('Saved phone contacts on ${EchoBrand.name}')),
                TextButton(
                    onPressed: search, child: const Text('Back to people')),
              ]),
              if (matches.isEmpty)
                const Empty('No matches',
                    'People can choose phone discovery in their privacy settings.'),
              for (final person in matches)
                personTile(c, person, () {}, phoneMatch: widget.select == null),
            ]))
          else
            Expanded(
                child: PageList(
              api: widget.api,
              path: path,
              empty: 'Find your people',
              hint:
                  'Use a username or a full number with a country code. People must allow phone discovery to appear by number.',
              tile: (person, reload) => personTile(c, person, reload),
            )),
        ]),
      );
}

class PersonPage extends StatefulWidget {
  const PersonPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;
  @override
  State<PersonPage> createState() => _PersonState();
}

class _PersonState extends State<PersonPage> {
  Json? person;
  bool following = false, canFollow = false;
  String? error;
  bool busy = false;
  @override
  void initState() {
    super.initState();
    load();
    loadFollowing();
  }

  Future<void> loadFollowing() async {
    if (widget.id == widget.api.userId) return;
    try {
      final data = obj(await widget.api.request("social/follow/${widget.id}/"));
      if (mounted)
        setState(() {
          following = data['following'] == true;
          canFollow = data['can_follow'] == true;
        });
    } catch (_) {
      if (mounted) setState(() => canFollow = false);
    }
  }

  Future<void> load() async {
    try {
      final p = obj(await widget.api.request('profiles/${widget.id}/'));
      if (mounted)
        setState(() {
          person = p;
          error = null;
        });
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: 'Profile',
      child: person == null
          ? Center(
              child: error == null
                  ? const CircularProgressIndicator()
                  : TextButton(onPressed: load, child: Text(error!)))
          : ListView(padding: const EdgeInsets.all(EchoSpace.md), children: [
              Card(
                color: Theme.of(c).colorScheme.secondaryContainer,
                child: Padding(
                    padding: const EdgeInsets.all(EchoSpace.lg),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            PhotoAvatar(
                                api: widget.api, person: person!, size: 68),
                            const SizedBox(width: EchoSpace.md),
                            Expanded(
                                child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(personName(person!),
                                    style: Theme.of(c)
                                        .textTheme
                                        .titleLarge
                                        ?.copyWith(
                                          color: Theme.of(c)
                                              .colorScheme
                                              .onSecondaryContainer,
                                        )),
                                Text('@${person!['username']}'),
                              ],
                            )),
                          ]),
                          if (person!['bio'] case final String bio)
                            if (bio.isNotEmpty)
                              Padding(
                                  padding:
                                      const EdgeInsets.only(top: EchoSpace.sm),
                                  child: Text(bio)),
                          if (person!['location_text']
                              case final String location)
                            if (location.isNotEmpty) Text(location),
                          if (person!['counts'] is Map)
                            Padding(
                                padding:
                                    const EdgeInsets.only(top: EchoSpace.md),
                                child: Wrap(
                                    spacing: EchoSpace.lg,
                                    runSpacing: EchoSpace.sm,
                                    children: [
                                      for (final (key, label) in [
                                        ('echoes', 'Echoes'),
                                        ('followers', 'Followers'),
                                        ('following', 'Following')
                                      ])
                                        Text(
                                            '${obj(person!['counts'])[key]} $label',
                                            style: Theme.of(c)
                                                .textTheme
                                                .labelLarge),
                                    ])),
                        ])),
              ),
              const SizedBox(height: EchoSpace.md),
              FilledButton.icon(
                  onPressed: person!['can_message'] == true
                      ? () => startChat(c, widget.api, person!)
                      : null,
                  icon: const Icon(Icons.chat_bubble_outline),
                  label: const Text('Message')),
              if (person!['is_blocked_by_me'] != true &&
                  person!['username'] is String)
                OutlinedButton.icon(
                  icon: const Icon(Icons.share_outlined),
                  onPressed: () => attempt(c, () async {
                    final box = c.findRenderObject() as RenderBox?;
                    await Share.share('Find @${person!['username']} on Echo.',
                        sharePositionOrigin: box == null
                            ? null
                            : box.localToGlobal(Offset.zero) & box.size);
                  }),
                  label: const Text('Share username'),
                ),
              OutlinedButton(
                  onPressed: () => go(
                      c, ProfilePostsPage(api: widget.api, userId: widget.id)),
                  child: const Text(
                      '${EchoWords.echoes} and ${EchoWords.reEchoes}')),
              if ((following || canFollow) &&
                  person!['is_blocked_by_me'] != true)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.tonalIcon(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() => busy = true);
                            await attempt(c, () async {
                              final wasFollowing = following;
                              final data = obj(await widget.api.request(
                                'social/follow/${widget.id}/',
                                method: wasFollowing ? 'DELETE' : 'POST',
                              ));
                              if (mounted) {
                                final nextFollowing =
                                    data['following'] == true;
                                setState(() {
                                  following = nextFollowing;
                                  if (wasFollowing != nextFollowing) {
                                    final counts = obj(person!['counts']);
                                    final followers =
                                        (counts['followers'] as num?)
                                                ?.toInt() ??
                                            0;
                                    person = {
                                      ...person!,
                                      'counts': {
                                        ...counts,
                                        'followers': (followers +
                                                (nextFollowing ? 1 : -1))
                                            .clamp(0, 1 << 31)
                                            .toInt(),
                                      },
                                    };
                                  }
                                });
                              }
                            });
                            if (mounted) setState(() => busy = false);
                          },
                    icon: Icon(following
                        ? Icons.person_remove_alt_1
                        : Icons.person_add_alt_1),
                    label: Text(following ? 'Following' : 'Follow'),
                  ),
                ),
              if (widget.id != widget.api.userId &&
                  person!['is_blocked_by_me'] != true)
                OutlinedButton(
                    onPressed: busy
                        ? null
                        : () async {
                            setState(() => busy = true);
                            await attempt(c, () async {
                              await widget.api.request('contacts/',
                                  method: 'POST', data: {'user_id': widget.id});
                              if (c.mounted)
                                notice(c, 'Added to your contacts.');
                            });
                            if (mounted) setState(() => busy = false);
                          },
                    child: const Text('Add to contacts')),
              if (widget.id != widget.api.userId) ...[
                TextButton(
                    onPressed: () async {
                      final blocked = person!['is_blocked_by_me'] == true;
                      if (await confirm(
                              c,
                              blocked
                                  ? 'Unblock this person?'
                                  : 'Block this person?',
                              blocked
                                  ? 'Your privacy settings will apply again.'
                                  : 'They will no longer be able to message you or view your private profile.') &&
                          c.mounted)
                        await attempt(c, () async {
                          await widget.api.request(
                              blocked
                                  ? 'profiles/block/${widget.id}/'
                                  : 'profiles/block/',
                              method: blocked ? 'DELETE' : 'POST',
                              data: blocked ? null : {'user_id': widget.id});
                          await load();
                        });
                    },
                    child: Text(person!['is_blocked_by_me'] == true
                        ? 'Unblock'
                        : 'Block')),
                TextButton(
                    onPressed: () => report(c, widget.api, 'user', widget.id),
                    child: const Text('Report this person'))
              ]
            ]));
}
