import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:share_plus/share_plus.dart';
import '../community/video_feed.dart';
import '../community/composer.dart';
import '../community/echo_cards.dart';
import '../community/echo_updates.dart';
import '../community/gallery.dart';
import '../api.dart';
import '../language.dart';
import '../compact_ui.dart';
import '../ui.dart';
import 'people.dart';

String countLabel(dynamic value, String singular, String plural) =>
    '${compactCount(value)} ${value == 1 ? singular : plural}';

String compactCount(dynamic value) {
  final count = value is num ? value : 0;
  if (count < 1000) return '$count';
  final scale = count >= 1000000 ? 1000000 : 1000;
  final shortened =
      (count / scale).toStringAsFixed(1).replaceFirst(RegExp(r'\.0$'), '');
  return '$shortened${scale == 1000 ? 'K' : 'M'}';
}

const reportCategories = {
  'spam': 'Spam',
  'harassment': 'Harassment',
  'scam': 'Scam or impersonation',
  'unsafe': 'Unsafe content',
  'privacy': 'Privacy violation',
  'other': 'Other',
};

Future<void> report(
    BuildContext c, SankofaApi api, String type, String id) async {
  final sent = await edit(
    c,
    title: type == 'post'
        ? EchoWords.reportEcho
        : 'Report ${type == 'user' ? 'account' : type}',
    action: 'Send report',
    description:
        'The moderation team can see your report and the item you select.',
    fields: const [
      Field('category', 'Reason', initial: 'other', options: reportCategories),
      Field('reason', 'Context for the moderators',
          max: 1000, lines: 5, required: false),
    ],
    save: (d) async {
      final reason = d['reason'] as String;
      await api.request('moderation/reports/', method: 'POST', data: {
        ...d,
        'reason': reason.isEmpty
            ? reportCategories[d['category']] ?? 'Other'
            : reason,
        'target_type': type,
        'target_id': id,
      });
    },
  );
  if (sent && c.mounted) notice(c, 'Report sent. Track it in My reports.');
}

Future<void> recordPostActivity(SankofaApi api, String id, String event,
    {int seconds = 0}) async {
  try {
    await api.request('social/posts/$id/activity/',
        method: 'POST',
        data: {'event': event, 'watch_seconds': seconds.clamp(0, 90)});
  } catch (_) {
    // Metrics must not interrupt viewing or sharing.
  }
}

String postLink(SankofaApi api, String id) =>
    '${api.resolve('').origin}/community/echoes/$id/';

String? sharedPostId(Uri uri, SankofaApi api) {
  final parts = uri.pathSegments.where((p) => p.isNotEmpty).toList();
  final pattern =
      RegExp(r'^[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}$');
  if (uri.scheme == 'sankofa' &&
      uri.host == 'post' &&
      parts.length == 1 &&
      pattern.hasMatch(parts.first)) return parts.first;
  if ((uri.scheme == 'https' || uri.scheme == 'http') &&
      parts.length == 3 &&
      parts[0] == 'community' &&
      ['posts', 'echoes'].contains(parts[1]) &&
      pattern.hasMatch(parts.last) &&
      uri.origin == api.resolve('').origin) return parts.last;
  return null;
}

class CommunityPage extends StatefulWidget {
  const CommunityPage({super.key, required this.api, this.selected = true});
  final SankofaApi api;
  final bool selected;
  @override
  State<CommunityPage> createState() => _CommunityState();
}

class _CommunityState extends State<CommunityPage> {
  String tab = 'discover';
  final list = GlobalKey<PageListState>();
  bool get stories => tab == 'stories';
  late final EchoUpdates updates = EchoUpdates(widget.api, updateEcho);
  final pending = <String>{};
  bool composing = false;

  Future<void> updateEcho(String id) async {
    if (!widget.selected || stories || !pending.add(id)) return;
    try {
      final updated = obj(await widget.api.request('social/posts/$id/'));
      if (mounted && !stories) {
        // The detail API omits the feed's redistributor and ordering.
        updated.remove('reposted_by');
        list.currentState?.updateItem(id, updated);
      }
    } on ApiException catch (error) {
      if (mounted && [403, 404].contains(error.status))
        list.currentState?.updateItem(id, null);
    } finally {
      pending.remove(id);
    }
  }

