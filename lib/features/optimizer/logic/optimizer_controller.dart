import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:gal/gal.dart';
import 'package:image_picker/image_picker.dart';
import 'package:video_player/video_player.dart';

import '../data/services/ffmpeg_engine.dart';

enum OptimizerStatus { idle, processing, done, error }

class OptimizerState {
  final File? inputFile;
  final int inputSizeBytes;
  final Duration inputDuration;
  final Size inputResolution;
  final bool autoSplit;
  final OptimizerStatus status;
  final double progress;
  final List<File> outputFiles;
  final int outputTotalBytes;
  final String? errorMessage;
  final bool isSaving;

  const OptimizerState({
    this.inputFile,
    this.inputSizeBytes = 0,
    this.inputDuration = Duration.zero,
    this.inputResolution = Size.zero,
    this.autoSplit = true,
    this.status = OptimizerStatus.idle,
    this.progress = 0.0,
    this.outputFiles = const [],
    this.outputTotalBytes = 0,
    this.errorMessage,
    this.isSaving = false,
  });

  OptimizerState copyWith({
    File? inputFile,
    int? inputSizeBytes,
    Duration? inputDuration,
    Size? inputResolution,
    bool? autoSplit,
    OptimizerStatus? status,
    double? progress,
    List<File>? outputFiles,
    int? outputTotalBytes,
    String? errorMessage,
    bool clearError = false,
    bool? isSaving,
  }) {
    return OptimizerState(
      inputFile: inputFile ?? this.inputFile,
      inputSizeBytes: inputSizeBytes ?? this.inputSizeBytes,
      inputDuration: inputDuration ?? this.inputDuration,
      inputResolution: inputResolution ?? this.inputResolution,
      autoSplit: autoSplit ?? this.autoSplit,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      outputFiles: outputFiles ?? this.outputFiles,
      outputTotalBytes: outputTotalBytes ?? this.outputTotalBytes,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
      isSaving: isSaving ?? this.isSaving,
    );
  }
}

class OptimizerController extends Notifier<OptimizerState> {
  final _picker = ImagePicker();
  final _engine = FfmpegMediaEngine();

  @override
  OptimizerState build() => const OptimizerState();

  Future<void> pickVideo() async {
    final picked = await _picker.pickVideo(source: ImageSource.gallery);
    if (picked == null) return;

    final file = File(picked.path);
    final sizeBytes = await file.length();

    final probe = VideoPlayerController.file(file);
    try {
      await probe.initialize();
      state = OptimizerState(
        inputFile: file,
        inputSizeBytes: sizeBytes,
        inputDuration: probe.value.duration,
        inputResolution: probe.value.size,
        autoSplit: state.autoSplit,
        status: OptimizerStatus.idle,
      );
    } catch (e) {
      state = state.copyWith(
        status: OptimizerStatus.error,
        errorMessage: 'Video tidak dapat dibaca: $e',
      );
    } finally {
      await probe.dispose();
    }
  }

  void toggleAutoSplit(bool enabled) {
    if (state.status == OptimizerStatus.processing) return;
    state = state.copyWith(autoSplit: enabled);
  }

  Future<void> startOptimization() async {
    final file = state.inputFile;
    if (file == null || state.status == OptimizerStatus.processing) return;

    state = state.copyWith(
      status: OptimizerStatus.processing,
      progress: 0.0,
      outputFiles: const [],
      outputTotalBytes: 0,
      clearError: true,
    );

    try {
      final results = await _engine.optimizeAutoHd(
        inputPath: file.path,
        duration: state.inputDuration,
        sourceWidth: state.inputResolution.width.round(),
        sourceHeight: state.inputResolution.height.round(),
        autoSplit: state.autoSplit,
        splitSeconds: 60,
        onProgress: (p) {
          state = state.copyWith(progress: p);
        },
      );

      var totalOut = 0;
      for (final f in results) {
        totalOut += await f.length();
      }

      state = state.copyWith(
        status: OptimizerStatus.done,
        progress: 1.0,
        outputFiles: results,
        outputTotalBytes: totalOut,
      );
    } catch (e) {
      state = state.copyWith(
        status: OptimizerStatus.error,
        errorMessage: e.toString(),
      );
    }
  }

  Future<void> cancelOptimization() async {
    await _engine.cancelAll();
  }

  Future<String> saveAllToGallery() async {
    if (state.outputFiles.isEmpty) return 'Belum ada video hasil.';
    state = state.copyWith(isSaving: true);
    try {
      for (final file in state.outputFiles) {
        await Gal.putVideo(file.path, album: 'Whats4K');
      }
      return '${state.outputFiles.length} klip tersimpan di album Whats4K.';
    } catch (e) {
      return 'Gagal menyimpan ke galeri: $e';
    } finally {
      state = state.copyWith(isSaving: false);
    }
  }
}

final optimizerProvider = NotifierProvider<OptimizerController, OptimizerState>(
  OptimizerController.new,
);
