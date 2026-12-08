import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/config/build_config.dart';
import 'package:iot_water_tank/models/device_section.dart';
import 'package:iot_water_tank/services/app_code_service.dart';
import 'package:iot_water_tank/theme/app_themes.dart';
import 'package:iot_water_tank/utils/api_exception.dart';
import 'package:iot_water_tank/widgets/round_tank.dart';
import 'package:iot_water_tank/widgets/section_view.dart';
import 'section_view_test.dart' show FakeSource;
import 'sections_model_test.dart' show sampleDevice;

class FailingSource extends FakeSource {
  @override
  Future<Map<String, dynamic>> save(String section, Map<String, dynamic> values) async =>
      throw ApiException(message: 'offline');
}

DeviceWidgetConfig tank({String level = 'tank.level', String? sw = 'tank.pumpSwitch'}) => DeviceWidgetConfig.fromJson({
      'type': 'roundtank',
      'level': level,
      'switch': sw,
      'lower': null,
      'upper': 'tank.upper',
      'lowerValue': 30,
    })!;

void main() {
  late FakeSource source;
  late SectionSet set;

  setUp(() {
    source = FakeSource();
    set = AppCodeDevice.fromJson(sampleDevice()).sections;
  });

  void phone(WidgetTester tester) {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(tester.view.reset);
  }

  // Reduce motion on, so pumpAndSettle can settle
  Widget app({bool canEdit = true, List<DeviceWidgetConfig>? widgets, FakeSource? using}) => MaterialApp(
        builder: (c, child) => MediaQuery(data: MediaQuery.of(c).copyWith(disableAnimations: true), child: child!),
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: SectionTabs(
              set: set,
              source: using ?? source,
              canEdit: canEdit,
              onRefresh: () async {},
              onChanged: (s) => setState(() => set = s),
              deviceWidgets: widgets ?? [tank()],
            ),
          ),
        ),
      );

  testWidgets('shows level, unit percent hidden, pill; tap switches the pump', (tester) async {
    phone(tester);
    await tester.pumpWidget(app());
    expect(find.byType(RoundTank), findsOneWidget);
    expect(find.text('OFF'), findsOneWidget);
    expect(find.text('LEVEL'), findsOneWidget);
    expect(find.bySemanticsLabel('Level 42.5 %, Pump off, Tap to turn the pump on.'), findsOneWidget);
    await tester.tap(find.byType(RoundTank));
    await tester.pumpAndSettle();
    expect(source.saved.single, {'section': 'tank', 'pumpSwitch': true});
    expect(find.text('ON'), findsOneWidget);
  });

  testWidgets('failure: reverts and says so', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(using: FailingSource()));
    await tester.tap(find.byType(RoundTank));
    await tester.pumpAndSettle();
    expect(find.text("Couldn't switch the pump. Try again."), findsOneWidget);
    expect(find.text('OFF'), findsOneWidget);
  });

  testWidgets('view only and device-set pump: not tappable, with a note', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(canEdit: false));
    expect(find.text('View only'), findsOneWidget);
    await tester.tap(find.byType(RoundTank));
    await tester.pumpAndSettle();
    expect(source.saved, isEmpty);

    await tester.pumpWidget(app(widgets: [tank(sw: 'tank.pump')]));
    await tester.pumpAndSettle();
    expect(find.text('The pump is set by the device'), findsOneWidget);
    expect(find.text('ON'), findsOneWidget); // the device's pump is running
  });

  testWidgets('unknown fields are skipped; no switch means no pill', (tester) async {
    phone(tester);
    await tester.pumpWidget(app(widgets: [tank(level: 'tank.nope'), tank(sw: null)]));
    expect(find.byType(RoundTank), findsOneWidget);
    expect(find.text('ON'), findsNothing);
    expect(find.text('OFF'), findsNothing);
  });

  testWidgets('wave animates when motion is allowed', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: RoundTank(level: 50, valueText: '50 %', unit: '%', lower: 20, upper: 80, label: 'Level')),
    ));
    await tester.pump(const Duration(seconds: 1));
    expect(tester.hasRunningAnimations, isTrue);
  });

  group('colour', () {
    RoundTank t({num? level, bool? on}) =>
        RoundTank(level: level, valueText: '', lower: 20, upper: 80, pumpOn: on, label: 'L');
    testWidgets('state colours', (tester) async {
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      final ctx = tester.element(find.byType(SizedBox));
      expect(t(level: 50, on: true).stateColor(ctx), AppThemes.good);
      expect(t(level: 10).stateColor(ctx), RoundTank.defaultLow);
      expect(t(level: 90).stateColor(ctx), RoundTank.defaultHigh);
      expect(t().stateColor(ctx), AppThemes.idle);
      // Halfway goes through yellow/green hues, not a muddy RGB mix
      final mid = HSLColor.fromColor(t(level: 50).stateColor(ctx)).hue;
      expect(mid, inInclusiveRange(60, 140));
    });
  });

  test('config: unknown types and missing level skipped', () {
    final c = BuildConfig.fromJson({
      'home': {
        'deviceWidgets': [
          {'type': 'gauge', 'level': 'a.b'},
          {'type': 'roundtank'},
          {'type': 'roundtank', 'level': 'tank.level', 'switch': 'tank.pumpSwitch', 'onColor': '#00ff00', 'lowerValue': 10},
        ],
      },
    });
    expect(c.deviceWidgets, hasLength(1));
    final w = c.deviceWidgets.single;
    expect([w.level, w.switchField, w.lowerValue], ['tank.level', 'tank.pumpSwitch', 10]);
    expect(w.onColor, const Color(0xFF00FF00));
    expect(const BuildConfig().deviceWidgets, isEmpty);
  });
}
