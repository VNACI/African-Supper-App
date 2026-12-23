import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'api.dart';
import 'language.dart';
import 'auth/password_requirements.dart';

export 'branding.dart';
import 'branding.dart';

void notice(BuildContext c, Object e) =>
    ScaffoldMessenger.of(c).showSnackBar(SnackBar(content: Text('$e')));
Future<T?> go<T>(BuildContext c, Widget page) {
  if (EchoMotion.reduced(c)) {
    return Navigator.of(c).push<T>(PageRouteBuilder<T>(
      pageBuilder: (_, __, ___) => page,
      transitionDuration: Duration.zero,
      reverseTransitionDuration: Duration.zero,
    ));
  }
  return Navigator.of(c).push<T>(MaterialPageRoute(builder: (_) => page));
}

String personName(Json p) => '${p['alias'] ?? ''}'.isNotEmpty
    ? '${p['alias']}'
    : '${p['display_name'] ?? ''}'.isNotEmpty
        ? '${p['display_name']}'
        : '@${p['username'] ?? 'member'}';
String dateLabel(dynamic v) {
  final d = DateTime.tryParse('$v')?.toLocal();
  return d == null
      ? ''
      : '${d.day}/${d.month}/${d.year} · ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
}

String relativeDateLabel(dynamic value) {
  final date = DateTime.tryParse('$value');
  if (date == null) return '';
  final age = DateTime.now().difference(date);
  if (age.isNegative) return dateLabel(value);
  if (age.inMinutes == 0) return 'Just now';
  if (age.inHours == 0) return '${age.inMinutes} min ago';
  if (age.inDays == 0) return '${age.inHours} hr ago';
  if (age.inDays < 7) return '${age.inDays} d ago';
  return dateLabel(value);
}

Future<bool> confirm(BuildContext c, String title, String message,
        {String action = 'Confirm', bool destructive = false}) async =>
    await showDialog<bool>(
        context: c,
        builder: (d) => AlertDialog(
                scrollable: true,
                title: Text(title),
                content: Text(message),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(d, false),
                      child: const EchoLabel('Cancel')),
                  FilledButton(
                      onPressed: () => Navigator.pop(d, true),
                      style: destructive
                          ? FilledButton.styleFrom(
                              backgroundColor: Theme.of(d).colorScheme.error,
                              foregroundColor: Theme.of(d).colorScheme.onError)
                          : null,
                      child: Text(tr(d, action)))
                ])) ??
    false;
Future<void> attempt(BuildContext c, Future<void> Function() action) async {
  try {
    await action();
  } catch (e) {
    if (c.mounted) notice(c, e);
  }
}

class Frame extends StatelessWidget {
  const Frame(
      {super.key,
      required this.title,
      required this.child,
      this.titleWidget,
      this.appBarColor,
      this.actions,
      this.fab});
  final String title;
  final Widget? titleWidget;
  final Color? appBarColor;
  final Widget child;
  final List<Widget>? actions;
  final Widget? fab;
  @override
  Widget build(BuildContext c) => Scaffold(
      appBar: AppBar(
        backgroundColor: appBarColor,
        title: titleWidget ??
            Text(tr(c, title), maxLines: 1, overflow: TextOverflow.ellipsis),
        actions: actions,
      ),
      body: SafeArea(
          child: Center(
              child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 850),
                  child: child))),
      floatingActionButton: fab);
}

enum NoteTone { information, warning, error, success }

class Note extends StatelessWidget {
  const Note(this.text, {super.key, this.tone = NoteTone.information});
  final String text;
  final NoteTone tone;
  @override
  Widget build(BuildContext c) {
    final scheme = Theme.of(c).colorScheme;
    final (icon, foreground, background) = switch (tone) {
      NoteTone.information => (
          Icons.info_outline,
          scheme.onSecondaryContainer,
          scheme.secondaryContainer
        ),
      NoteTone.warning => (
          Icons.warning_amber_rounded,
          scheme.onTertiaryContainer,
          scheme.tertiaryContainer
        ),
      NoteTone.error => (
          Icons.error_outline,
          scheme.onErrorContainer,
          scheme.errorContainer
        ),
      NoteTone.success => (
          Icons.check_circle_outline,
          scheme.onSecondaryContainer,
          scheme.secondaryContainer
        ),
    };
    return Semantics(
      liveRegion: tone != NoteTone.information,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: EchoSpace.sm),
        padding: const EdgeInsets.all(EchoSpace.lg),
        decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(EchoSpace.radius)),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Icon(icon, size: EchoSpace.icon, color: foreground),
          const SizedBox(width: EchoSpace.md),
          Expanded(
              child: Text(text,
                  style: Theme.of(c)
                      .textTheme
                      .bodyMedium
                      ?.copyWith(color: foreground))),
        ]),
      ),
    );
  }
}

