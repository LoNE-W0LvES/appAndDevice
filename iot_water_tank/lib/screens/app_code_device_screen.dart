import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/mdns_provider.dart';
import '../services/app_code_service.dart';
import '../services/schedule_backend.dart';
import '../services/wifi_setup_service.dart';
import '../utils/api_exception.dart';
import '../theme/app_themes.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/ui.dart';
import 'device_schedules_screen.dart';
import 'run_history_screen.dart';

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
  bool _noInternet = false;
  String? _savedDeviceId; // known from an earlier visit: allows offline schedules
  bool _savedSchedules = true; // project's schedules switch, as last seen online

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _service.savedCodes().then((codes) {
      final match = codes.where((c) => c.code == widget.appCode);
      if (match.isNotEmpty && mounted) {
        setState(() {
          _savedDeviceId = match.first.deviceId;
          _savedSchedules = match.first.schedules;
        });
      }
    });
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
        _noInternet = false;
      });
      _intervalSeconds = AppConfig.appCodePollSeconds;
      // Remember the device and its schedules switch for offline use
      if (firstLoad || device.schedulesEnabled != _savedSchedules) {
        _savedSchedules = device.schedulesEnabled;
        await _service.saveCode(widget.appCode, device.name,
            deviceId: device.deviceId, schedules: device.schedulesEnabled);
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      _noInternet = e.statusCode == 0;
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

  Future<void> _sendConfig(FieldView field, dynamic value) async {
    final busyKey = 'cfg:${field.key}';
    setState(() => _busy.add(busyKey));
    try {
      await _service.setConfig(widget.appCode, field.key, value);
      await _load();
      if (mounted) toast(context, '${field.label} saved. The device gets it when online.');
    } on ApiException catch (e) {
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busy.remove(busyKey));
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
              : EmptyState(
                  icon: Icons.qr_code_2,
                  title: 'Cannot open this device',
                  message: _offlineSchedulesAvailable
                      ? '$_error\n\nNear the device? Join its WiFi or hotspot to change pump schedules without internet.'
                      : _error,
                  action: _offlineSchedulesAvailable
                      ? FilledButton.icon(
                          onPressed: _openOfflineSchedules,
                          icon: const Icon(Icons.schedule),
                          label: const Text('Pump schedules on the device'),
                        )
                      : null,
                ))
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
                  if ((device.schedulesEnabled && device.controls.isNotEmpty) || device.runHistoryEnabled)
                    Group(
                      children: [
                        if (device.schedulesEnabled && device.controls.isNotEmpty)
                          ListTile(
                            leading: const Icon(Icons.schedule),
                            title: const Text('Schedules'),
                            subtitle: const Text('Switch controls at set times'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openSchedules(device),
                          ),
                        if (device.runHistoryEnabled)
                          ListTile(
                            leading: const Icon(Icons.history),
                            title: const Text('Run history'),
                            subtitle: const Text('When it ran and what it cost'),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => _openRunHistory(device),
                          ),
                      ],
                    ),
                  if (device.settings.isNotEmpty)
                    Group(
                      title: 'Settings',
                      children: device.settings
                          .map((f) => ControlRow(
                                field: f,
                                busy: _busy.contains('cfg:${f.key}'),
                                onChanged: device.canControl ? (v) => _sendConfig(f, v) : null,
                              ))
                          .toList(),
                    ),
                ],
              ),
            ),
    );
  }

  void _openSchedules(AppCodeDevice device) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceSchedulesScreen(
          backend: ServerScheduleBackend(widget.appCode),
          deviceName: device.name,
          controls: device.controls,
          settings: device.settings,
          canControl: device.canControl,
        ),
      ),
    );
  }

  bool get _offlineSchedulesAvailable => _noInternet && _savedDeviceId != null && _savedSchedules;

  /// No internet: talk to the device on this WiFi (mDNS) or its hotspot
  void _openOfflineSchedules() {
    final id = _savedDeviceId!;
    final host = context.read<MdnsProvider>().ipForDevice(id) ?? WiFiSetupService.apHost;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceSchedulesScreen(
          backend: LocalScheduleBackend(host: host, deviceId: id),
          deviceName: 'Device',
          controls: const [],
          canControl: true,
        ),
      ),
    );
  }

  void _openRunHistory(AppCodeDevice device) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => RunHistoryScreen(
          appCode: widget.appCode,
          labels: {
            for (final f in [...device.telemetry, ...device.controls]) f.key: f.label
          },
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
