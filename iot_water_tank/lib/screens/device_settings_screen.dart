import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../services/device_service.dart';
import '../services/offline_mode_service.dart';
import '../services/offline_device_service.dart';
import '../services/mdns_discovery_service.dart';
import '../utils/api_exception.dart';
import 'water_tank_control_screen.dart';
import 'device_config_edit_screen.dart';
import 'wifi_setup_screen.dart';

/// Device Settings Screen for viewing device info and removing device
class DeviceSettingsScreen extends StatefulWidget {
  final Device device;

  const DeviceSettingsScreen({
    Key? key,
    required this.device,
  }) : super(key: key);

  @override
  State<DeviceSettingsScreen> createState() => _DeviceSettingsScreenState();
}

class _DeviceSettingsScreenState extends State<DeviceSettingsScreen> {
  final _deviceService = DeviceService();
  final _offlineModeService = OfflineModeService();
  final _offlineDeviceService = OfflineDeviceService();
  final _ipController = TextEditingController();
  bool _isRemoving = false;
  bool _isOfflineMode = false;
  bool _isEditingIp = false;

  // IP address validation regex
  static final _ipRegex = RegExp(
    r'^((25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)\.){3}(25[0-5]|2[0-4][0-9]|[01]?[0-9][0-9]?)$',
  );
  // mDNS hostname validation regex (e.g., watertank.local)
  static final _hostnameRegex = RegExp(
    r'^[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?(\.[a-zA-Z0-9]([a-zA-Z0-9-]{0,61}[a-zA-Z0-9])?)*\.local$',
  );

  @override
  void initState() {
    super.initState();
    _deviceService.initialize();
    _offlineDeviceService.initialize();
    _checkOfflineMode();
    _ipController.text = widget.device.localIp ?? '';
  }

  @override
  void dispose() {
    _ipController.dispose();
    super.dispose();
  }

  Future<void> _checkOfflineMode() async {
    await _offlineModeService.initialize();
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    setState(() {
      _isOfflineMode = isOffline;
    });
  }

  Future<void> _handleRemoveDevice() async {
    // Show confirmation dialog
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Remove Device?'),
        content: Text(
          'Are you sure you want to remove ${widget.device.name} from your account? '
          'You will need the Device ID to add it again.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(
              backgroundColor: Colors.red,
            ),
            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() {
      _isRemoving = true;
    });

