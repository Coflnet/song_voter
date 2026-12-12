import 'dart:math' as math;

import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/playback/auto_dj.dart';
import 'package:song_voter/playback/beat_grid.dart';

class FakeDeck implements Deck {
  FakeDeck({double? bpm = 120, int offset = 0})
    : intro = bpm == null
          ? null
          : (bpm: bpm, offset: Duration(milliseconds: offset));
  @override
  final BeatGrid? intro;
  @override
  BeatGrid? get outro => intro;
  @override
  Duration position = Duration.zero;
  @override
  Duration duration = const Duration(seconds: 100);
  @override
  double rate = 1;
  double gain = 1;
  bool paused = false, closed = false, started = false;
  Duration? scheduled;
  @override
  bool get ended => position >= duration;
  @override
  void start({
    required double gain,
    required double rate,
    required Duration delay,
  }) {
    started = true;
    scheduled = delay;
    this.gain = gain;
    this.rate = rate;
  }

  @override
  void setGain(double value) => gain = value;
  @override
  void fadeGain(double value, Duration duration) => gain = value;
  @override
  void restoreTempo() => rate = 1;
  @override
  void pause(bool value) => paused = value;
  @override
  void close() => closed = true;
}

LocalTrack track(String title, FakeDeck deck) =>
    LocalTrack(title, () async => deck);

void main() {
  test('matches precise, half and double tempos only inside eight percent', () {
    expect(tempoRate(120, 126), closeTo(120 / 126, 1e-8));
    expect(tempoRate(128, 124), closeTo(128 / 124, 1e-8));
    expect(tempoRate(70, 140), 1);
    expect(tempoRate(120, 62), closeTo(60 / 62, 1e-8));
    expect(tempoRate(100, 130), 1);
    expect(tempoRate(0, 120), 1);
    expect(tempoRate(null, 120), 1);
  });

  test(
    'schedules first beat against actual outgoing position, rate and phase',
    () {
      final delay = beatDelay(
        (bpm: 125, offset: const Duration(milliseconds: 40)),
        (bpm: 126, offset: const Duration(milliseconds: 100)),
        const Duration(milliseconds: 232),
        0.96,
        120 / 126,
      );
      // 288 ms of source time until the next beat = 300 ms of wall time.
      expect(delay, const Duration(milliseconds: 195));
    },
  );

  test('short tracks cap fades, midpoint is equal power', () {
    expect(
      fadeDuration(const Duration(seconds: 12), const Duration(seconds: 8)),
      const Duration(seconds: 2),
    );
    expect(equalPowerOutgoing(0), 1);
    expect(equalPowerIncoming(0), 0);
    expect(equalPowerIncoming(1), 1);
    expect(equalPowerOutgoing(1), closeTo(0, 1e-10));
    for (final t in [0.2, 0.5, 0.8]) {
      expect(
        math.pow(equalPowerIncoming(t), 2) + math.pow(equalPowerOutgoing(t), 2),
        closeTo(1, 1e-9),
      );
    }
  });

  test('gain follows the incoming audio clock, pause and manual fader', () {
    fakeAsync((async) {
      final a = FakeDeck(), b = FakeDeck(bpm: 126, offset: 100);
      final mixer = AutoDjMixer(() => fail('extra advance'), () {});
      mixer.play(track('a', a), a);
      a.position = const Duration(seconds: 92);
      mixer.play(track('b', b), b);
      expect(b.rate, closeTo(120 / 126, 1e-6));
      expect(b.scheduled, const Duration(milliseconds: 395));
      expect(b.gain, 0);
      async.elapse(const Duration(seconds: 1));
      expect(b.gain, 0);
      b.position = const Duration(seconds: 3);
      async.elapse(const Duration(milliseconds: 50));
      expect(b.gain, inExclusiveRange(0, 1));
      mixer.setPaused(true);
      expect(a.paused && b.paused, isTrue);
      final frozen = b.gain;
      async.elapse(const Duration(seconds: 2));
      expect(b.gain, frozen);
      mixer.setPaused(false);
      mixer.slide(0.5);
      async.elapse(const Duration(seconds: 1));
      expect(a.gain, closeTo(b.gain, 1e-8));
      mixer.release(0.5);
      b.position += const Duration(seconds: 4);
      async.elapse(const Duration(milliseconds: 50));
      expect(a.closed, isTrue);
      expect(b.gain, 1);
      expect(b.rate, 1);
      expect(mixer.mixing, isFalse);
      mixer.dispose();
      expect(b.closed, isTrue);
    });
  });

  test(
    'no confident beats or disabled matching still produces a normal fade',
    () {
      for (final detected in [true, false]) {
        final a = FakeDeck(), b = FakeDeck(bpm: detected ? 126 : null);
        final mixer = AutoDjMixer(() {}, () {})..alignBeats = !detected;
        mixer.play(track('a', a), a);
        mixer.play(track('b', b), b);
        expect(b.rate, 1);
        expect(b.scheduled, Duration.zero);
        mixer.finish();
        expect(a.closed, isTrue);
        expect(b.gain, 1);
        mixer.dispose();
      }
    },
  );

  test('Auto DJ off waits for completion and never overlaps', () {
    fakeAsync((async) {
      final a = FakeDeck(), b = FakeDeck();
      var calls = 0;
      final mixer = AutoDjMixer(() => calls++, () {})..enabled = false;
      mixer.play(track('a', a), a);
      a.position = const Duration(seconds: 98);
      async.elapse(const Duration(seconds: 1));
      expect(calls, 0);
      a.position = a.duration;
      async.elapse(const Duration(milliseconds: 200));
      expect(calls, 1);
      mixer.play(track('b', b), b);
      expect(a.closed, isTrue);
      expect(mixer.mixing, isFalse);
      mixer.dispose();
    });
  });
}