class EchoLoadingRows extends StatelessWidget {
  const EchoLoadingRows({super.key, this.header});
  final Widget? header;
  @override
  Widget build(BuildContext context) {
    final color = Theme.of(context).colorScheme.surfaceContainerHighest;
    return Semantics(
      label: 'Loading content',
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(
            horizontal: EchoSpace.lg, vertical: EchoSpace.sm),
        children: [
          if (header != null) header!,
          for (var i = 0; i < 3; i++)
            ExcludeSemantics(
                child: Padding(
              padding: const EdgeInsets.symmetric(vertical: EchoSpace.lg),
              child: Row(children: [
                DecoratedBox(
                    decoration:
                        BoxDecoration(color: color, shape: BoxShape.circle),
                    child: const SizedBox.square(dimension: 44)),
                const SizedBox(width: EchoSpace.lg),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      _bar(color, 0.65),
                      const SizedBox(height: EchoSpace.sm),
                      _bar(color, .9),
                    ])),
              ]),
            )),
        ],
      ),
    );
  }

  Widget _bar(Color color, double width) => FractionallySizedBox(
        widthFactor: width,
        child: DecoratedBox(
            decoration: BoxDecoration(
                color: color, borderRadius: BorderRadius.circular(6)),
            child: const SizedBox(height: 11)),
      );
}

class Avatar extends StatelessWidget {
  const Avatar(this.name, {super.key});
  final String name;
  @override
  Widget build(BuildContext c) => CircleAvatar(
      backgroundColor: Theme.of(c).colorScheme.secondaryContainer,
      foregroundColor: Theme.of(c).colorScheme.onSecondaryContainer,
      child: Text(name.replaceAll('@', '').isEmpty
          ? 'S'
          : name.replaceAll('@', '').characters.first.toUpperCase()));
}

class PhotoAvatar extends StatefulWidget {
  const PhotoAvatar(
      {super.key, required this.api, required this.person, this.size = 40});
  final SankofaApi api;
  final Json person;
  final double size;

  @override
  State<PhotoAvatar> createState() => _PhotoAvatarState();
}

class _PhotoAvatarState extends State<PhotoAvatar> {
  static final Map<String, Uint8List> _cache = {};
  static const int _cacheLimit = 80;

  String? get url => widget.person['avatar_url'] as String?;
  Future<Uint8List>? photo;
  Uint8List? cachedPhoto;

  void fetch() {
    final path = url;
    cachedPhoto = path == null || path.isEmpty ? null : _cache[path];
    photo = path == null || path.isEmpty || cachedPhoto != null
        ? null
        : widget.api.download(path).then((bytes) {
            _cache[path] = bytes;
            if (_cache.length > _cacheLimit) {
              _cache.remove(_cache.keys.first);
            }
            return bytes;
          });
  }

  @override
  void initState() {
    super.initState();
    fetch();
  }

  @override
  void didUpdateWidget(covariant PhotoAvatar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.person['avatar_url'] != url || oldWidget.api != widget.api) {
      fetch();
    }
  }

  @override
  Widget build(BuildContext context) {
    final fallback = Avatar(personName(widget.person));
    Widget image(Uint8List bytes) => Image.memory(
          bytes,
          fit: BoxFit.cover,
          width: widget.size,
          height: widget.size,
          cacheWidth: (widget.size * 3).round(),
          errorBuilder: (_, __, ___) => fallback,
        );
    return SizedBox.square(
      dimension: widget.size,
      child: ClipOval(
        child: cachedPhoto != null
            ? image(cachedPhoto!)
            : photo == null
                ? fallback
                : FutureBuilder<Uint8List>(
                    key: ValueKey(url),
                    future: photo,
                    builder: (context, snapshot) => snapshot.hasData
                        ? AnimatedSwitcher(
                            duration: const Duration(milliseconds: 180),
                            child: image(snapshot.data!),
                          )
                        : fallback,
                  ),
      ),
    );
  }
}

