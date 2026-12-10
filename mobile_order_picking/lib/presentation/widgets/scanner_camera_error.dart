import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

/// Camera failures are technical failures, never an item outcome.
class ScannerCameraError extends StatelessWidget {
  final MobileScannerErrorCode code;
  final VoidCallback onRetry;
  final bool retrying;
  const ScannerCameraError({
    super.key,
    required this.code,
    required this.onRetry,
    this.retrying = false,
  });

  @override
  Widget build(BuildContext context) {
    final permissionDenied = code == MobileScannerErrorCode.permissionDenied;
    final unsupported = code == MobileScannerErrorCode.unsupported;
    return SingleChildScrollView(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(24, 32, 24, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              permissionDenied
                  ? Icons.no_photography_outlined
                  : Icons.videocam_off_outlined,
              color: Colors.white,
              size: 32,
            ),
            const SizedBox(height: 12),
            Text(
              permissionDenied
                  ? 'Camera permission is needed'
                  : unsupported
                  ? 'No camera available'
                  : 'Camera could not start',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontWeight: FontWeight.w800,
                fontSize: 18,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              permissionDenied
                  ? 'Allow Camera in the phone settings, then retry.'
                  : unsupported
                  ? 'Check that this phone has an available camera.'
                  : 'Close any other app using the camera, then retry.',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, height: 1.4),
            ),
            const SizedBox(height: 16),
            ElevatedButton.icon(
              onPressed: retrying ? null : onRetry,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xff245bb5),
                foregroundColor: Colors.white,
              ),
              icon: const Icon(Icons.refresh),
              label: Text(retrying ? 'Starting camera…' : 'Retry camera'),
            ),
          ],
        ),
      ),
    );
  }
}
