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

  List<String> _buildArgs({
    required String inputPath,
    required String outputPattern,
    required String vf,
    required int crf,
    required int videoMaxKbps,
    required int bufSizeKbps,
    required bool shouldSplit,
    required int splitSeconds,
    required bool copyAudio,
  }) {
    final args = <String>[
      '-y',
      '-err_detect',
      'ignore_err',
      '-i',
      inputPath,
      '-map',
      '0:v:0',
      '-map',
      '0:a:0?',
      '-max_muxing_queue_size',
      '2048',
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
      '-pix_fmt',
      'yuv420p',
      '-colorspace',
      'bt709',
      '-color_primaries',
      'bt709',
      '-color_trc',
      'bt709',
      '-preset',
      'fast',
      '-crf',
      '$crf',
      '-maxrate',
      '${videoMaxKbps}k',
      '-bufsize',
      '${bufSizeKbps}k',
    ];

    if (copyAudio) {
      // Salin audio asli tanpa decode/resample (bebas error auto_aresample & kualitas utuh)
      args.addAll(['-c:a', 'copy']);
    } else {
      // Fallback aman untuk file non-AAC (misal MKV/WebM) tanpa memaksa -ar / -ac
      args.addAll(['-c:a', 'aac', '-b:a', '128k']);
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
    required bool isLandscape,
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

    const targetMaxBytes = 18 * 1024 * 1024;
    final totalKbps = ((targetMaxBytes * 8) / effectiveClipSec / 1000).round();
    final videoMaxKbps = (totalKbps - 128).clamp(2400, 5500);
    final bufSizeKbps = videoMaxKbps * 2;
    final crf = effectiveClipSec <= 30 ? 19 : 20;

    final outputPattern = shouldSplit
        ? p.join(jobDir.path, 'whats4k_part_%03d.mp4')
        : p.join(jobDir.path, 'whats4k_hd.mp4');

    const maxShortSide = 1080;
    final scaleFilter = isLandscape
        ? "scale=-2:'trunc(min($maxShortSide,ih)/2)*2'"
        : "scale='trunc(min($maxShortSide,iw)/2)*2':-2";

    final vf = [
      scaleFilter,
      'fps=30',
      'eq=contrast=1.02:saturation=1.05',
      'unsharp=3:3:0.38:3:3:0.0',
    ].join(',');

    // Tahap 1: Copy audio asli (paling cepat & bebas bug auto_aresample)
    final primaryArgs = _buildArgs(
      inputPath: inputPath,
      outputPattern: outputPattern,
      vf: vf,
      crf: crf,
      videoMaxKbps: videoMaxKbps,
      bufSizeKbps: bufSizeKbps,
      shouldSplit: shouldSplit,
      splitSeconds: splitSeconds,
      copyAudio: true,
    );

    var result = await _executePass(
      args: primaryArgs,
      totalMs: totalMs,
      onProgress: onProgress,
    );

    if (result.cancelled) {
      throw 'Proses kompresi dibatalkan.';
    }

    // Tahap 2 (Fallback otomatis jika format audio sumber tidak bisa di-copy ke MP4)
    if (!result.success) {
      for (final entity in jobDir.listSync()) {
        try {
          entity.deleteSync(recursive: true);
        } catch (_) {}
      }
      onProgress?.call(0.0);

      final fallbackArgs = _buildArgs(
        inputPath: inputPath,
        outputPattern: outputPattern,
        vf: vf,
        crf: crf,
        videoMaxKbps: videoMaxKbps,
        bufSizeKbps: bufSizeKbps,
        shouldSplit: shouldSplit,
        splitSeconds: splitSeconds,
        copyAudio: false,
      );

      result = await _executePass(
        args: fallbackArgs,
        totalMs: totalMs,
        onProgress: onProgress,
      );

      if (result.cancelled) {
        throw 'Proses kompresi dibatalkan.';
      }
      if (!result.success) {
        throw 'Gagal memproses video:\n${result.errorSummary}';
      }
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
