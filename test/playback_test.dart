import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/api.dart';
import 'package:song_voter/models.dart';
import 'package:song_voter/party_state.dart';
import 'package:song_voter/playback/playback.dart';
import 'package:song_voter/playback/auto_dj.dart';

import 'auto_dj_test.dart' show FakeDeck, track;

Party party(int version, String? platform, {String queueId = 'queued'}) =>
    Party.fromJson({
      'id': 'party',
      'name': 'Kitchen',
      'ownerId': 'host',
      'version': version,
      'members': 2,
      'platforms': ['youtube', 'spotify'],
      'queue': [
        {
          'song': {'id': queueId, 'title': 'Request'},
          'votes': 2,
          'playable': true,
          'favourite': false,
        },
      ],
      'currentSong': platform == null
          ? null
          : {
              'id': 'song$version',
              'title': 'Song $version',
              'occurences': [
                {'platform': platform, 'externalId': 'source$version'},
              ],
            },
    });

class TestState extends PartyState {
  TestState() : super(SongVoterApi()) {
    api.session = {'userId': 'host'};
    this.party = party(0, 'youtube');
  }
  int calls = 0;
  Set<String> excluded = {};
  @override
  Future<Party> advance(
    int version, {
    bool local = false,
    Set<String> unavailable = const {},
  }) async {
    excluded = {...unavailable};
    calls++;
    await Future<void>.delayed(Duration.zero);
    if (version != this.party!.version) throw ApiError('Stale playback', 409);
    return this.party = party(
      version + 1,
      local
          ? null
          : version == 0
          ? 'youtube'
          : 'spotify',
    );
  }

  @override
  Future<void> refresh() async {}
}

class FakePlayer extends PlaybackAdapter {
  FakePlayer(this.platform);
  @override
  final String platform;
  final controller = StreamController<PlaybackEvent>.broadcast();
  bool playing = false, fail = false;
  @override
  bool canResumeAfterError = false;
  String? source;
  @override
  Stream<PlaybackEvent> get events => controller.stream;
  @override
  Future<void> connect() async {}
  @override
  Future<void> play(SongSource value) async {
    if (fail) throw Exception('Disconnected');
    playing = true;
    source = value.id;
  }

  @override
  Future<void> stop() async {
    playing = false;
  }

  @override
  Future<void> pause() => stop();
  @override
  Future<void> resume() async {
    playing = true;
  }

  @override
  Future<void> dispose() => controller.close();
}

