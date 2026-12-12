import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/host_stage.dart';
import 'package:song_voter/models.dart';
import 'package:song_voter/api.dart';
import 'package:song_voter/party_state.dart';

Party party({
  bool playing = false,
  List<Map<String, dynamic>> queue = const [],
}) => Party.fromJson({
  'id': 'party',
  'name': 'Kitchen',
  'ownerId': 'host',
  'version': 0,
  'members': 1,
  'platforms': ['youtube'],
  'currentSong': playing
      ? {
          'id': 'current',
          'title': 'Now playing',
          'occurences': [
            {'platform': 'youtube', 'externalId': 'now'},
          ],
        }
      : null,
  'queue': queue,
});

Map<String, dynamic> entry(String id, {bool playable = true}) => {
  'song': {
    'id': id,
    'title': id,
    'occurences': [
      {'platform': playable ? 'youtube' : 'spotify', 'externalId': id},
    ],
  },
  'favourite': false,
  'playable': playable,
  'votes': 1,
};

void main() {
  testWidgets(
    'a phone host can change transitions and start with local files',
    (tester) async {
      final state = PartyState(SongVoterApi()..session = {'userId': 'host'})
        ..party = party();
      addTearDown(state.dispose);
      await tester.binding.setSurfaceSize(const Size(320, 570));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: HostStage(state: state)),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Local library'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Start the music'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byTooltip('Transitions'));
      await tester.pumpAndSettle();
      expect(find.text('Fade length · 8 s'), findsOneWidget);
      await tester.tap(find.text('Align local beats'));
      await tester.pumpAndSettle();
      expect(
        tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
        isFalse,
      );
      await tester.binding.setSurfaceSize(const Size(740, 330));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(ListView), const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(find.text('Done').hitTestable(), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      expect(find.text('Align local beats'), findsNothing);
    },
  );

  group('startHint', () {
    test('is null while a song is already playing', () {
      expect(startHint(party(playing: true, queue: [entry('a')])), isNull);
    });

    test('explains an empty queue so the host knows what to do next', () {
      expect(
        startHint(party()),
        'Add a song below or let guests scan the QR code.',
      );
    });

    test(
      'explains that queued songs need a platform this party doesn’t play',
      () {
        expect(
          startHint(
            party(
              queue: [entry('a', playable: false), entry('b', playable: false)],
            ),
          ),
          'These songs only work with music apps this party doesn’t use. '
          'Add a YouTube song to get started.',
        );
      },
    );

    test('is null once at least one queued song is playable', () {
      expect(
        startHint(party(queue: [entry('a', playable: false), entry('b')])),
        isNull,
      );
    });
  });

  group('canSkip', () {
    test('is false with an empty queue', () {
      expect(canSkip(party(playing: true)), isFalse);
    });

    test('is false when nothing left in the queue is playable', () {
      expect(
        canSkip(party(playing: true, queue: [entry('a', playable: false)])),
        isFalse,
      );
    });

    test('is true once another playable song is queued', () {
      expect(
        canSkip(
          party(
            playing: true,
            queue: [entry('a', playable: false), entry('b')],
          ),
        ),
        isTrue,
      );
    });
  });

  group('mixStatusText', () {
    test('shows tempo matching detail exactly as specified', () {
      expect(
        mixStatusText(
          german: false,
          status: (
            title: 'Feel Good Inc.',
            outgoingBpm: 120,
            incomingBpm: 126,
            rate: 0.95,
          ),
        ),
        'Mixing into Feel Good Inc. · 120 → 126 BPM · ×0.95',
      );
    });

    test(
      'omits the BPM detail when the rate is normal (no tempo matching)',
      () {
        expect(
          mixStatusText(
            german: false,
            status: (
              title: 'Song',
              outgoingBpm: 100,
              incomingBpm: 130,
              rate: 1,
            ),
          ),
          'Mixing into Song',
        );
      },
    );

    test('is translated in German', () {
      expect(
        mixStatusText(
          german: true,
          status: (
            title: 'Song',
            outgoingBpm: null,
            incomingBpm: null,
            rate: 1,
          ),
        ),
        'Mischt zu Song',
      );
    });
  });

  group('upNextText', () {
    test('English', () {
      expect(upNextText(german: false, title: 'Song'), 'Up next: Song');
    });

    test('German', () {
      expect(upNextText(german: true, title: 'Song'), 'Als Nächstes: Song');
    });
  });
}
