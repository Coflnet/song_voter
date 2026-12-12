import 'dart:async';

import 'package:flutter/foundation.dart';

import '../api.dart';
import '../models.dart';
import '../party_state.dart';
import 'auto_dj.dart';

class PlaybackEvent {
  const PlaybackEvent(
    this.sourceId, {
    this.ended = false,
    this.unavailable = false,
    this.error,
  });
  final String sourceId;
  final bool ended, unavailable;
  final String? error;
}

abstract class PlaybackAdapter {
  String get platform;
  Stream<PlaybackEvent> get events;
  Future<void> connect();
  Future<void> play(SongSource source);
  Future<void> pause();
  bool get canResumeAfterError => false;
  Future<void> resume();
  Future<void> stop();
  Future<void> dispose();
}

class HostPlayback extends ChangeNotifier {
  HostPlayback(this.state, this.adapters, {this.onSkipped}) {
    mixer = AutoDjMixer(
      () {
        if (busy || error != null) return;
        if (pending.isNotEmpty || mixer.ended) {
          unawaited(next(automatic: true));
        } else {
          mixer.fadeTail();
        }
      },
      () {
        _cueNext();
        _changed();
      },
    );
    for (final adapter in adapters) {
      _subscriptions.add(
        adapter.events.listen((event) {
          if (active != adapter || _sourceId != event.sourceId) return;
          if (event.unavailable) {
            final party = state.party;
            final song = party?.currentSong;
            if (song == null || party!.version != _playingVersion) return;
            _unavailable.add(song.id);
            error = unavailableError;
            _skipUnavailable();
          } else if (event.error != null) {
            error = event.error;
            _changed();
          } else if (event.ended && !busy && error == null) {
            unawaited(next(expectedVersion: _playingVersion, automatic: true));
          }
        }),
      );
    }
  }

  final PartyState state;
  final void Function(Song)? onSkipped;
  final _unavailable = <String>{};
  static const unavailableError =
      'YouTube can’t play this video here. Try another version or add a local file.';
  String? get blockedVideo => error == unavailableError ? _sourceId : null;
  Song? get nextSong {
    final next = state.party?.nextSong;
    return _unavailable.contains(next?.id) ? null : next;
  }

  final List<PlaybackAdapter> adapters;
  final List<StreamSubscription<PlaybackEvent>> _subscriptions = [];
  late final AutoDjMixer mixer;
  final library = <LocalTrack>[], pending = <LocalTrack>[];
  LocalTrack? _cued;
  Future<Deck?>? _opening;
  PlaybackAdapter? active;
  String? _sourceId, error;
  int? _playingVersion;
  bool busy = false, paused = false, _disposed = false;
  bool get playing => active != null || mixer.playing;
  bool get canAdvance => pending.isNotEmpty || mixer.mixing || canPlayParty;
  bool get canPlayParty =>
      adapters.isNotEmpty &&
      state.party?.queue.any(
            (e) =>
                e.playable && e.votes > 0 && !_unavailable.contains(e.song.id),
          ) ==
          true;

  // The iframe can fail before play() returns. Wait for the active transition.
  void _skipUnavailable() {
    if (_disposed || busy) return;
    if (error == unavailableError &&
        canAdvance &&
        state.party?.version == _playingVersion) {
      onSkipped?.call(state.party!.currentSong!);
      unawaited(next(expectedVersion: _playingVersion, automatic: true));
    } else {
      _changed();
    }
  }

  void _changed() {
    if (!_disposed) notifyListeners();
  }

  void addFiles(List<LocalTrack> tracks) {
    if (_disposed) {
      for (final track in tracks) {
        track.dispose?.call();
      }
      return;
    }
    library.addAll(tracks);
    pending.addAll(tracks);
    _cueNext();
    _changed();
  }

  void queue(LocalTrack track, {bool first = false, bool remove = false}) {
    if (busy || track == mixer.current || track == mixer.incoming) return;
    if (error == localError && track == pending.firstOrNull) error = null;
    pending.remove(track);
    if (!remove) pending.insert(first ? 0 : pending.length, track);
    _cueNext();
    _changed();
  }

  // Decode the next track while the current one is playing. A reordered or
  // abandoned cue must release its native source even if it is still loading.
  void _cueNext() {
    final track = _disposed || mixer.mixing ? null : pending.firstOrNull;
    if (_cued == track) return;
    _discardCue();
    if (track == null) return;
    _cued = track;
    _opening = track.open().then<Deck?>((deck) => deck, onError: (_) => null);
  }

