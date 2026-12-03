import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_tts/flutter_tts.dart';
import 'package:get/get.dart';
import 'package:mygenie_restaurant/helper/colors.dart';
import 'package:mygenie_restaurant/util/styles.dart';

/// Provides audio + visual feedback after every print job.
///
/// Usage:
///   PrintFeedbackService.instance.notifySuccess('Bill');   // "Bill printed"
///   PrintFeedbackService.instance.notifySuccess('KOT');    // "KOT printed"
///   PrintFeedbackService.instance.notifyFailure(
///     'Bill', reason: 'Paper out', onRetry: () => _print(printer));
class PrintFeedbackService {
  PrintFeedbackService._();
  static final PrintFeedbackService instance = PrintFeedbackService._();

  FlutterTts? _tts;
  bool _ttsReady = false;

  /// Call once at app startup (or lazily — first use initialises it).
  Future<void> init() async {
    if (_ttsReady) return;
    try {
      final tts = FlutterTts();
      await tts.setLanguage('en-IN');
      await tts.setSpeechRate(0.5);
      await tts.setVolume(1.0);
      _tts = tts;
      _ttsReady = true;
    } catch (_) {
      // TTS unavailable on this device — feedback falls back to visual only.
    }
  }

  Future<void> _speak(String text) async {
    try {
      if (!_ttsReady) await init();
      await _tts?.stop();
      await _tts?.speak(text);
    } catch (_) {}
  }

  // ─── Public API ────────────────────────────────────────────────────────────

  /// Call after a successful print. [jobType] is 'Bill', 'KOT', etc.
  Future<void> notifySuccess(String jobType) async {
    _showSuccessBar('$jobType printed ✓');
    await _speak('$jobType printed');
  }

  /// Call after a failed print.
  /// [reason] is a short human-readable cause (e.g. 'Paper out').
  /// [onRetry] wires up the Retry button — omit to show the bar without it.
  Future<void> notifyFailure(
    String jobType, {
    String? reason,
    VoidCallback? onRetry,
  }) async {
    final display = reason != null
        ? '$jobType print failed — $reason'
        : '$jobType print failed';
    final speech = reason != null ? 'Print failed. $reason' : 'Print failed';
    _showFailureBar(display, onRetry: onRetry);
    await _speak(speech);
  }

  // ─── Visual ────────────────────────────────────────────────────────────────

  void _showSuccessBar(String message) {
    // Close any open snackbar first so the new one is always visible.
    if (Get.isSnackbarOpen) Get.closeCurrentSnackbar();
    Get.snackbar(
      '',
      '',
      backgroundColor: ColorTheme.appColor,
      duration: const Duration(seconds: 3),
      messageText: Row(
        children: [
          const Icon(Icons.check_circle_outline, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: poppinsRegular.copyWith(color: Colors.white, fontSize: 13),
            ),
          ),
        ],
      ),
      snackStyle: SnackStyle.FLOATING,
      margin: const EdgeInsets.all(10),
      borderRadius: 10,
      isDismissible: true,
      dismissDirection: DismissDirection.horizontal,
    );
  }

  void _showFailureBar(String message, {VoidCallback? onRetry}) {
    if (Get.isSnackbarOpen) Get.closeCurrentSnackbar();
    Get.snackbar(
      '',
      '',
      backgroundColor: Colors.red.shade700,
      // Longer duration so staff has time to read + tap Retry.
      duration: const Duration(seconds: 8),
      messageText: Row(
        children: [
          const Icon(Icons.error_outline, color: Colors.white, size: 18),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              message,
              style: poppinsRegular.copyWith(color: Colors.white, fontSize: 13),
            ),
          ),
          if (onRetry != null) ...[
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () {
                Get.closeCurrentSnackbar();
                onRetry();
              },
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.25),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Retry',
                  style:
                      poppinsMedium.copyWith(color: Colors.white, fontSize: 12),
                ),
              ),
            ),
          ],
        ],
      ),
      snackStyle: SnackStyle.FLOATING,
      margin: const EdgeInsets.all(10),
      borderRadius: 10,
      isDismissible: true,
      dismissDirection: DismissDirection.horizontal,
    );
  }

  void dispose() {
    try { _tts?.stop(); } catch (_) {}
    _tts = null;
    _ttsReady = false;
  }
}
