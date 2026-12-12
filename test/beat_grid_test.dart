import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:song_voter/playback/beat_grid.dart';

double _pulse(double time) => time < 0 ? 0 : math.exp(-time / 5);

void main() {
  test('finds the tempo and phase of noisy beats as their level changes', () {
    for (final (period, phase, level) in [
      (38.41, 21.3, 0.08),
      (47.43, 13.7, 0.4),
      (69.64, 34.6, 1.0),
    ]) {
      final random = math.Random(19);
      final envelope = List.generate(2400, (i) {
        final time = (i - phase) % period;
        final gain = 0.3 + i / 2400 * 0.7;
        return level *
            (0.03 +
                0.1 * random.nextDouble() +
                gain * (_pulse(time) + 0.15 * _pulse(time - period / 2)));
      });

      final grid = detectBeats(envelope)!;
      expect(grid.bpm, closeTo(6000 / period, 0.15));
      final offset = grid.offset.inMicroseconds / 10000;
      expect(offset, closeTo(phase, 1.8));
      final lastBeat = (envelope.length - phase) ~/ period;
      expect(
        offset + lastBeat * 6000 / grid.bpm,
        closeTo(phase + lastBeat * period, 2.5),
      );
    }
  });

  test('rejects silence, a steady level, noise and irregular attacks', () {
    expect(detectBeats(List.filled(2400, 0.0)), isNull);
    expect(detectBeats(List.filled(2400, 0.25)), isNull);
    expect(
      detectBeats(List.generate(2400, (i) => 1e-6 * _pulse(i % 50))),
      isNull,
    );
    final random = math.Random(25);
    expect(
      detectBeats(List.generate(2400, (_) => random.nextDouble())),
      isNull,
    );

    final irregular = List.filled(2400, 0.0);
    for (var i = 9; i < irregular.length; i += 17 + random.nextInt(91)) {
      irregular[i] = 1;
    }
    expect(detectBeats(irregular), isNull);
  });

  test('rejects a handful of evenly spaced attacks', () {
    final envelope = List.filled(2400, 0.0);
    for (var beat = 0; beat < 4; beat++) {
      envelope[15 + beat * 48] = 1;
    }
    expect(detectBeats(envelope), isNull);
  });
}
