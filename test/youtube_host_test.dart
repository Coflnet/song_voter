import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/api.dart';
import 'package:song_voter/models.dart';
import 'package:song_voter/party_state.dart';
import 'package:song_voter/youtube_host.dart';

import 'host_stage_test.dart' show entry, party;

class PlaylistApi extends SongVoterApi {
  final first = Completer<void>();
  int writes = 0;
  bool connected = true;

  @override
  Future<dynamic> request(String method, String path, [dynamic body]) async {
    if (method == 'DELETE') connected = false;
    if (method == 'POST') {
      expect(path, '/api/party/playlist/youtube/sync');
      if (++writes == 1) await first.future;
    }
    return {'available': true, 'connected': connected, 'playlistId': null};
  }
}

void main() {
  const a = '4NRXx6U8ABQ', b = 'dX3k_QDnzHE';
  test('native queue keeps the current video and drops ineligible or duplicate votes', () {
    final active = Party.fromJson({
      'id': 'demo',
      'name': 'demo',
      'members': 1,
      'ownerId': 'host',
      'version': 1,
      'platforms': ['youtube'],
      'currentSong': entry(b)['song'],
      'queue': [
        entry(a),
        entry('invalid'),
        entry(a),
        entry(b),
        entry('12345678901', playable: false),
        {...entry('12345678902'), 'score': 0},
      ],
    });
    expect(active.youtubeQueue, [b, a]);
    expect(
      youtubeLink(active.youtubeQueue).queryParameters['video_ids'],
      '$b,$a',
    );
    expect(youtubeLink([a]).queryParameters, {'v': a});
    expect(youtubeLink([a, b], 'PL-123456789').queryParameters, {
      'v': a,
      'list': 'PL-123456789',
    });
  });
  testWidgets(
    'sync follows changed votes, coalesces updates, and stops on unlink',
    (tester) async {
      final api = PlaylistApi()..session = {'userId': 'host'};
      final state = PartyState(api)
        ..youtubeMode = true
        ..party = party(queue: [entry(a)]);
      addTearDown(state.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 680));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: YoutubeHost(state: state, hasFiles: false),
            ),
          ),
        ),
      );
      await tester.pump();
      expect(api.writes, 1);
      state
        ..party = party(queue: [entry(a), entry(b)])
        ..changed()
        ..changed();
      expect(api.writes, 1);
      api.first.complete();
      await tester.pumpAndSettle();
      expect(api.writes, 2);
      state.changed();
      await tester.pumpAndSettle();
      expect(api.writes, 2);
      state
        ..party = party(
          queue: [
            entry(a),
            {...entry(b), 'votes': 0},
          ],
        )
        ..changed();
      await tester.pumpAndSettle();
      expect(api.writes, 3);
      await tester.tap(find.text('Stop sync'));
      await tester.pumpAndSettle();
      expect(api.connected, isFalse);
      state
        ..party = party()
        ..changed();
      await tester.pumpAndSettle();
      expect(api.writes, 3);
      expect(find.text('Sync private playlist'), findsOneWidget);
    },
  );
}
