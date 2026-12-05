import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../providers/mdns_provider.dart';
import '../providers/offline_provider.dart';
import '../services/section_source.dart';
import '../utils/api_exception.dart';
import '../widgets/section_view.dart';
import '../widgets/ui.dart';
import 'device_settings_screen.dart';

/// Device page: one tab per project section (any project).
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
  String? _banner; // connection / pairing notes
  bool _activationChecked = false;
  bool _notActivated = false;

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
            if (!device.sections.isEmpty) return _sectionsView(device, deviceProvider);
            return RefreshIndicator(onRefresh: _poll, child: _noData(device));
          }(),
        );
      },
    );
  }

  /// IoTMQTT 3 projects: one tab per section. Values come from the device
  /// itself in Local mode (GET /s), else from the server.
  Widget _sectionsView(Device device, DeviceProvider provider) {
    final set = device.sections;
    final local = set.fromDevice && device.localIp != null
        ? LocalSectionSource(host: device.localIp!, deviceId: device.deviceId)
        : null;
    return SectionTabs(
      set: set,
      source: local ?? AccountSectionSource(device.id),
      canEdit: true, // the server answers 403 without "manage" access
      onRefresh: _poll,
      onChanged: (fresh) => provider.setSelectedDevice(device.copyWith(sections: fresh)),
      onSendClock: local == null
          ? null
          : () async {
              final note = await local.sendClock();
              if (mounted && note != null) toast(context, note, error: true);
              await _poll();
            },
      header: [
        _statusRow(device),
        if (_notActivated) ...[const SizedBox(height: 12), const Notice(_notActivatedText, tone: NoticeTone.warn)],
        if (_banner != null) ...[const SizedBox(height: 12), Notice(_banner!, tone: NoticeTone.warn)],
        const SizedBox(height: 4),
      ],
    );
  }

  static const _notActivatedText = 'Not activated: this device has no key yet, so it cannot reach the cloud. '
      'Set it up over USB on the IoT Hub website (device page, "USB setup").';

  Widget _statusRow(Device device) {
    final status = [
      device.isOnline ? 'Online' : device.getStatusText(),
      if (device.projectName != null || device.projectCode != null) device.projectName ?? device.projectCode!,
    ].join(' · ');
    return Row(
      children: [
        StatusDot(deviceStatusColor(device)),
        const SizedBox(width: 8),
        Expanded(child: Text(status, style: Theme.of(context).textTheme.bodySmall)),
      ],
    );
  }

  /// The project has no sections yet (or the device has not been loaded)
  Widget _noData(Device device) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        _statusRow(device),
        if (_notActivated) ...[const SizedBox(height: 12), const Notice(_notActivatedText, tone: NoticeTone.warn)],
        if (_banner != null) ...[const SizedBox(height: 12), Notice(_banner!, tone: NoticeTone.warn)],
        const Padding(
          padding: EdgeInsets.only(top: 48),
          child: EmptyState(icon: Icons.sensors_off_outlined, title: 'No data yet'),
        ),
      ],
    );
  }
}
