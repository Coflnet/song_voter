import 'dart:async';

import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'api.dart';
import 'import_sheet.dart';
import 'models.dart';
import 'party_state.dart';
import 'playback/remote.dart'
    if (dart.library.js_interop) 'playback/remote_web.dart';
import 'strings.dart';

Uri youtubeLink(List<String> ids, [String? playlist]) {
  if (playlist == null && ids.length > 1) {
    return Uri.parse(
      'https://www.youtube.com/watch_videos?video_ids=${ids.join(',')}',
    );
  }
  return Uri.https('www.youtube.com', '/watch', {
    'v': ids.first,
    'list': ?playlist,
  });
}

Future<void> openYoutube(
  PartyState state,
  List<String> ids, {
  String? playlist,
  bool newTab = false,
}) async {
  if (!newTab &&
      state.remoteConnected &&
      command({'action': 'open', 'ids': ids, 'playlist': playlist})) {
    return;
  }
  await launchUrl(youtubeLink(ids, playlist), webOnlyWindowName: '_blank');
}

class YoutubeHost extends StatefulWidget {
  const YoutubeHost({super.key, required this.state, required this.hasFiles});
  final PartyState state;
  final bool hasFiles;

  @override
  State<YoutubeHost> createState() => _YoutubeHostState();
}

class _YoutubeHostState extends State<YoutubeHost> {
  PartyState get state => widget.state;
  late final VoidCallback stopListening;
  String? status, video, notice;
  bool music = false, reporting = false;

  static const endpoint = '/api/party/playlist/youtube';
  bool available = false, linked = false, saving = false;
  String? playlist, synced, syncError;

  @override
  void initState() {
    super.initState();
    stopListening = listenToPlayer(_report);
    state.addListener(_changed);
    unawaited(_playlist('GET'));
  }

  @override
  void dispose() {
    state.removeListener(_changed);
    stopListening();
    if (state.remoteConnected) command({'action': 'disconnect'});
    state.remoteConnected = false;
    super.dispose();
  }

  void _report(Map<String, dynamic> data) {
    final result = data['status'];
    if (result == 'missing') {
      setState(
        () => notice = 'Check the player tab. This control is unavailable.',
      );
      return;
    }
    if (result == 'detached') {
      final wasConnected = state.remoteConnected;
      notice = state.remoteConnected
          ? null
          : 'Select the YouTube tab using the extension first.';
      state.remoteConnected = false;
      status = video = null;
      if (wasConnected && !reporting && state.party?.currentSong != null) {
        unawaited(_publish(null));
      }
    } else {
      status = result as String?;
      video = data['id'] as String?;
      music = data['music'] == true;
      state.remoteConnected = true;
      notice = null;
    }
    state.changed();
  }

  void _send(String action) {
    if (!command({'action': action})) {
      setState(() {
        state.remoteConnected = false;
        notice = 'Install Remote, then reload this tab and reconnect.';
      });
    }
  }

  Song? get match {
    if (video == null) return null;
    return state.party?.queue
        .where((e) => e.song.youtubeId == video)
        .firstOrNull
        ?.song;
  }

  // Reuse party refreshes for membership and vote changes. Never send an
  // unrelated video ID, or advance the party because a control was pressed.
  void _changed() {
    if (!mounted || !state.isOwner || !state.youtubeMode || state.busy) return;
    final party = state.party!;
    if (state.remoteConnected &&
        !reporting &&
        status != 'paused' &&
        status != 'waiting' &&
        match?.id != party.currentSong?.id) {
      unawaited(_publish(match?.id));
      return;
    }
    if (!reporting &&
        available &&
        linked &&
        !saving &&
        syncError == null &&
        synced != party.youtubeQueue.join(',')) {
      unawaited(_playlist('POST'));
    }
  }

  Future<void> _publish(String? id) async {
    reporting = true;
    try {
      await state.reportPlaying(id);
    } catch (_) {
      if (mounted) {
        setState(
          () => notice = 'Could not update the party. Retrying on refresh.',
        );
      }
      return;
    } finally {
      reporting = false;
    }
    if (mounted) {
      if (notice != null) setState(() => notice = null);
      _changed();
    }
  }

  Future<void> _playlist(String method) async {
    final signature = state.party!.youtubeQueue.join(',');
    setState(() {
      saving = true;
      syncError = null;
    });
    try {
      final result = await state.api.request(
        method,
        method == 'POST' ? '$endpoint/sync' : endpoint,
      );
      if (!mounted) return;
      available = result['available'] == true;
      linked = result['connected'] == true;
      playlist = result['playlistId'] as String?;
      synced = method == 'POST' ? signature : null;
      if (!linked && method == 'POST') {
        notice = 'Reconnect YouTube to resume sync.';
      }
    } catch (e) {
      syncError = e is ApiError
          ? e.message
          : 'Could not sync. Check your connection.';
    } finally {
      if (mounted) setState(() => saving = false);
    }
    _changed();
  }

