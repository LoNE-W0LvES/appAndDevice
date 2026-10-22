import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../providers/mdns_provider.dart';
import '../providers/offline_provider.dart';
import '../providers/theme_provider.dart' as app_theme;
import '../services/offline_device_service.dart';
import '../utils/api_exception.dart';
import '../widgets/loading_widget.dart';
import '../widgets/error_widget.dart';
import '../widgets/circular_water_level.dart';
import '../widgets/theme_toggle.dart';
import '../widgets/threshold_range_card.dart';
import '../widgets/device_sidebar.dart';
import '../widgets/dynamic_fields.dart';
import '../config/app_config.dart';
import 'device_settings_screen.dart';

/// Device dashboard. Built from the device's own fields (any project);
/// shows the water tank view when the device reports a "waterLevel".
///
/// Live data: LOCAL device API when found on the network, else the HTTPS
/// API, polled every [AppConfig.livePollSeconds] while the screen is open.
class WaterTankControlScreen extends StatefulWidget {
  const WaterTankControlScreen({Key? key}) : super(key: key);

  @override
  State<WaterTankControlScreen> createState() => _WaterTankControlScreenState();
}

class _WaterTankControlScreenState extends State<WaterTankControlScreen>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  Timer? _refreshTimer;
  bool _polling = false;
  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;
  final Set<String> _busyControls = {};
  String? _banner; // pairing / activation / connection notes
  bool _activationChecked = false;

  bool _notActivated = false;

  // Keys drawn by the tank view, not repeated in the readings
  static const _tankTelemetryKeys = {'waterLevel', 'pumpStatus'};

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _pulseController = AnimationController(
      duration: const Duration(milliseconds: 1500),
      vsync: this,
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.3, end: 1.0).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );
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
    _pulseController.dispose();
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
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved. It will be sent when the connection is back.')),
        );
      }
      await _poll();
    } on ApiException catch (e) {
      deviceProvider.setSelectedDevice(device); // revert
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.message), backgroundColor: Colors.red),
        );
      }
    } finally {
      if (mounted) setState(() => _busyControls.remove(key));
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDarkMode = context.watch<app_theme.ThemeProvider>().isDarkMode;

    return Scaffold(
      drawer: const DeviceSidebar(),
      body: Container(
        decoration: _buildGradientBackground(isDarkMode),
        child: SafeArea(
          child: Consumer<DeviceProvider>(
            builder: (context, deviceProvider, child) {
              final device = deviceProvider.selectedDevice;

              if (deviceProvider.isLoading && device == null) {
                return const LoadingWidget(message: 'Loading device...');
              }
              if (deviceProvider.error != null && device == null) {
                return ErrorDisplayWidget(message: deviceProvider.error!, onRetry: _poll);
              }
              if (device == null) {
                return const Center(child: Text('No device selected'));
              }

              return RefreshIndicator(
                onRefresh: _poll,
                child: _buildDashboard(context, device, isDarkMode),
              );
            },
          ),
        ),
      ),
    );
  }

  BoxDecoration _buildGradientBackground(bool isDarkMode) {
    return BoxDecoration(
      gradient: LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: isDarkMode
            ? const [Color(0xFF1F2937), Color(0xFF000000)]
            : const [Color(0xFFFFFFFF), Color(0xFFECFEFF)],
      ),
    );
  }

  Widget _buildDashboard(BuildContext context, Device device, bool isDarkMode) {
    final telemetry = device.getVisibleTelemetry();
    final controls = device.getUserControls();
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

    final controlViews = controls.entries
        .map((e) => FieldView(
              key: e.key,
              label: FieldView.niceLabel(e.key, e.value.label),
              type: e.value.type,
              value: e.value.value,
              unit: e.value.unit,
              options: e.value.options,
            ))
        .toList();

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        _buildHeader(context, device),
        const SizedBox(height: 8),
        Text(
          device.name,
          style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.bold),
        ),
        if (device.projectName != null || device.projectCode != null)
          Text(
            device.projectName ?? device.projectCode!,
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (!device.isOnline)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(device.getStatusText(), style: const TextStyle(color: Colors.red)),
          ),
        if (_notActivated)
          Card(
            color: Colors.amber.shade100,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                'Not activated: this device has no key yet, so it cannot reach the cloud. '
                'Set it up over USB on the IoT Hub website (device page, "USB setup").',
                style: TextStyle(color: Colors.amber.shade900),
              ),
            ),
          ),
        if (_banner != null) ...[
          const SizedBox(height: 12),
          Card(
            color: Colors.orange.shade100,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(_banner!, style: TextStyle(color: Colors.orange.shade900)),
            ),
          ),
        ],
        if (hasTank) ..._buildTankView(device, isDarkMode),
        if (readings.isNotEmpty) ...[
          const SectionTitle('Readings'),
          TelemetryGrid(fields: readings),
        ],
        if (controlViews.isNotEmpty) ...[
          const SectionTitle('Controls'),
          ...controlViews.map((f) => ControlTile(
                field: f,
                busy: _busyControls.contains(f.key),
                onChanged: (v) => _setControl(device, f.key, v),
              )),
        ],
        if (readings.isEmpty && controlViews.isEmpty && !hasTank)
          const Padding(
            padding: EdgeInsets.all(32),
            child: Center(child: Text('This device has not reported any data yet.')),
          ),
        const SizedBox(height: 20),
      ],
    );
  }

  List<Widget> _buildTankView(Device device, bool isDarkMode) {
    final waterLevel = device.telemetryData['waterLevel']?.numberValue ?? 0.0;
    final pumpOn = (device.telemetryData['pumpStatus']?.numberValue ?? 0) > 0 ||
        (device.controlData['pumpSwitch']?.boolValue ?? false);
    final upper = device.deviceConfig['upperThreshold'];
    final lower = device.deviceConfig['lowerThreshold'];

    return [
      const SizedBox(height: 24),
      Center(
        child: CircularWaterLevel(
          percentage: waterLevel,
          size: 260,
          isDarkMode: isDarkMode,
          isPumpOn: pumpOn,
          lowerThreshold: lower?.numberValue ?? 0,
          upperThreshold: upper?.numberValue ?? 0,
        ),
      ),
      if (upper != null && lower != null) ...[
        const SizedBox(height: 16),
        ThresholdRangeCard(
          waterLevel: waterLevel,
          lowerThreshold: lower.numberValue,
          upperThreshold: upper.numberValue,
          isDarkMode: isDarkMode,
        ),
      ],
    ];
  }

  /// Menu, LOCAL/API badge (tap to switch), online dot, theme, settings
  Widget _buildHeader(BuildContext context, Device device) {
    return Row(
      children: [
        Builder(
          builder: (context) => IconButton(
            icon: const Icon(Icons.menu, size: 24),
            onPressed: () => Scaffold.of(context).openDrawer(),
            tooltip: 'Devices',
          ),
        ),
        const SizedBox(width: 4),
        Consumer<MdnsProvider>(
          builder: (context, mdns, _) {
            final local = mdns.isUsingLocal(device.deviceId);
            final color = local ? Colors.blue : Colors.purple;
            return GestureDetector(
              onTap: () {
                final nowLocal = mdns.toggleMode(device.deviceId);
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                  content: Text(nowLocal
                      ? 'Using the device on this network (LOCAL)'
                      : mdns.ipForDevice(device.deviceId) == null
                          ? 'Device not found on this network. Using the cloud (API).'
                          : 'Using the cloud (API)'),
                  duration: const Duration(seconds: 2),
                ));
                _poll();
              },
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: color.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: color.withOpacity(0.5), width: 1.5),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(local ? Icons.router : Icons.cloud, size: 14, color: color),
                    const SizedBox(width: 4),
                    Text(
                      local ? 'LOCAL' : 'API',
                      style: TextStyle(color: color, fontWeight: FontWeight.bold, fontSize: 10, letterSpacing: 0.5),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
        const Spacer(),
        AnimatedBuilder(
          animation: _pulseAnimation,
          builder: (context, child) {
            final statusColor = device.isOnline ? Colors.green : Colors.red;
            return Container(
              width: 12,
              height: 12,
              decoration: BoxDecoration(
                color: statusColor,
                shape: BoxShape.circle,
                boxShadow: device.isOnline
                    ? [
                        BoxShadow(
                          color: statusColor.withOpacity(_pulseAnimation.value),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ]
                    : null,
              ),
            );
          },
        ),
        const SizedBox(width: 8),
        const ThemeToggle(),
        const SizedBox(width: 4),
        IconButton(
          icon: const Icon(Icons.settings),
          tooltip: 'Device settings',
          onPressed: () {
            Navigator.push(
              context,
              MaterialPageRoute(builder: (context) => DeviceSettingsScreen(device: device)),
            );
          },
        ),
      ],
    );
  }
}
