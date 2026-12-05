import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:iot_water_tank/main.dart';

void main() {
  testWidgets('Splash starts with or without a splash image', (WidgetTester tester) async {
    await tester.pumpWidget(const SplashApp());
    await tester.pumpAndSettle();
    expect(find.byType(Scaffold), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
