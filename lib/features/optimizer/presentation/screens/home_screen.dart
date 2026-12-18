import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../../logic/optimizer_controller.dart';
import 'wa_web_relay_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const String _waPhonePrefKey = 'whats4k_target_wa_phone';

  VideoPlayerController? _previewController;
  String? _loadedPath;
  final TextEditingController _phoneController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _loadSavedPhone();
  }

  Future<void> _loadSavedPhone() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(_waPhonePrefKey) ?? '';
    if (!mounted) return;
    _phoneController.text = saved;
  }

  Future<void> _savePhone(String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_waPhonePrefKey, value.trim());
  }

  /// Ubah format 08xxx / +62 8xxx / 62-8xxx menjadi 628xxx
  String _normalizeWaPhone(String raw) {
    final digits = raw.replaceAll(RegExp(r'[^0-9]'), '');
    if (digits.isEmpty) return '';
    if (digits.startsWith('0')) {
      return '62${digits.substring(1)}';
    }
    return digits;
  }

  Future<void> _loadPreview(File? file) async {
    if (file == null || file.path == _loadedPath) return;
    _loadedPath = file.path;

    await _previewController?.dispose();
    final ctrl = VideoPlayerController.file(file);
    await ctrl.initialize();
    ctrl.setLooping(true);
    if (!mounted) {
      await ctrl.dispose();
      return;
    }
    setState(() => _previewController = ctrl);
  }

  @override
  void dispose() {
    _previewController?.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  String _formatBytes(int bytes) {
    if (bytes <= 0) return '0 MB';
    final mb = bytes / (1024 * 1024);
    return '${mb.toStringAsFixed(2)} MB';
  }

  String _formatDuration(Duration d) {
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  void _openWaWebRelay({List<String> videoPaths = const []}) {
    final normalizedPhone = _normalizeWaPhone(_phoneController.text);

    if (videoPaths.isNotEmpty && normalizedPhone.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Isi nomor WA pribadimu dulu biar otomatis masuk ke chat diri sendiri.',
          ),
        ),
      );
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => WaWebRelayScreen(
          videoPaths: videoPaths,
          targetPhone: normalizedPhone.isEmpty ? null : normalizedPhone,
          autoSend: true,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(optimizerProvider);
    final controller = ref.read(optimizerProvider.notifier);

    ref.listen<OptimizerState>(optimizerProvider, (prev, next) {
      if (prev?.inputFile?.path != next.inputFile?.path) {
        _loadPreview(next.inputFile);
      }
    });

    final isProcessing = state.status == OptimizerStatus.processing;

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Text(
              'Whats4K',
              style: TextStyle(
                fontWeight: FontWeight.w700,
                letterSpacing: -0.5,
              ),
            ),
            SizedBox(width: 8),
            Text(
              'AUTO HD',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Color(0xFF22C55E),
                letterSpacing: 1.0,
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Buka WA Web Relay',
            icon: const Icon(Icons.open_in_browser, size: 22),
            onPressed: () => _openWaWebRelay(),
          ),
          if (state.inputFile != null && !isProcessing)
            TextButton.icon(
              onPressed: controller.pickVideo,
              icon: const Icon(Icons.swap_horiz, size: 18),
              label: const Text('Ganti'),
            ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          // 1. Picker / Preview Card
          _buildPreviewCard(state, controller),
          const SizedBox(height: 16),

          // 2. Info Auto-HD Engine
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFF111114),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: const Row(
              children: [
                Icon(Icons.auto_awesome, color: Color(0xFF22C55E), size: 18),
                SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'Smart Auto-HD aktif • Otomatis atur 1080p, bitrate dinamis, warna BT.709, & ketajaman optimal untuk Status WA.',
                    style: TextStyle(
                      fontSize: 12,
                      color: Color(0xFFA1A1AA),
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // 3. Opsi Auto-Split
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            decoration: BoxDecoration(
              color: const Color(0xFF111114),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text(
                'Auto-Split 60 Detik',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              subtitle: const Text(
                'Potong otomatis video panjang sesuai batas slide Status WA',
                style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
              ),
              activeThumbColor: const Color(0xFF22C55E),
              value: state.autoSplit,
              onChanged: isProcessing ? null : controller.toggleAutoSplit,
            ),
          ),
          const SizedBox(height: 12),

          // 4. Input Nomor WA Pribadi (tersimpan otomatis)
          Container(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 14),
            decoration: BoxDecoration(
              color: const Color(0xFF111114),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF27272A)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Nomor WA Pribadi (Auto-Kirim)',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 4),
                const Text(
                  'Tersimpan otomatis • Ketik 08xxx atau 628xxx untuk buka chat diri sendiri',
                  style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _phoneController,
                  enabled: !isProcessing,
                  keyboardType: TextInputType.phone,
                  onChanged: _savePhone,
                  style: const TextStyle(
                    fontSize: 14,
                    color: Color(0xFFFAFAFA),
                  ),
                  decoration: InputDecoration(
                    hintText: 'Contoh: 0822xxxxxxxx',
                    hintStyle: const TextStyle(
                      fontSize: 13,
                      color: Color(0xFF71717A),
                    ),
                    prefixIcon: const Icon(
                      Icons.phone_outlined,
                      size: 18,
                      color: Color(0xFF22C55E),
                    ),
                    isDense: true,
                    filled: true,
                    fillColor: const Color(0xFF09090B),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 12,
                    ),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFF27272A)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFF27272A)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10),
                      borderSide: const BorderSide(color: Color(0xFF22C55E)),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // 5. Progress / Error / Result
          if (isProcessing) _buildProgressBox(state, controller),
          if (state.status == OptimizerStatus.error &&
              state.errorMessage != null)
            _buildErrorBox(state.errorMessage!),
          if (state.status == OptimizerStatus.done)
            _buildResultBox(state, controller),

          const SizedBox(height: 16),

          // 6. Tombol 1-Klik Utama
          if (!isProcessing)
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: state.inputFile == null
                    ? null
                    : controller.startOptimization,
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFAFAFA),
                  foregroundColor: const Color(0xFF09090B),
                  disabledBackgroundColor: const Color(0xFF27272A),
                  disabledForegroundColor: const Color(0xFF71717A),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: Text(
                  state.status == OptimizerStatus.done
                      ? 'Kompres Ulang HD'
                      : 'Kompres ke HD Status',
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildPreviewCard(
    OptimizerState state,
    OptimizerController controller,
  ) {
    if (state.inputFile == null) {
      return InkWell(
        onTap: controller.pickVideo,
        borderRadius: BorderRadius.circular(16),
        child: Container(
          height: 230,
          decoration: BoxDecoration(
            color: const Color(0xFF111114),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF27272A)),
          ),
          child: const Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.video_library_outlined,
                size: 42,
                color: Color(0xFFFAFAFA),
              ),
              SizedBox(height: 12),
              Text(
                'Pilih Video dari Galeri',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
              ),
              SizedBox(height: 4),
              Text(
                'Langsung dioptimalkan otomatis tanpa ribet setting',
                style: TextStyle(fontSize: 12, color: Color(0xFFA1A1AA)),
              ),
            ],
          ),
        ),
      );
    }

    final ctrl = _previewController;
    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF111114),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        children: [
          GestureDetector(
            onTap: () {
              if (ctrl == null) return;
              setState(() {
                ctrl.value.isPlaying ? ctrl.pause() : ctrl.play();
              });
            },
            child: Container(
              height: 250,
              width: double.infinity,
              color: Colors.black,
              child: ctrl != null && ctrl.value.isInitialized
                  ? Stack(
                      alignment: Alignment.center,
                      children: [
                        AspectRatio(
                          aspectRatio: ctrl.value.aspectRatio,
                          child: VideoPlayer(ctrl),
                        ),
                        if (!ctrl.value.isPlaying)
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: const BoxDecoration(
                              color: Colors.black54,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.play_arrow,
                              color: Colors.white,
                              size: 30,
                            ),
                          ),
                      ],
                    )
                  : const Center(child: CircularProgressIndicator()),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  '${state.inputResolution.width.toInt()}×${state.inputResolution.height.toInt()}',
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFA1A1AA),
                  ),
                ),
                Text(
                  _formatDuration(state.inputDuration),
                  style: const TextStyle(
                    fontSize: 12,
                    color: Color(0xFFA1A1AA),
                  ),
                ),
                Text(
                  _formatBytes(state.inputSizeBytes),
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFFFAFAFA),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProgressBox(
    OptimizerState state,
    OptimizerController controller,
  ) {
    final pct = (state.progress * 100).toStringAsFixed(0);
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF111114),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF27272A)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text(
                'Mengoptimalkan ke Auto-HD...',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
              Text(
                '$pct%',
                style: const TextStyle(
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF22C55E),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: state.progress > 0 ? state.progress : null,
              minHeight: 7,
              backgroundColor: const Color(0xFF27272A),
              color: const Color(0xFF22C55E),
            ),
          ),
          const SizedBox(height: 12),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: controller.cancelOptimization,
              style: TextButton.styleFrom(
                foregroundColor: const Color(0xFFEF4444),
              ),
              child: const Text('Batalkan'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBox(String message) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0xFF271316),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF7F1D1D)),
      ),
      child: Text(
        message,
        style: const TextStyle(fontSize: 12, color: Color(0xFFFCA5A5)),
      ),
    );
  }

  Widget _buildResultBox(OptimizerState state, OptimizerController controller) {
    final allPaths = state.outputFiles.map((f) => f.path).toList();
    final clipCount = allPaths.length;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFF0E1B13),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: const Color(0xFF166534)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.check_circle,
                color: Color(0xFF22C55E),
                size: 20,
              ),
              const SizedBox(width: 8),
              Text(
                'Siap Upload ($clipCount klip HD)',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            'Asli: ${_formatBytes(state.inputSizeBytes)}  →  Hasil: ${_formatBytes(state.outputTotalBytes)}',
            style: const TextStyle(fontSize: 13, color: Color(0xFFD4D4D8)),
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: FilledButton.icon(
              onPressed: state.isSaving
                  ? null
                  : () async {
                      final msg = await controller.saveAllToGallery();
                      if (!mounted) return;
                      ScaffoldMessenger.of(context)
                          .showSnackBar(SnackBar(content: Text(msg)));
                    },
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF22C55E),
                foregroundColor: const Color(0xFF09090B),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.save_alt, size: 18),
              label: Text(
                state.isSaving ? 'Menyimpan...' : 'Simpan ke Galeri',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            height: 44,
            child: OutlinedButton.icon(
              onPressed: allPaths.isEmpty
                  ? null
                  : () => _openWaWebRelay(videoPaths: allPaths),
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFAFAFA),
                side: const BorderSide(color: Color(0xFF22C55E)),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.send, size: 18),
              label: Text(
                clipCount > 1
                    ? 'Kirim $clipCount Klip HD via WA Web'
                    : 'Kirim HD via WA Web',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
