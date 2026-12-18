import 'dart:async';
import 'dart:io';

import 'package:ffmpeg_kit_flutter_new_min_gpl/ffmpeg_kit.dart';
import 'package:ffmpeg_kit_flutter_new_min_gpl/return_code.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class _RunResult {
  final bool success;
  final bool cancelled;
  final String errorSummary;

  const _RunResult({
    required this.success,
    required this.cancelled,
    this.errorSummary = '',
  });
}

enum _AudioMode { aacSynced, aacBasic, none }

class FfmpegMediaEngine {
  Future<Directory> _getJobsRoot() async {
    final tempDir = await getTemporaryDirectory();
    final root = Directory(p.join(tempDir.path, 'whats4k_jobs'));
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  Future<void> clearOldCache() async {
    final root = await _getJobsRoot();
    if (await root.exists()) {
      for (final entity in root.listSync()) {
        try {
          entity.deleteSync(recursive: true);
        } catch (_) {}
      }
    }
  }

  Future<void> cancelAll() async {
    await FFmpegKit.cancel();
  }

  void _cleanDir(Directory dir) {
    for (final entity in dir.listSync()) {
      try {
        entity.deleteSync(recursive: true);
      } catch (_) {}
    }
  }

  List<String> _buildArgs({
    required String inputPath,
    required String outputPattern,
    required String vf,
    required int crf,
    required int videoMaxKbps,
    required int bufSizeKbps,
    required bool shouldSplit,
    required int splitSeconds,
    required _AudioMode audioMode,
  }) {
    final args = <String>[
      '-y',
      '-fflags',
      '+genpts+discardcorrupt',
      '-err_detect',
      'ignore_err',
      '-i',
      inputPath,
      '-map',
      '0:v:0',
      if (audioMode != _AudioMode.none) ...['-map', '0:a:0?'],
      '-map_metadata',
      '-1',
      '-sn',
      '-dn',
      '-max_muxing_queue_size',
      '4096',
      '-sws_flags',
      'lanczos',
      '-vf',
      vf,
      '-c:v',
      'libx264',
      '-profile:v',
      'high',
      '-level',
      '4.1',
      '-tag:v',
      'avc1',
      '-pix_fmt',
      'yuv420p',
      '-color_range',
      'tv',
      '-colorspace',
      'bt709',
      '-color_primaries',
      'bt709',
      '-color_trc',
      'bt709',
      '-preset',
      'medium',
      '-crf',
      '$crf',
      '-maxrate',
      '${videoMaxKbps}k',
      '-bufsize',
      '${bufSizeKbps}k',
      '-g',
      '30',
      '-keyint_min',
      '30',
      '-sc_threshold',
      '40',
    ];

    switch (audioMode) {
      case _AudioMode.aacSynced:
        args.addAll([
          '-af',
          'aresample=async=1:first_pts=0',
          '-c:a',
          'aac',
          '-b:a',
          '128k',
          '-ar',
          '48000',
          '-ac',
          '2',
        ]);
        break;
      case _AudioMode.aacBasic:
        args.addAll(['-c:a', 'aac', '-b:a', '128k', '-ac', '2']);
        break;
      case _AudioMode.none:
        args.add('-an');
        break;
    }

    if (shouldSplit) {
      args.addAll([
        '-force_key_frames',
        'expr:gte(t,n_forced*$splitSeconds)',
        '-f',
        'segment',
        '-segment_time',
        '$splitSeconds',
        '-segment_format',
        'mp4',
        '-reset_timestamps',
        '1',
        '-segment_format_options',
        'movflags=+faststart',
        outputPattern,
      ]);
    } else {
      args.addAll(['-movflags', '+faststart', outputPattern]);
    }

    return args;
  }

  Future<_RunResult> _executePass({
    required List<String> args,
    required int totalMs,
    void Function(double progress)? onProgress,
  }) {
    final completer = Completer<_RunResult>();

    FFmpegKit.executeWithArgumentsAsync(
      args,
      (session) async {
        final returnCode = await session.getReturnCode();

        if (ReturnCode.isSuccess(returnCode)) {
          completer.complete(const _RunResult(success: true, cancelled: false));
        } else if (ReturnCode.isCancel(returnCode)) {
          completer.complete(const _RunResult(success: false, cancelled: true));
        } else {
          final rawLogs = await session.getAllLogsAsString() ?? '';
          debugPrint('=== FFmpeg Error Logs ===\n$rawLogs');

          final lines = rawLogs
              .split('\n')
              .map((l) => l.trim())
              .where((l) => l.isNotEmpty)
              .toList();

          final errRegex = RegExp(
            r'error|invalid|too many|cannot|unable|could not|no space|broken|failed',
            caseSensitive: false,
          );

          final errorLines = lines
              .where(
                (l) =>
                    errRegex.hasMatch(l) &&
                    !l.startsWith('[libx264') &&
                    l != 'Conversion failed!',
              )
              .toList();

          final displayLines = errorLines.isNotEmpty
              ? errorLines.sublist(
                  errorLines.length > 5 ? errorLines.length - 5 : 0,
                )
              : lines
                    .where((l) => !l.startsWith('[libx264'))
                    .toList()
                    .reversed
                    .take(5)
                    .toList()
                    .reversed
                    .toList();

          completer.complete(
            _RunResult(
              success: false,
              cancelled: false,
              errorSummary: displayLines.join('\n'),
            ),
          );
        }
      },
      null,
      (statistics) {
        final currentMs = statistics.getTime().toDouble();
        if (totalMs > 0 && currentMs > 0) {
          onProgress?.call((currentMs / totalMs).clamp(0.0, 0.99));
        }
      },
    );

    return completer.future;
  }

  Future<List<File>> optimizeAutoHd({
    required String inputPath,
    required Duration duration,
    required int sourceWidth,
    required int sourceHeight,
    bool autoSplit = true,
    int splitSeconds = 60,
    void Function(double progress)? onProgress,
  }) async {
    await clearOldCache();

    final root = await _getJobsRoot();
    final jobDir = Directory(
      p.join(root.path, 'job_${DateTime.now().millisecondsSinceEpoch}'),
    );
    await jobDir.create(recursive: true);

    final totalMs = duration.inMilliseconds;
    final totalSec = duration.inSeconds.clamp(1, 3600);
    final shouldSplit = autoSplit && (totalSec > splitSeconds);
    final effectiveClipSec = shouldSplit ? splitSeconds : totalSec;

    // Target bitrate tajam tapi tetap aman di bawah batas ukuran HD WhatsApp (~15 MB per klip)
    const targetMaxBytes = 15 * 1024 * 1024;
    final totalKbps = ((targetMaxBytes * 8) / effectiveClipSec / 1000).round();
    final videoMaxKbps = (totalKbps - 128).clamp(2400, 4000);
    final bufSizeKbps = (videoMaxKbps * 1.4).round();
    const crf = 18;

    final outputPattern = shouldSplit
        ? p.join(jobDir.path, 'whats4k_part_%03d.mp4')
        : p.join(jobDir.path, 'whats4k_hd.mp4');

    // Pakai iw/ih langsung dari FFmpeg setelah auto-rotate supaya video potret tidak menyusut
    const scaleFilter =
        "scale=w='if(gt(iw,ih),min(1920,iw),min(1080,iw))':"
        "h='if(gt(iw,ih),min(1080,ih),min(1920,ih))':"
        'force_original_aspect_ratio=decrease:force_divisible_by=2';

    final vf = [
      scaleFilter,
      'fps=30',
      'unsharp=3:3:0.30:3:3:0.0',
      'format=yuv420p',
    ].join(',');

    // Pass 1: Audio AAC + sinkronisasi timestamp (paling stabil)
    // Pass 2: Audio AAC polos (tetap mempertahankan suara bila filter audio bermasalah)
    // Pass 3: Tanpa audio hanya jika track audio sumber benar-benar rusak
    const passes = [_AudioMode.aacSynced, _AudioMode.aacBasic, _AudioMode.none];

    _RunResult? lastResult;
    for (int i = 0; i < passes.length; i++) {
      if (i > 0) {
        _cleanDir(jobDir);
        onProgress?.call(0.0);
      }

      final args = _buildArgs(
        inputPath: inputPath,
        outputPattern: outputPattern,
        vf: vf,
        crf: crf,
        videoMaxKbps: videoMaxKbps,
        bufSizeKbps: bufSizeKbps,
        shouldSplit: shouldSplit,
        splitSeconds: splitSeconds,
        audioMode: passes[i],
      );

      final result = await _executePass(
        args: args,
        totalMs: totalMs,
        onProgress: onProgress,
      );

      if (result.cancelled) {
        throw 'Proses kompresi dibatalkan.';
      }
      if (result.success) {
        lastResult = result;
        break;
      }
      lastResult = result;
    }

    if (lastResult == null || !lastResult.success) {
      throw 'Gagal memproses video:\n${lastResult?.errorSummary ?? "Error tidak diketahui"}';
    }

    final files =
        jobDir
            .listSync()
            .whereType<File>()
            .where((f) => f.path.endsWith('.mp4'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));

    if (files.isEmpty) {
      throw 'File hasil tidak ditemukan.';
    }

    onProgress?.call(1.0);
    return files;
  }
}
