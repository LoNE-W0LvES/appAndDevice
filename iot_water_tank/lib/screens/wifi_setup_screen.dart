import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../models/wifi_network.dart';
import '../providers/wifi_setup_provider.dart';
import '../services/local_access_service.dart';
import '../theme/app_themes.dart';
import '../widgets/ui.dart';

/// Connect a device to WiFi through its setup hotspot.
/// Only the WiFi name and password are sent to the device.
class WiFiSetupScreen extends StatefulWidget {
  final String deviceId;
  final String deviceName;

  const WiFiSetupScreen({super.key, required this.deviceId, required this.deviceName});

  @override
  State<WiFiSetupScreen> createState() => _WiFiSetupScreenState();
}

class _WiFiSetupScreenState extends State<WiFiSetupScreen> {
  final _ssid = TextEditingController();
  final _password = TextEditingController();
  String? _hotspotPassword;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      context.read<WiFiSetupProvider>().reset();
      _checkConnection();
      _loadHotspotPassword();
    });
  }

  @override
  void dispose() {
    _ssid.dispose();
    _password.dispose();
    super.dispose();
  }

  /// The device's setup-hotspot password, if the app got it from the server
  Future<void> _loadHotspotPassword() async {
    await LocalAccessService().fetchFromServer(widget.deviceId);
    final pass = await LocalAccessService().getApPassword(widget.deviceId);
    if (mounted && pass != null) setState(() => _hotspotPassword = pass);
  }

  Future<void> _checkConnection() => context.read<WiFiSetupProvider>().checkDeviceConnection(widget.deviceId);

  Future<void> _scan() async {
    final provider = context.read<WiFiSetupProvider>();
    final ok = await provider.scanWiFiNetworks();
    if (ok && mounted) toast(context, 'Found ${provider.availableNetworks.length} networks');
  }

  Future<void> _save() async {
    final provider = context.read<WiFiSetupProvider>();
    provider.setSelectedSSID(_ssid.text);
    provider.setPassword(_password.text);
    final ok = await provider.saveWiFiCredentials();
    if (ok && mounted) _password.clear();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('WiFi setup')),
      body: Consumer<WiFiSetupProvider>(
        builder: (context, provider, _) {
          switch (provider.currentStep) {
            case WiFiSetupStep.connectionCheck:
              return _connect(provider);
            case WiFiSetupStep.wifiConfiguration:
              return _configure(provider);
            case WiFiSetupStep.saving:
              return const Loading(message: 'Saving. The device is joining your WiFi…');
            default:
              return EmptyState(
                icon: Icons.check_circle_outline,
                title: 'WiFi saved',
                message: '${widget.deviceName} is restarting and joining your network.',
                action: FilledButton(onPressed: () => Navigator.pop(context), child: const Text('Done')),
              );
          }
        },
      ),
    );
  }

  /// Step 1: reach the device on its hotspot
  Widget _connect(WiFiSetupProvider provider) {
    if (provider.isLoading) return const Loading(message: 'Looking for the device…');

    final steps = [
      'Start the setup hotspot. A device without WiFi starts it by itself. Otherwise hold OK for 3 s '
          'on the Network screen (full board), or hold the pump button for 5 s (basic board).',
      'In your phone WiFi settings, join the device hotspot (named like "watertank-…").',
      _hotspotPassword != null
          ? 'Hotspot password: $_hotspotPassword'
          : 'Hotspot password: on the device screen (Network page), on the QR sticker '
              '("WiFi setup password"), or on the device page of the IoT Hub website.',
      'Come back here and tap "Try again".',
    ];

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Text(widget.deviceName, style: Theme.of(context).textTheme.bodySmall),
        if (provider.error != null) ...[
          const SizedBox(height: 12),
          Notice(provider.error!, tone: NoticeTone.error),
        ],
        Group(
          title: 'Connect to the device',
          children: [
            for (var i = 0; i < steps.length; i++)
              ListTile(
                leading: CircleAvatar(
                  radius: 12,
                  backgroundColor: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                  child: Text('${i + 1}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.primary)),
                ),
                minLeadingWidth: 24,
                title: i == 2 && _hotspotPassword != null
                    ? SelectableText(steps[i], style: const TextStyle(fontSize: 14))
                    : Text(steps[i], style: const TextStyle(fontSize: 14)),
              ),
          ],
        ),
        const SizedBox(height: 24),
        FilledButton(onPressed: _checkConnection, child: const Text('Try again')),
      ],
    );
  }

  /// Step 2: choose the network and send it
  Widget _configure(WiFiSetupProvider provider) {
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
      children: [
        Text('Connected to ${widget.deviceName}', style: Theme.of(context).textTheme.bodySmall),
        if (provider.notice != null) ...[
          const SizedBox(height: 12),
          Notice(provider.notice!, tone: NoticeTone.warn),
        ],
        const SizedBox(height: 16),
        TextField(
          controller: _ssid,
          decoration: const InputDecoration(labelText: 'WiFi name'),
          onChanged: provider.setSelectedSSID,
        ),
        const SizedBox(height: 12),
        PasswordField(
          controller: _password,
          label: 'WiFi password',
          onChanged: provider.setPassword,
          onSubmitted: (_) => _save(),
          textInputAction: TextInputAction.done,
        ),
        const SizedBox(height: 8),
        Text('Only the WiFi name and password are sent to the device.', style: Theme.of(context).textTheme.bodySmall),
        if (provider.error != null) ...[
          const SizedBox(height: 12),
          Notice(provider.error!, tone: NoticeTone.error),
        ],
        const SizedBox(height: 20),
        FilledButton(
          onPressed: provider.isLoading ? null : _save,
          child: provider.isLoading ? const Spinner() : const Text('Save and connect'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: provider.isScanning ? null : _scan,
          icon: provider.isScanning ? const Spinner(size: 16) : const Icon(Icons.wifi_find, size: 18),
          label: Text(provider.isScanning ? 'Scanning…' : 'Scan for networks'),
        ),
        if (provider.availableNetworks.isNotEmpty)
          Group(
            title: '${provider.availableNetworks.length} networks found',
            children: provider.availableNetworks.map((n) => _network(provider, n)).toList(),
          ),
      ],
    );
  }

  Widget _network(WiFiSetupProvider provider, WiFiNetwork network) {
    final selected = _ssid.text == network.ssid;
    final icon = switch (network.bars) {
      >= 4 => Icons.signal_wifi_4_bar,
      3 => Icons.network_wifi_3_bar,
      2 => Icons.network_wifi_2_bar,
      _ => Icons.network_wifi_1_bar,
    };
    return ListTile(
      leading: Icon(icon, color: selected ? Theme.of(context).colorScheme.primary : null),
      title: Text(network.ssid, style: TextStyle(fontWeight: selected ? FontWeight.w600 : null)),
      subtitle: Text('${network.isSecured ? network.auth : 'Open'} · ${network.signalQuality}'),
      trailing: selected
          ? Icon(Icons.check, color: Theme.of(context).colorScheme.primary)
          : (network.isSecured ? const Icon(Icons.lock_outline, size: 16, color: AppThemes.idle) : null),
      onTap: () => setState(() {
        _ssid.text = network.ssid;
        provider.setSelectedSSID(network.ssid);
      }),
    );
  }
}