  @override
  void didUpdateWidget(covariant CommunityPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selected != oldWidget.selected) {
      updates.watch(
          widget.selected && !stories ? (list.currentState?.items ?? []) : []);
    }
  }

  @override
  void dispose() {
    updates.dispose();
    super.dispose();
  }

  Future<void> create({required bool story, EchoComposerMedia? media}) async {
    if (composing) return;
    composing = true;
    try {
      final posted = await composeCommunity(context, widget.api,
          story: story, initialMedia: media);
      if (!posted || !mounted) return;
      final nextTab = story ? 'stories' : 'discover';
      if (nextTab == tab) {
        await list.currentState?.reload();
      } else {
        updates.watch([]);
        setState(() => tab = nextTab);
      }
    } finally {
      composing = false;
    }
  }

  @override
  Widget build(BuildContext c) {
    final search =
        obj(widget.api.me['features'])['echo_search_and_saves'] == true;
    final theme = Theme.of(c);
    final scheme = theme.colorScheme;
    final tabs = SegmentedButton<String>(
      showSelectedIcon: false,
      expandedInsets: EdgeInsets.zero,
      style: ButtonStyle(
        animationDuration: EchoMotion.duration(c, EchoMotion.quick),
        padding: const WidgetStatePropertyAll(
            EdgeInsets.symmetric(horizontal: EchoSpace.xs)),
      ),
      segments: const [
        ButtonSegment(value: 'discover', label: EchoLabel('Feed', maxLines: 1)),
        ButtonSegment(
            value: 'following', label: EchoLabel('Following', maxLines: 1)),
        ButtonSegment(
            value: 'stories', label: EchoLabel('Status', maxLines: 1)),
      ],
      selected: {tab},
      onSelectionChanged: (selection) {
        updates.watch([]);
        setState(() => tab = selection.first);
      },
    );
    final composerShape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(EchoSpace.panelRadius),
      side: BorderSide(color: scheme.outlineVariant),
    );
    final createLabel = stories ? 'Add to Status' : EchoWords.createEcho;
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 2, 8, 2),
        child: LayoutBuilder(builder: (context, constraints) {
          final longestLabel = ['Feed', 'Following', 'Status']
              .map((label) =>
                  singleLineTextWidth(c, label, theme.textTheme.labelLarge))
              .reduce((a, b) => a > b ? a : b);
          final tabWidth = (longestLabel + EchoSpace.lg) * 3;
          final inlineMenu = constraints.maxWidth >= tabWidth + EchoSpace.touch;
          final inlineSearch =
              search && constraints.maxWidth >= tabWidth + EchoSpace.touch * 2;
          final menu = PopupMenuButton<String>(
            tooltip: tr(c, 'Community options'),
            icon: const Icon(Icons.more_vert),
            onSelected: (value) async {
              if (value == 'status') {
                await create(story: true);
                return;
              }
              await go<void>(
                c,
                switch (value) {
                  'search' => EchoSearchPage(api: widget.api),
                  'reports' => MyReportsPage(api: widget.api),
                  'saved' => EchoSearchPage(api: widget.api, saved: true),
                  _ => MyInsightsPage(api: widget.api),
                },
              );
            },
            itemBuilder: (_) => [
              if (!stories)
                const PopupMenuItem(
                    value: 'status', child: EchoLabel('Add to Status')),
              if (search && !inlineSearch)
                const PopupMenuItem(
                    value: 'search', child: EchoLabel('Search Echoes')),
              if (search)
                const PopupMenuItem(
                    value: 'saved', child: EchoLabel('Saved Echoes')),
              const PopupMenuItem(
                  value: 'insights', child: EchoLabel('My Insights')),
              const PopupMenuItem(
                  value: 'reports', child: EchoLabel('My reports')),
            ],
          );
          return Column(children: [
            Row(children: [
              Expanded(
                child: constraints.maxWidth < tabWidth
                    ? SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(width: tabWidth, child: tabs),
                      )
                    : tabs,
              ),
              if (inlineSearch)
                IconButton(
                  tooltip: tr(c, 'Search Echoes'),
                  icon: const Icon(Icons.search),
                  onPressed: () => go(c, EchoSearchPage(api: widget.api)),
                ),
              if (inlineMenu) menu,
            ]),
            const SizedBox(height: EchoSpace.xs),
            Row(children: [
              Expanded(
                child: Material(
                  color: scheme.surface,
                  shape: composerShape,
                  clipBehavior: Clip.antiAlias,
                  child: Row(children: [
                    Expanded(
                      child: InkWell(
                        onTap: () => create(story: stories),
                        child: ConstrainedBox(
                          constraints:
                              const BoxConstraints(minHeight: EchoSpace.touch),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: EchoSpace.md,
                                vertical: EchoSpace.xs),
                            child: Align(
                              alignment: AlignmentDirectional.centerStart,
                              child: Text(tr(c, createLabel),
                                  style: theme.textTheme.titleSmall),
                            ),
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr(c, 'Add photos'),
                      icon: Icon(Icons.image_outlined, color: scheme.primary),
                      onPressed: () => create(
                          story: stories, media: EchoComposerMedia.photos),
                    ),
                    IconButton(
                      tooltip: tr(c, 'Add video'),
                      icon:
                          Icon(Icons.videocam_outlined, color: scheme.primary),
                      onPressed: () => create(
                          story: stories, media: EchoComposerMedia.video),
                    ),
                  ]),
                ),
              ),
              if (!inlineMenu) menu,
            ]),
          ]);
        }),
      ),
      const SizedBox(height: EchoSpace.xs),
      Expanded(
          child: PageList(
        key: list,
        api: widget.api,
        path: stories ? 'stories/' : 'social/posts/?feed=$tab',
        cacheOnPhone: !stories,
        publicCacheOnly: true,
        padding: const EdgeInsets.only(bottom: EchoSpace.sm),
        onItemsLoaded: (items) =>
            updates.watch(stories || !widget.selected ? [] : items),
        header: stories ? null : StatusStrip(api: widget.api),
        empty: stories ? 'No status updates yet' : EchoWords.emptyFeed,
        hint: stories
            ? 'Share a photo or a video with your contacts.'
            : 'Choose who can see your Echo when you create it.',
        tile: (p, reload) => PostCard(
            key: ValueKey(p['id']),
            api: widget.api,
            post: p,
            story: stories,
            reload: reload,
            videoContext: () {
              final page = list.currentState;
              return (posts: page?.items ?? [p], next: page?.next);
            }),
      )),
    ]);
  }
}

enum _EchoShareAction { text, card, shareLink, copyLink, chat }

