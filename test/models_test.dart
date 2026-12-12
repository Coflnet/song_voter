import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/models.dart';

Map<String, dynamic> source({Object? bpm = 'absent'}) => {
  'platform': 'youtube',
  'externalId': 'vid1',
  if (bpm != 'absent') 'bpm': bpm,
};

Map<String, dynamic> song({Object? bpm = 'absent'}) => {
  'id': 's1',
  'title': 'Song',
  'occurences': [source(bpm: bpm)],
};

Map<String, dynamic> party({Object? nextSong = 'absent'}) => {
  'id': 'p',
  'name': 'Party',
  'ownerId': 'host',
  'version': 0,
  'members': 1,
  'platforms': ['youtube'],
  'currentSong': null,
  'queue': [],
  if (nextSong != 'absent') 'nextSong': nextSong,
};

void main() {
  group('SongSource.bpm', () {
    test('parses an int', () {
      expect(SongSource.fromJson(source(bpm: 128)).bpm, 128.0);
    });
    test('parses a double', () {
      expect(SongSource.fromJson(source(bpm: 127.5)).bpm, 127.5);
    });
    test('is null when explicitly null', () {
      expect(SongSource.fromJson(source(bpm: null)).bpm, isNull);
    });
    test('is null when absent (older server)', () {
      expect(SongSource.fromJson(source()).bpm, isNull);
    });
  });

  group('Party.nextSong', () {
    test('parses a present song', () {
      expect(Party.fromJson(party(nextSong: song())).nextSong?.id, 's1');
    });
    test('is null when explicitly null', () {
      expect(Party.fromJson(party(nextSong: null)).nextSong, isNull);
    });
    test('is null when absent (older server)', () {
      expect(Party.fromJson(party()).nextSong, isNull);
    });
  });
}
