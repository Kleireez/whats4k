import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_inappwebview/flutter_inappwebview.dart';
import 'package:url_launcher/url_launcher.dart';

class WaWebRelayScreen extends StatefulWidget {
  final List<String> videoPaths;
  final String? targetPhone; // Format angka diawali 62, misal: 6281234567890
  final bool autoSend;

  const WaWebRelayScreen({
    super.key,
    this.videoPaths = const [],
    this.targetPhone,
    this.autoSend = true,
  });

  @override
  State<WaWebRelayScreen> createState() => _WaWebRelayScreenState();
}

class _WaWebRelayScreenState extends State<WaWebRelayScreen> {
  InAppWebViewController? _controller;
  double _progress = 0;
  bool _isInjecting = false;
  bool _hasInjected = false;
  bool _isSent = false;
  bool _isWarning = false;
  String? _statusText;

  static const String _desktopUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) '
      'AppleWebKit/537.36 (KHTML, like Gecko) '
      'Chrome/131.0.0.0 Safari/537.36';

  String get _initialUrl {
    final phone = widget.targetPhone?.replaceAll(RegExp(r'[^0-9]'), '');
    if (phone != null && phone.isNotEmpty) {
      return 'https://web.whatsapp.com/send?phone=$phone';
    }
    return 'https://web.whatsapp.com';
  }

  Future<void> _openWhatsAppApp() async {
    final phone = widget.targetPhone?.replaceAll(RegExp(r'[^0-9]'), '');
    final primaryUri = (phone != null && phone.isNotEmpty)
        ? Uri.parse('whatsapp://send?phone=$phone')
        : Uri.parse('whatsapp://');

    bool launched = false;
    try {
      launched = await launchUrl(
        primaryUri,
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {}

    if (!launched && primaryUri.toString() != 'whatsapp://') {
      try {
        launched = await launchUrl(
          Uri.parse('whatsapp://'),
          mode: LaunchMode.externalApplication,
        );
      } catch (_) {}
    }

    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Aplikasi WhatsApp tidak ditemukan di HP ini.'),
        ),
      );
    }
  }

  Future<bool> _hasVideoInput(InAppWebViewController ctrl) async {
    final res = await ctrl.evaluateJavascript(source: '''
      (function() {
        if (window.__w4kCapturedInput) return true;
        return document.querySelector(
          'input[type="file"][accept*="video"], input[type="file"][accept*="mp4"]'
        ) !== null;
      })();
    ''');
    return res == true || res == 'true';
  }

  /// Klik tombol Lampirkan 1x, lalu klik item "Foto & video" untuk menangkap input file-nya
  Future<bool> _ensureVideoInputReady(InAppWebViewController ctrl) async {
    await ctrl.evaluateJavascript(source: 'window.__w4kCapturedInput = null;');
    if (await _hasVideoInput(ctrl)) return true;

    await ctrl.evaluateJavascript(source: '''
      (function() {
        const selectors = [
          'footer [data-icon="ic-attach-file"]',
          'footer [data-icon*="attach"]',
          'footer [aria-label*="lampir" i]',
          'footer [aria-label*="attach" i]',
          'footer [data-icon*="plus"]',
          'footer [data-icon*="clip"]',
          'footer [title*="lampir" i]',
          'footer [title*="attach" i]'
        ];
        for (const sel of selectors) {
          const el = document.querySelector(sel);
          if (el) {
            const btn = el.closest('button, [role="button"]') || el;
            btn.click();
            return true;
          }
        }
        return false;
      })();
    ''');

    for (int i = 0; i < 7; i++) {
      await Future.delayed(const Duration(milliseconds: 200));
      if (await _hasVideoInput(ctrl)) return true;
    }

    await ctrl.evaluateJavascript(source: '''
      (function() {
        window.__w4kCapturedInput = null;
        if (!window.__w4kOrigInputClick) {
          window.__w4kOrigInputClick = HTMLInputElement.prototype.click;
        }
        HTMLInputElement.prototype.click = function() {
          if (this && this.type === 'file') {
            window.__w4kCapturedInput = this;
            return;
          }
          return window.__w4kOrigInputClick.apply(this, arguments);
        };

        if (HTMLInputElement.prototype.showPicker && !window.__w4kOrigShowPicker) {
          window.__w4kOrigShowPicker = HTMLInputElement.prototype.showPicker;
        }
        if (HTMLInputElement.prototype.showPicker) {
          HTMLInputElement.prototype.showPicker = function() {
            if (this && this.type === 'file') {
              window.__w4kCapturedInput = this;
              return;
            }
            return window.__w4kOrigShowPicker.apply(this, arguments);
          };
        }

        const isVis = (el) => {
          const r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };

        const candidates = Array.from(
          document.querySelectorAll('li, [role="menuitem"], [role="button"], button, span')
        ).filter(el => {
          if (el.closest('footer') || el.closest('#side') || !isVis(el)) return false;
          const text = (el.innerText || el.getAttribute('aria-label') || '')
            .trim()
            .replace(/\\s+/g, ' ')
            .toLowerCase();
          if (!text || text.length > 30) return false;
          return (
            (text.includes('foto') && text.includes('video')) ||
            (text.includes('photo') && text.includes('video')) ||
            text === 'galeri' ||
            text === 'gallery'
          );
        });

        candidates.sort((a, b) => (a.innerText || '').length - (b.innerText || '').length);
        const picked = candidates[0];
        if (picked) {
          const target = picked.closest('li, [role="menuitem"], [role="button"], button') || picked;
          target.click();
          return true;
        }
        return false;
      })();
    ''');

    for (int i = 0; i < 6; i++) {
      await Future.delayed(const Duration(milliseconds: 150));
      if (await _hasVideoInput(ctrl)) break;
    }

    await ctrl.evaluateJavascript(source: '''
      (function() {
        if (window.__w4kOrigInputClick) {
          HTMLInputElement.prototype.click = window.__w4kOrigInputClick;
        }
        if (window.__w4kOrigShowPicker) {
          HTMLInputElement.prototype.showPicker = window.__w4kOrigShowPicker;
        }
      })();
    ''');

    return await _hasVideoInput(ctrl);
  }

  Future<bool> _isPreviewOpen(InAppWebViewController ctrl) async {
    final res = await ctrl.evaluateJavascript(source: '''
      (function() {
        const isVis = (el) => {
          if (!el) return false;
          const r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };

        const sendNodes = document.querySelectorAll(
          '[data-icon*="send"], [aria-label="Send" i], [aria-label="Kirim" i], [title="Send" i], [title="Kirim" i]'
        );
        for (const el of sendNodes) {
          if (el.closest('footer') || el.closest('#side')) continue;
          const btn = el.closest('button, [role="button"]') || el;
          if (isVis(btn)) return true;
        }

        const editables = document.querySelectorAll('div[contenteditable="true"]');
        for (const ed of editables) {
          if (ed.closest('footer') || ed.closest('#side')) continue;
          if (isVis(ed)) return true;
        }
        return false;
      })();
    ''');
    return res == true || res == 'true';
  }

  /// Cari dan aktifkan tombol HD + opsi "Kualitas HD" di layar pratinjau WA Web
  Future<bool> _tryEnableHdQuality(InAppWebViewController ctrl) async {
    final clickedToolbar = await ctrl.evaluateJavascript(source: '''
      (function() {
        window.__w4kHdBtn = null;
        const isVis = (el) => {
          if (!el) return false;
          const r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };
        const isDisabled = (el) => {
          return el.disabled === true || el.getAttribute('aria-disabled') === 'true';
        };

        const all = Array.from(
          document.querySelectorAll('button, [role="button"], [data-icon]')
        );
        for (const el of all) {
          if (el.closest('footer') || el.closest('#side')) continue;
          const btn = el.closest('button, [role="button"]') || el;
          if (!isVis(btn) || isDisabled(btn)) continue;

          const di = (el.getAttribute('data-icon') || btn.querySelector('[data-icon]')?.getAttribute('data-icon') || '').toLowerCase();
          const al = (btn.getAttribute('aria-label') || '').toLowerCase();
          const ti = (btn.getAttribute('title') || '').toLowerCase();
          const tx = (btn.innerText || '').trim().toUpperCase();

          const isHdIcon = /(^|[-_])hd(\$|[-_])/.test(di) || di.includes('hd-settings') || di.includes('media-hd');
          const isHdLabel = /\\bhd\\b/.test(al) || /\\bhd\\b/.test(ti) || al.includes('kualitas') || al.includes('quality');
          const isHdText = tx === 'HD';

          if (isHdIcon || isHdLabel || isHdText) {
            window.__w4kHdBtn = btn;
            btn.click();
            return true;
          }
        }
        return false;
      })();
    ''');

    if (clickedToolbar != true && clickedToolbar != 'true') {
      return false;
    }

    // Tunggu popover pilihan kualitas muncul, lalu pilih "Kualitas HD" / "HD quality"
    for (int i = 0; i < 6; i++) {
      await Future.delayed(const Duration(milliseconds: 180));
      final pickedHd = await ctrl.evaluateJavascript(source: '''
        (function() {
          const isVis = (el) => {
            if (!el) return false;
            const r = el.getBoundingClientRect();
            return r.width > 0 && r.height > 0;
          };

          const opts = Array.from(
            document.querySelectorAll(
              '[role="radio"], [role="menuitem"], [role="option"], label, li, button, [role="button"]'
            )
          );
          for (const el of opts) {
            if (el === window.__w4kHdBtn || el.contains(window.__w4kHdBtn)) continue;
            if (el.closest('footer') || el.closest('#side') || !isVis(el)) continue;

            const text = (el.innerText || el.getAttribute('aria-label') || '')
              .trim()
              .replace(/\\s+/g, ' ')
              .toLowerCase();
            if (!text || text.length > 90) continue;
            if (text.includes('standar') || text.includes('standard')) continue;

            if (
              text.includes('kualitas hd') ||
              text.includes('hd quality') ||
              text.includes('definisi tinggi') ||
              text.includes('high definition') ||
              /^hd\\b/.test(text)
            ) {
              el.click();
              return true;
            }
          }
          return false;
        })();
      ''');

      if (pickedHd == true || pickedHd == 'true') {
        await Future.delayed(const Duration(milliseconds: 350));
        return true;
      }
    }

    // Jika tidak ada popover (tombol HD langsung toggle), tetap beri jeda singkat
    await Future.delayed(const Duration(milliseconds: 300));
    return true;
  }

  Future<bool> _trySendPreview(
    InAppWebViewController ctrl, {
    required bool allowEnterFallback,
  }) async {
    final allowEnter = allowEnterFallback ? 'true' : 'false';
    final res = await ctrl.evaluateJavascript(source: '''
      (function() {
        const isVis = (el) => {
          if (!el) return false;
          const r = el.getBoundingClientRect();
          return r.width > 0 && r.height > 0;
        };

        const selectors = [
          '[data-icon*="send"]',
          '[aria-label="Send" i]',
          '[aria-label="Kirim" i]',
          '[title="Send" i]',
          '[title="Kirim" i]'
        ];
        for (const sel of selectors) {
          const nodes = document.querySelectorAll(sel);
          for (const el of nodes) {
            if (el.closest('footer') || el.closest('#side')) continue;
            const btn = el.closest('button, [role="button"]') || el;
            if (isVis(btn)) {
              btn.click();
              return true;
            }
          }
        }

        if ($allowEnter) {
          const editables = document.querySelectorAll('div[contenteditable="true"]');
          for (const ed of editables) {
            if (ed.closest('footer') || ed.closest('#side')) continue;
            if (isVis(ed)) {
              ed.focus();
              ['keydown', 'keypress', 'keyup'].forEach(type => {
                ed.dispatchEvent(new KeyboardEvent(type, {
                  key: 'Enter',
                  code: 'Enter',
                  keyCode: 13,
                  which: 13,
                  bubbles: true,
                  cancelable: true
                }));
              });
              return true;
            }
          }
        }

        return false;
      })();
    ''');
    return res == true || res == 'true';
  }

  Future<void> _autoAttachAndSendAll() async {
    final paths = widget.videoPaths;
    final ctrl = _controller;
    if (paths.isEmpty || ctrl == null || _isInjecting) return;

    setState(() {
      _isInjecting = true;
      _hasInjected = true;
      _isSent = false;
      _isWarning = false;
      _statusText = 'Menunggu ruang chat WA Web siap...';
    });

    try {
      // 1. Tunggu ruang chat & kolom ketik muncul (maks 45 detik)
      bool chatReady = false;
      for (int i = 0; i < 45; i++) {
        if (!mounted) return;
        final res = await ctrl.evaluateJavascript(
          source:
              '''document.querySelector('footer div[contenteditable="true"]') !== null;''',
        );
        if (res == true || res == 'true') {
          chatReady = true;
          break;
        }
        await Future.delayed(const Duration(seconds: 1));
      }

      if (!chatReady) {
        if (!mounted) return;
        setState(() {
          _isWarning = true;
          _statusText =
              'Chat belum terbuka. Pastikan WA Web sudah login, lalu ketuk ikon petir untuk coba lagi.';
        });
        return;
      }

      await Future.delayed(const Duration(milliseconds: 800));

      int sentCount = 0;
      int hdCount = 0;
      final total = paths.length;

      // 2. Kirim semua klip secara berurutan
      for (int idx = 0; idx < total; idx++) {
        if (!mounted) return;
        final label = total > 1 ? 'klip ${idx + 1}/$total' : 'video HD';
        final file = File(paths[idx]);

        if (!await file.exists()) continue;

        final bytes = await file.readAsBytes();
        if (bytes.isEmpty) continue;

        setState(() => _statusText = 'Menyiapkan $label...');

        var fileName = paths[idx].split(Platform.pathSeparator).last;
        if (!fileName.toLowerCase().endsWith('.mp4')) {
          fileName = '$fileName.mp4';
        }

        const chunkSize = 128 * 1024;
        int expectedChunks = 0;

        await ctrl.evaluateJavascript(source: 'window.__w4kChunks = [];');
        for (int offset = 0; offset < bytes.length; offset += chunkSize) {
          if (!mounted) return;
          final end = (offset + chunkSize < bytes.length)
              ? offset + chunkSize
              : bytes.length;
          final b64 = base64Encode(bytes.sublist(offset, end));
          await ctrl.evaluateJavascript(
            source: 'window.__w4kChunks.push("$b64");',
          );
          expectedChunks++;
        }

        final receivedChunks = await ctrl.evaluateJavascript(
          source: '(window.__w4kChunks || []).length;',
        );
        if (receivedChunks != expectedChunks) {
          if (!mounted) return;
          setState(() {
            _isWarning = true;
            _statusText =
                'Gagal memuat $label. Ketuk ikon petir di atas untuk mencoba lagi.';
          });
          return;
        }

        setState(() => _statusText = 'Memasukkan $label ke pratinjau...');

        await _ensureVideoInputReady(ctrl);

        final safeName = jsonEncode(fileName);
        await ctrl.evaluateJavascript(source: '''
          (function() {
            const arrays = (window.__w4kChunks || []).map(b64 => {
              const bin = atob(b64);
              const u8 = new Uint8Array(bin.length);
              for (let i = 0; i < bin.length; i++) u8[i] = bin.charCodeAt(i);
              return u8;
            });
            window.__w4kChunks = null;

            const file = new File(arrays, $safeName, {
              type: 'video/mp4',
              lastModified: Date.now()
            });
            const dt = new DataTransfer();
            dt.items.add(file);

            const videoInput =
              window.__w4kCapturedInput ||
              document.querySelector('input[type="file"][accept*="video"], input[type="file"][accept*="mp4"]');
            window.__w4kCapturedInput = null;

            if (videoInput) {
              const setter = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'files')?.set;
              if (setter) {
                setter.call(videoInput, dt.files);
              } else {
                videoInput.files = dt.files;
              }
              videoInput.dispatchEvent(new Event('change', { bubbles: true }));
              return;
            }

            const target = document.querySelector('#main') || document.body;
            target.dispatchEvent(new DragEvent('dragenter', {
              bubbles: true, cancelable: true, dataTransfer: dt
            }));
            setTimeout(() => {
              const dropTarget = document.querySelector('#main') || document.body;
              dropTarget.dispatchEvent(new DragEvent('dragover', {
                bubbles: true, cancelable: true, dataTransfer: dt
              }));
              dropTarget.dispatchEvent(new DragEvent('drop', {
                bubbles: true, cancelable: true, dataTransfer: dt
              }));
            }, 350);
          })();
        ''');

        // 3. Tunggu layar pratinjau terbuka dulu sebelum mengaktifkan HD
        bool previewReady = false;
        for (int p = 0; p < 24; p++) {
          if (!mounted) return;
          await Future.delayed(const Duration(milliseconds: 400));
          if (await _isPreviewOpen(ctrl)) {
            previewReady = true;
            break;
          }
        }

        if (!previewReady) {
          if (!mounted) return;
          setState(() {
            _isWarning = true;
            _statusText =
                'Gagal membuka pratinjau $label. Ketuk ikon petir untuk coba lagi atau kirim manual.';
          });
          return;
        }

        // Beri jeda singkat agar toolbar atas (termasuk tombol HD) selesai muncul
        await Future.delayed(const Duration(milliseconds: 500));

        if (!mounted) return;
        setState(() => _statusText = 'Mengaktifkan kualitas HD untuk $label...');

        final hdEnabled = await _tryEnableHdQuality(ctrl);
        if (hdEnabled) hdCount++;

        if (!widget.autoSend) {
          if (!mounted) return;
          setState(() {
            _statusText = hdEnabled
                ? 'Pratinjau $label siap (HD aktif). Ketuk tombol Kirim hijau di bawah.'
                : 'Pratinjau $label siap. Aktifkan ikon HD jika muncul, lalu ketuk Kirim.';
          });
          return;
        }

        if (!mounted) return;
        setState(() => _statusText = 'Mengirim $label ke chat...');

        bool sent = false;
        for (int i = 0; i < 16; i++) {
          if (!mounted) return;
          if (await _trySendPreview(ctrl, allowEnterFallback: i >= 4)) {
            sent = true;
            sentCount++;
            break;
          }
          await Future.delayed(const Duration(milliseconds: 400));
        }

        if (!sent) {
          if (!mounted) return;
          setState(() {
            _isWarning = true;
            _statusText =
                'Pratinjau sudah terbuka. Ketuk tombol Kirim hijau secara manual.';
          });
          return;
        }

        // Tunggu pratinjau tertutup sebelum lanjut ke klip berikutnya
        if (idx < total - 1) {
          for (int w = 0; w < 20; w++) {
            if (!mounted) return;
            await Future.delayed(const Duration(milliseconds: 500));
            if (!await _isPreviewOpen(ctrl)) break;
          }
          await Future.delayed(const Duration(milliseconds: 1200));
        }
      }

      if (!mounted) return;
      setState(() {
        _isSent = sentCount > 0;
        _isWarning = sentCount < total;
        if (sentCount == total) {
          final hdNote = hdCount == total ? ' (mode HD aktif)' : '';
          _statusText = total > 1
              ? 'Semua $total klip terkirim$hdNote! Tunggu ikon jam jadi centang, lalu buka WhatsApp di bawah.'
              : 'Video terkirim$hdNote! Tunggu ikon jam jadi centang, lalu buka WhatsApp di bawah.';
        } else {
          _statusText =
              'Terkirim $sentCount dari $total klip. Cek ruang chat sebelum pindah ke WhatsApp.';
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isWarning = true;
        _statusText =
            'Auto-kirim terkendala. Ketuk ikon petir untuk coba lagi atau kirim manual lewat ikon lampiran.';
      });
    } finally {
      if (mounted) setState(() => _isInjecting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final statusIcon = _isWarning
        ? const Icon(
            Icons.info_outline,
            size: 18,
            color: Color(0xFFF59E0B),
          )
        : const Icon(
            Icons.check_circle_outline,
            size: 18,
            color: Color(0xFF22C55E),
          );

    return Scaffold(
      appBar: AppBar(
        title: const Text('WA Web HD Relay'),
        actions: [
          IconButton(
            tooltip: 'Buka Aplikasi WhatsApp',
            icon: const Icon(Icons.open_in_new),
            onPressed: _openWhatsAppApp,
          ),
          if (widget.videoPaths.isNotEmpty)
            IconButton(
              tooltip: 'Kirim Ulang Otomatis',
              icon: const Icon(Icons.bolt),
              onPressed: _isInjecting ? null : _autoAttachAndSendAll,
            ),
          IconButton(
            tooltip: 'Muat Ulang',
            icon: const Icon(Icons.refresh),
            onPressed: () {
              setState(() {
                _hasInjected = false;
                _isSent = false;
                _isWarning = false;
              });
              _controller?.reload();
            },
          ),
        ],
        bottom: _progress < 1.0
            ? PreferredSize(
                preferredSize: const Size.fromHeight(2),
                child: LinearProgressIndicator(
                  value: _progress,
                  color: const Color(0xFF22C55E),
                  backgroundColor: const Color(0xFF27272A),
                ),
              )
            : null,
      ),
      body: Column(
        children: [
          if (_statusText != null)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: const BoxDecoration(
                color: Color(0xFF111114),
                border: Border(
                  bottom: BorderSide(color: Color(0xFF27272A)),
                ),
              ),
              child: Row(
                children: [
                  if (_isInjecting)
                    const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF22C55E),
                      ),
                    )
                  else
                    statusIcon,
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      _statusText!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: Color(0xFFE4E4E7),
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Expanded(
            child: InAppWebView(
              initialUrlRequest: URLRequest(url: WebUri(_initialUrl)),
              initialSettings: InAppWebViewSettings(
                userAgent: _desktopUserAgent,
                preferredContentMode: UserPreferredContentMode.DESKTOP,
                javaScriptEnabled: true,
                domStorageEnabled: true,
                databaseEnabled: true,
                cacheEnabled: true,
                useWideViewPort: true,
                loadWithOverviewMode: true,
                supportZoom: true,
                builtInZoomControls: true,
                displayZoomControls: false,
                mediaPlaybackRequiresUserGesture: false,
                allowFileAccess: true,
                allowContentAccess: true,
              ),
              onWebViewCreated: (controller) {
                _controller = controller;
              },
              onProgressChanged: (controller, progress) {
                setState(() => _progress = progress / 100);
              },
              onLoadStop: (controller, url) {
                if (widget.videoPaths.isNotEmpty && !_hasInjected) {
                  _autoAttachAndSendAll();
                }
              },
            ),
          ),
          if (_isSent)
            SafeArea(
              top: false,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                decoration: const BoxDecoration(
                  color: Color(0xFF09090B),
                  border: Border(
                    top: BorderSide(color: Color(0xFF27272A)),
                  ),
                ),
                child: SizedBox(
                  height: 46,
                  child: FilledButton.icon(
                    onPressed: _openWhatsAppApp,
                    style: FilledButton.styleFrom(
                      backgroundColor: const Color(0xFF22C55E),
                      foregroundColor: const Color(0xFF09090B),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10),
                      ),
                    ),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: const Text(
                      'Buka WhatsApp → Teruskan ke Status',
                      style: TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}