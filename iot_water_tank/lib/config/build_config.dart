import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show rootBundle;

/// Per-app settings baked in at build time (website "Mobile app" tab).
///
/// The website writes assets/iot_app/config.json before building the APK
/// ("format": "iot-hub-app", "version": 1). Missing file, keys or bad
/// values fall back to the defaults below, so dev builds keep working.
/// Unknown keys are ignored.
class BuildConfig {
  static const String assetPath = 'assets/iot_app/config.json';
  static const String splashPath = 'assets/iot_app/splash.png';

  // Defaults (today's hard-coded app)
  static const String defaultName = 'IoT Hub';
  static const String defaultBaseUrl = 'https://iot-hub.mooo.com';

  final String name;
  final String? packageId;
  final String versionName;
  final int versionCode;

  final String baseUrl;
  final String? projectId; // only this project's devices
  final String? projectCode; // QR codes of other projects are refused

  final bool accountSignIn;
  final bool qrSignIn;
  final bool signUp;

  final ThemeMode themeMode; // default; users can still change it
  final Color? primary;
  final Color? accent;
  final String? logo; // asset path

  final List<MenuItemConfig> menu;
  final String? homeId; // menu item shown first (default: first shown)
  final List<DeviceWidgetConfig> deviceWidgets; // top of the device page

  final int deviceSec;
  final int listSec;
  final int qrSec;

  final String? updateCheckUrl;

  const BuildConfig({
    this.name = defaultName,
    this.packageId,
    this.versionName = '1.0.0',
    this.versionCode = 1,
    this.baseUrl = defaultBaseUrl,
    this.projectId,
    this.projectCode,
    this.accountSignIn = true,
    this.qrSignIn = true,
    this.signUp = true,
    this.themeMode = ThemeMode.dark,
    this.primary,
    this.accent,
    this.logo,
    this.menu = const [MenuItemConfig(id: 'devices', type: 'devices', label: 'Devices', icon: 'devices')],
    this.homeId,
    this.deviceWidgets = const [],
    this.deviceSec = 4,
    this.listSec = 60,
    this.qrSec = 5,
    this.updateCheckUrl,
  });

  /// The config in use (defaults until [load] runs)
  static BuildConfig current = const BuildConfig();

  /// Read the bundled config. Never throws.
  static Future<BuildConfig> load() async {
    try {
      final text = await rootBundle.loadString(assetPath);
      current = BuildConfig.fromJson(jsonDecode(text));
    } catch (_) {
      current = const BuildConfig();
    }
    return current;
  }

  factory BuildConfig.fromJson(dynamic json) {
    const d = BuildConfig();
    if (json is! Map) return d;
    Map m(dynamic v) => v is Map ? v : const {};
    String? str(dynamic v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    int pos(dynamic v, int fallback, {int max = 3600}) =>
        v is num && v >= 1 && v <= max ? v.toInt() : fallback;
    bool flag(dynamic v, bool fallback) => v is bool ? v : fallback;

    final app = m(json['app']);
    final server = m(json['server']);
    final signIn = m(json['signIn']);
    final theme = m(json['theme']);
    final home = m(json['home']);
    final polling = m(json['polling']);
    final updates = m(json['updates']);

    final baseUrl = str(server['baseUrl']);
    var account = flag(signIn['account'], d.accountSignIn);
    var qr = flag(signIn['qr'], d.qrSignIn);
    if (!account && !qr) qr = true; // keep the app usable

    final menu = home['menu'] is List
        ? (home['menu'] as List).map(MenuItemConfig.fromJson).whereType<MenuItemConfig>().toList()
        : d.menu;

    return BuildConfig(
      name: str(app['name']) ?? d.name,
      packageId: str(app['packageId']),
      versionName: str(app['versionName']) ?? d.versionName,
      versionCode: pos(app['versionCode'], d.versionCode, max: 2100000000),
      baseUrl: baseUrl != null && baseUrl.startsWith('https://') ? baseUrl.replaceAll(RegExp(r'/+$'), '') : d.baseUrl,
      projectId: str(server['projectId']),
      projectCode: str(server['projectCode']),
      accountSignIn: account,
      qrSignIn: qr,
      signUp: account && flag(signIn['signUp'], d.signUp),
      themeMode: switch (theme['mode']) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        'system' => ThemeMode.system,
        _ => d.themeMode,
      },
      primary: parseColor(theme['primary']),
      accent: parseColor(theme['accent']),
      logo: str(theme['logo']),
      menu: menu.isEmpty ? d.menu : menu,
      homeId: str(home['homeId']),
      deviceWidgets: home['deviceWidgets'] is List
          ? (home['deviceWidgets'] as List).map(DeviceWidgetConfig.fromJson).whereType<DeviceWidgetConfig>().toList()
          : const [],
      deviceSec: pos(polling['deviceSec'], d.deviceSec, max: 600),
      listSec: pos(polling['listSec'], d.listSec, max: 3600),
      qrSec: pos(polling['qrSec'], d.qrSec, max: 600),
      updateCheckUrl: str(updates['checkUrl']),
    );
  }

  /// Menu entries this app can show, in order (hidden and unknown skipped).
  /// Never empty: falls back to the device list.
  List<MenuItemConfig> get shownMenu {
    final list = menu.where((i) => i.visible && i.supported).toList();
    return list.isEmpty ? const BuildConfig().menu : list;
  }

