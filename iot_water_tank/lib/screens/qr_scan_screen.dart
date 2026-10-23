import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../services/app_code_service.dart';
import '../widgets/claim_flow.dart';
import '../widgets/ui.dart';
import 'app_code_device_screen.dart';

/// Scan a device's QR code (app code "ac_...") to view or control it
/// without an account. Also lists codes scanned before.
class QrScanScreen extends StatefulWidget {
  const QrScanScreen({super.key});

  @override
  State<QrScanScreen> createState() => _QrScanScreenState();
}

class _QrScanScreenState extends State<QrScanScreen> {
  final MobileScannerController _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  final AppCodeService _service = AppCodeService();
  List<SavedAppCode> _saved = [];
  bool _handled = false;

  @override
  void initState() {
    super.initState();
    _loadSaved();
  }

  Future<void> _loadSaved() async {
    final saved = await _service.savedCodes();
    if (mounted) setState(() => _saved = saved);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _open(String code) async {
    if (_handled) return;
    _handled = true;
    await _controller.stop();
    if (!mounted) return;
    // Signed in: offer to add it to the account first
    if (signedIn(context)) {
      final outcome = await offerToClaim(context, code);
      if (!mounted) return;
      if (outcome == ClaimOutcome.added) {
        Navigator.of(context).popUntil((route) => route.isFirst);
        return;
      }
      if (outcome == ClaimOutcome.failed) {
        _handled = false;
        await _loadSaved();
        if (mounted) await _controller.start();
        return;
      }
    }
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AppCodeDeviceScreen(appCode: code)),
    );
    _handled = false;
    await _loadSaved();
    if (mounted) await _controller.start();
  }

  void _onDetect(BarcodeCapture capture) {
    for (final barcode in capture.barcodes) {
      final code = AppCodeService.extractCode(barcode.rawValue ?? '');
      if (code != null) {
        _open(code);
        return;
      }
    }
  }

  Future<void> _enterManually() async {
    final controller = TextEditingController();
    final text = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter app code'),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'ac_...'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, controller.text), child: const Text('Open')),
        ],
      ),
    );
    if (text == null) return;
    final code = AppCodeService.extractCode(text.trim());
    if (code == null) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('That is not a device app code (it starts with "ac_").')),
        );
      }
      return;
    }
    await _open(code);
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return Scaffold(
      appBar: AppBar(title: const Text('Scan device QR')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: AspectRatio(
              aspectRatio: 1,
              child: MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (context, error) => Container(
                  color: Theme.of(context).colorScheme.surface,
                  padding: const EdgeInsets.all(24),
                  alignment: Alignment.center,
                  child: Text(
                    'Camera not available. Allow camera access, or enter the code by hand.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: muted),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          Text(
            signedIn(context)
                ? 'Point the camera at the QR code on the device or on its page of the IoT Hub website. '
                    'You can add it to your devices or just view it.'
                : 'Point the camera at the QR code on the device page of the IoT Hub website. '
                    'No account needed.',
            textAlign: TextAlign.center,
            style: TextStyle(color: muted),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _enterManually,
            icon: const Icon(Icons.keyboard_outlined, size: 18),
            label: const Text('Enter code by hand'),
          ),
          if (_saved.isNotEmpty)
            Group(
              title: 'Scanned before',
              children: _saved
                  .map((c) => ListTile(
                        leading: const Icon(Icons.qr_code_2),
                        title: Text(c.name),
                        onTap: () => _open(c.code),
                        trailing: IconButton(
                          icon: const Icon(Icons.close, size: 18),
                          tooltip: 'Forget',
                          onPressed: () async {
                            await _service.removeCode(c.code);
                            await _loadSaved();
                          },
                        ),
                      ))
                  .toList(),
            ),
        ],
      ),
    );
  }
}
