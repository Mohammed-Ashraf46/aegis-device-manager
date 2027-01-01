import 'package:admin_app/data/admin_api.dart';
import 'package:admin_app/data/remote_command.dart';
import 'package:admin_app/features/commands/command_result_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

RemoteCommand _command(String type, Map<String, dynamic> result) {
  return RemoteCommand(
    id: 'cmd-$type',
    type: type,
    status: 'done',
    params: const {},
    result: result,
    createdAt: DateTime(2026),
  );
}

Future<void> _pump(WidgetTester tester, RemoteCommand command) async {
  // Build the Supabase client outside the fake-async zone so its auth
  // auto-refresh timers don't trip the pending-timer assertion.
  late final AdminApi api;
  await tester.runAsync(() async {
    api = AdminApi(
      SupabaseClient('https://example.supabase.co', 'test-anon-key'),
    );
  });
  await tester.pumpWidget(
    MaterialApp(
      home: Directionality(
        textDirection: TextDirection.ltr,
        child: CommandResultScreen(
          api: api,
          deviceId: 'device-1',
          command: command,
        ),
      ),
    ),
  );
  await tester.pump();
}

void main() {
  testWidgets('show_message result explains silent overlay delivery', (tester) async {
    await _pump(
      tester,
      _command('show_message', {
        'message': 'Welcome aboard',
        'duration_seconds': 6,
        'position': 'top',
        'shown': 'overlay',
      }),
    );
    expect(find.text('Welcome aboard'), findsOneWidget);
    expect(find.textContaining('silent overlay'), findsOneWidget);
  });

  testWidgets('set_wallpaper result confirms applied wallpaper', (tester) async {
    await _pump(
      tester,
      _command('set_wallpaper', {
        'set': true,
        'scope': 'both',
        'width': 1080,
        'height': 2400,
      }),
    );
    expect(find.textContaining('Wallpaper applied'), findsOneWidget);
    expect(find.text('1080 × 2400 px'), findsOneWidget);
  });
}
