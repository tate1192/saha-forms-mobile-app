import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_forms_mobile_app/features/auth/auth_controller.dart';
import 'package:saha_forms_mobile_app/main.dart';
import 'package:saha_forms_mobile_app/theme/theme_controller.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'login_flow_test.dart' show FakeApi, MemoryStore;

AuthController _auth() =>
    AuthController(apiFactory: (_, _) => FakeApi(), store: MemoryStore());

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('follows the phone dark mode by default', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    final theme = ThemeController();
    await tester.pumpWidget(SahaFormsApp(auth: _auth(), theme: theme));
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.dark);
  });

  testWidgets('an explicit light choice beats a dark phone', (tester) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    final theme = ThemeController();
    await theme.set(ThemeMode.light);
    await tester.pumpWidget(SahaFormsApp(auth: _auth(), theme: theme));
    await tester.pumpAndSettle();

    final context = tester.element(find.byType(Scaffold).first);
    expect(Theme.of(context).brightness, Brightness.light);
  });

  test('the chosen mode survives a restart', () async {
    final first = ThemeController();
    await first.set(ThemeMode.dark);

    final second = ThemeController();
    await second.load();
    expect(second.mode, ThemeMode.dark);
  });
}