class Empty extends StatelessWidget {
  const Empty(this.title, this.message, {super.key});
  final String title, message;
  @override
  Widget build(BuildContext c) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 50, horizontal: 24),
      child: Column(children: [
        Icon(Icons.diversity_2_outlined,
            color: Theme.of(c).colorScheme.secondary, size: 42),
        const SizedBox(height: 18),
        Text(title,
            style: Theme.of(c).textTheme.titleLarge,
            textAlign: TextAlign.center),
        const SizedBox(height: 10),
        Text(message, textAlign: TextAlign.center)
      ]));
}

class PageList extends StatefulWidget {
  const PageList(
      {super.key,
      required this.api,
      required this.path,
      required this.tile,
      this.tileWithPrevious,
      this.itemFilter,
      this.header,
      this.padding = const EdgeInsets.fromLTRB(16, 8, 16, 90),
      this.onItemsLoaded,
      this.latestAtBottom = false,
      this.cacheOnPhone = false,
      this.publicCacheOnly = false,
      this.cacheFilter,
      this.singleItem = false,
      this.empty = 'Nothing here yet',
      this.hint = 'New items will appear here.',
      this.olderFirst = false});
  final SankofaApi api;
  final String path, empty, hint;
  final Widget Function(Json, VoidCallback) tile;
  final Widget Function(Json, Json?, VoidCallback)? tileWithPrevious;
  final bool Function(Json)? itemFilter, cacheFilter;
  final Widget? header;
  final EdgeInsetsGeometry padding;
  final bool olderFirst,
      latestAtBottom,
      cacheOnPhone,
      singleItem,
      publicCacheOnly;
  final void Function(List<Json>)? onItemsLoaded;
  @override
  State<PageList> createState() => PageListState();
}

class PageListState extends State<PageList> {
  List<Json> items = [];
  final _readNotifications = <String, Object>{};
  String? next, error;
  bool loading = true, busy = false;
  int generation = 0;
  bool wasOnline = false;

  void connectionChanged() {
    final online = widget.api.signedIn;
    if (widget.cacheOnPhone && !wasOnline && online) reload();
    wasOnline = online;
  }

  @override
  void initState() {
    super.initState();
    wasOnline = widget.api.signedIn;
    widget.api.addListener(connectionChanged);
    reload();
  }

