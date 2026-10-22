import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import '../services/app_code_service.dart';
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
    return Scaffold(
      appBar: AppBar(
        title: const Text('Scan device QR'),
        actions: [
          IconButton(
            icon: const Icon(Icons.keyboard),
            tooltip: 'Enter code',
            onPressed: _enterManually,
          ),
        ],
      ),
      body: Column(
        children: [
          AspectRatio(
            aspectRatio: 1,
            child: MobileScanner(
              controller: _controller,
              onDetect: _onDetect,
              errorBuilder: (context, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    'Camera not available. Allow camera access, or enter the code by hand.',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(16),
            child: Text(
              'Point the camera at the QR code shown on the device page of the IoT Hub website.',
              textAlign: TextAlign.center,
            ),
          ),
          if (_saved.isNotEmpty)
            Expanded(
              child: ListView(
                children: [
                  const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 16),
                    child: Text('Scanned before', style: TextStyle(fontWeight: FontWeight.bold)),
                  ),
                  ..._saved.map((c) => ListTile(
                        leading: const Icon(Icons.qr_code_2),
                        title: Text(c.name),
                        onTap: () => _open(c.code),
                        trailing: IconButton(
                          icon: const Icon(Icons.delete_outline),
                          tooltip: 'Forget',
                          onPressed: () async {
                            await _service.removeCode(c.code);
                            await _loadSaved();
                          },
                        ),
                      )),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
