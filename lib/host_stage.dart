import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

import 'models.dart';
import 'party_state.dart';
import 'strings.dart';
import 'youtube_host.dart';
import 'playback/auto_dj.dart';
import 'playback/playback.dart';
import 'playback/local_audio.dart';
import 'playback/native_adapters.dart';

// The host can't start playback when the queue is empty or when none of its
// songs match a platform this party plays — explain which, so the button
// never just sits there disabled with no next step.
String? startHint(Party party) {
  if (party.currentSong != null) return null;
  if (party.queue.every((entry) => entry.votes == 0)) {
    return 'Add a song below or let guests scan the QR code.';
  }
  if (!canSkip(party)) {
    return 'These songs only work with music apps this party doesn’t use. '
        'Add a YouTube song to get started.';
  }
  return null;
}

bool canSkip(Party party) =>
    party.queue.any((entry) => entry.playable && entry.votes > 0);

// "Mixing into X" plus, once tempo matching is active, the BPM/rate detail —
// pure so it's testable without pumping a widget.
String mixStatusText({required bool german, required MixStatus status}) {
  final base = german
      ? 'Mischt zu ${status.title}'
      : 'Mixing into ${status.title}';
  final out = status.outgoingBpm?.round(), inn = status.incomingBpm?.round();
  if (status.rate == 1 || out == null || inn == null) return base;
  return '$base · $out → $inn BPM · ×${status.rate.toStringAsFixed(2)}';
}

String upNextText({required bool german, required String title}) =>
    german ? 'Als Nächstes: $title' : 'Up next: $title';

class YouTubeMusicButton extends StatelessWidget {
  const YouTubeMusicButton(this.videoId, {super.key});
  final String videoId;

  @override
  Widget build(BuildContext context) => TextButton.icon(
    icon: const Icon(Icons.open_in_new),
    label: Text(context.tr('Open YouTube Music')),
    onPressed: () async {
      final url = Uri.https('music.youtube.com', '/watch', {'v': videoId});
      try {
        if (await launchUrl(url, mode: LaunchMode.externalApplication)) return;
      } catch (_) {
        // The device may have no handler for external links.
      }
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.tr('Could not open YouTube Music.')),
            action: SnackBarAction(
              label: context.tr('Copy link'),
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: url.toString())),
            ),
          ),
        );
      }
    },
  );
}

class HostStage extends StatefulWidget {
  const HostStage({super.key, required this.state});
  final PartyState state;
  @override
  State<HostStage> createState() => _HostStageState();
}

