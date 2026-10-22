import 'dart:async';
import 'package:flutter/material.dart';
import '../config/app_config.dart';
import '../services/app_code_service.dart';
import '../utils/api_exception.dart';
import '../theme/app_themes.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/ui.dart';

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
        toast(context, e.message, error: true);
      }
    } finally {
      if (mounted) setState(() => _busy.remove(field.key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final device = _device;
    return Scaffold(
      appBar: AppBar(title: Text(device?.name ?? 'Device', maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: device == null
          ? (_error == null
              ? const Loading()
              : EmptyState(icon: Icons.qr_code_2, title: 'Cannot open this device', message: _error))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
                children: [
                  _status(context, device),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Notice(_error!, tone: NoticeTone.warn),
                  ],
                  if (device.telemetry.isNotEmpty) ...[
                    const SectionLabel('Readings'),
                    TelemetryGrid(fields: device.telemetry),
                  ],
                  if (device.controls.isNotEmpty)
                    Group(
                      title: device.canControl ? 'Controls' : 'Controls (view only)',
                      children: device.controls
                          .map((f) => ControlRow(
                                field: f,
                                busy: _busy.contains(f.key),
                                onChanged: device.canControl ? (v) => _send(f, v) : null,
                              ))
                          .toList(),
                    ),
                  if (device.settings.isNotEmpty)
                    Group(
                      title: 'Settings',
                      children: device.settings
                          .map((f) => ListTile(
                                title: Text(f.label),
                                trailing: Text(f.displayValue,
                                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant)),
                              ))
                          .toList(),
                    ),
                ],
              ),
            ),
    );
  }

  Widget _status(BuildContext context, AppCodeDevice device) {
    final text = [
      device.online ? 'Online' : 'Offline',
      if (device.projectName != null) device.projectName!,
      if (device.firmwareVersion != null) 'Firmware ${device.firmwareVersion}',
      if (!device.online && device.lastSeen != null)
        'Last seen ${device.lastSeen!.toLocal().toString().split('.').first}',
    ].join(' · ');
    return Row(
      children: [
        StatusDot(device.online ? AppThemes.good : AppThemes.bad),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
      ],
    );
  }
}
