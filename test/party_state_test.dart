import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/api.dart';
import 'package:song_voter/models.dart';
import 'package:song_voter/party_state.dart';

Map<String, dynamic> snapshot(int version) => {
  'id': 'party',
  'name': 'Kitchen',
  'ownerId': 'host',
  'version': version,
  'members': 1,
  'platforms': ['youtube'],
  'queue': [],
};

class DelayedApi extends SongVoterApi {
  final poll = Completer<Map<String, dynamic>>();
  final next = Completer<Map<String, dynamic>>();
  @override
  Future<dynamic> request(String method, String path, [dynamic body]) async {
    if (method == 'GET') return poll.future;
    if (path.endsWith('/next')) return next.future;
    return null;
  }
}

// Replays one response (a value, or a thrown error) per call to request(),
// in order, regardless of method/path — enough to drive refresh() through a
// chosen sequence of outcomes.
class SequenceApi extends SongVoterApi {
  SequenceApi(this._responses);
  final List<Object? Function()> _responses;
  int calls = 0;
  @override
  Future<dynamic> request(String method, String path, [dynamic body]) async {
    final response = _responses[calls++]();
    if (response is Exception) throw response;
    return response;
  }
}

void main() {
  test('an old poll cannot overwrite a completed playback advance', () async {
    final api = DelayedApi();
    final state = PartyState(api);
    final refresh = state.refresh();
    final advance = state.advance(0);
    api.next.complete(snapshot(1));
    await advance;
    api.poll.complete(snapshot(0));
    await refresh;
    expect(state.party!.version, 1);
    state.dispose();
  });

  test(
    'a delayed playback response cannot restore a party after leaving',
    () async {
      final api = DelayedApi();
      final state = PartyState(api);
      final advance = state.advance(0);
      final rejected = expectLater(advance, throwsA(isA<ApiError>()));
      await state.leave();
      api.next.complete(snapshot(1));
      await rejected;
      expect(state.party, isNull);
      state.dispose();
    },
  );

  test(
    'a successful refresh clears the reconnecting banner it set itself',
    () async {
      final api = SequenceApi([
        () => Exception('network down'),
        () => snapshot(0),
      ]);
      final state = PartyState(api);
      await state.refresh();
      expect(state.error, 'Reconnecting to the party…');
      await state.refresh();
      expect(state.error, isNull);
      expect(state.party, isNotNull);
      state.dispose();
    },
  );

  test('a successful refresh does not clear an unrelated action error the user has not seen', () async {
    final api = SequenceApi([() => snapshot(0)]);
    final state = PartyState(api);
    state.error =
        'Your favourites are full. Remove a song before adding another.';
    await state.refresh();
    expect(
      state.error,
      'Your favourites are full. Remove a song before adding another.',
    );
    state.dispose();
  });

  test('losing the party (ended or a kick) shows a dismissible end-of-party notice', () async {
    final api = SequenceApi([
      () => snapshot(0),
      () => ApiError('Not found', 404),
    ]);
    final state = PartyState(api);
    await state.refresh();
    expect(state.party, isNotNull);
    await state.refresh();
    expect(state.party, isNull);
    expect(
      state.error,
      'This party has ended. Your favourites are saved for the next one.',
    );
    state.dispose();
  });

  test(
    'a 404 on first load shows no notice since there was never a party',
    () async {
      final api = SequenceApi([() => ApiError('Not found', 404)]);
      final state = PartyState(api);
      await state.refresh();
      expect(state.party, isNull);
      expect(state.error, isNull);
      state.dispose();
    },
  );

  test('leaving the party yourself shows no end-of-party notice', () async {
    final api = SequenceApi([() => snapshot(0), () => null]);
    final state = PartyState(api);
    await state.refresh();
    expect(state.party, isNotNull);
    await state.leave();
    expect(state.party, isNull);
    expect(state.error, isNull);
    state.dispose();
  });

  test(
    'searching with fewer than 2 characters hints instead of doing nothing',
    () async {
      final state = PartyState(SongVoterApi());
      await state.search('a');
      expect(state.searchWarnings, [
        'Enter at least two characters to search.',
      ]);
      expect(state.results, isEmpty);
      state.dispose();
    },
  );

  test(
    'a new search clears stale results and ignores a duplicate submission',
    () async {
      final api = DelayedApi();
      final state = PartyState(api)
        ..results = [
          Song.fromJson({'id': 'old', 'title': 'Previous result'}),
        ];
      final first = state.search('song');
      expect(state.searching, isTrue);
      expect(state.results, isEmpty);
      await state.search('song');
      expect(state.searching, isTrue);
      api.poll.complete({'songs': []});
      await first;
      expect(state.searching, isFalse);
      state.dispose();
    },
  );
}
