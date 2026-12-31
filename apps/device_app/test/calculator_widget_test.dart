import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:device_app/features/calculator/calculator_screen.dart';

void main() {
  testWidgets('calculator adds two numbers through the UI', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AegisTheme.light(),
        home: const Scaffold(body: CalculatorScreen()),
      ),
    );

    await tester.tap(find.text('7'));
    await tester.pump();
    await tester.tap(find.text('+'));
    await tester.pump();
    await tester.tap(find.text('8'));
    await tester.pump();
    await tester.tap(find.text('='));
    await tester.pump();

    expect(find.text('15'), findsOneWidget);
  });

  testWidgets('clear resets the display', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AegisTheme.light(),
        home: const Scaffold(body: CalculatorScreen()),
      ),
    );

    String display() => tester
        .widget<Text>(find.byKey(const Key('calculator-display')))
        .data!;

    await tester.tap(find.text('9').last);
    await tester.pump();
    expect(display(), '9');

    await tester.tap(find.text('AC'));
    await tester.pump();
    expect(display(), '0');
  });
}
