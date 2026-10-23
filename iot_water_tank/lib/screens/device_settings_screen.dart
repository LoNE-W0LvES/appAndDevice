import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../services/device_service.dart';
import '../services/mdns_discovery_service.dart';
import '../services/offline_device_service.dart';
import '../services/offline_mode_service.dart';
import '../theme/app_themes.dart';
import '../utils/api_exception.dart';
import '../widgets/ui.dart';
import 'device_config_edit_screen.dart';
import 'device_people_screen.dart';
import 'water_tank_control_screen.dart';
import 'wifi_setup_screen.dart';

/// Device info, local address, configuration, WiFi setup, cache and removal.
class DeviceSettingsScreen extends StatefulWidget {
  final Device device;

  /// Show the "open device" button (off when opened from the device page)
  final bool showOpenDevice;

  const DeviceSettingsScreen({super.key, required this.device, this.showOpenDevice = true});

  @override
  State<DeviceSettingsScreen> createState() => _DeviceSettingsScreenState();
}

class _DeviceSettingsScreenState extends State<DeviceSettingsScreen> {
  final _deviceService = DeviceService();
  final _offlineModeService = OfflineModeService();
  final _offlineDeviceService = OfflineDeviceService();
  bool _isRemoving = false;
  late String? _address = widget.device.localIp;

  static final _ipRegex = RegExp(
    r'^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$',
  );
  static final _hostnameRegex = RegExp(
    r'^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\.local$',
  );

  Device get device => widget.device;

  @override
  void initState() {
    super.initState();
    _deviceService.initialize();
    _offlineDeviceService.initialize();
    _offlineModeService.initialize();
  }