    try {
      final result = await _deviceService.unclaimDevice(widget.device.deviceId);

      if (!mounted) return;

      // Show success message
      final message = result['message'] ?? 'Device removed successfully';
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(message),
          backgroundColor: Colors.green,
          duration: const Duration(seconds: 3),
        ),
      );

      // Refresh device list
      await context.read<DeviceProvider>().refreshDevices();

      // Navigate back to device list (pop all routes)
      if (mounted) {
        Navigator.of(context).popUntil((route) => route.isFirst);
      }
    } on ApiException catch (e) {
      if (!mounted) return;

      setState(() {
        _isRemoving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.message),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 4),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      setState(() {
        _isRemoving = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('An unexpected error occurred. Please try again.'),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 4),
        ),
      );
    }
  }

  Future<void> _handleClearCache() async {
    try {
      await _offlineDeviceService.clearDeviceCache(widget.device.deviceId);

      if (!mounted) return;

      // Show success message
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Cache cleared successfully. Pull to refresh to fetch new data.'),
          backgroundColor: Colors.green,
          duration: Duration(seconds: 3),
        ),
      );

      // Optionally refresh the device data
      await context.read<DeviceProvider>().refreshDevices();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Failed to clear cache: $e'),
          backgroundColor: Colors.red,
          duration: const Duration(seconds: 3),
        ),
      );
    }
  }

  void _copyToClipboard(String text, String label) {
    Clipboard.setData(ClipboardData(text: text));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('$label copied to clipboard'),
        duration: const Duration(seconds: 2),
      ),
    );
  }

  Future<void> _saveIpAddress() async {
    final newIp = _ipController.text.trim();

    // Validate IP/hostname if not empty
    if (newIp.isNotEmpty && !_ipRegex.hasMatch(newIp) && !_hostnameRegex.hasMatch(newIp)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Invalid IP address or hostname format'),
          backgroundColor: Colors.red,
        ),
      );
      return;
    }

    try {
      await _offlineModeService.updateDeviceIp(widget.device.deviceId, newIp);
      final mdns = MdnsDiscoveryService();
      if (newIp.isNotEmpty) {
        mdns.setDeviceIp(widget.device.deviceId, await mdns.resolveAddress(newIp));
        mdns.resetReachability(widget.device.deviceId);
      }
      if (!mounted) return;

      setState(() {
        _isEditingIp = false;
      });

      // Refresh device list to update the IP
      await context.read<DeviceProvider>().refreshDevices();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Device address updated'),
            backgroundColor: Colors.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Failed to update device address'),
            backgroundColor: Colors.red,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Scaffold(
      appBar: AppBar(
        title: Text('${widget.device.name} Settings'),
        actions: [
          IconButton(
            icon: const Icon(Icons.settings_remote),
            tooltip: 'Device Controls',
            onPressed: () {
              // Set device directly (we already have the full object)
              context.read<DeviceProvider>().setSelectedDevice(widget.device);
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (context) => const WaterTankControlScreen(),
                ),
              );
            },
          ),
        ],
      ),
      body: Stack(
        children: [
          ListView(
            padding: const EdgeInsets.all(16),
            children: [
              // Device Information Section
              Text(
                'DEVICE INFORMATION',
                style: textTheme.titleSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),

              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Device Name
                      _buildInfoRow(
                        context,
                        icon: Icons.devices,
                        label: 'Device Name',
                        value: widget.device.name,
                      ),
                      const Divider(height: 24),

                      // Device ID (Copyable)
                      _buildInfoRow(
                        context,
                        icon: Icons.fingerprint,
                        label: 'Device ID',
                        value: widget.device.deviceId,
                        copyable: true,
                        onCopy: () => _copyToClipboard(
                          widget.device.deviceId,
                          'Device ID',
                        ),
                      ),
                      const Divider(height: 24),

                      // Local Device Address (Always shown - used for fast local connections)
                      Row(
                          children: [
                            Icon(
                              Icons.router,
                              size: 16,
                              color: colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Device Address',
                                    style: textTheme.bodySmall?.copyWith(
                                      color: colorScheme.onSurfaceVariant,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  if (_isEditingIp)
                                    Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller: _ipController,
                                            decoration: InputDecoration(
                                              hintText: '192.168.1.100 or custom.local',
                                              isDense: true,
                                              contentPadding: const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 8,
                                              ),
                                              border: OutlineInputBorder(
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        IconButton(
                                          icon: const Icon(Icons.check, size: 20),
                                          onPressed: _saveIpAddress,
                                          color: Colors.green,
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.close, size: 20),
                                          onPressed: () {
                                            setState(() {
                                              _isEditingIp = false;
                                              _ipController.text = widget.device.localIp ?? '';
                                            });
                                          },
                                          color: Colors.red,
                                        ),
                                      ],
                                    )
                                  else
                                    Row(
                                      children: [
                                        Expanded(
                                          child: Text(
                                            widget.device.localIp?.isNotEmpty == true
                                                ? widget.device.localIp!
                                                : (MdnsDiscoveryService().ipForDevice(widget.device.deviceId) != null
                                                    ? '${MdnsDiscoveryService().ipForDevice(widget.device.deviceId)} (found on network)'
                                                    : 'Not found on this network'),
                                            style: textTheme.bodyMedium?.copyWith(
                                              fontWeight: FontWeight.w500,
                                              color: widget.device.localIp?.isNotEmpty == true
                                                  ? null
                                                  : colorScheme.onSurfaceVariant.withOpacity(0.8),
                                              fontStyle: widget.device.localIp?.isNotEmpty == true
                                                  ? null
                                                  : FontStyle.italic,
                                            ),
                                          ),
                                        ),
                                        IconButton(
                                          icon: const Icon(Icons.edit, size: 20),
                                          onPressed: () {
                                            setState(() {
                                              _isEditingIp = true;
                                            });
                                          },
                                        ),
                                      ],
                                    ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      const Divider(height: 24),

                      // Project Name
                      if (widget.device.projectName != null) ...[
                        _buildInfoRow(
                          context,
                          icon: Icons.folder_outlined,
                          label: 'Project',
                          value: widget.device.projectName!,
                        ),
                        const Divider(height: 24),
                      ],

                      // Status
                      Row(
                        children: [
                          Icon(
                            Icons.circle,
                            size: 16,
                            color: colorScheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Status',
                                  style: textTheme.bodySmall?.copyWith(
                                    color: colorScheme.onSurfaceVariant,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: widget.device.isOnline
                                        ? Colors.green.withOpacity(0.2)
                                        : Colors.grey.withOpacity(0.2),
                                    borderRadius: BorderRadius.circular(16),
                                  ),
                                  child: Text(
                                    widget.device.isOnline
                                        ? 'Active'
                                        : 'Inactive',
                                    style: TextStyle(
                                      color: widget.device.isOnline
                                          ? Colors.green
                                          : Colors.grey,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 12,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const Divider(height: 24),

                      // Last Seen
                      _buildInfoRow(
                        context,
                        icon: Icons.access_time,
                        label: 'Last Seen',
                        value: widget.device.getStatusText(),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Configuration Section
              Text(
                'CONFIGURATION',
                style: textTheme.titleSmall?.copyWith(
                  color: colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),

              Card(
                child: Column(
                  children: [
                    ListTile(
                      leading: Icon(
                        Icons.settings,
                        color: colorScheme.primary,
                      ),
                      title: const Text('Device Configuration'),
                      subtitle: Text(
                        widget.device.deviceConfig.isEmpty
                            ? 'No configuration available'
                            : '${widget.device.deviceConfig.length} parameter(s)',
                      ),
                      trailing: widget.device.deviceConfig.isNotEmpty
                          ? const Icon(Icons.arrow_forward_ios, size: 16)
                          : null,
                      onTap: widget.device.deviceConfig.isEmpty
                          ? null
                          : () {
                              // Get the latest device from provider before opening edit screen
                              final deviceProvider = context.read<DeviceProvider>();
                              final currentDevice = deviceProvider.selectedDevice ?? widget.device;

                              Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (context) => DeviceConfigEditScreen(
                                    device: currentDevice,
                                  ),
                                ),
                              );
                              // No need to refresh - provider is updated immediately on save
                            },
                    ),
                    const Divider(height: 1),
                    ListTile(
                      leading: Icon(
                        Icons.build,
                        color: colorScheme.primary,
                      ),
                      title: const Text('Connection Configuration'),
                      subtitle: const Text('Set up the device WiFi from its setup hotspot'),
                      trailing: const Icon(Icons.arrow_forward_ios, size: 16),
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder: (context) => WiFiSetupScreen(
                              deviceId: widget.device.deviceId,
                              deviceName: widget.device.name,
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),

              const SizedBox(height: 32),

              // Troubleshooting Section
              Text(
                'TROUBLESHOOTING',
                style: textTheme.titleSmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),

              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.cleaning_services_outlined,
                            color: colorScheme.primary,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Clear Cache',
                            style: textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Clear all cached data for this device. Use this if you see incorrect values.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: _handleClearCache,
                        icon: const Icon(Icons.delete_sweep),
                        label: const Text('Clear Cache'),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 32),

              // Danger Zone Section
              Text(
                'DANGER ZONE',
                style: textTheme.titleSmall?.copyWith(
                  color: Colors.red,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 12),

              Card(
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                  side: BorderSide(
                    color: Colors.red.withOpacity(0.5),
                    width: 1,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Icon(
                            Icons.warning_outlined,
                            color: Colors.red,
                            size: 20,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Remove Device',
                            style: textTheme.titleMedium?.copyWith(
                              color: Colors.red,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Text(
                        'Remove this device from your account. This action cannot be undone.',
                        style: textTheme.bodySmall?.copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 16),
                      OutlinedButton.icon(
                        onPressed: _isRemoving ? null : _handleRemoveDevice,
                        icon: _isRemoving
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.delete_outline),
                        label: Text(
                          _isRemoving ? 'Removing...' : 'Remove Device',
                        ),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.red,
                          side: const BorderSide(color: Colors.red),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 24,
                            vertical: 12,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),

          // Full screen loading overlay
          if (_isRemoving)
            Container(
              color: Colors.black.withOpacity(0.5),
              child: const Center(
                child: Card(
                  child: Padding(
                    padding: EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircularProgressIndicator(),
                        SizedBox(height: 16),
                        Text('Removing device...'),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildInfoRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    bool copyable = false,
    VoidCallback? onCopy,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    return Row(
      children: [
        Icon(
          icon,
          size: 16,
          color: colorScheme.onSurfaceVariant,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                value,
                style: textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
        ),
        if (copyable && onCopy != null)
          IconButton(
            icon: const Icon(Icons.copy, size: 18),
            onPressed: onCopy,
            tooltip: 'Copy',
          ),
      ],
    );
  }
}
