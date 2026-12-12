import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import 'beat_grid.dart';

/// Local files stay on the host. Open only the live track and its successor.
class LocalTrack {
  const LocalTrack(this.title, this.open, {this.dispose});
  final VoidCallback? dispose;
  final String title;
  final Future<Deck> Function() open;
}

abstract interface class Deck {
  Duration get duration;
  Duration get position;
  BeatGrid? get intro;
  BeatGrid? get outro;
  double get rate;
  bool get ended;
  void start({
    required double gain,
    required double rate,
    required Duration delay,
  });
  void pause(bool paused);
  void setGain(double gain);
  void fadeGain(double gain, Duration duration);
  void restoreTempo();
  void close();
}

double tempoRate(double? outgoingBpm, double? incomingBpm) {
  if (outgoingBpm == null ||
      incomingBpm == null ||
      outgoingBpm <= 0 ||
      incomingBpm <= 0) {
    return 1;
  }
  final ratio = outgoingBpm / incomingBpm;
  for (final rate in [ratio, ratio * 2, ratio / 2]) {
    if (rate >= 0.92 && rate <= 1.08) return rate;
  }
  return 1;
}

typedef MixStatus = ({
  String title,
  double? outgoingBpm,
  double? incomingBpm,
  double rate,
});

/// Delay the incoming start so its first beat meets a beat on the live deck.
/// Both offsets and positions are in source time, scheduling is in real time.
Duration beatDelay(
  BeatGrid outgoing,
  BeatGrid incoming,
  Duration position,
  double liveRate,
  double rate,
) {
  final period = 60000000 / (outgoing.bpm * liveRate);
  final delay =
      (outgoing.offset - position).inMicroseconds / liveRate -
      incoming.offset.inMicroseconds / rate;
  return Duration(microseconds: (delay % period).round());
}

double equalPowerIncoming(double t) => math.sin(t.clamp(0, 1) * math.pi / 2);
double equalPowerOutgoing(double t) => math.cos(t.clamp(0, 1) * math.pi / 2);

Duration fadeDuration(Duration requested, Duration length) =>
    requested < length ~/ 4 ? requested : length ~/ 4;

/// Only local audio can overlap. The host owns the queue and provider handoffs.
class AutoDjMixer {
  AutoDjMixer(this.onNext, this.onChanged);
  final VoidCallback onNext, onChanged;
  final progress = ValueNotifier<double>(0);
  Duration fade = const Duration(seconds: 8);
  bool enabled = true, alignBeats = true, paused = false;
  Deck? _live, _incoming;
  LocalTrack? current, incoming;
  MixStatus? status;
  Timer? _timer;
  Duration _ramp = Duration.zero, _anchor = Duration.zero;
  bool _dragging = false;
  bool get mixing => _incoming != null;
  bool get playing => _live != null;
  bool get ended => _live?.ended ?? false;
  double? get bpm => _live?.intro?.bpm;

  void play(LocalTrack track, Deck deck, {bool fadeIn = false}) {
    final live = _live;
    if (live == null || live.ended || paused || !enabled) {
      stop();
      final ramp = enabled && fadeIn;
      deck.start(gain: ramp ? 0 : 1, rate: 1, delay: Duration.zero);
      if (ramp) deck.fadeGain(1, fadeDuration(fade ~/ 2, deck.duration));
      current = track;
      _live = deck;
      _watch();
      return;
    }
    final position = live.position;
    final from = position >= live.duration - const Duration(seconds: 24)
        ? live.outro
        : live.intro;
    final to = deck.intro;
    final speed = live.rate;
    final outBpm = from == null ? null : from.bpm * speed;
    final rate = alignBeats ? tempoRate(outBpm, to?.bpm) : 1.0;
    var delay = Duration.zero;
    if (alignBeats && from != null && to != null) {
      delay = beatDelay(from, to, position, speed, rate);
    }
    final remaining = (live.duration - position) * (1 / speed);
    if (delay >= remaining) delay = Duration.zero;
    _ramp = fadeDuration(fadeDuration(fade, live.duration), deck.duration);
    if (_ramp > remaining - delay) _ramp = remaining - delay;
    deck.start(gain: 0, rate: rate, delay: delay);
    _incoming = deck;
    status = (
      title: track.title,
      outgoingBpm: outBpm,
      incomingBpm: to?.bpm,
      rate: rate,
    );
    incoming = track;
    _anchor = Duration.zero;
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 40), (_) => _step());
    onChanged();
  }

  void _watch() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (paused) return;
      final live = _live!;
      if (live.ended ||
          (enabled &&
              live.duration - live.position <=
                  fadeDuration(fade, live.duration))) {
        onNext();
      }
    });
  }

  void _step() {
    if (paused) return;
    final incoming = _incoming!;
    if (_live!.ended || incoming.ended || _ramp <= Duration.zero) {
      finish();
    } else if (!_dragging) {
      final t =
          (incoming.position - _anchor).inMicroseconds /
          (_ramp.inMicroseconds * status!.rate);
      if (t >= 1) {
        finish();
      } else {
        _blend(t.clamp(0, 1));
      }
    }
  }

  void _blend(double t) {
    _live!.setGain(equalPowerOutgoing(t));
    _incoming!.setGain(equalPowerIncoming(t));
    progress.value = t;
  }

  void slide(double value) {
    if (!mixing) return;
    _dragging = true;
    _blend(value);
  }

  void release(double value) {
    if (!mixing) return;
    _dragging = false;
    _anchor = _incoming!.position - _ramp * (value * status!.rate);
    if (value >= 1) finish();
  }

  void finish() {
    if (!mixing) return;
    _live!.close();
    _live = _incoming;
    current = incoming;
    incoming = null;
    _incoming = null;
    _dragging = false;
    if (!_live!.ended) {
      _live!.setGain(1);
      if (status!.rate != 1) _live!.restoreTempo();
    }
    status = null;
    progress.value = 0;
    _watch();
    onChanged();
  }

  void fadeTail() {
    final live = _live!;
    final remaining = live.duration - live.position;
    final window = fadeDuration(fade ~/ 2, live.duration);
    if (remaining <= window && window > Duration.zero) {
      live.setGain(
        equalPowerIncoming(remaining.inMicroseconds / window.inMicroseconds),
      );
    }
  }

  Future<void> fadeOut() async {
    if (!playing || ended || paused || !enabled) return;
    const duration = Duration(milliseconds: 600);
    _live!.fadeGain(0, duration);
    await Future<void>.delayed(duration);
  }

  void setPaused(bool value) {
    _live?.pause(value);
    _incoming?.pause(value);
    paused = value;
  }

  void stop() {
    _timer?.cancel();
    _live?.close();
    _incoming?.close();
    _live = _incoming = null;
    current = incoming = null;
    paused = _dragging = false;
    status = null;
    progress.value = 0;
  }

  void dispose() {
    stop();
    progress.dispose();
  }
}