class _HostStageState extends State<HostStage> with WidgetsBindingObserver {
  final youtubeKey = GlobalKey();
  late final YoutubePlayback youtube;
  late final HostPlayback player;
  AutoDjMixer get mixer => player.mixer;
  bool picking = false;
  @override
  void initState() {
    super.initState();
    youtube = YoutubePlayback(() async {
      await WidgetsBinding.instance.endOfFrame;
      final target = youtubeKey.currentContext;
      if (target != null && target.mounted) {
        await Scrollable.ensureVisible(target, alignment: 0.1);
      }
    }, () => mixer.enabled ? mixer.fade : Duration.zero);
    player = HostPlayback(
      widget.state,
      [
        if (!kIsWeb) youtube,
        if (spotifyTest && !kIsWeb) SpotifyPlayback(widget.state.api),
      ],
      onSkipped: (song) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              content: Text(
                context.german
                    ? 'Hier nicht verfügbar. „${song.title}“ übersprungen.'
                    : 'Unavailable here. Skipped “${song.title}”.',
              ),
            ),
          );
      },
    );
    WidgetsBinding.instance.addObserver(this);
    unawaited(_keepAwake(true));
    unawaited(_loadAutoDj());
  }

  Future<void> _switchPlayer(bool youtubeMode) async {
    final state = widget.state;
    if (youtubeMode == state.youtubeMode) return;
    if (youtubeMode && player.playing && !player.paused) {
      await player.togglePause();
      if (!mounted || !player.paused) return;
    }
    state.youtubeMode = youtubeMode;
    if (!youtubeMode &&
        state.remoteConnected &&
        state.party?.currentSong != null) {
      await state.perform(() => state.reportPlaying(null));
    }
    state.changed();
  }

  Future<void> _keepAwake(bool enable) async {
    try {
      await WakelockPlus.toggle(enable: enable);
    } catch (_) {
      // Playback also works on devices that refuse a wake lock.
    }
  }

  Future<void> _loadAutoDj() async {
    try {
      final storage = widget.state.api.storage;
      final enabled = await storage.read(key: 'autoDj');
      final seconds = int.tryParse(
        await storage.read(key: 'fadeSeconds') ?? '',
      );
      final align = await storage.read(key: 'alignBeats');
      if (!mounted) return;
      setState(() {
        mixer.enabled = enabled != 'off';
        if (seconds != null) {
          mixer.fade = Duration(seconds: seconds.clamp(1, 16));
        }
        mixer.alignBeats = align != 'off';
      });
    } catch (_) {
      // Defaults also work when device storage is unavailable.
    }
  }

  Future<void> _save(String key, String value) async {
    try {
      await widget.state.api.storage.write(key: key, value: value);
    } catch (_) {
      // Keep using this session's settings.
    }
  }

  Future<void> _settings() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    builder: (context) => StatefulBuilder(
      builder: (context, update) => ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 28),
        children: [
          Text(
            context.tr('Transitions'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 16),
          Text('${context.tr('Fade length')} · ${mixer.fade.inSeconds} s'),
          Slider(
            min: 1,
            max: 16,
            divisions: 15,
            value: mixer.fade.inSeconds.toDouble(),
            label: '${mixer.fade.inSeconds} s',
            onChanged: (v) =>
                update(() => mixer.fade = Duration(seconds: v.round())),
            onChangeEnd: (v) => _save('fadeSeconds', v.round().toString()),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(context.tr('Align local beats')),
            subtitle: Text(
              context.tr(
                'Match nearby tempos and line up beats when the rhythm is clear.',
              ),
            ),
            value: mixer.alignBeats,
            onChanged: (v) {
              update(() => mixer.alignBeats = v);
              unawaited(_save('alignBeats', v ? 'on' : 'off'));
            },
          ),
          const SizedBox(height: 12),
          Text(
            context.tr(
              kIsWeb
                  ? 'Files stay on this device. Auto DJ only mixes your local queue.'
                  : 'Local files crossfade. YouTube fades between videos.',
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Done')),
          ),
        ],
      ),
    ),
  );

  Future<void> _pickFiles() async {
    setState(() => picking = true);
    try {
      final tracks = await pickAudio();
      player.addFiles(tracks);
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('Could not open files. Choose MP3, WAV or FLAC.'),
          ),
          action: SnackBarAction(
            label: context.tr('Try again'),
            onPressed: _pickFiles,
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => picking = false);
    }
  }

  Future<void> _library() => showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.8,
      child: ListenableBuilder(
        listenable: player,
        builder: (context, _) {
          final pending = player.pending.toSet();
          final tracks = [
            ...player.pending,
            ...player.library.where((track) => !pending.contains(track)),
          ];
          return ListView.builder(
            itemCount: tracks.length + 2,
            itemBuilder: (context, index) {
              if (index == 0) {
                return Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        context.tr('Local library'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        context.tr(
                          kIsWeb
                              ? 'Files stay on this device. Auto DJ only mixes your local queue.'
                              : 'Files stay on this device for this party. Queued files play before the next guest request.',
                        ),
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          FilledButton.icon(
                            icon: const Icon(Icons.library_music_outlined),
                            onPressed: () {
                              Navigator.pop(context);
                              _pickFiles();
                            },
                            label: Text(context.tr('Add files')),
                          ),
                          if (widget.state.isOwner &&
                              player.canPlayParty &&
                              !mixer.mixing)
                            OutlinedButton(
                              onPressed: player.busy
                                  ? null
                                  : () {
                                      Navigator.pop(context);
                                      player.next(partyOnly: true);
                                    },
                              child: Text(context.tr('Play party queue')),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              }
              final i = index - 1;
              if (i == tracks.length) {
                return SafeArea(
                  top: false,
                  child: TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(context.tr('Done')),
                  ),
                );
              }
              final track = tracks[i];
              final queued = i < player.pending.length;
              final current = track == mixer.current || track == mixer.incoming;
              return ListTile(
                leading: current
                    ? const Icon(Icons.equalizer)
                    : queued
                    ? Text('${i + 1}')
                    : const Icon(Icons.music_note),
                title: Text(
                  track.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: current
                    ? null
                    : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (i != 0 || !queued)
                            IconButton(
                              tooltip: context.tr('Play next'),
                              icon: const Icon(Icons.playlist_play),
                              onPressed: player.busy
                                  ? null
                                  : () => player.queue(track, first: true),
                            ),
                          IconButton(
                            tooltip: context.tr(
                              queued ? 'Remove from queue' : 'Add to queue',
                            ),
                            icon: Icon(
                              queued
                                  ? Icons.remove_circle_outline
                                  : Icons.add_circle_outline,
                            ),
                            onPressed: player.busy
                                ? null
                                : () => player.queue(track, remove: queued),
                          ),
                        ],
                      ),
              );
            },
          );
        },
      ),
    ),
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if ((state == AppLifecycleState.paused ||
            state == AppLifecycleState.hidden) &&
        player.active == youtube &&
        !player.paused) {
      unawaited(player.togglePause());
    }
    if (state == AppLifecycleState.resumed) unawaited(widget.state.refresh());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    player.dispose();
    unawaited(_keepAwake(false));
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: player,
    builder: (context, _) {
      final party = widget.state.party!;
      final qr = SizedBox(
        width: 152,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (party.joinUrl != null)
              Container(
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Semantics(
                  label: context.german
                      ? 'Scannen und beitreten: ${party.joinUrl}'
                      : 'Scan to join at ${party.joinUrl}',
                  child: QrImageView(
                    data: party.joinUrl!,
                    size: 140,
                    backgroundColor: Colors.white,
                  ),
                ),
              ),
            const SizedBox(height: 8),
            Text('songvoter.party', style: TextStyle(color: Color(0xffd4ff71))),
            TextButton(
              onPressed: party.joinUrl == null
                  ? null
                  : () async {
                      await Clipboard.setData(
                        ClipboardData(text: party.joinUrl!),
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(context.tr('Invite link copied')),
                          ),
                        );
                      }
                    },
              child: Text(party.code ?? context.tr('Invite expired')),
            ),
            if (party.joinUrl == null)
              TextButton(
                onPressed: () => widget.state.perform(() async {
                  await widget.state.api.request(
                    'POST',
                    '/api/party/inviteLink',
                  );
                  await widget.state.refresh();
                }),
                child: Text(context.tr('Refresh invite')),
              ),
          ],
        ),
      );
      final local = mixer.current;
      final remote = kIsWeb && widget.state.youtubeMode;
      final title = local?.title ?? (kIsWeb ? null : party.currentSong?.title);
      final upcoming =
          player.pending.firstOrNull?.title ??
          (kIsWeb ? null : player.nextSong?.title);
      final showVideo = player.active == youtube;
      final video = Offstage(
        offstage: !showVideo,
        child: youtube.controller == null
            ? const SizedBox.shrink()
            : SizedBox(
                height: 200,
                width: 300,
                child: LayoutBuilder(
                  builder: (context, constraints) => YoutubePlayer(
                    key: youtubeKey,
                    controller: youtube.controller!,
                    aspectRatio: constraints.maxWidth / 200,
                    enableFullScreenOnVerticalDrag: false,
                    autoFullScreen: false,
                  ),
                ),
              ),
      );
      final details = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title ?? context.tr('Ready when you are'),
            style: Theme.of(context).textTheme.titleLarge,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          if (local != null)
            Text(
              '${context.tr('Local library')}${mixer.bpm == null ? '' : ' · ${mixer.bpm!.round()} BPM'}',
            )
          else if (!kIsWeb && party.currentSong != null)
            Text(
              [
                if (spotifyTest && player.active?.platform == 'spotify')
                  context.tr('Playing on Spotify'),
                if (party.currentSong!.artist.isNotEmpty)
                  party.currentSong!.artist,
              ].join(' · '),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
          const SizedBox(height: 8),
          if (mixer.status != null)
            Text(
              mixStatusText(german: context.german, status: mixer.status!),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            )
          else if (upcoming != null)
            Text(
              upNextText(german: context.german, title: upcoming),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            )
          else if (kIsWeb && local == null)
            Text(
              context.tr(
                'Add your MP3s for beat matching and fades. Switch to YouTube for guest requests.',
              ),
            )
          else if (startHint(party) != null && local == null)
            Text(context.tr(startHint(party)!)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (kIsWeb && !player.canAdvance && !player.playing)
                FilledButton.icon(
                  onPressed: picking ? null : _pickFiles,
                  icon: const Icon(Icons.add),
                  label: Text(context.tr('Add local files')),
                )
              else
                FilledButton.icon(
                  onPressed: player.busy || !player.canAdvance
                      ? null
                      : () => player.next(),
                  icon: Icon(
                    title == null
                        ? Icons.play_arrow_rounded
                        : Icons.skip_next_rounded,
                  ),
                  label: Text(
                    context.tr(
                      mixer.mixing
                          ? 'Finish mix'
                          : title == null
                          ? 'Start the music'
                          : 'Next song',
                    ),
                  ),
                ),
              if (player.playing &&
                  (player.error == null ||
                      player.error == HostPlayback.localError))
                OutlinedButton.icon(
                  onPressed: player.busy ? null : player.togglePause,
                  icon: Icon(player.paused ? Icons.play_arrow : Icons.pause),
                  label: Text(context.tr(player.paused ? 'Resume' : 'Pause')),
                )
              else if (!kIsWeb &&
                  party.currentSong != null &&
                  player.error == null)
                OutlinedButton(
                  onPressed: player.busy ? null : player.retry,
                  child: Text(context.tr('Resume this song')),
                ),
            ],
          ),
        ],
      );
      final controls = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (player.busy || picking) const LinearProgressIndicator(),
          if (mixer.mixing)
            ValueListenableBuilder<double>(
              valueListenable: mixer.progress,
              builder: (context, progress, _) => Slider(
                value: progress,
                label:
                    '${context.tr('Crossfade')} ${(progress * 100).round()}%',
                onChanged: mixer.slide,
                onChangeEnd: mixer.release,
                semanticFormatterCallback: (v) =>
                    '${context.tr('Crossfade')} ${(v * 100).round()}%',
              ),
            ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 12,
            runSpacing: 4,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (!kIsWeb || player.library.isNotEmpty)
                TextButton.icon(
                  onPressed: picking
                      ? null
                      : player.library.isEmpty
                      ? _pickFiles
                      : _library,
                  icon: const Icon(Icons.library_music_outlined),
                  label: Text(context.tr('Local library')),
                ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Auto DJ'),
                  const SizedBox(width: 8),
                  Semantics(
                    label: 'Auto DJ',
                    child: Switch(
                      value: mixer.enabled,
                      onChanged: (v) {
                        setState(() => mixer.enabled = v);
                        unawaited(_save('autoDj', v ? 'on' : 'off'));
                      },
                    ),
                  ),
                  IconButton(
                    tooltip: context.tr('Transitions'),
                    icon: const Icon(Icons.tune),
                    onPressed: mixer.enabled ? _settings : null,
                  ),
                ],
              ),
            ],
          ),
          if (player.error != null) ...[
            Text(
              context.tr(player.error!),
              style: const TextStyle(color: Color(0xffffbbac)),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: player.busy ? null : player.retry,
                  child: Text(context.tr('Retry this song')),
                ),
                if (player.blockedVideo case final id?)
                  YouTubeMusicButton(id)
                else
                  TextButton(
                    onPressed: player.busy || !player.canAdvance
                        ? null
                        : player.skipFailed,
                    child: Text(context.tr('Skip song')),
                  ),
              ],
            ),
          ],
        ],
      );
      return Material(
        color: const Color(0xff211d34),
        borderRadius: BorderRadius.circular(24),
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final wide = constraints.maxWidth >= 740;
              final stacked = constraints.maxWidth < (kIsWeb ? 500 : 355);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (kIsWeb) ...[
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Wrap(
                        spacing: 8,
                        runSpacing: 4,
                        children: [
                          for (final external in [false, true])
                            ChoiceChip(
                              selected: remote == external,
                              showCheckmark: false,
                              avatar: Icon(
                                external
                                    ? Icons.smart_display_outlined
                                    : Icons.library_music_outlined,
                                size: 18,
                              ),
                              label: Text(
                                context.tr(
                                  external ? 'YouTube player' : 'Local MP3s',
                                ),
                              ),
                              onSelected: player.busy || picking
                                  ? null
                                  : (_) => _switchPlayer(external),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!kIsWeb && !wide) video,
                  if (!wide && showVideo) const SizedBox(height: 12),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!kIsWeb && wide) video,
                      if (wide && showVideo) const SizedBox(width: 16),
                      Expanded(
                        flex: 4,
                        child: remote
                            ? YoutubeHost(
                                state: widget.state,
                                hasFiles: player.library.isNotEmpty,
                              )
                            : kIsWeb
                            ? Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [details, controls],
                              )
                            : details,
                      ),
                      if (!stacked) ...[const SizedBox(width: 12), qr],
                    ],
                  ),
                  if (!kIsWeb) controls,
                  if (stacked) Center(child: qr),
                ],
              );
            },
          ),
        ),
      );
    },
  );
}
