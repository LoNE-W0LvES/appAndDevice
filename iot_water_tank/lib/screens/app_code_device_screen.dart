import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/app_code_service.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';

/// Device view for no-account QR mode. Polls every few seconds while open,
/// backs off on 429, stops in the background.
class AppCodeDeviceScreen extends StatefulWidget {
  final String appCode;

  const AppCodeDeviceScreen({super.key, required this.appCode});

  @override
  State<AppCodeDeviceScreen> createState() => _AppCodeDeviceScreenState();
}

class _AppCodeDeviceScreenState extends State<AppCodeDeviceScreen> with WidgetsBindingObserver {
  final AppCodeService _service = AppCodeService();
  AppCodeDevice? _device;
  String? _error;
  bool _fatal = false; // code invalid: stop polling
  final Set<String> _busy = {};
  Timer? _timer;
  int _intervalSeconds = AppConfig.appCodePollSeconds;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _load();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _load();
    } else if (state == AppLifecycleState.paused) {
      _timer?.cancel();
    }
  }

  void _schedule() {
    _timer?.cancel();
    if (_fatal || !mounted) return;
    _timer = Timer(Duration(seconds: _intervalSeconds), _load);
  }

  Future<void> _load() async {
    try {
      final device = await _service.getDevice(widget.appCode);
      if (!mounted) return;
      final firstLoad = _device == null;
      setState(() {
        _device = device;
        _error = null;
      });
      _intervalSeconds = AppConfig.appCodePollSeconds;
      if (firstLoad) await _service.saveCode(widget.appCode, device.name);
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 429) {
        _intervalSeconds = (_intervalSeconds * 2).clamp(AppConfig.appCodePollSeconds, 60);
      }
      if (e.statusCode == 404 || e.statusCode == 401) {
        _fatal = true;
        await _service.removeCode(widget.appCode);
      }
      setState(() => _error = e.message);
    }
    _schedule();
  }

  Future<void> _send(FieldView field, dynamic value) async {
    setState(() => _busy.add(field.key));
    try {
      await _service.sendControl(widget.appCode, field.key, value);
      await _load();
    } on ApiException catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _busy.remove(field.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final device = _device;
    return Scaffold(
      appBar: AppBar(title: Text(device?.name ?? 'Device')),
      body: device == null
          ? Center(
              child: _error == null
                  ? const CircularProgressIndicator()
                  : Padding(
                      padding: const EdgeInsets.all(24),
                      child: Text(_error!, textAlign: TextAlign.center),
                    ),
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  if (_error != null)
                    Card(
                      color: Colors.orange.shade100,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(_error!, style: TextStyle(color: Colors.orange.shade900)),
                      ),
                    ),
                  _header(context, device),
                  if (device.telemetry.isNotEmpty) ...[
                    const SectionTitle('Readings'),
                    TelemetryGrid(fields: device.telemetry),
                  ],
                  if (device.controls.isNotEmpty) ...[
                    SectionTitle(device.canControl ? 'Controls' : 'Controls (view only)'),
                    ...device.controls.map((f) => ControlTile(
                          field: f,
                          busy: _busy.contains(f.key),
                          onChanged: device.canControl ? (v) => _send(f, v) : null,
                        )),
                  ],
                  if (device.settings.isNotEmpty) ...[
                    const SectionTitle('Settings'),
                    ...device.settings.map((f) => Card(
                          margin: const EdgeInsets.only(bottom: 8),
                          child: ListTile(title: Text(f.label), trailing: Text(f.displayValue)),
                        )),
                  ],
                ],
              ),
            ),
    );
  }

  Widget _header(BuildContext context, AppCodeDevice device) {
    final color = device.online ? Colors.green : Colors.red;
    return Card(
      child: ListTile(
        leading: Icon(Icons.circle, color: color, size: 14),
        title: Text(device.online ? 'Online' : 'Offline'),
        subtitle: Text([
          if (device.projectName != null) device.projectName!,
          if (device.firmwareVersion != null) 'Firmware ${device.firmwareVersion}',
          if (!device.online && device.lastSeen != null)
            'Last seen ${device.lastSeen!.toLocal().toString().split('.').first}',
        ].join(' · ')),
      ),
    );
  }
}
