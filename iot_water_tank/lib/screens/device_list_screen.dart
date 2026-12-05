import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/device.dart';
import '../providers/device_provider.dart';
import '../providers/mdns_provider.dart';
import '../services/offline_mode_service.dart';
import '../widgets/claim_flow.dart';
import '../widgets/ui.dart';
import 'add_device_screen.dart';
import 'app_settings_screen.dart';
import 'device_settings_screen.dart';
import 'water_tank_control_screen.dart';

enum _Sort { name, status, lastSeen }

/// Home: the user's devices with search, sort and project filter.
/// Tap a device to open it, long-press for its settings.
class DeviceListScreen extends StatefulWidget {
  /// False when Settings is its own page in the home menu
  final bool showSettingsButton;

  const DeviceListScreen({super.key, this.showSettingsButton = true});

  @override
  State<DeviceListScreen> createState() => _DeviceListScreenState();
}

class _DeviceListScreenState extends State<DeviceListScreen> {
  final _offlineModeService = OfflineModeService();
  final _search = TextEditingController();
  bool _isOfflineMode = false;
  _Sort _sort = _Sort.name;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _checkOfflineMode();
      _loadDevices();
    });
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Load devices, then look for them on the local network
  Future<void> _loadDevices() async {
    final deviceProvider = context.read<DeviceProvider>();
    final mdns = context.read<MdnsProvider>();
    await deviceProvider.fetchDevices();
    mdns.registerDevices({for (final d in deviceProvider.allDevices) d.deviceId: d.localIp});
    mdns.discoverDevices();
    // Devices scanned before signing in: offer to add them to the account
    if (mounted) await offerScannedDevices(context);
  }

  Future<void> _checkOfflineMode() async {
    await _offlineModeService.initialize();
    final isOffline = await _offlineModeService.isOfflineModeEnabled();
    if (mounted) setState(() => _isOfflineMode = isOffline);
  }

  Future<void> _refresh() => context.read<DeviceProvider>().refreshDevices();

  void _openDevice(Device device) {
    final provider = context.read<DeviceProvider>();
    provider.setSelectedDevice(device);
    Navigator.push(context, MaterialPageRoute(builder: (_) => const WaterTankControlScreen()))
        .then((_) => provider.clearSelectedDevice());
  }

  void _openSettings(Device device) {
    Navigator.push(context, MaterialPageRoute(builder: (_) => DeviceSettingsScreen(device: device)));
  }

  List<Device> _visible(List<Device> devices) {
    final q = _search.text.trim().toLowerCase();
    final list = devices
        .where((d) => q.isEmpty || d.name.toLowerCase().contains(q) || d.deviceId.toLowerCase().contains(q))
        .toList();
    switch (_sort) {
      case _Sort.status:
        list.sort((a, b) {
          if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
          return a.name.toLowerCase().compareTo(b.name.toLowerCase());
        });
        break;
      case _Sort.lastSeen:
        list.sort((a, b) => (b.lastSeen ?? DateTime(1970)).compareTo(a.lastSeen ?? DateTime(1970)));
        break;
      case _Sort.name:
        list.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    }
    return list;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Row(
          children: [
            const Text('Devices'),
            if (_isOfflineMode) ...[
              const SizedBox(width: 10),
              Text('Offline', style: Theme.of(context).textTheme.bodySmall),
            ],
          ],
        ),
        actions: [
          if (widget.showSettingsButton)
          IconButton(
            icon: const Icon(Icons.settings_outlined),
            tooltip: 'Settings',
            onPressed: () => Navigator.push(
              context,
              MaterialPageRoute(builder: (_) => AppSettingsScreen(offlineMode: _isOfflineMode)),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Consumer<DeviceProvider>(
        builder: (context, provider, _) {
          if (provider.isLoading && provider.allDevices.isEmpty) {
            return const Loading(message: 'Loading devices');
          }
          if (provider.error != null && provider.allDevices.isEmpty) {
            return EmptyState(
              icon: Icons.cloud_off_outlined,
              title: 'Could not load devices',
              message: provider.error,
              action: FilledButton(onPressed: () => provider.fetchDevices(), child: const Text('Try again')),
            );
          }
          if (provider.allDevices.isEmpty) {
            return RefreshIndicator(
              onRefresh: _refresh,
              child: ListView(
                children: [
                  SizedBox(height: MediaQuery.of(context).size.height * 0.2),
                  EmptyState(
                    icon: Icons.devices_other_outlined,
                    title: 'No devices yet',
                    message: 'Add a device with its Device ID, or pull down to refresh.',
                    action: FilledButton.icon(
                      onPressed: () =>
                          Navigator.push(context, MaterialPageRoute(builder: (_) => const AddDeviceScreen())),
                      icon: const Icon(Icons.add),
                      label: const Text('Add device'),
                    ),
                  ),
                ],
              ),
            );
          }

          final devices = _visible(provider.devices);
          return RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
              children: [
                TextField(
                  controller: _search,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    hintText: 'Search by name or ID',
                    prefixIcon: const Icon(Icons.search, size: 20),
                    suffixIcon: _search.text.isEmpty
                        ? null
                        : IconButton(
                            icon: const Icon(Icons.close, size: 18),
                            tooltip: 'Clear',
                            onPressed: () => setState(_search.clear),
                          ),
                  ),
                ),
                const SizedBox(height: 10),
                _filters(provider),
                const SizedBox(height: 12),
                if (provider.error != null) ...[
                  Notice(provider.error!, tone: NoticeTone.error),
                  const SizedBox(height: 12),
                ],
                if (devices.isEmpty)
                  const EmptyState(
                    icon: Icons.search_off,
                    title: 'No matching devices',
                    message: 'Try another search or project.',
                  )
                else
                  Group(children: devices.map(_row).toList()),
              ],
            ),
          );
        },
      ),
      floatingActionButton: FloatingActionButton(
        tooltip: 'Add device',
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const AddDeviceScreen())),
        child: const Icon(Icons.add),
      ),
    );
  }

  /// Sort menu plus one chip per project (only when there are 2+ projects)
  Widget _filters(DeviceProvider provider) {
    final projects = provider.projects;
    const sortLabels = {_Sort.name: 'Name', _Sort.status: 'Online first', _Sort.lastSeen: 'Last seen'};

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: [
          PopupMenuButton<_Sort>(
            initialValue: _sort,
            onSelected: (s) => setState(() => _sort = s),
            itemBuilder: (_) =>
                _Sort.values.map((s) => PopupMenuItem(value: s, child: Text(sortLabels[s]!))).toList(),
            child: Chip(
              avatar: const Icon(Icons.swap_vert, size: 16),
              label: Text('Sort: ${sortLabels[_sort]}'),
            ),
          ),
          if (projects.length >= 2) ...[
            const SizedBox(width: 8),
            ChoiceChip(
              label: const Text('All projects'),
              selected: provider.selectedProjectId == null,
              onSelected: (_) => provider.clearProjectFilter(),
            ),
            ...projects.entries.map((e) => Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: provider.selectedProjectId == e.key,
                    onSelected: (_) => provider.setProjectFilter(e.key),
                  ),
                )),
          ],
        ],
      ),
    );
  }

  Widget _row(Device device) {
    final subtitle = [
      if (device.isShared) 'Shared',
      if (device.projectName != null) device.projectName!,
      device.isOnline ? 'Online' : 'Last seen ${device.lastSeenText.toLowerCase()}',
    ].join(' · ');

    return ListTile(
      contentPadding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
      leading: StatusDot(deviceStatusColor(device), size: 10),
      minLeadingWidth: 10,
      title: Text(device.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w500)),
      subtitle: Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: IconButton(
        icon: const Icon(Icons.more_horiz),
        tooltip: 'Device settings',
        onPressed: () => _openSettings(device),
      ),
      onTap: () => _openDevice(device),
      onLongPress: () => _openSettings(device),
    );
  }
}
