import 'dart:math';
import 'dart:typed_data';

/// Pure-Dart offline PCM WAV synthesizer for Parent Studio background music
/// mood loops and sound effects.
///
/// Mirrors the Web Audio API melodies/effects in [YtsCardHtmlGenerator] so
/// Video Studio and Photo Studio can preview background music and sound effects
/// concurrently on iOS and Android without bundling large audio assets.
class StudioAudioSynthesizer {
  const StudioAudioSynthesizer._();

  static const int sampleRate = 22050;

  static Uint8List synthesizeSfxWav(String sfxId) {
    switch (sfxId) {
      case 'boing':
        return _encodeWav(_renderSweep(
          durationMs: 420,
          startFreq: 180,
          endFreq: 620,
          volume: 0.55,
        ));
      case 'giggle':
        return _encodeWav(_renderSequence(
          notes: const [540, 660, 580, 720],
          noteMs: 95,
          waveform: _Wave.sine,
          volume: 0.45,
        ));
      case 'bark':
        return _encodeWav(_renderSequence(
          notes: const [290, 160, 310, 150],
          noteMs: 85,
          waveform: _Wave.sawtooth,
          volume: 0.42,
        ));
      case 'trumpet':
        return _encodeWav(_renderSequence(
          notes: const [523.25, 659.25, 783.99, 783.99],
          noteMs: 130,
          waveform: _Wave.sawtooth,
          volume: 0.36,
        ));
      case 'pop':
        return _encodeWav(_renderSweep(
          durationMs: 110,
          startFreq: 260,
          endFreq: 880,
          volume: 0.55,
        ));
      case 'applause':
        return _encodeWav(_renderClaps(durationMs: 480, volume: 0.35));
      case 'whoosh':
        return _encodeWav(_renderWhoosh(durationMs: 360, volume: 0.42));
      default:
        return _encodeWav(_renderSweep(
          durationMs: 180,
          startFreq: 520,
          endFreq: 740,
          volume: 0.45,
        ));
    }
  }

  static Uint8List synthesizeMusicLoopWav(String trackId) {
    switch (trackId) {
      case 'upbeat':
        return _encodeWav(_renderSequence(
          notes: const [523, 659, 784, 659, 880, 784, 659, 587],
          noteMs: 260,
          waveform: _Wave.triangle,
          volume: 0.30,
        ));
      case 'silly':
        return _encodeWav(_renderSequence(
          notes: const [392, 523, 349, 494, 330, 440, 294, 587],
          noteMs: 240,
          waveform: _Wave.square,
          volume: 0.22,
        ));
      case 'calm':
        return _encodeWav(_renderSequence(
          notes: const [392, 440, 494, 587, 523, 494, 440, 392],
          noteMs: 520,
          waveform: _Wave.sine,
          volume: 0.26,
        ));
      case 'adventure':
        return _encodeWav(_renderSequence(
          notes: const [440, 523, 659, 659, 587, 659, 784, 880],
          noteMs: 280,
          waveform: _Wave.triangle,
          volume: 0.28,
        ));
      default:
        return _encodeWav(_renderSequence(
          notes: const [440, 523, 659, 523],
          noteMs: 300,
          waveform: _Wave.sine,
          volume: 0.25,
        ));
    }
  }

  static List<double> _renderSweep({
    required int durationMs,
    required double startFreq,
    required double endFreq,
    required double volume,
  }) {
    final count = max(100, (sampleRate * durationMs / 1000).round());
    final out = List<double>.filled(count, 0.0);
    var phase = 0.0;
    for (var i = 0; i < count; i++) {
      final frac = i / count;
      final freq = startFreq + (endFreq - startFreq) * frac;
      phase += 2 * pi * freq / sampleRate;
      final attack = min(1.0, i / (sampleRate * 0.015));
      final decay = (1.0 - frac).clamp(0.0, 1.0);
      out[i] = sin(phase) * volume * attack * decay;
    }
    return out;
  }

