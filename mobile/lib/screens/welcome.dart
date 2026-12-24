import 'package:flutter/material.dart';
import '../language.dart';

import '../ui.dart';

class EchoStartup extends StatelessWidget {
  const EchoStartup(
      {super.key,
      required this.connecting,
      required this.message,
      this.retry,
      this.signIn});

  final bool connecting;
  final String message;
  final VoidCallback? retry, signIn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final motion = EchoMotion.duration(context, EchoMotion.startup);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(EchoSpace.xl),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 360),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                TweenAnimationBuilder<double>(
                  tween: Tween(
                      begin: connecting && motion != Duration.zero ? 0 : 1,
                      end: 1),
                  duration: motion,
                  child: const EchoLogo(size: 88),
                  builder: (context, progress, logo) => SizedBox.square(
                    dimension: 142,
                    child: Stack(alignment: Alignment.center, children: [
                      for (final offset in [0.0, .22])
                        if (progress > offset && progress < 1)
                          Container(
                            width: 92 + 46 * (progress - offset),
                            height: 92 + 46 * (progress - offset),
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                  color: theme.colorScheme.secondary
                                      .withOpacity((1 - progress) * .55),
                                  width: 1.5),
                            ),
                          ),
                      logo!,
                    ]),
                  ),
                ),
                Text(EchoBrand.name, style: theme.textTheme.headlineLarge),
                const SizedBox(height: EchoSpace.sm),
                const Text(EchoBrand.tagline, textAlign: TextAlign.center),
                const SizedBox(height: EchoSpace.xl),
                if (connecting)
                  const LinearProgressIndicator(
                      semanticsLabel: 'Connecting to Echo'),
                const SizedBox(height: EchoSpace.md),
                Semantics(
                    liveRegion: true,
                    child: Text(message, textAlign: TextAlign.center)),
                if (retry != null) ...[
                  const SizedBox(height: EchoSpace.lg),
                  FilledButton(
                      onPressed: retry, child: const Text('Try again')),
                  if (signIn != null)
                    TextButton(
                        onPressed: signIn,
                        child: const Text('Sign in with account details')),
                ],
              ]),
            ),
          ),
        ),
      ),
    );
  }
}

class EchoIntroduction extends StatefulWidget {
  const EchoIntroduction({super.key, required this.finish});
  final VoidCallback finish;

  @override
  State<EchoIntroduction> createState() => _EchoIntroductionState();
}

class _EchoIntroductionState extends State<EchoIntroduction> {
  static const lessons = [
    (
      icon: Icons.forum_outlined,
      title: 'Find your people',
      description:
          'Start a private chat, join a group, or send a voice note when words on a screen aren’t enough.'
    ),
    (
      icon: Icons.auto_awesome_outlined,
      title: 'Make it Echo',
      description:
          'Echo your own writing, photos, or videos. ReEcho something worth sharing and give credit to the person who created it.'
    ),
    (
      icon: Icons.shield_outlined,
      title: 'Choose who sees it',
      description:
          'Set who can find or message you. Choose an audience for each Echo and decide whether viewers can download or share a copy.'
    ),
    (
      icon: Icons.insights_outlined,
      title: 'See what connects',
      description:
          'Use your insights to see how your Echoes are doing. Find your account tools and feature availability in You.'
    ),
  ];
  int page = 0;
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final lesson = lessons[page];
    return Scaffold(
      body: SafeArea(
          child: Center(
              child: SingleChildScrollView(
        padding: const EdgeInsets.all(EchoSpace.xl),
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 450),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(children: [
                  const EchoLogo(size: 36),
                  const SizedBox(width: EchoSpace.sm),
                  Expanded(
                      child: Text(EchoBrand.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleLarge)),
                  TextButton(
                      onPressed: widget.finish, child: const EchoLabel('Skip')),
                ]),
                const SizedBox(height: EchoSpace.xxl),
                AnimatedSwitcher(
                  duration: EchoMotion.duration(context),
                  child: Column(
                      key: ValueKey(page),
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        DecoratedBox(
                          decoration: BoxDecoration(
                              color: theme.colorScheme.secondaryContainer,
                              borderRadius: const BorderRadiusDirectional.only(
                                topStart: Radius.circular(36),
                                topEnd: Radius.circular(20),
                                bottomStart: Radius.circular(20),
                                bottomEnd: Radius.circular(36),
                              )),
                          child: SizedBox(
                            width: double.infinity,
                            height: 148,
                            child: Icon(lesson.icon,
                                size: 68,
                                color: theme.colorScheme.onSecondaryContainer),
                          ),
                        ),
                        const SizedBox(height: EchoSpace.xl),
                        Text(lesson.title,
                            style: theme.textTheme.headlineLarge
                                ?.copyWith(color: theme.colorScheme.primary)),
                        const SizedBox(height: EchoSpace.sm),
                        Text(lesson.description,
                            style: theme.textTheme.bodyLarge),
                      ]),
                ),
                const SizedBox(height: EchoSpace.xl),
                Text('${page + 1} of ${lessons.length}',
                    style: theme.textTheme.labelLarge),
                const SizedBox(height: EchoSpace.sm),
                LinearProgressIndicator(
                    value: (page + 1) / lessons.length,
                    semanticsLabel: 'Introduction progress'),
                const SizedBox(height: EchoSpace.xl),
                FilledButton(
                  onPressed: page == lessons.length - 1
                      ? widget.finish
                      : () => setState(() => page++),
                  child: Text(
                      page == lessons.length - 1 ? 'Get started' : 'Continue'),
                ),
                if (page > 0)
                  TextButton(
                      onPressed: () => setState(() => page--),
                      child: const EchoLabel('Back')),
              ],
            )),
      ))),
    );
  }
}
