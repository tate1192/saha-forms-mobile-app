import 'package:material_ui/material_ui.dart';

import 'core/api/mobile_api.dart';
import 'core/offline/outbox.dart';
import 'features/auth/auth_controller.dart';
import 'features/auth/login_screen.dart';
import 'features/auth/session_store.dart';
import 'features/queue/forms_queue_screen.dart';
import 'theme/app_theme.dart';
import 'theme/theme_controller.dart';

final themeController = ThemeController();

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await themeController.load();
  runApp(
    SahaFormsApp(
      auth: AuthController(
        apiFactory: (baseUrl, database) =>
            MobileApi(baseUrl: baseUrl, database: database),
        store: SecureSessionStore(),
        // Server, e-mail and (opt-in) password survive sign-out so the login
        // screen opens filled in.
        profiles: SecureLoginProfileStore(),
        // Writes tapped without signal survive a restart here.
        outbox: Outbox(PrefsOutboxStore()),
      ),
      theme: themeController,
    ),
  );
}

/// The form-only field app: sign in, get today's forms, fill, sign, done.
///
/// Separate from `saha` (jobs) on purpose: these crews never open a job, and
/// the server side (`field_operation_forms_mobile`) hands them a flat queue.
class SahaFormsApp extends StatefulWidget {
  const SahaFormsApp({super.key, required this.auth, this.theme});

  final AuthController auth;
  final ThemeController? theme;

  @override
  State<SahaFormsApp> createState() => _SahaFormsAppState();
}

class _SahaFormsAppState extends State<SahaFormsApp>
    with WidgetsBindingObserver {
  ThemeController? _fallback;

  ThemeController get _theme =>
      widget.theme ?? (_fallback ??= ThemeController());

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.auth.restore();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Coming back from the background is the moment signal usually returned:
    // push whatever the worker did while offline.
    if (state == AppLifecycleState.resumed && widget.auth.isSignedIn) {
      widget.auth.flushOutbox();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: _theme,
      builder: (context, _) => MaterialApp(
        title: 'Saha Form',
        debugShowCheckedModeBanner: false,
        theme: AppTheme.light(),
        darkTheme: AppTheme.dark(),
        // System unless the worker picked a mode in the app.
        themeMode: _theme.mode,
        home: ListenableBuilder(
          listenable: widget.auth,
          builder: (context, _) {
            if (widget.auth.restoring) {
              return const Scaffold(
                body: Center(child: CircularProgressIndicator()),
              );
            }
            if (!widget.auth.isSignedIn) {
              return LoginScreen(auth: widget.auth, theme: _theme);
            }
            return FormsQueueScreen(auth: widget.auth, theme: _theme);
          },
        ),
      ),
    );
  }
}