Future<void> shareCommunityPost(
    BuildContext context, SankofaApi api, Json post) async {
  final id = post['id'] as String;
  final canShareLink = post['audience'] != 'private';
  final canShareWriting = canShareWrittenEcho(api, post);
  final selected = await showModalBottomSheet<_EchoShareAction>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    constraints: const BoxConstraints(maxWidth: 560),
    builder: (c) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                  padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                  child: Text(EchoWords.shareEcho,
                      style: Theme.of(c).textTheme.titleLarge)),
              if (canShareWriting) ...[
                ListTile(
                    title: const Text('Share written text'),
                    leading: const Icon(Icons.notes_rounded),
                    onTap: () => Navigator.pop(c, _EchoShareAction.text)),
                ListTile(
                    title: const Text('Share as Echo Card'),
                    leading: const Icon(Icons.image_outlined),
                    subtitle:
                        const Text('Create an image from the original text'),
                    onTap: () => Navigator.pop(c, _EchoShareAction.card)),
              ],
              if (canShareWriting && canShareLink) const Divider(height: 12),
              if (canShareLink) ...[
                ListTile(
                    title: const Text('Share link'),
                    leading: const Icon(Icons.link_rounded),
                    onTap: () => Navigator.pop(c, _EchoShareAction.shareLink)),
                ListTile(
                    title: const Text(EchoWords.copyEchoLink),
                    leading: const Icon(Icons.copy_outlined),
                    onTap: () => Navigator.pop(c, _EchoShareAction.copyLink)),
                ListTile(
                    title: const Text('Send in chat'),
                    leading: const Icon(Icons.chat_outlined),
                    onTap: () => Navigator.pop(c, _EchoShareAction.chat)),
              ],
            ]),
      ),
    ),
  );
  if (!context.mounted || selected == null) return;
  final url = postLink(api, id);
  switch (selected) {
    case _EchoShareAction.card:
      await go(
          context,
          EchoCardPage(
              api: api,
              id: id,
              link: canShareLink ? url : null,
              openOriginal: (c) => go(c, PostDetailPage(api: api, id: id))));
      return;
    case _EchoShareAction.text:
      final result = await shareWrittenEcho(context, api, id);
      if (result == null || result.status == ShareResultStatus.dismissed)
        return;
    case _EchoShareAction.copyLink:
      await Clipboard.setData(ClipboardData(text: url));
      if (context.mounted) notice(context, 'Echo link copied.');
    case _EchoShareAction.chat:
      final contacts =
          await go<Set<String>>(context, ContactSelection(api: api));
      if (!context.mounted || contacts == null || contacts.isEmpty) return;
      final chat = obj(await api.request('messaging/conversations/',
          method: 'POST', data: {'user_id': contacts.first}));
      await api.request('messaging/conversations/${chat['id']}/messages/',
          method: 'POST', data: {'body': url});
      if (context.mounted)
        notice(context, 'Link sent. The original audience still applies.');
    case _EchoShareAction.shareLink:
      final result =
          await Share.share(url, sharePositionOrigin: echoShareOrigin(context));
      if (result.status == ShareResultStatus.dismissed) return;
  }
  if (canShareLink) unawaited(recordPostActivity(api, id, 'share'));
}

Future<void> recordStoryView(SankofaApi api, String id) async {
  try {
    await api.request('stories/$id/view/', method: 'POST', replayable: true);
  } catch (_) {
    // Opening a status remains possible if the view receipt is delayed.
  }
}

Future<void> replyToStory(
    BuildContext context, SankofaApi api, String id) async {
  final sent = await edit(
    context,
    title: 'Reply privately',
    action: 'Send reply',
    fields: const [Field('body', 'Message', max: 1000, lines: 4)],
    save: (data) async {
      await api.request('stories/$id/reply/', method: 'POST', data: data);
    },
  );
  if (sent && context.mounted)
    notice(context, 'Reply sent to your private chat.');
}

class PostCard extends StatefulWidget {
  const PostCard(
      {super.key,
      required this.api,
      required this.post,
      this.story = false,
      required this.reload,
      this.detail = false,
      this.savedFeed = false,
      this.videoContext,
      this.videoPath});
  final SankofaApi api;
  final Json post;
  final bool story, detail, savedFeed;
  final VoidCallback reload;
  final ({List<Json> posts, String? next}) Function()? videoContext;
  final String? videoPath;
  @override
  State<PostCard> createState() => _PostState();
}

class _PostState extends State<PostCard> {
  bool busy = false, followBusy = false, expandedBody = false;
  Json actionChanges = {};
  Json get p => {...widget.post, ...actionChanges};

