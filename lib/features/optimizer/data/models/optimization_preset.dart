enum StatusPresetType { balanced720p, maxHd1080p, fastMotion }

class OptimizationPreset {
  final StatusPresetType type;
  final String name;
  final String subtitle;
  final int targetShortSide;
  final int fps;
  final int crf;
  final String maxRate;
  final String bufSize;
  final double sharpenAmount;

  const OptimizationPreset({
    required this.type,
    required this.name,
    required this.subtitle,
    required this.targetShortSide,
    required this.fps,
    required this.crf,
    required this.maxRate,
    required this.bufSize,
    required this.sharpenAmount,
  });

  static const balanced = OptimizationPreset(
    type: StatusPresetType.balanced720p,
    name: 'Balanced HD',
    subtitle: '720p • 30fps • Paling aman dari kompresi WA',
    targetShortSide: 720,
    fps: 30,
    crf: 22,
    maxRate: '3200k',
    bufSize: '6400k',
    sharpenAmount: 0.35,
  );

  static const maxHd = OptimizationPreset(
    type: StatusPresetType.maxHd1080p,
    name: 'Ultra Crisp 1080p',
    subtitle: '1080p • 30fps • Cocok bareng tombol HD WA',
    targetShortSide: 1080,
    fps: 30,
    crf: 20,
    maxRate: '5000k',
    bufSize: '10000k',
    sharpenAmount: 0.30,
  );

  static const fastMotion = OptimizationPreset(
    type: StatusPresetType.fastMotion,
    name: 'Gaming / Fast Cut',
    subtitle: '720p • Bitrate lebih lega untuk transisi cepat',
    targetShortSide: 720,
    fps: 30,
    crf: 21,
    maxRate: '4200k',
    bufSize: '8400k',
    sharpenAmount: 0.45,
  );

  static const List<OptimizationPreset> all = [balanced, maxHd, fastMotion];
}