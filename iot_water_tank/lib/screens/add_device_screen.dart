import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../providers/device_provider.dart';
import '../services/device_service.dart';
import '../services/offline_mode_service.dart';
import '../utils/api_exception.dart';
import '../widgets/ui.dart';
import 'qr_scan_screen.dart';

/// Add a device by its Device ID. Signed in: claims it on the server.
/// Offline mode: saves it on this phone with an optional name and address.
class AddDeviceScreen extends StatefulWidget {
  const AddDeviceScreen({super.key});

  @override
  State<AddDeviceScreen> createState() => _AddDeviceScreenState();
}

class _AddDeviceScreenState extends State<AddDeviceScreen> {
  final _formKey = GlobalKey<FormState>();
  final _deviceId = TextEditingController();
  final _name = TextEditingController();
  final _address = TextEditingController();
  final _deviceService = DeviceService();
  final _offlineModeService = OfflineModeService();

  bool _isLoading = false;
  String? _error;
  bool _isOfflineMode = false;

  static final _deviceIdRegex = RegExp(r'^[\w-]+-DEV-\d{2}-[a-f0-9]{24}$');
  static final _ipRegex = RegExp(
    r'^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$',
  );
  static final _hostnameRegex = RegExp(
    r'^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\.local$',
  );

  bool get _isValid => _deviceIdRegex.hasMatch(_deviceId.text.trim());

  @override
  void initState() {
    super.initState();
    _deviceService.initialize();
    _offlineModeService.initialize();
    _deviceId.addListener(() => setState(() {
          if (_isValid) _error = null;
        }));
    _checkOfflineMode();
  }

  @override
  void dispose() {
    _deviceId.dispose();
    _name.dispose();
    _address.dispose();
    super.dispose();
  }

  Future<void> _checkOfflineMode() async {
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    if (mounted) setState(() => _isOfflineMode = isOffline);
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate() || !_isValid) return;
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final deviceId = _deviceId.text.trim();
      if (_isOfflineMode) {
        final name = _name.text.trim();
        await _offlineModeService.addOfflineDevice(
          deviceId: deviceId,
          deviceName: name.isNotEmpty ? name : deviceId,
          localIp: _address.text.trim(),
        );
        if (!mounted) return;
        toast(context, 'Device saved on this phone');
      } else {
        final result = await _deviceService.claimDevice(deviceId);
        if (!mounted) return;
        toast(context, result['message']?.toString() ?? 'Device added');
        await context.read<DeviceProvider>().refreshDevices();
      }
      if (mounted) Navigator.pop(context);
    } on ApiException catch (e) {
      setState(() {
        _error = e.message;
        _isLoading = false;
      });
    } catch (_) {
      setState(() {
        _error = 'Something went wrong. Please try again.';
        _isLoading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Add device')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Text(
                _isOfflineMode
                    ? 'Offline mode: the device is saved on this phone only.'
                    : 'Enter the Device ID shown on the device or given by your admin.',
                style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
              const SizedBox(height: 20),
              TextFormField(
                controller: _deviceId,
                enabled: !_isLoading,
                autocorrect: false,
                textInputAction: _isOfflineMode ? TextInputAction.next : TextInputAction.done,
                onFieldSubmitted: (_) => _isOfflineMode ? null : _submit(),
                decoration: InputDecoration(
                  labelText: 'Device ID',
                  hintText: 'wt001-DEV-01-690e6a9d092433c0acfb9178',
                  helperText: 'Format: project-DEV-01-<24 characters>',
                  errorText: _error,
                  errorMaxLines: 3,
                ),
                validator: (v) {
                  final t = v?.trim() ?? '';
                  if (t.isEmpty) return 'Enter a Device ID';
                  if (!_deviceIdRegex.hasMatch(t)) return 'This is not a valid Device ID';
                  return null;
                },
              ),
              if (_isOfflineMode) ...[
                const SizedBox(height: 16),
                TextFormField(
                  controller: _name,
                  enabled: !_isLoading,
                  textInputAction: TextInputAction.next,
                  decoration: const InputDecoration(labelText: 'Name (optional)', hintText: 'My water tank'),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _address,
                  enabled: !_isLoading,
                  keyboardType: TextInputType.url,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _submit(),
                  decoration: const InputDecoration(
                    labelText: 'Address (optional)',
                    hintText: '192.168.1.100 or name.local',
                    helperText: 'Leave empty to find it on the network. You can change it later.',
                  ),
                  validator: (v) {
                    final t = v?.trim() ?? '';
                    if (t.isEmpty || _ipRegex.hasMatch(t) || _hostnameRegex.hasMatch(t)) return null;
                    return 'Enter an IP address or a .local name';
                  },
                ),
              ],
              const SizedBox(height: 24),
              FilledButton(
                onPressed: _isLoading || !_isValid ? null : _submit,
                child: _isLoading ? const Spinner() : const Text('Add device'),
              ),
              if (!_isOfflineMode) ...[
                const SizedBox(height: 8),
                OutlinedButton.icon(
                  onPressed: _isLoading
                      ? null
                      : () => Navigator.pushReplacement(
                            context,
                            MaterialPageRoute(builder: (_) => const QrScanScreen()),
                          ),
                  icon: const Icon(Icons.qr_code_scanner, size: 18),
                  label: const Text('Scan QR code instead'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
