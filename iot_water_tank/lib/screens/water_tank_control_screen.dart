import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../providers/mdns_provider.dart';
import '../providers/offline_provider.dart';
import '../services/offline_device_service.dart';
import '../services/schedule_backend.dart';
import '../utils/api_exception.dart';
import '../widgets/dynamic_fields.dart';
import '../widgets/tank_gauge.dart';
import '../widgets/ui.dart';
import 'device_schedules_screen.dart';
import 'device_settings_screen.dart';

/// Device dashboard. Built from the device's own fields (any project);
/// shows the water tank view when the device reports a "waterLevel".
///
/// Live data: LOCAL device API when found on the network, else the HTTPS
/// API, polled every [AppConfig.livePollSeconds] while the screen is open.
class WaterTankControlScreen extends StatefulWidget {
  const WaterTankControlScreen({super.key});

  @override
  State<WaterTankControlScreen> createState() => _WaterTankControlScreenState();
}

class _WaterTankControlScreenState extends State<WaterTankControlScreen> with WidgetsBindingObserver {
  Timer? _refreshTimer;
  bool _polling = false;
  final Set<String> _busyControls = {};
  String? _banner; // connection / pairing notes
  bool _activationChecked = false;
  bool _notActivated = false;

  // Keys drawn by the tank view, not repeated in the readings
  static const _tankTelemetryKeys = {'waterLevel', 'pumpStatus'};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _poll();
      _startAutoRefresh();
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _poll();
      _startAutoRefresh();
    } else if (state == AppLifecycleState.paused) {
      // Background: stop fast polling (the device list refreshes slowly)
      _refreshTimer?.cancel();
      _refreshTimer = null;
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _refreshTimer?.cancel();
    super.dispose();
  }

  void _startAutoRefresh() {
    _refreshTimer?.cancel();
    _refreshTimer = Timer.periodic(Duration(seconds: AppConfig.livePollSeconds), (_) {
      if (!mounted) return;
      if (!(ModalRoute.of(context)?.isCurrent ?? false)) return;
      _poll();
    });
  }

  /// Fetch fresh data for the selected device
  Future<void> _poll() async {
    if (_polling || !mounted) return;
    final deviceProvider = context.read<DeviceProvider>();
    final service = context.read<OfflineProvider>().service;
    final device = deviceProvider.selectedDevice;
    if (device == null) return;

    _polling = true;
    try {
      final fresh = await service.getDeviceLiveData(device);
      if (!mounted) return;
      deviceProvider.setSelectedDevice(fresh);
      if (!_activationChecked && service.isUsingLocal(fresh) && fresh.localIp != null) {
        _activationChecked = true;
        final info = await service.getLocalDeviceInfo(fresh.localIp!, deviceId: fresh.deviceId);
        _notActivated = info != null && !info.hasKey;
      }
      if (mounted) setState(() => _banner = null);
    } on ApiException catch (e) {
      if (mounted) setState(() => _banner = e.message);
    } catch (e) {
      AppConfig.deviceLog('Refresh failed: $e');
    } finally {
      _polling = false;
    }
  }

  /// Send one control change (optimistic), then refresh
  Future<void> _setControl(Device device, String key, dynamic value) async {
    final deviceProvider = context.read<DeviceProvider>();
    final service = context.read<OfflineProvider>().service;
    final old = device.controlData[key];
    if (old != null) {
      deviceProvider.setSelectedDevice(device.copyWith(
        controlData: {...device.controlData, key: old.copyWith(value: value)},
      ));
    }
    setState(() => _busyControls.add(key));

    try {
      final target = await service.updateControl(device, key, value);
      if (target == UpdateTarget.queued && mounted) {
        toast(context, 'Saved. It will be sent when the connection is back.');
      }
      await _poll();
    } on ApiException catch (e) {
      deviceProvider.setSelectedDevice(device); // revert
      if (mounted) toast(context, e.message, error: true);
    } finally {
      if (mounted) setState(() => _busyControls.remove(key));
    }
  }

  void _toggleMode(MdnsProvider mdns, Device device) {
    final nowLocal = mdns.toggleMode(device.deviceId);
    toast(
      context,
      nowLocal
          ? 'Talking to the device on this network'
          : mdns.ipForDevice(device.deviceId) == null
              ? 'Device not found on this network. Using the cloud.'
              : 'Using the cloud',
    );
    _poll();
  }

  @override
  Widget build(BuildContext context) {
    return Consumer<DeviceProvider>(
      builder: (context, deviceProvider, _) {
        final device = deviceProvider.selectedDevice;

        return Scaffold(
          appBar: AppBar(
            title: Text(device?.name ?? 'Device', maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: [
              if (device != null) ...[
                Consumer<MdnsProvider>(builder: (context, mdns, _) {
                  final local = mdns.isUsingLocal(device.deviceId);
                  return Tooltip(
                    message: 'Tap to switch between local network and cloud',
                    child: ActionChip(
                      avatar: Icon(local ? Icons.router_outlined : Icons.cloud_outlined, size: 16),
                      label: Text(local ? 'Local' : 'Cloud'),
                      onPressed: () => _toggleMode(mdns, device),
                    ),
                  );
                }),
                IconButton(
                  icon: const Icon(Icons.tune),
                  tooltip: 'Device settings',
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => DeviceSettingsScreen(device: device, showOpenDevice: false)),
                  ),
                ),
              ],
              const SizedBox(width: 4),
            ],
          ),
          body: () {
            if (deviceProvider.isLoading && device == null) return const Loading(message: 'Loading device');
            if (deviceProvider.error != null && device == null) {
              return EmptyState(
                icon: Icons.error_outline,
                title: 'Could not load the device',
                message: deviceProvider.error,
                action: FilledButton(onPressed: _poll, child: const Text('Try again')),
              );
            }
            if (device == null) return const EmptyState(icon: Icons.devices_other, title: 'No device selected');
            return RefreshIndicator(onRefresh: _poll, child: _dashboard(device));
          }(),
        );
      },
    );
  }

  Widget _dashboard(Device device) {
    final telemetry = device.getVisibleTelemetry();
    final hasTank = telemetry.containsKey('waterLevel');

    final readings = telemetry.entries
        .where((e) => !(hasTank && _tankTelemetryKeys.contains(e.key)))
        .map((e) => FieldView(
              key: e.key,
              label: FieldView.niceLabel(e.key, e.value.label),
              type: e.value.type,
              value: e.value.value,
              unit: e.value.unit,
            ))
        .toList();

    final controls = device
        .getUserControls()
        .entries
        .map((e) => FieldView(
              key: e.key,
              label: FieldView.niceLabel(e.key, e.value.label),
              type: e.value.type,
              value: e.value.value,
              unit: e.value.unit,
              options: e.value.options,
            ))
        .toList();

    final status = [
      device.isOnline ? 'Online' : device.getStatusText(),
      if (device.projectName != null || device.projectCode != null) device.projectName ?? device.projectCode!,
    ].join(' · ');

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Row(
          children: [
            StatusDot(deviceStatusColor(device)),
            const SizedBox(width: 8),
            Expanded(child: Text(status, style: Theme.of(context).textTheme.bodySmall)),
          ],
        ),
        if (_notActivated) ...[
          const SizedBox(height: 12),
          const Notice(
            'Not activated: this device has no key yet, so it cannot reach the cloud. '
            'Set it up over USB on the IoT Hub website (device page, "USB setup").',
            tone: NoticeTone.warn,
          ),
        ],
        if (_banner != null) ...[
          const SizedBox(height: 12),
          Notice(_banner!, tone: NoticeTone.warn),
        ],
        if (hasTank) ...[
          const SizedBox(height: 16),
          _tank(device),
        ],
        if (readings.isNotEmpty) ...[
          const SectionLabel('Readings'),
          TelemetryGrid(fields: readings),
        ],
        if (controls.isNotEmpty)
          Group(
            title: 'Controls',
            children: controls
                .map((f) => ControlRow(
                      field: f,
                      busy: _busyControls.contains(f.key),
                      onChanged: (v) => _setControl(device, f.key, v),
                    ))
                .toList(),
          ),
        // On the same WiFi / hotspot: pump schedules kept on the device itself
        if (device.schedulesFeature != false &&
            context.watch<MdnsProvider>().isUsingLocal(device.deviceId) &&
            device.localIp != null)
          Group(children: [
            ListTile(
              leading: const Icon(Icons.schedule),
              title: const Text('Schedules'),
              subtitle: const Text('Pump times, kept on the device'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _openLocalSchedules(device, controls),
            ),
          ]),
        if (readings.isEmpty && controls.isEmpty && !hasTank)
          const Padding(
            padding: EdgeInsets.only(top: 48),
            child: EmptyState(
              icon: Icons.sensors_off_outlined,
              title: 'No data yet',
              message: 'This device has not reported anything.',
            ),
          ),
      ],
    );
  }

  void _openLocalSchedules(Device device, List<FieldView> controls) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => DeviceSchedulesScreen(
          backend: LocalScheduleBackend(host: device.localIp!, deviceId: device.deviceId),
          deviceName: device.name,
          controls: controls,
          canControl: true,
        ),
      ),
    );
  }

  Widget _tank(Device device) {
    final level = device.telemetryData['waterLevel']?.numberValue ?? 0.0;
    final pumpOn = (device.telemetryData['pumpStatus']?.numberValue ?? 0) > 0 ||
        (device.controlData['pumpSwitch']?.boolValue ?? false);
    final upper = device.deviceConfig['upperThreshold'];
    final lower = device.deviceConfig['lowerThreshold'];
    final both = upper != null && lower != null;

    return TankGauge(
      level: level,
      pumpOn: pumpOn,
      lower: both ? lower.numberValue : null,
      upper: both ? upper.numberValue : null,
    );
  }
}
