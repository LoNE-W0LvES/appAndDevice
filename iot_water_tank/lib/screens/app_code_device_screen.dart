import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../config/build_config.dart';
import '../models/device_section.dart';
import '../providers/mdns_provider.dart';
import '../services/app_code_service.dart';
import '../services/section_source.dart';
import '../services/wifi_setup_service.dart';
import '../utils/api_exception.dart';
import '../theme/app_themes.dart';
import '../widgets/section_view.dart';
import '../widgets/ui.dart';

/// Device view for no-account QR mode. Polls every few seconds while open,
/// backs off on 429, stops in the background.
///
/// One tab per project section (none yet: "No data yet"). Without
/// internet, a device seen online before is read from its own local API
/// (same WiFi or its hotspot), using the section list cached then.
class AppCodeDeviceScreen extends StatefulWidget {
  final String appCode;

  const AppCodeDeviceScreen({super.key, required this.appCode});

  @override
  State<AppCodeDeviceScreen> createState() => _AppCodeDeviceScreenState();
}

class _AppCodeDeviceScreenState extends State<AppCodeDeviceScreen> with WidgetsBindingObserver {
  final AppCodeService _service = AppCodeService();
  AppCodeDevice? _device;
  SectionSet? _sections; // what the tabs show (server or device values)
  String? _error;
  bool _fatal = false; // code invalid: stop polling
  Timer? _timer;
  int _intervalSeconds = AppConfig.appCodePollSeconds;

  // Offline: remembered from an earlier online visit
  String? _savedDeviceId;
  String? _savedName;
  LocalSectionSource? _local; // set while reading the device directly
  bool _discoveryStarted = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _start();
  }

  Future<void> _start() async {
    final codes = await _service.savedCodes();
    final match = codes.where((c) => c.code == widget.appCode);
    if (match.isNotEmpty) {
      _savedDeviceId = match.first.deviceId;
      _savedName = match.first.name;
    }
    await _load();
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

  /// Server first; with no internet, the device itself (if seen online before)
  Future<void> _load() async {
    try {
      final device = await _service.getDevice(widget.appCode);
      if (!mounted) return;
      // An app built for one project opens only that project's devices
      final only = BuildConfig.current.projectCode;
      if (only != null && device.projectCode != null && device.projectCode != only) {
        _fatal = true;
        await _service.removeCode(widget.appCode);
        if (mounted) setState(() => _error = 'This device is for another app.');
        return;
      }
      setState(() {
        _device = device;
        _sections = device.sections.isEmpty ? null : device.sections;
        _local = null;
        _error = null;
      });
      _intervalSeconds = AppConfig.appCodePollSeconds;
      if (device.deviceId != null) {
        // Field definitions only come from the server: keep them for offline
        await SectionCache.save(device.deviceId!, device.sections);
        if (_savedDeviceId != device.deviceId || _savedName != device.name) {
          _savedDeviceId = device.deviceId;
          _savedName = device.name;
          await _service.saveCode(widget.appCode, device.name, deviceId: device.deviceId);
        }
      }
    } on ApiException catch (e) {
      if (!mounted) return;
      if (e.statusCode == 429) {
        _intervalSeconds = (_intervalSeconds * 2).clamp(AppConfig.appCodePollSeconds, 60);
      }
      if (e.statusCode == 404 || e.statusCode == 401) {
        _fatal = true;
        await _service.removeCode(widget.appCode);
      }
      final noInternet = e.statusCode == null || e.statusCode == 0;
      if (!(noInternet && await _loadFromDevice())) {
        if (mounted) setState(() => _error = e.message);
      }
    }
    _schedule();
  }

  /// Read the device directly. Returns false if it cannot be shown that way.
  Future<bool> _loadFromDevice() async {
    final id = _savedDeviceId;
    if (id == null) return false;
    final cached = _sections ?? await SectionCache.load(id);
    if (cached == null || !mounted) return false; // old project, or never opened online

    final mdns = context.read<MdnsProvider>();
    if (!_discoveryStarted) {
      _discoveryStarted = true;
      mdns.registerDevices({id: null});
      unawaited(mdns.discoverDevices());
    }
    final host = mdns.ipForDevice(id) ?? WiFiSetupService.apHost;
    final source = (_local != null && _local!.host == host) ? _local! : LocalSectionSource(host: host, deviceId: id);
    try {
      final fresh = await source.load(cached);
      if (!mounted) return true;
      setState(() {
        _local = source;
        _sections = fresh;
        _error = null;
      });
      return true;
    } on ApiException catch (e) {
      if (!mounted) return true;
      setState(() {
        _local = null;
        _error = e.statusCode == 401
            ? e.message
            : 'No internet, and the device is not reachable here. Near the device? Join its WiFi or hotspot.';
      });
      return true;
    }
  }

  Future<void> _sendClock() async {
    final note = await _local?.sendClock();
    if (mounted && note != null) toast(context, note, error: true);
    await _load();
  }

  @override
  Widget build(BuildContext context) {
    final device = _device;
    final sections = _sections;
    final local = _local;
    final title = device?.name ?? _savedName ?? 'Device';

    Widget body;
    if (sections != null && !sections.isEmpty && (device != null || local != null)) {
      body = SectionTabs(
        set: sections,
        source: local ?? AppCodeSectionSource(widget.appCode),
        canEdit: local != null || (device?.canControl ?? false),
        onRefresh: _load,
        onChanged: (set) => setState(() => _sections = set),
        onSendClock: local != null ? _sendClock : null,
        header: [
          local != null ? _localStatus(context) : _status(context, device!),
          if (_error != null) ...[const SizedBox(height: 12), Notice(_error!, tone: NoticeTone.warn)],
          const SizedBox(height: 4),
        ],
      );
    } else if (device != null) {
      body = _noData(context, device);
    } else {
      body = _error == null
          ? const Loading()
          : EmptyState(icon: Icons.qr_code_2, title: 'Cannot open this device', message: _error);
    }

    return Scaffold(
      appBar: AppBar(title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis)),
      body: body,
    );
  }

  /// The project has no sections yet
  Widget _noData(BuildContext context, AppCodeDevice device) {
    return RefreshIndicator(
      onRefresh: _load,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          _status(context, device),
          if (_error != null) ...[const SizedBox(height: 12), Notice(_error!, tone: NoticeTone.warn)],
          const Padding(
            padding: EdgeInsets.only(top: 48),
            child: EmptyState(icon: Icons.sensors_off_outlined, title: 'No data yet'),
          ),
        ],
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

  Widget _localStatus(BuildContext context) {
    return Row(
      children: [
        Icon(Icons.router_outlined, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            'No internet: connected to the device directly. History needs internet.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
      ],
    );
  }
}
