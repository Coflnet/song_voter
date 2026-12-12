import 'dart:async';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_soloud/flutter_soloud.dart';

import 'auto_dj.dart';
import 'beat_grid.dart';
import 'file_options.dart' if (dart.library.js_interop) 'file_options_web.dart';

Future<List<LocalTrack>> pickAudio() async {
  final files = await FilePicker.pickFiles(
    type: FileType.custom,
    allowedExtensions: const ['mp3', 'wav', 'flac'],
    webOptions: audioOptions,
  );
  return [
    for (final file in files)
      LocalTrack(
        file.name,
        () => FileDeck.open(file),
        dispose: () => releaseFile(file),
      ),
  ];
}

class FileDeck implements Deck {
  FileDeck._(this.source, this.duration, this.intro, this.outro);
  static final _engine = SoLoud.instance;
  static Future<void>? _starting;
  final AudioSource source;
  late final SoundHandle _voice;
  @override
  final Duration duration;
  @override
  final BeatGrid? intro, outro;

  static Future<FileDeck> open(PlatformFile file) async {
    if (!_engine.isInitialized) {
      await (_starting ??= _engine
          .init(bufferSize: 512)
          .whenComplete(() => _starting = null));
    }
    final path = file.path;
    final bytes = path == null ? await file.readAsBytes() : null;
    final source = path != null
        ? await _engine.loadFile(path, mode: LoadMode.disk)
        : await _engine.loadMem(file.uri.toString(), bytes!);
    final duration = _engine.getLength(source);
    if (duration <= Duration.zero) {
      await _engine.disposeSource(source);
      throw const FormatException('Empty audio file');
    }

    // Decode just the two transition windows. A missing beat grid should
    // never make an otherwise playable file fail.
    final seconds = math.min(24, duration.inSeconds);
    Future<BeatGrid?> analyze(int start) async {
      if (seconds < 4) return null;
      final end = (start + seconds).toDouble();
      try {
        final envelope = path == null
            ? await _engine.readSamplesFromMem(
                bytes!,
                100 * seconds,
                startTime: start.toDouble(),
                endTime: end,
                average: true,
              )
            : await _engine.readSamplesFromFile(
                path,
                100 * seconds,
                startTime: start.toDouble(),
                endTime: end,
                average: true,
              );
        final grid = detectBeats(envelope);
        return grid == null
            ? null
            : (bpm: grid.bpm, offset: grid.offset + Duration(seconds: start));
      } catch (_) {
        return null;
      }
    }

    final intro = await analyze(0);
    final outro = duration.inSeconds <= seconds
        ? intro
        : await analyze(duration.inSeconds - seconds);
    return FileDeck._(source, duration, intro, outro);
  }

  @override
  void start({
    required double gain,
    required double rate,
    required Duration delay,
  }) {
    _voice = _engine.playScheduled(
      source,
      _engine.getEngineTime() + delay,
      volume: gain,
      scale: rate,
    );
    if (ended) throw StateError('Audio could not start');
    _engine.setInaudibleBehavior(_voice, true, false);
  }

  @override
  bool get ended => !_engine.getIsValidVoiceHandle(_voice);
  @override
  double get rate => _engine.getRelativePlaySpeed(_voice);
  @override
  Duration get position => _engine.getPosition(_voice);
  @override
  void restoreTempo() =>
      _engine.fadeRelativePlaySpeed(_voice, 1, const Duration(seconds: 8));
  @override
  void pause(bool paused) => _engine.setPause(_voice, paused);
  @override
  void setGain(double gain) => _engine.setVolume(_voice, gain);
  @override
  void fadeGain(double gain, Duration duration) =>
      _engine.fadeVolume(_voice, gain, duration);
  @override
  void close() => unawaited(_engine.disposeSource(source));
}
