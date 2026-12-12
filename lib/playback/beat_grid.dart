import 'dart:math' as math;

typedef BeatGrid = ({double bpm, Duration offset});

/// Estimates a steady beat from a 100 Hz RMS envelope. The offset is measured
/// from the start of the envelope, modulo the beat period. Returns null when
/// the attacks do not support a steady grid.
BeatGrid? detectBeats(List<double> envelope) {
  const minLag = 36;
  const maxLag = 80;
  if (envelope.length < 400) return null;

  // Compare adjacent 30 ms averages to emphasize attacks over sustained notes.
  final onsets = List<double>.filled(envelope.length, 0);
  var sum = 0.0;
  for (var i = 3; i < envelope.length - 2; i++) {
    final before = envelope[i - 3] + envelope[i - 2] + envelope[i - 1];
    final after = envelope[i] + envelope[i + 1] + envelope[i + 2];
    onsets[i] = math.max(0, (after - before) / 3);
    sum += onsets[i];
  }
  final mean = sum / onsets.length;
  if (!mean.isFinite || mean < 0.00001) return null;
  for (var i = 0; i < onsets.length; i++) {
    onsets[i] -= mean;
  }

  // Find repeating attacks at roughly 75–167 BPM. Include a neighbor at
  // each end for interpolation, and favor the shortest comparably strong lag.
  final scores = List<double>.filled(maxLag + 2, 0);
  for (var lag = minLag - 1; lag <= maxLag + 1; lag++) {
    var xy = 0.0, xx = 0.0, yy = 0.0;
    for (var i = lag; i < onsets.length; i++) {
      final x = onsets[i];
      final y = onsets[i - lag];
      xy += x * y;
      xx += x * x;
      yy += y * y;
    }
    if (xx > 0 && yy > 0) scores[lag] = xy / math.sqrt(xx * yy);
  }
  final peaks = [
    for (var lag = minLag; lag <= maxLag; lag++)
      if (scores[lag] >= scores[lag - 1] && scores[lag] > scores[lag + 1]) lag,
  ];
  final best = peaks.fold(0.0, (best, lag) => math.max(best, scores[lag]));
  if (best < 0.30) return null;
  final lag = peaks.firstWhere((lag) => scores[lag] >= 0.85 * best);
  final left = scores[lag - 1], right = scores[lag + 1];
  final period = lag + (left - right) / (2 * (left - 2 * scores[lag] + right));

  // Find the shared phase of strong attacks on the candidate beat grid.
  var cosine = 0.0, sine = 0.0, strength = 0.0;
  for (var i = 0; i < onsets.length; i++) {
    final weight = onsets[i];
    if (weight <= 0) continue;
    final angle = 2 * math.pi * i / period;
    cosine += weight * math.cos(angle);
    sine += weight * math.sin(angle);
    strength += weight;
  }
  if (math.sqrt(cosine * cosine + sine * sine) < 0.35 * strength) return null;
  final phase = math.atan2(sine, cosine) * period / (2 * math.pi);

  // Fit a line through the aligned attacks to refine the tempo and phase.
  final radius = period * 0.15;
  var weights = 0.0, squaredWeights = 0.0;
  var beats = 0.0, squaredBeats = 0.0, samples = 0.0, beatSamples = 0.0;
  for (var beat = 0; phase + beat * period < onsets.length + radius; beat++) {
    final center = phase + beat * period;
    final start = math.max(0, (center - radius).ceil());
    final end = math.min(onsets.length - 1, (center + radius).floor());
    var beatWeight = 0.0, sampleSum = 0.0;
    for (var i = start; i <= end; i++) {
      final weight = math.max(0.0, onsets[i]);
      beatWeight += weight;
      sampleSum += i * weight;
    }
    weights += beatWeight;
    squaredWeights += beatWeight * beatWeight;
    beats += beat * beatWeight;
    squaredBeats += beat * beat * beatWeight;
    samples += sampleSum;
    beatSamples += beat * sampleSum;
  }
  // Require the equivalent of at least six equally strong beats.
  if (weights == 0 || weights * weights < 6 * squaredWeights) return null;
  final refinedPeriod =
      (beatSamples - beats * samples / weights) /
      (squaredBeats - beats * beats / weights);
  final offset = ((samples - refinedPeriod * beats) / weights) % refinedPeriod;
  return (
    bpm: 6000 / refinedPeriod,
    offset: Duration(microseconds: (offset * 10000).round()),
  );
}