  void _discardCue() {
    unawaited(_opening?.then((deck) => deck?.close()));
    _opening = null;
    _cued = null;
  }

  Future<void> next({
    int? expectedVersion,
    bool automatic = false,
    bool partyOnly = false,
  }) async {
    if (_disposed || busy || !state.isOwner) return;
    if (mixer.mixing) {
      mixer.finish();
      return;
    }
    await _run(() async {
      if (!partyOnly && pending.isNotEmpty) {
        await _playLocal();
        return;
      }
      if (adapters.isEmpty || mixer.playing && !canAdvance) {
        await stop();
        return;
      }
      final version = expectedVersion ?? state.party!.version;
      if (!automatic) await mixer.fadeOut();
      if (_disposed) return;
      await stop();
      if (!_disposed) {
        await _play(await state.advance(version, unavailable: _unavailable));
      }
    });
  }

  Future<void> _playLocal() async {
    final track = pending.first;
    _cueNext();
    final deck = await _opening!;
    if (_disposed) return;
    _opening = null;
    _cued = null;
    if (deck == null) throw ApiError(localError);
    try {
      final fromYoutube = active?.platform == 'youtube';
      if (state.party!.currentSong != null) {
        await state.advance(
          _playingVersion ?? state.party!.version,
          local: true,
        );
      }
      if (!_disposed && active != null) await stop();
      if (_disposed) {
        deck.close();
        return;
      }
      try {
        mixer.play(track, deck, fadeIn: fromYoutube);
      } catch (_) {
        throw ApiError(localError);
      }
      pending.removeAt(0);
      paused = false;
      _cueNext();
    } catch (_) {
      deck.close();
      rethrow;
    }
  }

  Future<void> retry() {
    final local = error == localError && pending.isNotEmpty;
    return _run(() async {
      if (local) {
        await _playLocal();
      } else if (active?.canResumeAfterError == true &&
          _playingVersion == state.party?.version) {
        await active!.resume();
        paused = false;
      } else {
        _unavailable.remove(state.party?.currentSong?.id);
        await stop();
        await _play(state.party!);
      }
    });
  }

  static const localError = 'Could not play this file. Retry or skip it.';

  Future<void> skipFailed() async {
    if (error == localError && pending.isNotEmpty) {
      pending.removeAt(0);
      _cueNext();
      if (!canAdvance) {
        error = null;
        _changed();
        return;
      }
    }
    await next();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_disposed || busy || !state.isOwner) return;
    busy = true;
    error = null;
    _changed();
    try {
      await action();
    } catch (e) {
      error = e is ApiError
          ? e.message
          : 'Playback interrupted. Reconnect or retry this song.';
      if (e is ApiError && e.status == 409) await state.refresh();
    } finally {
      busy = false;
      _skipUnavailable();
    }
  }

  Future<void> _play(Party party) async {
    if (_disposed || party.currentSong == null) return;
    if (_unavailable.contains(party.currentSong!.id)) {
      throw ApiError('YouTube cannot play this video here. Retry or skip it.');
    }
    for (final adapter in adapters) {
      final source = party.currentSong!.sources
          .where(
            (s) =>
                s.platform == adapter.platform &&
                party.platforms.contains(s.platform),
          )
          .firstOrNull;
      if (source == null) continue;
      await adapter.connect();
      if (_disposed) {
        await adapter.dispose();
        return;
      }
      active = adapter;
      _sourceId = source.id;
      _playingVersion = party.version;
      _changed();
      await adapter.play(source);
      return;
    }
    throw ApiError('Connect a music platform that can play this song.');
  }

  Future<void> togglePause() async {
    if (!playing || busy) return;
    busy = true;
    try {
      if (mixer.playing) {
        mixer.setPaused(!paused);
      } else if (paused) {
        await active!.resume();
      } else {
        await active!.pause();
      }
      paused = !paused;
    } catch (_) {
      error = 'Playback disconnected. Try playing this song again.';
    } finally {
      busy = false;
    }
    _skipUnavailable();
  }

  Future<void> stop() async {
    _sourceId = null;
    _playingVersion = null;
    mixer.stop();
    await active?.stop();
    active = null;
    paused = false;
  }

  @override
  void dispose() {
    _disposed = true;
    _discardCue();
    mixer.dispose();
    for (final track in library) {
      track.dispose?.call();
    }
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    for (final adapter in adapters) {
      unawaited(adapter.dispose());
    }
    super.dispose();
  }
}