  @override
  void didUpdateWidget(covariant PostCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!busy && !identical(oldWidget.post, widget.post)) actionChanges = {};
  }

  String get id => p['id'] as String;
  String get path => '${widget.story ? 'stories' : 'social/posts'}/$id/';

  Future<void> act(String endpoint, bool remove) async {
    if (busy) return;
    final (flag, countKey) = switch (endpoint) {
      'repost' => ('reposted_by_me', 'repost_count'),
      'like' => ('liked_by_me', 'like_count'),
      'bookmark' => ('saved_by_me', null),
      _ => ('reacted_by_me', null),
    };
    final before = actionChanges;
    final oldPost = widget.post;
    final count = (p[countKey] as num?)?.toInt() ?? 0;
    setState(() {
      busy = true;
      actionChanges = {
        ...actionChanges,
        flag: !remove,
        if (countKey != null)
          countKey: (count + (remove ? -1 : 1)).clamp(0, 1 << 31),
      };
    });
    if (!EchoMotion.reduced(context))
      unawaited(HapticFeedback.selectionClick());
    try {
      final response = obj(await widget.api
          .request('$path$endpoint/', method: remove ? 'DELETE' : 'POST'));
      if (!mounted) return;
      setState(() => actionChanges = {
            ...actionChanges,
            flag: response[flag] is bool ? response[flag] : !remove,
            if (countKey != null && response['count'] is num)
              countKey: response['count'],
          });
      if (widget.story ||
          endpoint == 'bookmark' && remove && widget.savedFeed ||
          endpoint == 'repost' &&
              remove &&
              obj(widget.post['reposted_by'])['user_id'] == widget.api.userId) {
        widget.reload();
      }
    } catch (e) {
      if (!mounted) return;
      setState(
          () => actionChanges = identical(widget.post, oldPost) ? before : {});
      notice(context, e);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> toggleFollow() async {
    if (followBusy) return;
    final wasFollowing = p['is_following_by_me'] == true;
    setState(() {
      followBusy = true;
      actionChanges = {
        ...actionChanges,
        'is_following_by_me': !wasFollowing,
      };
    });
    try {
      final response = obj(await widget.api.request(
        'social/follow/\${p['author'] ?? p['owner']}/',
        method: wasFollowing ? 'DELETE' : 'POST',
      ));
      if (mounted) {
        setState(() {
          actionChanges = {
            ...actionChanges,
            'is_following_by_me': response['following'] == true,
          };
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          actionChanges = {
            ...actionChanges,
            'is_following_by_me': wasFollowing,
          };
        });
        notice(context, error);
      }
    } finally {
      if (mounted) setState(() => followBusy = false);
    }
  }

  Future<void> openVideo() async {
    final feed = widget.videoContext?.call();
    final posts = feed?.posts ?? [p];
    final fallback =
        widget.story ? 'stories/?media=video' : 'social/posts/?media=video';
    await go(
        context,
        VideoFeedPage(
          api: widget.api,
          story: widget.story,
          onShare: (context, post) =>
              shareCommunityPost(context, widget.api, post),
          onComments: (context, post) async {
            await go(context, CommentsPage(api: widget.api, post: post));
          },
          onStoryReply: (context, post) =>
              replyToStory(context, widget.api, post['id'] as String),
          posts: posts.any((post) => post['id'] == id)
              ? List<Json>.of(posts)
              : [p, ...posts],
          startId: id,
          nextPage: feed == null ? (widget.videoPath ?? fallback) : feed.next,
          onWatched: widget.story
              ? null
              : (postId, seconds) {
                  if (seconds > 0)
                    unawaited(recordPostActivity(widget.api, postId, 'view',
                        seconds: seconds));
                },
        ));
    if (mounted) widget.reload();
  }

  Future<void> openGallery(int index) async {
    final media = rows(p['media']);
    final pictures = media.where((item) => item['kind'] == 'photo').toList();
    if (pictures.isEmpty) return;
    final pic =
        media[index]['kind'] == 'photo' ? pictures.indexOf(media[index]) : 0;
    if (widget.story) {
      if (p['owner'] != widget.api.userId)
        unawaited(recordStoryView(widget.api, id));
    } else {
      unawaited(recordPostActivity(widget.api, id, 'view'));
    }
    await go(
        context,
        EchoGallery(
            api: widget.api,
            media: pictures,
            start: pic,
            cachePublic: !widget.story && p['audience'] == 'public'));
  }

  Future<void> openPost() async {
    await go(
        context,
        PostDetailPage(
            api: widget.api,
            id: id,
            story: widget.story,
            initial: widget.story ? widget.post : null));
    if (mounted) widget.reload();
  }

  @override
  Widget build(BuildContext c) {
    final p = this.p;
    final mine = (p['author'] ?? p['owner']) == widget.api.userId;
    final name = mine ? 'You' : personName(obj(p['creator']));
    final audiences = widget.story ? storyAudiences : feedAudiences;
    final reposter = obj(p['reposted_by']);
    final media = rows(p['media']);
    final canCard = !widget.story && canShareWrittenEcho(widget.api, p);
    final redistributor =
        reposter['user_id'] == widget.api.userId ? 'You' : personName(reposter);
    final label =
        media.isNotEmpty && media.every((item) => item['kind'] == 'video')
            ? 'video'
            : media.length == 1 && media.first['kind'] == 'photo'
                ? 'picture'
                : EchoWords.echo;
    final reEchoed = p['reposted_by_me'] == true;
    final saved = p['saved_by_me'] == true;
    final theme = Theme.of(c);
    final creator = obj(p['creator']);
    final audience = audiences[p['audience']] ?? 'Audience unavailable';
    final body = '${p['body'] ?? ''}';
    final bodyStyle = theme.textTheme.bodyLarge?.copyWith(height: 1.36);
    return Container(
        margin: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: AppTheme.warmPanel(c),
          border: Border.all(color: theme.colorScheme.outlineVariant),
          borderRadius: BorderRadius.circular(22),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Padding(
              padding: const EdgeInsets.fromLTRB(14, 12, 6, 8),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (reposter.isNotEmpty)
                      Padding(
                          padding: const EdgeInsets.only(bottom: 5),
                          child: Text(
                              '$redistributor ${EchoWords.reEchoed} this $label.',
                              style: Theme.of(c).textTheme.labelMedium)),
                    Row(children: [
                      PhotoAvatar(api: widget.api, person: creator, size: 38),
                      const SizedBox(width: EchoSpace.sm),
                      Expanded(
                          child: InkWell(
                              onTap: mine
                                  ? null
                                  : () => go(
                                      c,
                                      PersonPage(
                                          api: widget.api,
                                          id: '${p['author'] ?? p['owner']}')),
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            Theme.of(c).textTheme.titleMedium),
                                    const SizedBox(height: 2),
                                    Row(children: [
                                      if (creator['username'] is String) ...[
                                        Flexible(
                                            child: Text(
                                                '@${creator['username']}',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style:
                                                    theme.textTheme.bodySmall)),
                                        const SizedBox(width: EchoSpace.xs),
                                      ],
                                      Tooltip(
                                        message: audience,
                                        child: Icon(
                                            p['audience'] == 'public'
                                                ? Icons.public
                                                : Icons.lock_outline,
                                            size: 13,
                                            semanticLabel: audience),
                                      ),
                                      const SizedBox(width: EchoSpace.xs),
                                      Flexible(
                                          child: Text(
                                        widget.story
                                            ? dateLabel(p['expires_at'])
                                            : relativeDateLabel(
                                                p['created_at']),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: theme.textTheme.bodySmall,
                                      )),
                                    ]),
                                  ]))),
                      if (!mine &&
                          !widget.story &&
                          (p['can_follow'] == true ||
                              p['is_following_by_me'] == true))
                        TextButton(
                          onPressed: followBusy ? null : toggleFollow,
                          style: TextButton.styleFrom(
                            visualDensity: VisualDensity.compact,
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                          ),
                          child: Text(
                            followBusy
                                ? '…'
                                : p['is_following_by_me'] == true
                                    ? 'Following'
                                    : 'Follow',
                          ),
                        ),
                      PopupMenuButton<String>(
                          tooltip: 'Echo options',
                          icon: const Icon(Icons.more_horiz, size: 20),
                          onSelected: (v) async {
                            if (v == 'edit') {
                              if (await composeCommunity(c, widget.api,
                                  item: p,
                                  story: widget.story)) widget.reload();
                            }
                            if (v == 'delete' &&
                                await confirm(
                                    c,
                                    widget.story
                                        ? 'Delete status?'
                                        : EchoWords.deletePrompt,
                                    'It will be removed for everyone.') &&
                                c.mounted)
                              await attempt(c, () async {
                                await widget.api.request(
                                    '${widget.story ? 'stories' : 'social/posts'}/${p['id']}/',
                                    method: 'DELETE');
                                widget.reload();
                              });
                            if (v == 'report' && c.mounted)
                              await report(c, widget.api,
                                  widget.story ? 'story' : 'post', p['id']);
                            if (v == 'insights' && c.mounted)
                              await go(
                                  c, PostInsightsPage(api: widget.api, id: id));
                            if (v == 'card' && c.mounted)
                              await go(
                                  c,
                                  EchoCardPage(
                                      api: widget.api,
                                      id: id,
                                      link: p['audience'] == 'private'
                                          ? null
                                          : postLink(widget.api, id),
                                      openOriginal: (context) => go(
                                          context,
                                          PostDetailPage(
                                              api: widget.api, id: id))));
                            if (v == 'original' && c.mounted) await openPost();
                          },
                          itemBuilder: (_) => [
                                if (mine)
                                  PopupMenuItem(
                                      value: 'edit',
                                      child: Text(widget.story
                                          ? 'Edit status'
                                          : EchoWords.editEcho)),
                                if (mine)
                                  PopupMenuItem(
                                      value: 'delete',
                                      child: Text(widget.story
                                          ? 'Delete status'
                                          : EchoWords.deleteEcho)),
                                if (canCard)
                                  const PopupMenuItem(
                                      value: 'card',
                                      child: Text('Preview Echo Card')),
                                if (reposter.isNotEmpty)
                                  const PopupMenuItem(
                                      value: 'original',
                                      child: Text(EchoWords.viewOriginal)),
                                if (mine && !widget.story)
                                  const PopupMenuItem(
                                      value: 'insights',
                                      child: Text(EchoWords.echoAnalytics)),
                                if (!mine)
                                  PopupMenuItem(
                                      value: 'report',
                                      child: Text(widget.story
                                          ? 'Report status'
                                          : EchoWords.reportEcho))
                              ])
                    ]),
                  ])),
          if (body.isNotEmpty)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 2, 14, 12),
              child: widget.detail
                  ? SelectableText(body, style: bodyStyle)
                  : LayoutBuilder(builder: (context, constraints) {
                      final measure = TextPainter(
                        text: TextSpan(text: body, style: bodyStyle),
                        textDirection: Directionality.of(context),
                        textScaler: MediaQuery.textScalerOf(context),
                        maxLines: 5,
                      )..layout(maxWidth: constraints.maxWidth);
                      final long = measure.didExceedMaxLines;
                      measure.dispose();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          InkWell(
                              onTap: openPost,
                              child: Text(
                                body,
                                style: bodyStyle,
                                maxLines: long && !expandedBody ? 5 : null,
                                overflow: long && !expandedBody
                                    ? TextOverflow.ellipsis
                                    : null,
                              )),
                          if (long)
                            TextButton(
                              onPressed: () =>
                                  setState(() => expandedBody = !expandedBody),
                              child:
                                  Text(expandedBody ? 'See less' : 'See more'),
                            ),
                        ],
                      );
                    }),
            ),
          if (media.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 4, bottom: 10),
              child: CommunityMedia(
                api: widget.api,
                media: media,
                cachePublic: !widget.story && p['audience'] == 'public',
                onPhoto: openGallery,
                onVideo: openVideo,
              ),
            ),
          if (widget.story)
            Padding(
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (widget.story && mine)
                        TextButton.icon(
                          onPressed: () =>
                              go(c, StatusViewersPage(api: widget.api, id: id)),
                          icon: const Icon(Icons.visibility_outlined),
                          label: const Text('Viewers and likes'),
                        ),
                      if (widget.story && !mine)
                        Wrap(children: [
                          if (!widget.detail)
                            TextButton(
                                onPressed: openPost,
                                child: const Text('Open status')),
                          TextButton.icon(
                              onPressed: busy
                                  ? null
                                  : () =>
                                      act('react', p['reacted_by_me'] == true),
                              icon: Icon(p['reacted_by_me'] == true
                                  ? Icons.favorite
                                  : Icons.favorite_border),
                              label: Text(p['reacted_by_me'] == true
                                  ? 'Liked'
                                  : 'Like')),
                          TextButton.icon(
                              onPressed: () => replyToStory(c, widget.api, id),
                              icon: const Icon(Icons.reply),
                              label: const Text('Reply privately')),
                        ]),
                    ])),
          if (!widget.story) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 2),
              child: Text(
                '${countLabel(p['like_count'], 'Like', 'Likes')} · '
                '${countLabel(p['comment_count'], 'Comment', 'Comments')} · '
                '${countLabel(p['repost_count'], EchoWords.reEcho, EchoWords.reEchoes)}',
                style: theme.textTheme.bodySmall,
              ),
            ),
            EchoEngagementRow(actions: [
              EchoAction(
                  'Like',
                  p['liked_by_me'] == true
                      ? Icons.favorite
                      : Icons.favorite_border,
                  busy ? null : () => act('like', p['liked_by_me'] == true),
                  selected: p['liked_by_me'] == true,
                  warmHighlight: true,
                  tooltip: p['liked_by_me'] == true ? 'Unlike' : null),
              EchoAction('Comment', Icons.chat_bubble_outline, () async {
                unawaited(recordPostActivity(widget.api, id, 'view'));
                await go(c, CommentsPage(api: widget.api, post: p));
                if (mounted) {
                  setState(() => actionChanges = {});
                  widget.reload();
                }
              }),
              if (!mine && p['audience'] != 'private')
                EchoAction(EchoWords.reEcho, Icons.repeat_rounded,
                    busy ? null : () => act('repost', reEchoed),
                    selected: reEchoed,
                    tooltip: reEchoed ? EchoWords.undoReEcho : null),
              if (p['audience'] != 'private' || canCard)
                EchoAction(
                    'Share',
                    Icons.share_outlined,
                    () =>
                        attempt(c, () => shareCommunityPost(c, widget.api, p))),
              if (p['saved_by_me'] is bool)
                EchoAction(
                    'Save',
                    saved ? Icons.bookmark : Icons.bookmark_border,
                    busy ? null : () => act('bookmark', saved),
                    selected: saved,
                    tooltip: saved ? 'Remove from Saved Echoes' : null),
            ]),
          ],
        ]));
  }
}

