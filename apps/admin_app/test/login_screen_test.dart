import 'package:aegis_design_system/aegis_design_system.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:admin_app/app.dart';
import 'package:admin_app/features/auth/login_screen.dart';
import 'package:admin_app/theme/admin_palette.dart';
import 'package:admin_app/widgets/decorative_terminal.dart';

void main() {
  testWidgets('login screen explains how to configure the backend', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: AegisTheme.light(),
          home: const LoginScreen(),
        ),
      ),
    );

    await tester.pumpAndSettle();

    // Without --dart-define values the screen must not pretend to work.
    expect(find.text('Backend not configured'), findsOneWidget);
    expect(find.text('Aegis Admin'), findsOneWidget);
  });

  testWidgets('AdminApp enforces LTR English layout and red cyberpunk theme', (tester) async {
    await tester.pumpWidget(const ProviderScope(child: AdminApp()));
    await tester.pump(const Duration(milliseconds: 400));

    final dirFinder = find.byWidgetPredicate(
      (w) => w is Directionality && w.textDirection == TextDirection.ltr,
    );
    expect(dirFinder, findsWidgets);

    final materialApp = tester.widget<MaterialApp>(find.byType(MaterialApp));
    expect(materialApp.theme?.colorScheme.primary, AdminPalette.neonRed);
    expect(find.byType(DecorativeTerminal), findsOneWidget);
    expect(find.text('READY'), findsOneWidget);
  });
}
