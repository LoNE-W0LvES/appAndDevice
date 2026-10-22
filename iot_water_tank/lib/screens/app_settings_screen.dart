import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_config.dart';
import '../providers/auth_provider.dart';
import '../providers/device_provider.dart';
import '../providers/theme_provider.dart' as app_theme;
import '../services/offline_mode_service.dart';
import '../widgets/ui.dart';
import 'login_screen.dart';
import 'qr_scan_screen.dart';

/// App-wide settings: theme, scanned QR devices, sign out / leave offline mode.
class AppSettingsScreen extends StatelessWidget {
  final bool offlineMode;

  const AppSettingsScreen({super.key, required this.offlineMode});

  Future<void> _signOut(BuildContext context) async {
    final ok = await confirm(
      context,
      title: offlineMode ? 'Leave offline mode?' : 'Sign out?',
      message: offlineMode ? 'You will go back to the sign-in screen.' : 'You can sign in again any time.',
      action: offlineMode ? 'Leave' : 'Sign out',
    );
    if (!ok || !context.mounted) return;

    if (offlineMode) {
      final service = OfflineModeService();
      await service.initialize();
      await service.disableOfflineMode();
      if (context.mounted) {
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(builder: (_) => const LoginScreen()),
          (route) => false,
        );
      }
    } else {
      context.read<DeviceProvider>().clear();
      final auth = context.read<AuthProvider>();
      Navigator.of(context).popUntil((route) => route.isFirst);
      await auth.signOut();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = context.watch<app_theme.ThemeProvider>();

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 32),
        children: [
          const SectionLabel('Appearance'),
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<app_theme.ThemeMode>(
              segments: const [
                ButtonSegment(value: app_theme.ThemeMode.system, label: Text('System')),
                ButtonSegment(value: app_theme.ThemeMode.light, label: Text('Light')),
                ButtonSegment(value: app_theme.ThemeMode.dark, label: Text('Dark')),
              ],
              selected: {theme.themeMode},
              showSelectedIcon: false,
              onSelectionChanged: (s) => theme.setThemeMode(s.first),
            ),
          ),
          Group(
            title: 'Devices without an account',
            children: [
              ListTile(
                leading: const Icon(Icons.qr_code_scanner),
                title: const Text('Scan a device QR code'),
                subtitle: const Text('Also lists the codes you scanned before'),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const QrScanScreen())),
              ),
            ],
          ),
          Group(
            title: 'Account',
            children: [
              ListTile(
                leading: Icon(offlineMode ? Icons.wifi_off : Icons.logout),
                title: Text(offlineMode ? 'Leave offline mode' : 'Sign out'),
                onTap: () => _signOut(context),
              ),
            ],
          ),
          const SizedBox(height: 24),
          Center(
            child: Text(
              '${AppConfig.appName} · version ${AppConfig.appVersion}',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
        ],
      ),
    );
  }
}