class CommentsPage extends StatefulWidget {
  const CommentsPage({super.key, required this.api, required this.post});
  final SankofaApi api;
  final Json post;
  @override
  State<CommentsPage> createState() => _CommentsState();
}

class _CommentsState extends State<CommentsPage> {
  final list = GlobalKey<PageListState>();
  String get path => 'social/posts/${widget.post['id']}/comments/';
  @override
  Widget build(BuildContext c) => Frame(
      title: 'Comments',
      fab: FloatingActionButton.extended(
          onPressed: () async {
            if (await edit(c, title: 'Add a comment', fields: const [
              Field('body', 'Your comment', max: 1000, lines: 4)
            ], save: (d) async {
              await widget.api.request(path, method: 'POST', data: d);
            })) list.currentState?.reload();
          },
          icon: const Icon(Icons.add_comment_outlined),
          label: const EchoLabel('Comment')),
      child: PageList(
          key: list,
          api: widget.api,
          path: path,
          header: Note('${widget.post['body']}'),
          empty: 'Start the conversation',
          hint: 'Be the first to leave a comment.',
          tile: (p, reload) => Card(
              child: ListTile(
                  minVerticalPadding: EchoSpace.sm,
                  title: Text('${p['body']}'),
                  subtitle: Text(p['author'] == widget.api.userId
                      ? 'You'
                      : personName(obj(p['creator']))),
                  trailing: PopupMenuButton<String>(
                    onSelected: (value) async {
                      if (value == 'report') {
                        await report(
                            c, widget.api, 'comment', p['id'] as String);
                      } else if (await confirm(c, 'Delete comment?',
                              'This comment will be removed.') &&
                          c.mounted) {
                        await attempt(c, () async {
                          await widget.api
                              .request('$path${p['id']}/', method: 'DELETE');
                          reload();
                        });
                      }
                    },
                    itemBuilder: (_) => [
                      if (p['author'] != widget.api.userId)
                        const PopupMenuItem(
                            value: 'report', child: Text('Report')),
                      if (p['author'] == widget.api.userId ||
                          widget.post['author'] == widget.api.userId)
                        const PopupMenuItem(
                            value: 'delete', child: Text('Delete')),
                    ],
                  )))));
}

