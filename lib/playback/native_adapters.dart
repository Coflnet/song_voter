import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:spotify_sdk/spotify_sdk.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart' as youtube;

import '../api.dart';
import '../models.dart';
import 'auto_dj.dart';
import 'playback.dart';

// Private test builds must also target a separately enabled test API.
const spotifyTest = bool.fromEnvironment('SPOTIFY_TEST');

class _YoutubeController extends youtube.YoutubePlayerController {
  _YoutubeController({required super.params});

  @override
  Future<double> get duration async {
    final seconds = await super.duration;
    // The web bridge keys concurrent video data and duration replies by
    // millisecond. A collision parses as zero, so read duration once alone.
    if (kIsWeb && seconds == 0) return super.duration;
    return seconds;
  }
}

class YoutubePlayback extends PlaybackAdapter {
  YoutubePlayback(this.showPlayer, this.fade);
  final Future<void> Function() showPlayer;
  final Duration Function() fade;
  youtube.YoutubePlayerController? controller;
  final _events = StreamController<PlaybackEvent>.broadcast();
  String? _expected;
  Duration _position = Duration.zero;
  int? _volume;
  int? _lastVolume;
  bool _adjusting = false;

  @override
  String get platform => 'youtube';
  @override
  Stream<PlaybackEvent> get events => _events.stream;

  @override
  Future<void> connect() async {
    if (controller != null) return;
    final player = controller = _YoutubeController(
      params: const youtube.YoutubePlayerParams(
        showFullscreenButton: false,
        enableKeyboard: false,
        playsInline: true,
        origin: 'https://songvoter.party',
      ),
    );
    player.listen((value) {
      final id = _expected;
      if (id == null) return;
      if (value.hasError) {
        if (const {100, 101, 105, 150, 152}.contains(value.error.code)) {
          // The iframe repeats its error during state changes. Skip only once.
          _expected = null;
          _events.add(PlaybackEvent(id, unavailable: true));
          return;
        }
        _events.add(
          PlaybackEvent(
            id,
            error: canResumeAfterError
                ? 'YouTube stopped. Retry to continue where you left off.'
                : 'YouTube cannot play this video here. Retry or skip it.',
          ),
        );
      } else if (value.metaData.videoId == id &&
          value.playerState == youtube.PlayerState.ended) {
        _expected = null;
        _events.add(PlaybackEvent(id, ended: true));
      }
    });
    player.videoStateStream.listen((state) => _adjust(player, state.position));
  }

  // One visible iframe. Follow actual playback time, including pause and seek.
  Future<void> _adjust(
    youtube.YoutubePlayerController player,
    Duration position,
  ) async {
    final meta = player.value.metaData;
    if (_expected != meta.videoId ||
        player.value.hasError ||
        player.value.playerState != youtube.PlayerState.playing) {
      return;
    }
    _position = position;
    if (_adjusting || meta.duration <= Duration.zero) return;
    final window = fadeDuration(fade(), meta.duration) ~/ 2;
    final remaining = meta.duration - position;
    final edge = position < remaining ? position : remaining;
    if (_volume == null && edge >= window) return;
    _adjusting = true;
    try {
      final volume = _volume ?? await player.volume;
      if (_expected != meta.videoId || volume == 0) return;
      _volume = volume;
      final gain = window == Duration.zero
          ? 1
          : equalPowerIncoming(edge.inMicroseconds / window.inMicroseconds);
      final target = (volume * gain).round();
      if (target != _lastVolume) {
        await player.setVolume(target);
        _lastVolume = target;
      }
      if (target == volume) _volume = null;
    } catch (_) {
      // A missed volume command must not interrupt playback.
    } finally {
      _adjusting = false;
    }
  }

  Future<void> _load(youtube.YoutubePlayerController player, String id) {
    // The iframe plugin retains the previous error through buffering.
    player.update(
      error: youtube.YoutubeError.none,
      playerState: youtube.PlayerState.unStarted,
    );
    return player.loadVideoById(
      videoId: id,
      startSeconds: _position.inMilliseconds / 1000,
    );
  }

  @override
  Future<void> play(SongSource source) async {
    await showPlayer();
    final player = controller;
    if (player == null) return;
    _lastVolume = null;
    _expected = source.id;
    _position = Duration.zero;
    await _load(player, source.id);
  }

  @override
  Future<void> pause() => controller!.pauseVideo();
  @override
  bool get canResumeAfterError =>
      controller?.value.error == youtube.YoutubeError.html5Error &&
      _expected != null &&
      _position > Duration.zero;