void main() {
  test(
    'a restricted video advances once and keeps its ID out of the rotation',
    () async {
      final state = TestState(), youtube = FakePlayer('youtube');
      final skipped = <String>[];
      final player = HostPlayback(state, [
        youtube,
        FakePlayer('spotify'),
      ], onSkipped: (song) => skipped.add(song.title));
      addTearDown(state.dispose);
      addTearDown(player.dispose);
      await player.next();
      youtube.controller.add(const PlaybackEvent('source1', unavailable: true));
      youtube.controller.add(const PlaybackEvent('source1', unavailable: true));
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(state.calls, 2);
      expect(state.excluded, {'song1'});
      expect(skipped, ['Song 1']);
      expect(player.error, isNull);
      await player.next();
      expect(state.excluded, {'song1'});
    },
  );

  test('the last blocked song offers a handoff, retry and local recovery without looping', () async {
    final state = TestState(), youtube = FakePlayer('youtube');
    final player = HostPlayback(state, [youtube]);
    addTearDown(state.dispose);
    addTearDown(player.dispose);
    await player.next();
    state.party = party(1, 'youtube', queueId: 'song1');
    youtube.controller.add(const PlaybackEvent('source1', unavailable: true));
    await Future<void>.delayed(Duration.zero);
    expect(player.canAdvance, isFalse);
    expect(player.blockedVideo, 'source1');
    expect(state.calls, 1);
    await player.retry();
    expect(player.blockedVideo, isNull);
    expect(player.canAdvance, isTrue);
    final deck = FakeDeck();
    player.addFiles([track('local', deck)]);
    youtube.controller.add(const PlaybackEvent('source1', unavailable: true));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(deck.started, isTrue);
    expect(youtube.playing, isFalse);
    expect(state.calls, 2);
  });

  test(
    'private tracks clear the stream once, then return to the voted queue',
    () async {
      final state = TestState(),
          youtube = FakePlayer('youtube'),
          spotify = FakePlayer('spotify');
      final player = HostPlayback(state, [youtube, spotify]);
      addTearDown(state.dispose);
      addTearDown(player.dispose);
      final a = FakeDeck(), b = FakeDeck();
      await player.next();
      player.addFiles([track('first', a), track('second', b)]);
      await player.next();
      expect(youtube.playing, isFalse);
      expect(state.party!.currentSong, isNull);
      expect(a.started, isTrue);
      youtube.controller.add(const PlaybackEvent('source1', ended: true));
      await Future<void>.delayed(Duration.zero);
      expect(player.pending.single.title, 'second');
      await player.next();
      expect(player.mixer.mixing, isTrue);
      expect(state.calls, 2);
      await player.next();
      expect(a.closed, isTrue);
      expect(b.gain, 1);
      b.position = b.duration;
      await player.next(automatic: true);
      expect(b.closed, isTrue);
      expect(spotify.playing, isTrue);
      expect(state.calls, 3);
    },
  );

  test(
    'a broken file can be skipped without stopping the current track',
    () async {
      final state = TestState(), youtube = FakePlayer('youtube');
      final player = HostPlayback(state, [youtube]);
      addTearDown(state.dispose);
      addTearDown(player.dispose);
      await player.next();
      final deck = FakeDeck();
      player.addFiles([
        LocalTrack('bad', () async => throw const FormatException()),
        track('ok', deck),
      ]);
      await player.next();
      expect(player.error, HostPlayback.localError);
      expect(youtube.playing, isTrue);
      expect(state.calls, 1);
      await player.skipFailed();
      expect(deck.started, isTrue);
      expect(player.error, isNull);
      expect(player.pending, isEmpty);
    },
  );

  test(
    'replacing a loading cue and closing the party release both files',
    () async {
      final state = TestState();
      final player = HostPlayback(state, []);
      final a = FakeDeck(), b = FakeDeck();
      final open = Completer<Deck>();
      final second = track('b', b);
      player.addFiles([LocalTrack('a', () => open.future), second]);
      player.queue(second, first: true);
      player.dispose();
      open.complete(a);
      await Future<void>.delayed(Duration.zero);
      expect(a.closed && b.closed, isTrue);
      expect(a.started || b.started, isFalse);
      state.dispose();
    },
  );

  test('real end events advance once and stop the previous provider before playing the next', () async {
    final state = TestState(),
        youtube = FakePlayer('youtube'),
        spotify = FakePlayer('spotify');
    final player = HostPlayback(state, [youtube, spotify]);
    await player.next();
    expect(youtube.playing, isTrue);
    youtube.controller.add(const PlaybackEvent('source1', ended: true));
    youtube.controller.add(const PlaybackEvent('source1', ended: true));
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(state.calls, 2);
    expect(youtube.playing, isFalse);
    expect(spotify.playing, isTrue);
    await player.togglePause();
    expect(spotify.playing, isFalse);
    expect(state.calls, 2);
    player.dispose();
    state.dispose();
  });
  test('failed playback retries the same song without consuming the next queue entry', () async {
    final state = TestState(), youtube = FakePlayer('youtube')..fail = true;
    final player = HostPlayback(state, [youtube]);
    await player.next();
    expect(player.error, isNotNull);
    expect(state.calls, 1);
    youtube.fail = false;
    await player.retry();
    expect(state.calls, 1);
    expect(youtube.source, 'source1');
    expect(player.error, isNull);
    player.dispose();
    state.dispose();
  });
  test(
    'retry resumes an interrupted video only while the same song is current',
    () async {
      final state = TestState(), youtube = FakePlayer('youtube');
      final player = HostPlayback(state, [youtube]);
      addTearDown(state.dispose);
      addTearDown(player.dispose);
      await player.next();
      youtube
        ..canResumeAfterError = true
        ..playing = false
        ..fail = true;
      youtube.controller.add(
        const PlaybackEvent('source1', error: 'Interrupted'),
      );
      await Future<void>.delayed(Duration.zero);
      expect(player.error, 'Interrupted');
      await player.retry();
      expect(youtube.playing, isTrue);
      expect(player.error, isNull);
      expect(state.calls, 1);
      youtube.fail = false;
      state.party = party(2, 'youtube');
      await player.retry();
      expect(youtube.source, 'source2');
    },
  );
  test(
    'skipping from a playback error advances past the failed song',
    () async {
      final state = TestState(),
          youtube = FakePlayer('youtube')..fail = true,
          spotify = FakePlayer('spotify');
      final player = HostPlayback(state, [youtube, spotify]);
      await player.next();
      expect(player.error, isNotNull);
      expect(state.calls, 1);
      // Skip song reuses next() while still in the error state — it must not
      // be stuck just because the previous adapter never finished playing.
      await player.next();
      expect(player.error, isNull);
      expect(state.calls, 2);
      expect(spotify.playing, isTrue);
      player.dispose();
      state.dispose();
    },
  );
}