class PostDetailPage extends StatefulWidget {
  const PostDetailPage(
      {super.key,
      required this.api,
      required this.id,
      this.story = false,
      this.initial});
  final SankofaApi api;
  final String id;
  final bool story;
  final Json? initial;
  @override
  State<PostDetailPage> createState() => _PostDetailState();
}

class _PostDetailState extends State<PostDetailPage> {
  late Future<Json> data = fetch(initial: widget.initial);
  late final updates = EchoUpdates(widget.api, (_) {
    if (mounted) setState(() => data = fetch());
  });

  @override
  void dispose() {
    if (!widget.story) updates.dispose();
    super.dispose();
  }

  bool recorded = false;

  Future<Json> fetch({Json? initial}) async {
    final post = initial ??
        obj(await widget.api.request(
            '${widget.story ? 'stories' : 'social/posts'}/${widget.id}/'));
    if (widget.story && !recorded && post['owner'] != widget.api.userId) {
      recorded = true;
      unawaited(recordStoryView(widget.api, widget.id));
    }

    if (!widget.story &&
        !recorded &&
        rows(post['media']).every((file) => file['kind'] != 'video')) {
      recorded = true;
      unawaited(recordPostActivity(widget.api, widget.id, 'view'));
    }
    if (mounted && !widget.story) updates.watch([post]);
    return post;
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: widget.story ? 'Status' : EchoWords.echoDetails,
        child: FutureBuilder<Json>(
            future: data,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!snapshot.hasData)
                return Center(
                  child: TextButton(
                      onPressed: () => setState(() => data = fetch()),
                      child: Text(widget.story
                          ? 'Status unavailable · Try again'
                          : '${EchoWords.unavailable} · Try again')),
                );
              return ListView(padding: const EdgeInsets.all(16), children: [
                PostCard(
                    api: widget.api,
                    post: snapshot.data!,
                    story: widget.story,
                    detail: true,
                    reload: () => setState(() => data = fetch())),
              ]);
            }),
      );
}