  Future<void> _remove() async {
    final ok = await confirm(
      context,
      title: 'Remove ${device.name} from your devices?',
      message: device.isShared
          ? 'You will lose access. The owner and others keep it. Scan its QR code to add it again.'
          : device.memberCount > 0
              ? 'You will lose access. The person it has been shared with the longest becomes the owner.'
              : 'It will be removed from your account. Scan its QR code or use the Device ID to add it again.',
      action: 'Remove',
      danger: true,
    );
    if (!ok || !mounted) return;

    setState(() => _isRemoving = true);
    try {
      final result = await _deviceService.unclaimDevice(device.deviceId);
      if (!mounted) return;
      toast(context, result['message']?.toString() ?? 'Device removed');
      await context.read<DeviceProvider>().refreshDevices();
      if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() => _isRemoving = false);
      toast(context, e.message, error: true);
    } catch (_) {
      if (!mounted) return;
      setState(() => _isRemoving = false);
      toast(context, 'Something went wrong. Please try again.', error: true);
    }
  }

  Future<void> _clearCache() async {
    try {
      await _offlineDeviceService.clearDeviceCache(device.deviceId);
      if (!mounted) return;
      toast(context, 'Cached data cleared');
      await context.read<DeviceProvider>().refreshDevices();
    } catch (e) {
      if (mounted) toast(context, 'Could not clear the cache', error: true);
    }
  }

  void _copy(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    toast(context, '$label copied');
  }

  Future<void> _editAddress() async {
    final controller = TextEditingController(text: _address ?? '');
    final formKey = GlobalKey<FormState>();
    final value = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Device address'),
        content: Form(
          key: formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Used to reach the device directly on your network. Leave empty to find it automatically.'),
              const SizedBox(height: 16),
              TextFormField(
                controller: controller,
                autofocus: true,
                keyboardType: TextInputType.url,
                decoration: const InputDecoration(hintText: '192.168.1.100 or name.local'),
                validator: (v) {
                  final t = v?.trim() ?? '';
                  if (t.isEmpty || _ipRegex.hasMatch(t) || _hostnameRegex.hasMatch(t)) return null;
                  return 'Enter an IP address or a .local name';
                },
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (formKey.currentState!.validate()) Navigator.pop(ctx, controller.text.trim());
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (value == null) return;

    try {
      await _offlineModeService.updateDeviceIp(device.deviceId, value);
      final mdns = MdnsDiscoveryService();
      if (value.isNotEmpty) {
        mdns.setDeviceIp(device.deviceId, await mdns.resolveAddress(value));
        mdns.resetReachability(device.deviceId);
      }
      if (!mounted) return;
      setState(() => _address = value.isEmpty ? null : value);
      await context.read<DeviceProvider>().refreshDevices();
      if (mounted) toast(context, 'Address saved');
    } catch (_) {
      if (mounted) toast(context, 'Could not save the address', error: true);
    }
  }

  void _openConfig() {
    final current = context.read<DeviceProvider>().selectedDevice ?? device;
    Navigator.push(context, MaterialPageRoute(builder: (_) => DeviceConfigEditScreen(device: current)));
  }

  @override
  Widget build(BuildContext context) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final found = MdnsDiscoveryService().ipForDevice(device.deviceId);
    final addressText = (_address?.isNotEmpty ?? false)
        ? _address!
        : found != null
            ? '$found (found on network)'
            : 'Not found on this network';
    final configCount = device.getVisibleConfig().length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Device settings'),
        actions: [
          if (widget.showOpenDevice)
            TextButton(
              onPressed: () {
                context.read<DeviceProvider>().setSelectedDevice(device);
                Navigator.push(context, MaterialPageRoute(builder: (_) => const WaterTankControlScreen()));
              },
              child: const Text('Open device'),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          Group(
            title: 'About',
            children: [
              _info('Name', device.name),
              ListTile(
                title: const Text('Device ID'),
                subtitle: SelectableText(device.deviceId, style: TextStyle(fontSize: 13, color: muted)),
                trailing: IconButton(
                  icon: const Icon(Icons.copy, size: 18),
                  tooltip: 'Copy',
                  onPressed: () => _copy(device.deviceId, 'Device ID'),
                ),
              ),
              if (device.projectName != null) _info('Project', device.projectName!),
              ListTile(
                title: const Text('Status'),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    StatusDot(deviceStatusColor(device)),
                    const SizedBox(width: 8),
                    Text(device.isOnline ? 'Online' : 'Offline', style: TextStyle(color: muted)),
                  ],
                ),
              ),
              _info('Last seen', device.lastSeenText),
            ],
          ),
          if (device.role != null)
            Group(
              title: 'Sharing',
              children: [
                ListTile(
                  leading: const Icon(Icons.group_outlined),
                  title: const Text('People'),
                  subtitle: Text(
                    device.isShared
                        ? 'Shared with you by its owner'
                        : device.memberCount == 0
                            ? 'Only you. Others are added when they scan its QR code.'
                            : 'Shared with ${device.memberCount} ${device.memberCount == 1 ? 'person' : 'people'}',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => DevicePeopleScreen(device: device)),
                  ),
                ),
              ],
            ),
          Group(
            title: 'Connection',
            children: [
              ListTile(
                title: const Text('Device address'),
                subtitle: Text(addressText),
                trailing: const Icon(Icons.edit_outlined, size: 18),
                onTap: _editAddress,
              ),
              ListTile(
                title: const Text('WiFi setup'),
                subtitle: const Text('Connect the device to WiFi from its setup hotspot'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => WiFiSetupScreen(deviceId: device.deviceId, deviceName: device.name),
                  ),
                ),
              ),
            ],
          ),
          Group(
            title: 'Configuration',
            children: [
              ListTile(
                title: const Text('Device configuration'),
                subtitle: Text(configCount == 0 ? 'Nothing to configure' : '$configCount setting${configCount == 1 ? '' : 's'}'),
                trailing: configCount == 0 ? null : const Icon(Icons.chevron_right),
                enabled: configCount > 0,
                onTap: configCount == 0 ? null : _openConfig,
              ),
              ListTile(
                title: const Text('Clear cached data'),
                subtitle: const Text('Use this if the app shows old or wrong values'),
                onTap: _clearCache,
              ),
            ],
          ),
          const SizedBox(height: 24),
          Card(
            child: ListTile(
              leading: _isRemoving ? const Spinner(color: AppThemes.bad) : const Icon(Icons.delete_outline, color: AppThemes.bad),
              title: Text(
                _isRemoving ? 'Removing…' : 'Remove from my devices',
                style: const TextStyle(color: AppThemes.bad),
              ),
              onTap: _isRemoving ? null : _remove,
            ),
          ),
        ],
      ),
    );
  }

  Widget _info(String label, String value) {
    return ListTile(
      title: Text(label),
      trailing: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 200),
        child: Text(
          value,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.right,
          style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }
}
