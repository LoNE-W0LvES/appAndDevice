import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/config/build_config.dart';
import 'package:iot_water_tank/services/update_service.dart';
import 'package:iot_water_tank/widgets/update_gate.dart';

Map<String, dynamic> sample() => {
      'format': 'iot-hub-app',
      'version': 1,
      'app': {'name': 'Tank Monitor', 'packageId': 'com.acme.tank', 'versionName': '1.0.3', 'versionCode': 4},
      'server': {'baseUrl': 'https://hub.example.com/', 'projectId': 'p1', 'projectCode': 'wt002'},
      'signIn': {'account': true, 'qr': false, 'signUp': false},
      'theme': {'mode': 'light', 'primary': '#0ea5e9', 'accent': '#f97316', 'logo': 'assets/iot_app/logo.png'},
      'home': {
        'homeId': 'settings',
        'menu': [
          {'id': 'devices', 'type': 'devices', 'label': 'Devices', 'icon': 'devices'},
          {'id': 'alarms', 'type': 'alarms', 'label': 'Alarms', 'icon': 'alarm'},
          {'id': 'hidden', 'type': 'settings', 'label': 'Hidden', 'icon': 'settings', 'visible': false},
          {'id': 'settings', 'type': 'settings', 'label': 'Settings', 'icon': 'no_such_icon'},
          {'id': 'd1', 'type': 'dashboard', 'label': 'Overview', 'icon': 'dashboard', 'dashboardId': 'x'},
          {'id': 'l1', 'type': 'link', 'label': 'Help', 'icon': 'help', 'url': 'https://example.com/help'},
          {'id': 'bad', 'type': 'link', 'label': 'No url'},
        ],
      },
      'polling': {'deviceSec': 10, 'listSec': 0, 'qrSec': 'x'},
      'updates': {'checkUrl': 'https://hub.example.com/api/mobile/app/com.acme.tank/version'},
      'unknownKey': {'ignored': true},
    };

void main() {
  test('missing or broken config: today\'s app', () {
    for (final c in [BuildConfig.fromJson(null), BuildConfig.fromJson('x'), BuildConfig.fromJson(<String, dynamic>{})]) {
      expect(c.name, 'IoT Hub');
      expect(c.baseUrl, 'https://iot-hub.mooo.com');
      expect(c.accountSignIn && c.qrSignIn && c.signUp, isTrue);
      expect(c.themeMode, ThemeMode.dark);
      expect(c.shownMenu.map((m) => m.type), ['devices']);
      expect([c.deviceSec, c.listSec, c.qrSec], [4, 60, 5]);
      expect(c.projectId, isNull);
      expect(c.updateCheckUrl, isNull);
    }
  });

  test('full config', () {
    final c = BuildConfig.fromJson(sample());
    expect(c.name, 'Tank Monitor');
    expect(c.versionCode, 4);
    expect(c.versionName, '1.0.3');
    expect(c.baseUrl, 'https://hub.example.com'); // trailing slash dropped
    expect([c.projectId, c.projectCode], ['p1', 'wt002']);
    expect([c.accountSignIn, c.qrSignIn, c.signUp], [true, false, false]);
    expect(c.themeMode, ThemeMode.light);
    expect(c.primary, const Color(0xFF0EA5E9));
    expect(c.accent, const Color(0xFFF97316));
    // Hidden and unknown types skipped, order kept; homeId picks the first page
    expect(c.shownMenu.map((m) => m.id), ['devices', 'settings', 'l1']);
    expect(c.homeIndex, 1);
    expect(c.shownMenu[1].iconData, Icons.settings_outlined); // unknown icon -> type's icon
    expect([c.deviceSec, c.listSec, c.qrSec], [10, 60, 5]); // bad values -> defaults
    expect(c.updateCheckUrl, endsWith('/version'));
  });

  test('sign-in: at least one way in; no sign-up without accounts; http refused', () {
    final c = BuildConfig.fromJson({
      'signIn': {'account': false, 'qr': false, 'signUp': true},
      'server': {'baseUrl': 'http://insecure.example.com'},
      'theme': {'primary': 'blue'},
      'home': {'homeId': 'l1', 'menu': [
        {'id': 'l1', 'type': 'link', 'url': 'https://x.example'},
        {'id': 'a', 'type': 'alarms'},
      ]},
    });
    expect(c.qrSignIn, isTrue);
    expect(c.signUp, isFalse);
    expect(c.baseUrl, 'https://iot-hub.mooo.com');
    expect(c.primary, isNull);
    expect(c.shownMenu.map((m) => m.type), ['link']);
    expect(c.homeIndex, 0);
    // Nothing usable at all -> the device list
    expect(BuildConfig.fromJson({'home': {'menu': [{'type': 'alarms'}]}}).shownMenu.single.type, 'devices');
  });

  group('update check', () {
    const info = UpdateInfo(latestVersionCode: 6, latestVersionName: '1.0.5', minVersionCode: 4, downloadUrl: 'https://x');
    test('required vs newer', () {
      expect(info.requiredFor(3), isTrue);
      expect(info.requiredFor(4), isFalse);
      expect(info.newerThan(4), isTrue);
      expect(info.newerThan(6), isFalse);
    });

    Widget gate(UpdateInfo? i) => MaterialApp(
          home: UpdateGate(check: () async => i, child: const Scaffold(body: Text('app'))),
        );

    testWidgets('below the minimum: blocking page', (tester) async {
      BuildConfig.current = BuildConfig.fromJson({'app': {'versionCode': 3}});
      await tester.pumpWidget(gate(info));
      await tester.pumpAndSettle();
      expect(find.text('Update required'), findsOneWidget);
      expect(find.text('app'), findsNothing);
    });

    testWidgets('newer build: banner that can be dismissed', (tester) async {
      BuildConfig.current = BuildConfig.fromJson({'app': {'versionCode': 5}});
      await tester.pumpWidget(gate(info));
      await tester.pumpAndSettle();
      expect(find.text('Version 1.0.5 is available.'), findsOneWidget);
      expect(find.text('app'), findsOneWidget);
      await tester.tap(find.byTooltip('Not now'));
      await tester.pump();
      expect(find.text('Version 1.0.5 is available.'), findsNothing);
    });

    testWidgets('offline (no answer): just the app', (tester) async {
      await tester.pumpWidget(gate(null));
      await tester.pumpAndSettle();
      expect(find.text('app'), findsOneWidget);
    });

    tearDown(() => BuildConfig.current = const BuildConfig());
  });
}