  /// Index in [shownMenu] of the first page (homeId, else 0; links never)
  int get homeIndex {
    final list = shownMenu;
    final i = list.indexWhere((m) => m.id == homeId && m.type != 'link');
    if (i >= 0) return i;
    final firstPage = list.indexWhere((m) => m.type != 'link');
    return firstPage < 0 ? 0 : firstPage;
  }

  /// "#rrggbb" -> Color, else null
  static Color? parseColor(dynamic v) {
    if (v is! String) return null;
    final m = RegExp(r'^#([0-9a-fA-F]{6})$').firstMatch(v.trim());
    return m == null ? null : Color(0xFF000000 | int.parse(m.group(1)!, radix: 16));
  }
}

/// A widget drawn above a device's section tabs (home.deviceWidgets).
/// Only "roundtank" so far. Fields are "section.field" references.
class DeviceWidgetConfig {
  final String type;
  final String level;
  final String? switchField;
  final String? lower;
  final String? upper;
  final num? lowerValue;
  final num? upperValue;
  final Color? onColor;
  final Color? lowColor;
  final Color? highColor;

  const DeviceWidgetConfig({
    required this.type,
    required this.level,
    this.switchField,
    this.lower,
    this.upper,
    this.lowerValue,
    this.upperValue,
    this.onColor,
    this.lowColor,
    this.highColor,
  });

  static const supportedTypes = {'roundtank'};

  /// Null for unknown types or a missing level field
  static DeviceWidgetConfig? fromJson(dynamic json) {
    if (json is! Map || !supportedTypes.contains(json['type'])) return null;
    String? ref(dynamic v) => v is String && v.trim().isNotEmpty ? v.trim() : null;
    final level = ref(json['level']);
    if (level == null) return null;
    return DeviceWidgetConfig(
      type: json['type'] as String,
      level: level,
      switchField: ref(json['switch']),
      lower: ref(json['lower']),
      upper: ref(json['upper']),
      lowerValue: json['lowerValue'] is num ? json['lowerValue'] as num : null,
      upperValue: json['upperValue'] is num ? json['upperValue'] as num : null,
      onColor: BuildConfig.parseColor(json['onColor']),
      lowColor: BuildConfig.parseColor(json['lowColor']),
      highColor: BuildConfig.parseColor(json['highColor']),
    );
  }
}

/// One home menu entry
class MenuItemConfig {
  final String id;
  final String type; // devices | settings | link (alarms, notifications, dashboard: skipped for now)
  final String label;
  final String icon; // Material icon name, snake_case
  final String? url; // link
  final String? dashboardId;
  final bool visible;

  const MenuItemConfig({
    required this.id,
    required this.type,
    required this.label,
    required this.icon,
    this.url,
    this.dashboardId,
    this.visible = true,
  });

  static const supportedTypes = {'devices', 'settings', 'link'};

  bool get supported =>
      supportedTypes.contains(type) && (type != 'link' || (url != null && Uri.tryParse(url!)?.hasScheme == true));

  static MenuItemConfig? fromJson(dynamic json) {
    if (json is! Map || json['type'] is! String) return null;
    final type = json['type'] as String;
    String s(dynamic v, String fallback) => v is String && v.isNotEmpty ? v : fallback;
    return MenuItemConfig(
      id: s(json['id'], type),
      type: type,
      label: s(json['label'], type[0].toUpperCase() + type.substring(1)),
      icon: s(json['icon'], ''),
      url: json['url'] is String ? json['url'] as String : null,
      dashboardId: json['dashboardId'] is String ? json['dashboardId'] as String : null,
      visible: json['visible'] != false,
    );
  }

  IconData get iconData => menuIcons[icon] ?? menuIcons[type] ?? Icons.circle_outlined;
}

/// Material icon names the config may use (snake_case). Unknown names get
/// the type's icon, else a plain circle.
const Map<String, IconData> menuIcons = {
  'devices': Icons.devices_outlined,
  'devices_other': Icons.devices_other_outlined,
  'settings': Icons.settings_outlined,
  'tune': Icons.tune,
  'alarm': Icons.alarm,
  'bell': Icons.notifications_outlined,
  'notifications': Icons.notifications_outlined,
  'dashboard': Icons.dashboard_outlined,
  'home': Icons.home_outlined,
  'help': Icons.help_outline,
  'info': Icons.info_outline,
  'link': Icons.link,
  'open_in_new': Icons.open_in_new,
  'language': Icons.language,
  'water_drop': Icons.water_drop_outlined,
  'sensors': Icons.sensors,
  'bolt': Icons.bolt,
  'thermostat': Icons.thermostat,
  'show_chart': Icons.show_chart,
  'bar_chart': Icons.bar_chart,
  'map': Icons.map_outlined,
  'person': Icons.person_outline,
  'group': Icons.group_outlined,
  'support': Icons.support_agent,
  'mail': Icons.mail_outline,
  'phone': Icons.phone_outlined,
  'shopping_cart': Icons.shopping_cart_outlined,
  'star': Icons.star_outline,
  'list': Icons.list,
  'history': Icons.history,
  'qr_code': Icons.qr_code_2,
  'wifi': Icons.wifi,
};