  @override
  void didUpdateWidget(covariant PageList old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path) {
      items = [];
      next = null;
      error = null;
      loading = true;
      reload();
    }
  }

  @override
  void dispose() {
    widget.api.removeListener(connectionChanged);
    super.dispose();
  }

  Future<void> reload({bool preserveHistory = false}) async {
    if (preserveHistory && (loading || busy)) return;
    final gen = ++generation;
    final keepRecent = preserveHistory && items.isNotEmpty;
    final anchor = keepRecent
        ? (widget.olderFirst ? items.last : items.first)['id']
        : null;
    try {
      if (widget.cacheOnPhone && items.isEmpty) {
        final bytes = await widget.api
            .localList(widget.path, publicOnly: widget.publicCacheOnly);
        if (!mounted || gen != generation) return;
        if (bytes != null) {
          final saved = rows(jsonDecode(utf8.decode(bytes)));
          setState(() {
            items = saved;
            next = null;
            loading = false;
            error = null;
          });
        }
      }
      var d = await widget.api.request(widget.path);
      if (widget.cacheOnPhone && mounted && gen == generation) {
        final results = rows(d).where((item) =>
            widget.cacheFilter?.call(item) ??
            (!widget.publicCacheOnly || item['audience'] == 'public'));
        unawaited(widget.api.saveLocalList(
            widget.path, {'results': results.take(50).toList()},
            publicOnly: widget.publicCacheOnly));
      }
      var refreshed = widget.singleItem ? [obj(d)] : rows(d);
      String? following = obj(d)['next'];
      final visited = <String>{widget.path};
      for (var page = 1;
          keepRecent &&
              page < 3 &&
              following != null &&
              !refreshed.any((m) => m['id'] == anchor);
          page++) {
        if (!mounted || gen != generation) return;
        if (!visited.add(following))
          throw ApiException('Invalid pagination loop.');
        d = await widget.api.request(following);
        final ids = refreshed.map((m) => m['id']).toSet();
        final additional = rows(d).where((m) => ids.add(m['id']));
        refreshed = widget.olderFirst
            ? [...additional, ...refreshed]
            : [...refreshed, ...additional];
        following = obj(d)['next'];
      }
      if (keepRecent) {
        final ids = refreshed.map((m) => m['id']).toSet();
        final ordered = widget.olderFirst ? items : items.reversed;
        final retained =
            ordered.takeWhile((m) => !ids.contains(m['id'])).toList();
        if (retained.isNotEmpty &&
            retained.length < items.length &&
            following != null) {
          refreshed = widget.olderFirst
              ? [...retained, ...refreshed]
              : [...refreshed, ...retained.reversed];
          following = next;
        }
      }
      if (mounted && gen == generation) {
        final readIds = items
            .where((m) => m['status'] == 'read')
            .map((m) => m['id'])
            .toSet();
        setState(() {
          items = refreshed
              .map((m) =>
                  readIds.contains(m['id']) ? {...m, 'status': 'read'} : m)
              .map(_withNotificationRead)
              .toList();
          next = following;
          error = null;
          loading = false;
        });
        widget.onItemsLoaded?.call(items);
      }
    } catch (e) {
      if (mounted && gen == generation) {
        setState(() {
          if (e is ApiException && (e.status == 403 || e.status == 404)) {
            if (widget.cacheOnPhone)
              unawaited(widget.api.removeLocalList(widget.path,
                  publicOnly: widget.publicCacheOnly));
            items = [];
            next = null;
          }
          error = items.isNotEmpty && e is ApiException && e.isConnectionIssue
              ? 'Showing saved items. Pull down to reconnect.'
              : '$e';
          loading = false;
        });
      }
    }
  }

  void updateItem(String id, Json? changes) {
    if (!mounted) return;
    final index = items.indexWhere((item) => item['id'] == id);
    if (index < 0) return;
    setState(() {
      if (changes == null) {
        items.removeAt(index);
      } else {
        items[index] = {...items[index], ...changes};
      }
    });
  }

  void notificationRead(String id, Object readAt) {
    if (!mounted) return;
    setState(() {
      _readNotifications[id] = readAt;
      items = items.map(_withNotificationRead).toList();
    });
  }

  Json _withNotificationRead(Json item) {
    final readAt = _readNotifications[item['id']];
    return readAt != null && item['read_at'] == null
        ? {...item, 'read_at': readAt}
        : item;
  }

  void messageEvent(String type, Json payload) {
    if (!mounted) return;
    setState(() {
      if (type == 'chat.message' ||
          type == 'chat.message_edited' ||
          type == 'chat.reaction') {
        final index = items.indexWhere((m) => m['id'] == payload['id']);
        if (index >= 0) {
          items[index] = items[index]['status'] == 'read'
              ? {...payload, 'status': 'read'}
              : payload;
        } else if (type == 'chat.message') {
          items.add(payload);
        }
      } else if (type == 'chat.message_deleted') {
        items = items
            .map((m) => m['id'] == payload['message_id']
                ? {
                    ...m,
                    'is_deleted': true,
                    'body': '',
                    'attachment': null,
                    'reply_to': null,
                    'reactions': []
                  }
                : m)
            .toList();
      } else if (type == 'chat.status') {
        final ids = payload['message_ids'] as List? ?? [];
        items = items
            .map((m) => m['is_mine'] == true &&
                    m['status'] != 'read' &&
                    ids.contains(m['id'])
                ? {...m, 'status': payload['status']}
                : m)
            .toList();
      }
    });
  }

  Future<void> more() async {
    if (busy || next == null) return;
    setState(() => busy = true);
    final gen = generation;
    try {
      final d = await widget.api.request(next!);
      if (mounted && gen == generation) {
        setState(() {
          final ids = items.map((item) => item['id']).toSet();
          final extra = rows(d)
              .where((r) => ids.add(r['id']))
              .map(_withNotificationRead)
              .toList();
          items =
              widget.olderFirst ? [...extra, ...items] : [...items, ...extra];
          next = obj(d)['next'];
        });
        widget.onItemsLoaded?.call(items);
      }
    } catch (e) {
      if (mounted && gen == generation) notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) {
    if (loading) return const EchoLoadingRows();
    final filter = widget.itemFilter;
    final shown = filter == null ? items : items.where(filter).toList();
    final prefix = <Widget>[
      if (widget.header != null) widget.header!,
      if (error != null) ...[
        Note(error!, tone: items.isEmpty ? NoteTone.error : NoteTone.warning),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton(onPressed: reload, child: const Text('Try again')),
        ),
      ],
      if (shown.isEmpty && error == null) Empty(widget.empty, widget.hint),
      if (widget.olderFirst && next != null)
        TextButton(
            onPressed: busy ? null : more,
            child: const Text('Earlier messages')),
    ];
    final hasMore = !widget.olderFirst && next != null;
    final count = prefix.length + shown.length + (hasMore ? 1 : 0);
    int visualIndex(int index) =>
        widget.latestAtBottom ? count - 1 - index : index;
    final itemIndices = {
      for (var i = 0; i < shown.length; i++)
        if (shown[i]['id'] != null)
          shown[i]['id']: visualIndex(i + prefix.length),
    };
    return RefreshIndicator(
      onRefresh: reload,
      child: ListView.builder(
        reverse: widget.latestAtBottom,
        padding: widget.padding,
        physics: const AlwaysScrollableScrollPhysics(),
        itemCount: count,
        findChildIndexCallback: (key) =>
            key is ValueKey ? itemIndices[key.value] : null,
        itemBuilder: (context, index) {
          final logical = visualIndex(index);
          if (logical < prefix.length) return prefix[logical];
          final row = logical - prefix.length;
          if (row == shown.length) {
            return Padding(
                padding: const EdgeInsets.all(EchoSpace.lg),
                child: OutlinedButton(
                  onPressed: busy ? null : more,
                  child: Text(busy ? 'Loading…' : 'Load more'),
                ));
          }
          final item = shown[row];
          return KeyedSubtree(
            key: item['id'] == null ? null : ValueKey(item['id']),
            child: widget.tileWithPrevious
                    ?.call(item, row == 0 ? null : shown[row - 1], reload) ??
                widget.tile(item, reload),
          );
        },
      ),
    );
  }
}

