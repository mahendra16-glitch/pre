import 'dart:async';
import 'dart:io';

/// ESC/POS DLE EOT status result from a network (TCP) thermal printer.
class EscPosPrinterStatus {
  /// TCP connection to the printer succeeded.
  final bool reachable;

  /// true = printer is online. null = printer did not respond to DLE EOT
  /// (older/cheaper models silently ignore status commands — treat as ready).
  final bool? isOnline;

  /// true = cover/door is open.
  final bool? isCoverOpen;

  /// true = paper roll is out (must load paper before printing).
  final bool? isPaperOut;

  /// true = paper roll is running low (can still print, but replace soon).
  final bool? isPaperNearEnd;

  /// true = unrecoverable hardware error.
  final bool? hasError;

  /// Human-readable status description, or null when everything is fine.
  final String? statusMessage;

  const EscPosPrinterStatus({
    required this.reachable,
    this.isOnline,
    this.isCoverOpen,
    this.isPaperOut,
    this.isPaperNearEnd,
    this.hasError,
    this.statusMessage,
  });

  /// True when the printer appears ready to accept a print job.
  bool get isReady =>
      reachable &&
      (isOnline ?? true) &&
      !(isCoverOpen ?? false) &&
      !(isPaperOut ?? false) &&
      !(hasError ?? false);

  static const EscPosPrinterStatus unreachable = EscPosPrinterStatus(
    reachable: false,
    statusMessage: 'Printer not reachable on the network',
  );

  @override
  String toString() =>
      'EscPosPrinterStatus(ready=$isReady reachable=$reachable '
      'online=$isOnline cover=$isCoverOpen paperOut=$isPaperOut '
      'nearEnd=$isPaperNearEnd error=$hasError)';
}

/// Queries ESC/POS real-time status (DLE EOT) from a TCP/IP thermal printer.
///
/// Opens its own temporary connection — completely independent of any active
/// print session — so it is safe to call before OR after a print job.
///
/// Most Epson-compatible printers support DLE EOT. Printers that do not
/// respond return [EscPosPrinterStatus] with [reachable]=true but all status
/// fields null, which [EscPosPrinterStatus.isReady] treats as ready.
class TcpPrinterStatusChecker {
  TcpPrinterStatusChecker._();

  // ESC/POS DLE EOT commands (Epson specification)
  static const _cmdPrinterStatus = [0x10, 0x04, 0x01]; // Online / offline
  static const _cmdOfflineStatus = [0x10, 0x04, 0x02]; // Cover open
  static const _cmdErrorStatus = [0x10, 0x04, 0x03];   // Unrecoverable error
  static const _cmdPaperStatus = [0x10, 0x04, 0x04];   // Paper sensor

  static const Duration _connectTimeout = Duration(seconds: 4);
  static const Duration _responseTimeout = Duration(seconds: 2);

  /// Query printer status at [host]:[port] (default port 9100).
  ///
  /// Returns immediately with an [unreachable] result if the host is empty.
  static Future<EscPosPrinterStatus> check(
    String host, {
    int port = 9100,
  }) async {
    if (host.trim().isEmpty) {
      return const EscPosPrinterStatus(
        reachable: false,
        statusMessage: 'No IP address configured for this printer',
      );
    }

    Socket? socket;
    try {
      socket = await Socket.connect(host.trim(), port,
          timeout: _connectTimeout);
      try {
        socket.setOption(SocketOption.tcpNoDelay, true);
      } catch (_) {}

      // Collect all bytes the printer sends back.
      final received = <int>[];
      final done = Completer<void>();
      final sub = socket.listen(
        (data) {
          received.addAll(data);
          // 4 commands → expect at least 4 bytes; resolve early if we have them.
          if (received.length >= 4 && !done.isCompleted) done.complete();
        },
        onError: (_) { if (!done.isCompleted) done.complete(); },
        onDone: ()   { if (!done.isCompleted) done.complete(); },
        cancelOnError: true,
      );

      // Send all four DLE EOT queries in a single burst.
      socket.addAll([
        ..._cmdPrinterStatus,
        ..._cmdOfflineStatus,
        ..._cmdErrorStatus,
        ..._cmdPaperStatus,
      ]);
      await socket.flush().timeout(_responseTimeout);

      // Wait up to 2 s for the responses, then continue with whatever arrived.
      await done.future.timeout(_responseTimeout, onTimeout: () {});
      await sub.cancel();

      if (received.isEmpty) {
        // Printer connected but sent no status bytes → does not support DLE EOT.
        // Treat as reachable and assume ready (no known issue to report).
        return const EscPosPrinterStatus(reachable: true);
      }

      // Parse ESC/POS response bytes (Epson TM-series bit definitions).
      final b1 = received.length > 0 ? received[0] : null; // printer status
      final b2 = received.length > 1 ? received[1] : null; // offline status
      final b3 = received.length > 2 ? received[2] : null; // error status
      final b4 = received.length > 3 ? received[3] : null; // paper sensor

      final offline   = b1 != null && (b1 & 0x08) != 0;
      final coverOpen = b2 != null && (b2 & 0x04) != 0;
      final hasError  = b3 != null && (b3 & 0x20) != 0;
      // Paper sensor: bits 2|3 = near-end, bits 5|6 = out
      final nearEnd = b4 != null && ((b4 & 0x0C) != 0);
      final paperOut = b4 != null && ((b4 & 0x60) != 0);

      String? msg;
      if (offline)    msg = 'Printer is offline';
      else if (coverOpen) msg = 'Printer cover is open';
      else if (paperOut)  msg = 'Paper out — load paper and try again';
      else if (nearEnd)   msg = 'Paper running low — replace roll soon';
      else if (hasError)  msg = 'Printer error — check printer';

      return EscPosPrinterStatus(
        reachable: true,
        isOnline: !offline,
        isCoverOpen: coverOpen,
        isPaperOut: paperOut,
        isPaperNearEnd: nearEnd,
        hasError: hasError,
        statusMessage: msg,
      );
    } on SocketException {
      return EscPosPrinterStatus.unreachable;
    } on TimeoutException {
      return const EscPosPrinterStatus(
        reachable: false,
        statusMessage: 'Printer did not respond — check network connection',
      );
    } catch (e) {
      return EscPosPrinterStatus(
        reachable: false,
        statusMessage: 'Status check failed: $e',
      );
    } finally {
      try { socket?.destroy(); } catch (_) {}
    }
  }

  /// Convenience: parse host+port from a raw address string like "192.168.1.50"
  /// or "192.168.1.50:9101" and query status.
  static Future<EscPosPrinterStatus> checkAddress(String? rawAddress) async {
    if (rawAddress == null || rawAddress.trim().isEmpty) {
      return const EscPosPrinterStatus(
        reachable: false,
        statusMessage: 'No IP address configured',
      );
    }
    final trimmed = rawAddress.trim();
    String host = trimmed;
    int port = 9100;
    if (!trimmed.startsWith('[') && trimmed.contains(':')) {
      final parts = trimmed.split(':');
      host = parts[0];
      port = int.tryParse(parts[1]) ?? 9100;
    }
    return check(host, port: port);
  }
}