class StatusViewersPage extends StatelessWidget {
  const StatusViewersPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;

  @override
  Widget build(BuildContext context) => Frame(
        title: 'Viewers and likes',
        child: PageList(
          api: api,
          path: 'stories/$id/viewers/',
          empty: 'No views yet',
          hint: 'People who open or like this status will appear here.',
          tile: (item, _) {
            final person = obj(item['person']);
            final liked = item['liked'] == true;
            return ListTile(
              leading: PhotoAvatar(api: api, person: person),
              title: Text(personName(person)),
              subtitle: Text(dateLabel(item['viewed_at'])),
              trailing: Icon(liked ? Icons.favorite : Icons.visibility_outlined,
                  semanticLabel:
                      liked ? 'Liked this status' : 'Viewed this status'),
            );
          },
        ),
      );
}

class ProfilePostsPage extends StatefulWidget {
  const ProfilePostsPage({super.key, required this.api, required this.userId});
  final SankofaApi api;
  final String userId;

  @override
  State<ProfilePostsPage> createState() => _ProfilePostsState();
}

class _ProfilePostsState extends State<ProfilePostsPage> {
  String section = 'all';

  @override
  Widget build(BuildContext context) {
    final supported =
        obj(widget.api.me['features'])['echo_search_and_saves'] == true;
    return Frame(
      title: 'Profile Echoes',
      child: Column(children: [
        if (supported)
          Padding(
              padding: const EdgeInsets.all(EchoSpace.sm),
              child: Wrap(
                spacing: EchoSpace.sm,
                children: [
                  for (final (key, title) in [
                    ('all', 'All'),
                    ('original', 'Echoes'),
                    ('reposts', 'ReEchoes'),
                    ('photo', 'Media'),
                    ('video', 'Videos')
                  ])
                    ChoiceChip(
                        label: Text(title),
                        selected: section == key,
                        onSelected: (_) => setState(() => section = key)),
                ],
              )),
        Expanded(
            child: PageList(
          api: widget.api,
          path: Uri(path: 'social/posts/', queryParameters: {
            'profile': widget.userId,
            if (['original', 'reposts'].contains(section)) 'feed': section,
            if (['photo', 'video'].contains(section)) 'media': section,
          }).toString(),
          empty: EchoWords.emptyProfile,
          hint: 'Echoes you can see will appear here.',
          tile: (post, reload) =>
              PostCard(api: widget.api, post: post, reload: reload),
        )),
      ]),
    );
  }
}

class MyReportsPage extends StatelessWidget {
  const MyReportsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext context) => Frame(
        title: 'My reports',
        child: PageList(
            api: api,
            path: 'moderation/reports/',
            empty: 'No reports',
            hint: 'Reports you submit and their status appear here.',
            tile: (r, _) => ListTile(
                  title: Text(
                      '${reportCategories[r['category']] ?? 'Report'} · ${r['target_type'] == 'post' ? EchoWords.echo : r['target_type']}'),
                  subtitle: Text(dateLabel(r['created_at'])),
                  trailing: Text(switch (r['status']) {
                    'resolved' => 'Reviewed',
                    'reviewing' => 'In review',
                    _ => 'Submitted',
                  }),
                )),
      );
}

class MyInsightsPage extends StatelessWidget {
  const MyInsightsPage({super.key, required this.api});
  final SankofaApi api;
  @override
  Widget build(BuildContext context) => Frame(
        title: 'My Insights',
        child: PageList(
            api: api,
            path: 'social/posts/?feed=mine',
            empty: EchoWords.emptyProfile,
            hint: 'Performance for your Echoes and videos appears here.',
            tile: (p, _) => ListTile(
                  title: Text(
                      '${p['body']}'.trim().isEmpty
                          ? 'Media Echo'
                          : '${p['body']}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis),
                  subtitle: Text(dateLabel(p['created_at'])),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => go(context,
                      PostInsightsPage(api: api, id: p['id'] as String)),
                )),
      );
}

class PostInsightsPage extends StatefulWidget {
  const PostInsightsPage({super.key, required this.api, required this.id});
  final SankofaApi api;
  final String id;
  @override
  State<PostInsightsPage> createState() => _InsightsState();
}

class _InsightsState extends State<PostInsightsPage> {
  late Future<Json> result = load();

  Future<Json> load() async =>
      obj(await widget.api.request('social/posts/${widget.id}/insights/'));

  @override
  Widget build(BuildContext context) => Frame(
        title: EchoWords.echoAnalytics,
        child: FutureBuilder<Json>(
            future: result,
            builder: (c, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Center(child: CircularProgressIndicator());
              }
              if (!snapshot.hasData)
                return Center(
                  child: TextButton(
                      onPressed: () => setState(() => result = load()),
                      child: const Text('Unable to load insights · Try again')),
                );
              final values = snapshot.data!;
              final metrics = {
                'Echo Views': '${values['views']}',
                'Unique viewers': '${values['unique_viewers']}',
                if ((values['video_plays'] as num? ?? 0) > 0) ...{
                  'Watch time': '${values['watch_seconds']} s',
                  'Completion rate': '${values['completion_rate']}%',
                },
                'Likes': '${values['likes']}',
                'Comments': '${values['comments']}',
                'Shares': '${values['shares']}',
                EchoWords.reEchoes: '${values['reposts']}',
              };
              return ListView(padding: const EdgeInsets.all(16), children: [
                const Note(
                    'Views, watch time and shares cover the last 30 days. Repeat views and shares by the same person count once per day.'),
                for (final m in metrics.entries)
                  ListTile(title: Text(m.key), trailing: Text(m.value)),
              ]);
            }),
      );
}