class Field {
  const Field(this.key, this.label,
      {this.initial = '',
      this.required = true,
      this.secret = false,
      this.newPassword = false,
      this.otp = false,
      this.max = 200,
      this.lines = 1,
      this.options,
      this.type,
      this.validate});
  final String key, label, initial;
  final bool required, secret, newPassword, otp;
  final int max, lines;
  final Map<String, String>? options;
  final TextInputType? type;
  final String? Function(String)? validate;
}

Future<bool> edit(BuildContext c,
        {required String title,
        required List<Field> fields,
        required Future<void> Function(Json) save,
        String? description,
        String action = 'Save',
        Future<void> Function(Json)? saveDraft,
        Widget? header,
        double fieldGap = 8}) async =>
    await go<bool>(
        c,
        EditPage(
            title: title,
            fields: fields,
            save: save,
            description: description,
            saveDraft: saveDraft,
            header: header,
            fieldGap: fieldGap,
            action: action)) ??
    false;

class EditPage extends StatefulWidget {
  const EditPage(
      {super.key,
      required this.title,
      required this.fields,
      required this.save,
      this.description,
      this.saveDraft,
      this.header,
      this.fieldGap = 8,
      this.action = 'Save'});
  final String title, action;
  final String? description;
  final List<Field> fields;
  final Future<void> Function(Json) save;
  final Future<void> Function(Json)? saveDraft;
  final Widget? header;
  final double fieldGap;
  @override
  State<EditPage> createState() => _EditState();
}

class _EditState extends State<EditPage> with WidgetsBindingObserver {
  final form = GlobalKey<FormState>();
  late final inputs = {
    for (final f in widget.fields) f.key: TextEditingController(text: f.initial)
  };
  bool busy = false;
  final visibleSecrets = <String>{};
  String? error;
  Timer? autosave;
  bool draftChanged = false, saved = false;
  Json get draft => {
        for (final f in widget.fields)
          if (!f.secret && !f.otp) f.key: inputs[f.key]!.text
      };