  Future<void> _authorize() async {
    final language = context.german ? 'de' : 'en';
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(context.tr('Sync a private playlist?')),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.tr(
                'Google will ask for YouTube editing access. SongVoter creates one private playlist named after this party and updates its first 30 requests as votes and guests change. Manual edits may be replaced.',
              ),
            ),
            const SizedBox(height: 12),
            Text(
              context.tr(
                'Sync runs while this view is open. Stop sync to remove its access here and keep the playlist in YouTube.',
              ),
            ),
            if (widget.hasFiles)
              Text(
                context.tr(
                  'Signing in reloads this tab. You will need to select your local files again.',
                ),
              ),
            _guide(privacy: true),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr('Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('Agree and connect Google')),
          ),
        ],
      ),
    );
    if (mounted && confirm == true) {
      await state.perform(
        () => authorizeMusic(state.api, 'youtube', language, playlist: true),
      );
    }
  }

  Widget _guide({bool privacy = false}) {
    final path =
        '${context.german ? '/de' : ''}/remote/${privacy ? 'privacy/' : ''}';
    return TextButton.icon(
      onPressed: () => launchUrl(
        Uri.https('songvoter.party', path),
        webOnlyWindowName: '_blank',
      ),
      icon: const Icon(Icons.open_in_new, size: 16),
      label: Text(context.tr(privacy ? 'Privacy' : 'Get Remote')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final party = state.party!;
    final ids = party.youtubeQueue;
    final connected = state.remoteConnected;
    final current = match;
    final player = music ? 'YouTube Music' : 'YouTube';
    final title = connected
        ? current?.title ??
              context.tr(
                video == null
                    ? 'Waiting for playback'
                    : 'Playing outside the queue',
              )
        : context.tr('Play requests on YouTube');
    final useSaved =
        linked &&
        playlist != null &&
        synced == ids.join(',') &&
        syncError == null;
    final newTab = connected && music && !useSaved && ids.length > 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (connected)
          Text(
            '$player · ${context.tr(status == 'playing'
                ? 'Playing'
                : status == 'paused'
                ? 'Paused'
                : 'Connected')}',
            style: const TextStyle(color: Color(0xffd4ff71)),
          ),
        Text(
          title,
          style: Theme.of(context).textTheme.titleLarge,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        const SizedBox(height: 8),
        if (connected)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              IconButton(
                tooltip: context.tr('Previous'),
                onPressed: () => _send('previous'),
                icon: const Icon(Icons.skip_previous),
              ),
              IconButton.filled(
                tooltip: context.tr('Play or pause'),
                onPressed: () => _send('toggle'),
                icon: Icon(
                  status == 'playing' ? Icons.pause : Icons.play_arrow,
                ),
              ),
              IconButton(
                tooltip: context.tr('Next'),
                onPressed: () => _send('next'),
                icon: const Icon(Icons.skip_next),
              ),
              TextButton(
                onPressed: () => _send('disconnect'),
                child: Text(context.tr('Disconnect player')),
              ),
            ],
          ),
        if (connected) const SizedBox(height: 8),
        if (ids.isEmpty)
          Text(context.tr('Add a song below or let guests scan the QR code.'))
        else ...[
          FilledButton.icon(
            onPressed: () => openYoutube(
              state,
              ids,
              playlist: useSaved ? playlist : null,
              newTab: newTab,
            ),
            icon: const Icon(Icons.playlist_play),
            label: Text(
              '${context.tr(useSaved
                  ? 'Play saved playlist'
                  : newTab
                  ? 'Open in new YouTube tab'
                  : 'Open queue')} · ${ids.length}',
            ),
          ),
          if (!useSaved)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(
                context.tr(
                  ids.length > 1
                      ? 'YouTube opens an unlisted queue. Reopen it for new votes.'
                      : 'YouTube handles playback in its own tab.',
                ),
              ),
            ),
        ],
        if (!connected) ...[
          const SizedBox(height: 12),
          Text(
            context.tr(
              'For live controls, click Remote in a playing YouTube or YouTube Music tab. Connecting shares its video ID and playback state here. Guests see matching requests.',
            ),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              OutlinedButton(
                onPressed: () => _send('connect'),
                child: Text(context.tr('Connect player')),
              ),
              _guide(),
              _guide(privacy: true),
            ],
          ),
        ],
        if (notice != null)
          Text(
            context.tr(notice!),
            style: const TextStyle(color: Color(0xffffbbac)),
          ),
        if (available || linked || syncError != null)
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (linked)
                Text(
                  context.tr(
                    saving
                        ? 'Syncing…'
                        : synced != null && syncError == null
                        ? 'Private playlist synced'
                        : 'Sync paused',
                  ),
                ),
              if (available || linked)
                TextButton(
                  onPressed: saving
                      ? null
                      : linked
                      ? () => _playlist('DELETE')
                      : _authorize,
                  child: Text(
                    context.tr(linked ? 'Stop sync' : 'Sync private playlist'),
                  ),
                ),
              if (syncError != null) ...[
                Text(context.tr(syncError!)),
                TextButton(
                  onPressed: () => _playlist('GET'),
                  child: Text(context.tr('Try again')),
                ),
              ],
            ],
          ),
      ],
    );
  }
}