  @override
  Future<void> resume() async {
    await showPlayer();
    final player = controller;
    if (player == null) return;
    if (canResumeAfterError) {
      await _load(player, _expected!);
    } else {
      await player.playVideo();
    }
  }

  @override
  Future<void> stop() async {
    _expected = null;
    final player = controller;
    if (player == null) return;
    if (fade() > Duration.zero &&
        player.value.playerState == youtube.PlayerState.playing) {
      try {
        final level = await player.volume;
        if (level > 0) {
          _volume ??= level;
          for (var i = 1; i <= 8 && controller != null; i++) {
            await player.setVolume((level * equalPowerOutgoing(i / 8)).round());
            await Future<void>.delayed(const Duration(milliseconds: 75));
          }
        }
      } catch (_) {
        // Still stop the video if the iframe cannot change volume.
      }
    }
    await controller?.stopVideo();
    if (_volume != null) await controller?.setVolume(_volume!);
    _volume = null;
  }

  @override
  Future<void> dispose() async {
    _expected = null;
    final player = controller;
    controller = null;
    await player?.close();
    await _events.close();
  }
}

class SpotifyPlayback extends PlaybackAdapter {
  SpotifyPlayback(this.api);
  final SongVoterApi api;
  final _events = StreamController<PlaybackEvent>.broadcast();
  StreamSubscription<PlayerState>? _subscription;
  String? _expected;
  bool _seenTrack = false;
  @override
  String get platform => 'spotify';
  @override
  Stream<PlaybackEvent> get events => _events.stream;
  @override
  Future<void> connect() async {
    if (_subscription != null) return;
    await authorize(api);
    _subscription = SpotifySdk.subscribePlayerState().listen(
      (state) {
        final expected = _expected;
        if (expected == null) return;
        final matches =
            state.track?.uri == 'spotify:track:$expected' ||
            state.track?.linkedFromUri == 'spotify:track:$expected';
        if (matches && !state.isPaused) _seenTrack = true;
        // App Remote reports completion by changing tracks, or pausing at the end.
        // This uses actual SDK state, so pausing/seeking does not advance a timer.
        final ended =
            _seenTrack &&
            ((!matches && state.track != null) ||
                (state.isPaused &&
                    state.track != null &&
                    state.playbackPosition >= state.track!.duration - 250));
        if (ended) {
          _expected = null;
          _events.add(PlaybackEvent(expected, ended: true));
        }
      },
      onError: (Object _) {
        if (_expected != null) {
          _events.add(
            PlaybackEvent(
              _expected!,
              error: 'Spotify disconnected. Reconnect and retry this song.',
            ),
          );
        }
        unawaited(_subscription?.cancel());
        _subscription = null;
      },
    );
  }

  static Future<void> authorize(SongVoterApi api) async {
    final config =
        await api.request('GET', '/api/config') as Map<String, dynamic>;
    final clientId = config['spotifyClientId'] as String? ?? '';
    if (clientId.isEmpty) {
      throw ApiError(
        'Spotify is not connected to SongVoter yet. You can host with YouTube.',
      );
    }
    if (!await SpotifySdk.isSpotifyInstalled()) {
      throw ApiError(
        'Install Spotify and sign in on this device, then try again.',
      );
    }
    try {
      if (!await SpotifySdk.connectToSpotifyRemote(
        clientId: clientId,
        redirectUrl: 'com.coflnet.songvoter://spotify-callback',
      )) {
        throw ApiError(
          'Open Spotify on this device, then try connecting again.',
        );
      }
      await SpotifySdk.pause();
    } on PlatformException catch (error) {
      if (error.code == 'UserNotAuthorizedException') {
        throw ApiError(
          'Spotify needs permission to play. Approve SongVoter in Spotify or host with YouTube.',
        );
      }
      throw ApiError(
        'Spotify could not connect. Open Spotify, check your Premium account, and try again.',
      );
    }
  }

  @override
  Future<void> play(SongSource source) async {
    _expected = source.id;
    _seenTrack = false;
    await SpotifySdk.play(spotifyUri: 'spotify:track:${source.id}');
  }

  @override
  Future<void> pause() => SpotifySdk.pause();
  @override
  Future<void> resume() => SpotifySdk.resume();
  @override
  Future<void> stop() async {
    _expected = null;
    if (_subscription != null) await SpotifySdk.pause();
  }

  @override
  Future<void> dispose() async {
    await stop();
    await _subscription?.cancel();
    if (_subscription != null) await SpotifySdk.disconnect();
    await _events.close();
  }
}