  @override
  void initState() {
    super.initState();
    if (widget.saveDraft != null) {
      WidgetsBinding.instance.addObserver(this);
      for (final input in inputs.values) {
        input.addListener(scheduleDraft);
      }
    }
  }

  void scheduleDraft() {
    draftChanged = true;
    autosave?.cancel();
    autosave = Timer(const Duration(milliseconds: 400), flushDraft);
  }

  void flushDraft() {
    if (widget.saveDraft == null || !draftChanged || saved || busy) return;
    draftChanged = false;
    unawaited(widget.saveDraft!(draft).catchError((Object _) {
      if (mounted)
        setState(() => error = 'Could not save the draft on this phone.');
    }));
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) flushDraft();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    autosave?.cancel();
    flushDraft();
    for (final c in inputs.values) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> save() async {
    if (busy || !form.currentState!.validate()) return;
    final persist = widget.saveDraft;
    autosave?.cancel();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (persist != null) await persist(draft);
      await widget.save({
        for (final f in widget.fields)
          f.key: f.secret ? inputs[f.key]!.text : inputs[f.key]!.text.trim()
      });
      saved = true;
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext c) => Frame(
      title: widget.title,
      child: Form(
          key: form,
          child: ListView(padding: const EdgeInsets.all(24), children: [
            if (widget.description != null) Note(widget.description!),
            if (widget.header != null) ...[
              const SizedBox(height: EchoSpace.sm),
              widget.header!,
              const SizedBox(height: EchoSpace.md),
            ],
            for (final f in widget.fields) ...[
              Padding(
                  padding: EdgeInsets.symmetric(vertical: widget.fieldGap),
                  child: f.options != null
                      ? DropdownButtonFormField<String>(
                          value: f.options!.containsKey(inputs[f.key]!.text)
                              ? inputs[f.key]!.text
                              : null,
                          isExpanded: true,
                          decoration: InputDecoration(labelText: f.label),
                          items: f.options!.entries
                              .map((e) => DropdownMenuItem(
                                  value: e.key, child: Text(e.value)))
                              .toList(),
                          onChanged: busy
                              ? null
                              : (v) => inputs[f.key]!.text = v ?? '',
                          validator: (v) =>
                              f.required && (v == null || v.isEmpty)
                                  ? 'Choose an option'
                                  : null)
                      : TextFormField(
                          controller: inputs[f.key],
                          enabled: !busy,
                          obscureText:
                              f.secret && !visibleSecrets.contains(f.key),
                          enableSuggestions: !f.secret,
                          autocorrect: !f.secret,
                          maxLength: f.otp ? 6 : f.max,
                          maxLines: f.secret ? 1 : f.lines,
                          keyboardType: f.otp ? TextInputType.number : f.type,
                          autofillHints:
                              f.otp ? const [AutofillHints.oneTimeCode] : null,
                          inputFormatters: f.otp
                              ? [FilteringTextInputFormatter.digitsOnly]
                              : null,
                          decoration: InputDecoration(
                            labelText: f.label,
                            alignLabelWithHint: true,
                            suffixIcon: !f.secret
                                ? null
                                : IconButton(
                                    tooltip: visibleSecrets.contains(f.key)
                                        ? 'Hide password'
                                        : 'Show password',
                                    icon: Icon(visibleSecrets.contains(f.key)
                                        ? Icons.visibility_off_outlined
                                        : Icons.visibility_outlined),
                                    onPressed: () => setState(() {
                                      if (!visibleSecrets.add(f.key))
                                        visibleSecrets.remove(f.key);
                                    }),
                                  ),
                          ),
                          validator: (v) =>
                              f.required && (v ?? '').trim().isEmpty
                                  ? 'This field is required'
                                  : f.otp && (v?.length ?? 0) != 6
                                      ? 'Enter all six digits'
                                      : f.newPassword
                                          ? passwordRequirementsError(v ?? '')
                                          : f.validate?.call(v ?? ''))),
              if (f.newPassword)
                PasswordRequirements(controller: inputs[f.key]!),
            ],
            if (error != null) Note(error!, tone: NoteTone.error),
            const SizedBox(height: 16),
            FilledButton(
                onPressed: busy ? null : save,
                child: Text(busy ? 'Please wait…' : widget.action))
          ])));
}
