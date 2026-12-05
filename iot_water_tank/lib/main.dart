import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'providers/auth_provider.dart';
import 'providers/device_provider.dart';
import 'providers/offline_provider.dart';
import 'providers/theme_provider.dart' as app_theme;
import 'providers/wifi_setup_provider.dart';
import 'providers/timestamp_provider.dart';
import 'providers/mdns_provider.dart';
import 'screens/login_screen.dart';
import 'screens/home_shell.dart';
import 'config/app_config.dart';
import 'config/build_config.dart';
import 'widgets/update_gate.dart';
import 'theme/app_themes.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // This app build's name, server, colours and menu (before anything reads them)
  await BuildConfig.load();
  runApp(const SplashApp());

  // Initialize providers
  final authProvider = AuthProvider();
  final deviceProvider = DeviceProvider();
  final offlineProvider = OfflineProvider();
  final themeProvider = app_theme.ThemeProvider();
  final wifiSetupProvider = WiFiSetupProvider();
  final timestampProvider = TimestampProvider();
  final mdnsProvider = MdnsProvider();

  await authProvider.initialize();
  await deviceProvider.initialize();
  await offlineProvider.initialize();
  await themeProvider.initialize();

  // Find devices on the local network in the background.
  // The device list screen runs it again once the user's devices are known.
  mdnsProvider.discoverDevices();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider.value(value: authProvider),
        ChangeNotifierProvider.value(value: deviceProvider),
        ChangeNotifierProvider.value(value: offlineProvider),
        ChangeNotifierProvider.value(value: themeProvider),
        ChangeNotifierProvider.value(value: wifiSetupProvider),
        ChangeNotifierProvider.value(value: timestampProvider),
        ChangeNotifierProvider.value(value: mdnsProvider),
      ],
      child: const MyApp(),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<app_theme.ThemeProvider>(
      builder: (context, themeProvider, child) {
        // Update system brightness if using system theme
        themeProvider.updateSystemBrightness(
          MediaQuery.of(context).platformBrightness,
        );

        return MaterialApp(
          title: AppConfig.appName,
          debugShowCheckedModeBanner: false,
          theme: AppThemes.lightTheme,
          darkTheme: AppThemes.darkTheme,
          themeMode: _getThemeMode(themeProvider.themeMode),
          builder: (context, child) => UpdateGate(child: child!),
          home: const AuthWrapper(),
        );
      },
    );
  }

  /// Convert app ThemeMode to Flutter ThemeMode
  ThemeMode _getThemeMode(app_theme.ThemeMode mode) {
    switch (mode) {
      case app_theme.ThemeMode.light:
        return ThemeMode.light;
      case app_theme.ThemeMode.dark:
        return ThemeMode.dark;
      case app_theme.ThemeMode.system:
        return ThemeMode.system;
    }
  }
}

/// Root screen: sign-in, or the device list when signed in or offline.
/// Screens change the auth state; they never replace this root themselves.
class AuthWrapper extends StatefulWidget {
  const AuthWrapper({super.key});

  @override
  State<AuthWrapper> createState() => _AuthWrapperState();
}

class _AuthWrapperState extends State<AuthWrapper> {
  bool? _wasHome;

  @override
  Widget build(BuildContext context) {
    return Consumer<AuthProvider>(
      builder: (context, authProvider, child) {
        final home = authProvider.isAuthenticated || authProvider.offlineMode;
        // Signed out (or session expired) while deeper in the app:
        // close the screens on top so the sign-in screen is visible.
        if (_wasHome == true && !home) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) Navigator.of(context).popUntil((route) => route.isFirst);
          });
        }
        _wasHome = home;
        return home ? const HomeShell() : const LoginScreen();
      },
    );
  }
}

/// Shown while the app starts: the build's splash image (if any), centred
/// on the theme background
class SplashApp extends StatelessWidget {
  const SplashApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: AppThemes.lightTheme,
      darkTheme: AppThemes.darkTheme,
      themeMode: BuildConfig.current.themeMode,
      home: Scaffold(
        body: Center(
          child: Image.asset(
            BuildConfig.splashPath,
            width: 192,
            height: 192,
            fit: BoxFit.contain,
            errorBuilder: (_, __, ___) => const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}