class StatusStrip extends StatefulWidget {
  const StatusStrip({super.key, required this.api});
  final SankofaApi api;
  @override
  State<StatusStrip> createState() => _StatusStripState();
}

class _StatusStripState extends State<StatusStrip> {
  late Future<List<Json>> statuses = load();
  Future<List<Json>> load() async => rows(await widget.api.request('stories/'));

  @override
  Widget build(BuildContext c) => FutureBuilder<List<Json>>(
        future: statuses,
        builder: (c, data) {
          final items = data.data ?? [];
          return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (items.isNotEmpty)
                  SizedBox(
                    height: MediaQuery.textScalerOf(c).scale(11) + 42,
                    child: ListView.separated(
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      scrollDirection: Axis.horizontal,
                      itemCount: items.length,
                      itemBuilder: (c, index) {
                        final item = items[index];
                        final name = item['owner'] == widget.api.userId
                            ? 'You'
                            : personName(obj(item['creator']));
                        return SizedBox(
                            width: 58,
                            child: InkWell(
                              onTap: () async {
                                await go(
                                    c,
                                    PostDetailPage(
                                        api: widget.api,
                                        id: item['id'] as String,
                                        story: true,
                                        initial: item));
                                if (mounted) setState(() => statuses = load());
                              },
                              child: Column(children: [
                                PhotoAvatar(
                                    api: widget.api,
                                    person: obj(item['creator']),
                                    size: 32),
                                Text(name,
                                    style: Theme.of(c).textTheme.bodySmall,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis),
                              ]),
                            ));
                      },
                    ),
                  ),
              ]);
        },
      );
}

class EchoSearchPage extends StatefulWidget {
  const EchoSearchPage({super.key, required this.api, this.saved = false});
  final SankofaApi api;
  final bool saved;
  @override
  State<EchoSearchPage> createState() => _EchoSearchState();
}

class _EchoSearchState extends State<EchoSearchPage> {
  final input = TextEditingController();
  Timer? delay;
  String query = '', media = 'all';
  final recent = <String>[];

  void search(String value, {bool remember = false}) {
    delay?.cancel();
    final term = value.trim();
    if (remember && term.length >= 2) {
      recent.remove(term);
      recent.insert(0, term);
      if (recent.length > 7) recent.removeLast();
    }
    setState(() => query = term);
  }

  @override
  void dispose() {
    delay?.cancel();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Frame(
        title: widget.saved ? 'Saved Echoes' : 'Search Echoes',
        child: Column(children: [
          if (!widget.saved)
            Padding(
              padding: const EdgeInsets.all(EchoSpace.lg),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: input,
                      maxLength: 80,
                      textInputAction: TextInputAction.search,
                      onChanged: (value) {
                        delay?.cancel();
                        delay = Timer(const Duration(milliseconds: 400),
                            () => search(value));
                      },
                      onSubmitted: (value) => search(value, remember: true),
                      decoration: InputDecoration(
                        counterText: '',
                        prefixIcon: const Icon(Icons.search),
                        labelText: 'Search writing or #hashtags',
                        suffixIcon: IconButton(
                            tooltip: 'Clear search',
                            onPressed: () {
                              input.clear();
                              search('');
                            },
                            icon: const Icon(Icons.clear)),
                      ),
                    ),
                    const SizedBox(height: EchoSpace.sm),
                    Wrap(spacing: EchoSpace.sm, children: [
                      for (final (key, label) in [
                        ('all', 'All'),
                        ('photo', 'Pictures'),
                        ('video', 'Videos')
                      ])
                        ChoiceChip(
                            label: Text(label),
                            selected: media == key,
                            onSelected: (_) => setState(() => media = key)),
                    ]),
                    if (query.isEmpty && recent.isNotEmpty) ...[
                      Row(children: [
                        const Expanded(child: Text('Recent searches')),
                        TextButton(
                            onPressed: () => setState(recent.clear),
                            child: const Text('Clear history')),
                      ]),
                      Wrap(spacing: EchoSpace.sm, children: [
                        for (final item in recent)
                          ActionChip(
                              label: Text(item),
                              onPressed: () {
                                input.text = item;
                                search(item, remember: true);
                              }),
                      ]),
                    ],
                  ]),
            ),
          Expanded(
              child: !widget.saved && query.length < 2
                  ? const SingleChildScrollView(
                      child: Empty('Find an Echo',
                          'Search for words or a hashtag. Use two characters or more.'))
                  : PageList(
                      api: widget.api,
                      path: Uri(path: 'social/posts/', queryParameters: {
                        if (widget.saved) 'feed': 'saved',
                        if (!widget.saved) 'q': query,
                        if (media != 'all') 'media': media,
                      }).toString(),
                      padding:
                          const EdgeInsets.symmetric(vertical: EchoSpace.sm),
                      empty: widget.saved
                          ? 'No saved Echoes'
                          : 'No matching Echoes',
                      hint: widget.saved
                          ? 'Save an Echo to find it here.'
                          : 'Try different words or choose another media filter.',
                      tile: (post, reload) => PostCard(
                          api: widget.api,
                          post: post,
                          reload: reload,
                          savedFeed: widget.saved),
                    )),
        ]),
      );
}
