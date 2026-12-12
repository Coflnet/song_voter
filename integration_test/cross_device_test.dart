import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:song_voter/api.dart';
import 'package:song_voter/app.dart';
import 'package:song_voter/party_state.dart';
import 'package:youtube_player_iframe/youtube_player_iframe.dart';

const _rendezvousUrl = String.fromEnvironment(
  'RENDEZVOUS_URL',
  defaultValue: '',
);
const _livePlayback = bool.fromEnvironment('LIVE_PLAYBACK');

/// Talks to the tiny key-value HTTP rendezvous service `tests/browser/run.py`
/// starts, so this Android host and the separate browser guest process
/// (`tests/browser/cross-device.spec.js`) can hand values to each other
/// despite running as two independent test runners with no shared state.
class Rendezvous {
  Rendezvous(this.baseUrl) : client = http.Client();
  final String baseUrl;
  final http.Client client;

  Future<void> publish(String key, String value) async {
    final response = await client.put(Uri.parse('$baseUrl/$key'), body: value);
    if (response.statusCode != 200) {
      throw StateError(
        'Publishing rendezvous key "$key" failed: HTTP ${response.statusCode}',
      );
    }
  }

  Future<String> waitFor(
    String key, {
    Duration timeout = const Duration(seconds: 90),
  }) async {
    final deadline = DateTime.now().add(timeout);
    while (DateTime.now().isBefore(deadline)) {
      try {
        final response = await client.get(Uri.parse('$baseUrl/$key'));
        if (response.statusCode == 200) return response.body;
      } catch (_) {
        // The web guest process (or the rendezvous service itself) may not
        // have reached this point yet — keep polling.
      }
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    throw TimeoutException(
      'Timed out waiting for rendezvous key "$key" from the web guest.',
    );
  }
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Android host and web guest share a live party through Auto DJ',
    (tester) async {
      final rendezvous = Rendezvous(_rendezvousUrl);
      final state = PartyState(SongVoterApi());
      Future<void> until(bool Function() condition, {String? reason}) async {
        for (var i = 0; i < 240 && !condition(); i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
        expect(condition(), isTrue, reason: reason ?? state.error);
      }

      await state.initialize();
      if (state.party != null) await state.leave();
      addTearDown(() async {
        if (state.api.userId != null) {
          await state.api.request('DELETE', '/api/user');
        }
        state.dispose();
      });

      // Step 1: search seeded Song A, favourite it, host a YouTube party, and
      // publish the invite code the web guest is waiting for.
      await state.search('Bunny Hop Sunrise');
      expect(state.results, isNotEmpty);
      final songA = state.results.single;
      await state.favourite(songA, true);
      await tester.pumpWidget(SongVoterApp(state: state));
      await tester.ensureVisible(find.text('Host a party'));
      await tester.tap(find.text('Host a party'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create party'));
      await until(() => state.party != null);
      await tester.pump(const Duration(seconds: 1));
      final code = state.party!.code;
      expect(code, isNotNull);
      await rendezvous.publish('code', code!);

      // Step 4: wait for the guest's Song B, then see it through ordinary
      // polling — no manual refresh.
      await rendezvous.waitFor('song-b-added');
      await until(
        () =>
            state.party!.queue.any((e) => e.song.title == 'Circuit Demo Beat'),
        reason: 'Song B added by the web guest never appeared in the host queue via polling.',
      );

      // Step 5: the host adds one more (pre-seeded, Spotify-only) song while
      // the party runs. It stays unplayable in this YouTube-only party but
      // must still show up for the guest — asserted in cross-device.spec.js.
      await state.search('Feel Good Inc.');
      expect(state.results, isNotEmpty);
      final extra = state.results.single;
      await state.favourite(extra, true);
      await rendezvous.publish('host-song-added', 'ok');

      // Step 6: start the music.
      await tester.pump(const Duration(seconds: 1));
      await tester.tap(find.text('Start the music'));
      await until(() => state.party?.currentSong != null);
      final firstTitle = state.party!.currentSong!.title;
      final nextBeforeAdvance = state.party!.nextSong;
      expect(
        nextBeforeAdvance,
        isNotNull,
        reason:
            'Two playable YouTube songs must be queued to mix between; only got "$firstTitle".',
      );
      await rendezvous.publish('now-playing-1', firstTitle);
      // The Android side runs much faster than the browser: wait for the
      // guest to actually see this before moving on, or it can observe
      // now-playing-2 (or nothing at all) instead of now-playing-1.
      await rendezvous.waitFor('seen-now-playing-1');

      // Advance the shared queue once, keeping the visible YouTube player.
      await until(
        () => find.text('Next song').hitTestable().evaluate().isNotEmpty,
      );
      await tester.tap(find.text('Next song'));
      await until(
        () =>
            state.party?.currentSong != null &&
            state.party!.currentSong!.title != firstTitle,
        reason: 'currentSong never changed after tapping "Next song".',
      );
      final secondTitle = state.party!.currentSong!.title;
      expect(secondTitle, nextBeforeAdvance!.title);
      await rendezvous.publish('now-playing-2', secondTitle);

      if (_livePlayback) {
        final controller = tester
            .widget<YoutubePlayer>(find.byType(YoutubePlayer))
            .controller;
        final id = nextBeforeAdvance.sources
            .firstWhere((source) => source.platform == 'youtube')
            .id;
        await until(
          () =>
              controller.value.metaData.videoId == id &&
              controller.value.playerState == PlayerState.playing,
        );
        expect(find.text('Retry this song'), findsNothing);
      }
      await rendezvous.waitFor('seen-now-playing-2');

      // Step 8: end the party.
      await tester.tap(find.text('End party'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('End party').last);
      await until(() => state.party == null);
      await rendezvous.publish('ended', 'ok');
      await tester.pumpWidget(const SizedBox());
    },
    timeout: const Timeout(Duration(minutes: 10)),
    skip: _rendezvousUrl.isEmpty,
  );
}