  static List<double> _renderSequence({
    required List<double> notes,
    required int noteMs,
    required _Wave waveform,
    required double volume,
  }) {
    final samplesPerNote = max(100, (sampleRate * noteMs / 1000).round());
    final total = samplesPerNote * notes.length;
    final out = List<double>.filled(total, 0.0);
    for (var n = 0; n < notes.length; n++) {
      final freq = notes[n];
      final startIdx = n * samplesPerNote;
      for (var i = 0; i < samplesPerNote; i++) {
        final t = i / sampleRate;
        final frac = i / samplesPerNote;
        final attack = min(1.0, i / (sampleRate * 0.015));
        final release = (1.0 - frac * 0.85).clamp(0.05, 1.0);
        out[startIdx + i] = _sampleWave(waveform, freq, t) * volume * attack * release;
      }
    }
    return out;
  }

  static List<double> _renderClaps({
    required int durationMs,
    required double volume,
  }) {
    final count = max(100, (sampleRate * durationMs / 1000).round());
    final out = List<double>.filled(count, 0.0);
    final rng = Random(42);
    final burstSpacing = max(1, count ~/ 6);
    for (var i = 0; i < count; i++) {
      final local = i % burstSpacing;
      final env = max(0.0, 1.0 - (local / (burstSpacing * 0.65)));
      out[i] = (rng.nextDouble() * 2 - 1) * volume * env;
    }
    return out;
  }

  static List<double> _renderWhoosh({
    required int durationMs,
    required double volume,
  }) {
    final count = max(100, (sampleRate * durationMs / 1000).round());
    final out = List<double>.filled(count, 0.0);
    final rng = Random(7);
    var phase = 0.0;
    for (var i = 0; i < count; i++) {
      final frac = i / count;
      final env = sin(pi * frac);
      final freq = 420 - 310 * frac;
      phase += 2 * pi * freq / sampleRate;
      final noise = (rng.nextDouble() * 2 - 1) * 0.55;
      final tone = sin(phase) * 0.45;
      out[i] = (noise + tone) * volume * env;
    }
    return out;
  }

  static double _sampleWave(_Wave wave, double freq, double t) {
    final cycle = (freq * t) % 1.0;
    return switch (wave) {
      _Wave.sine => sin(2 * pi * cycle),
      _Wave.triangle => 1.0 - 4.0 * (cycle - 0.5).abs(),
      _Wave.square => cycle < 0.5 ? 1.0 : -1.0,
      _Wave.sawtooth => 2.0 * cycle - 1.0,
    };
  }

  static Uint8List _encodeWav(List<double> samples) {
    final dataSize = samples.length * 2;
    final buffer = ByteData(44 + dataSize);

    void writeAscii(int offset, String s) {
      for (var i = 0; i < s.length; i++) {
        buffer.setUint8(offset + i, s.codeUnitAt(i));
      }
    }

    writeAscii(0, 'RIFF');
    buffer.setUint32(4, 36 + dataSize, Endian.little);
    writeAscii(8, 'WAVE');
    writeAscii(12, 'fmt ');
    buffer.setUint32(16, 16, Endian.little);
    buffer.setUint16(20, 1, Endian.little); // PCM
    buffer.setUint16(22, 1, Endian.little); // Mono
    buffer.setUint32(24, sampleRate, Endian.little);
    buffer.setUint32(28, sampleRate * 2, Endian.little);
    buffer.setUint16(32, 2, Endian.little);
    buffer.setUint16(34, 16, Endian.little);
    writeAscii(36, 'data');
    buffer.setUint32(40, dataSize, Endian.little);

    for (var i = 0; i < samples.length; i++) {
      final clamped = samples[i].clamp(-1.0, 1.0);
      buffer.setInt16(
        44 + i * 2,
        (clamped * 32767).round().clamp(-32768, 32767),
        Endian.little,
      );
    }
    return buffer.buffer.asUint8List();
  }
}

enum _Wave {
  sine,
  triangle,
  square,
  sawtooth,
}
