import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_forms_mobile_app/core/api/form_models.dart';
import 'package:saha_forms_mobile_app/core/api/mobile_api.dart';
import 'package:saha_forms_mobile_app/core/api/forms_queue.dart';
import 'package:saha_forms_mobile_app/core/api/models.dart';
import 'package:saha_forms_mobile_app/features/auth/auth_controller.dart';
import 'package:saha_forms_mobile_app/features/auth/session_store.dart';
import 'package:saha_forms_mobile_app/main.dart';
import 'package:saha_forms_mobile_app/theme/theme_controller.dart';

class FakeApi implements MobileApiBase, FormsQueueApi {
  FakeApi({this.failWith, this.databasesResult = const ['saha_demo']});

  final ApiException? failWith;

  /// What `/web/database/list` answers; the default is a single-database server.
  final List<String> databasesResult;
  int statusCalls = 0;

  /// Set to make every write fail, to exercise the offline queue.
  ApiException? writeFailure;

  int refreshCalls = 0;
  int logoutCalls = 0;
  ApiException? refreshFailure;

  /// Last idempotency key seen on a write (from an outbox replay).
  String? lastClientRequestId;

  /// Last optimistic-concurrency version seen on a live write.
  String? lastExpectedWriteDate;

  /// Slows writes down so a concurrent-flush test can overlap two runs.
  Duration writeDelay = Duration.zero;

  /// What the flat form queue (`/forms`) hands back.
  List<FormQueueItem> queueItems = const [];

  /// When true, [writeFailure] fires once and the next write succeeds —
  /// used by the conflict-resolution flow that retries after picking.
  bool oneShotFailure = false;

  Future<void> _write() async {
    if (writeDelay > Duration.zero) await Future<void>.delayed(writeDelay);
    if (writeFailure != null) {
      final failure = writeFailure!;
      if (oneShotFailure) writeFailure = null;
      throw failure;
    }
  }

  @override
  Future<List<String>> databases() async => databasesResult;

  @override
  Future<Session> refresh({required String refreshToken}) async {
    refreshCalls += 1;
    if (refreshFailure != null) throw refreshFailure!;
    return const Session(
      baseUrl: 'https://test.uzmantem.com',
      accessToken: 'access-2',
      refreshToken: 'refresh-2',
      user: ApiUser(id: 1, name: 'Saha Personeli', login: 'worker@example.com'),
    );
  }

  @override
  Future<void> logout({
    required String token,
    required String refreshToken,
  }) async {
    logoutCalls += 1;
  }

  @override
  Future<Session> login({
    required String login,
    required String password,
    String deviceName = 'test',
  }) async {
    if (failWith != null) throw failWith!;
    return const Session(
      baseUrl: 'https://test.uzmantem.com',
      accessToken: 'access-1',
      refreshToken: 'refresh-1',
      user: ApiUser(id: 1, name: 'Saha Personeli', login: 'worker@example.com'),
    );
  }

  @override
  Future<FormsQueuePage> formsQueue({
    required String token,
    String status = 'new,completed',
    String query = '',
    int limit = 30,
    int offset = 0,
    bool mine = true,
  }) async {
    final wanted = status.split(',').where((item) => item.isNotEmpty).toSet();
    final rows = queueItems
        .where((item) => wanted.contains(item.status))
        .toList();
    return FormsQueuePage(
      forms: rows,
      total: rows.length,
      counts: {
        'new': queueItems.where((item) => item.status == 'new').length,
        'completed': queueItems
            .where((item) => item.status == 'completed')
            .length,
      },
    );
  }

  @override
  Future<JobPage> jobs({
    required String token,
    String? status,
    int page = 1,
    int pageSize = 20,
  }) async {
    return const JobPage(
      jobs: [
        Job(
          id: 5,
          reference: 'FO/5',
          subject: 'Kendi isim',
          status: 'progress',
          customer: JobCustomer(
            name: 'Musteri A',
            phone: '0212',
            address: 'Istanbul',
          ),
          writeDate: '2026-12-05 09:00:00',
        ),
      ],
      total: 1,
      hasMore: false,
    );
  }

  @override
  Future<Job> updateJobStatus({
    required String token,
    required int jobId,
    required String status,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    await _write();
    lastClientRequestId = clientRequestId;
    lastExpectedWriteDate = expectedWriteDate;
    statusCalls += 1;
    return Job(
      id: jobId,
      reference: 'FO/5',
      subject: 'Kendi isim',
      status: status,
    );
  }

  /// Mutable so tests can inject richer payloads (contacts, address blocks);
  /// the default keeps the shipped fixture.
  static Job detail = const Job(
    id: 5,
    reference: 'FO/5',
    subject: 'Kendi isim',
    status: 'progress',
    customer: JobCustomer(
      name: 'Musteri A',
      phone: '0212',
      address: 'Istanbul',
    ),
    description: 'Klorlama yapilacak',
    serviceType: 'pest',
    writeDate: '2026-12-05 09:00:00',
  );

  @override
  Future<Job> jobDetail({required String token, required int jobId}) async {
    return detail;
  }

  @override
  Future<List<FormSummary>> jobForms({
    required String token,
    required int jobId,
  }) async => const [
    FormSummary(
      id: 9,
      reference: 'FOF-9',
      status: 'new',
      serviceType: '',
      signed: false,
      writeDate: '2026-12-05 09:00:00',
    ),
  ];

  @override
  Future<FormDetail> formDetail({
    required String token,
    required int formId,
  }) async => form;

  @override
  Future<FormDetail> saveForm({
    required String token,
    required int formId,
    required Map<String, dynamic> values,
    List<Map<String, dynamic>>? lines,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    await _write();
    lastClientRequestId = clientRequestId;
    lastExpectedWriteDate = expectedWriteDate;
    savedValues = values;
    callLog.add('save');
    if (enforceWriteDate) {
      final current = _serverWriteDate ?? form.writeDate;
      if (expectedWriteDate != null && expectedWriteDate != current) {
        throw ApiException(
          'CONFLICT',
          'Form siz okurken ofiste değişti.',
          status: 409,
          details: {
            'write_date': current,
            'current': {
              'id': form.id,
              'reference': form.reference,
              'status': form.status,
              'service_type': form.serviceType,
              'signed': form.signed,
              'customer_signed': form.customerSigned,
              'staff_signed': form.staffSigned,
              'fields': const <Map<String, dynamic>>[],
              'values': form.values,
              'write_date': current,
            },
          },
        );
      }
      _serverWriteDate = _bump(current);
      saveReturnedWriteDate = _serverWriteDate;
      return form.copyWith(writeDate: _serverWriteDate);
    }
    return form;
  }

  @override
  Future<void> signForm({
    required String token,
    required int formId,
    required String kind,
    required String name,
    required String imageBase64,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    await _write();
    lastClientRequestId = clientRequestId;
    lastExpectedWriteDate = expectedWriteDate;
    signedKinds.add(kind);
    callLog.add('sign');
    lastSignWriteDate = expectedWriteDate;
    if (enforceWriteDate) {
      final current = _serverWriteDate ?? form.writeDate;
      if (expectedWriteDate != null && expectedWriteDate != current) {
        throw ApiException(
          'CONFLICT',
          'İmzalarken ofis de değiştirmiş.',
          status: 409,
          details: const {'write_date': '2026-12-05 09:30:00'},
        );
      }
      // The signature writes the image onto the record: the server's
      // write_date moves, exactly the bump the reviewer measured.
      _serverWriteDate = _bump(current);
    }
  }

  @override
  Future<FormDetail> completeForm({
    required String token,
    required int formId,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    await _write();
    lastClientRequestId = clientRequestId;
    lastExpectedWriteDate = expectedWriteDate;
    return form;
  }

  @override
  Future<List<MapEntry<int, String>>> lookup({
    required String token,
    required String model,
    String query = '',
  }) async => const [MapEntry(1, 'Urun A')];

  /// Mutable so a test can add a field (e.g. an editable end_date) without
  /// duplicating the whole schema; every default keeps the shipped shape.
  static FormDetail form = const FormDetail(
    id: 9,
    reference: 'FOF-9',
    status: 'new',
    serviceType: '',
    signed: false,
    customerSigned: false,
    staffSigned: false,
    fields: [
      FormFieldSpec(name: 'solution', label: 'Solution', type: 'html'),
      FormFieldSpec(
        name: 'status',
        label: 'Status',
        type: 'selection',
        selection: {'new': 'New', 'completed': 'Completed'},
      ),
    ],
    values: {'status': 'new'},
    writeDate: '2026-12-05 09:00:00',
  );

  Map<String, dynamic>? savedValues;
  final List<String> signedKinds = [];

  /// Write order seen by the "server" (`save`, `sign`, ...).
  final List<String> callLog = [];

  /// The stamp the signature went out with (the reviewer's regression spot).
  String? lastSignWriteDate;

  /// The `write_date` the last saveForm response returned to the client.
  String? saveReturnedWriteDate;

  /// When true the fake acts like the real conflict guard: every write bumps
  /// the server `write_date`, and a save carrying an older stamp gets a 409.
  /// The signature endpoint writes too (`forms.py` puts the image on the
  /// record), so a sign-then-save flow deterministically trips it.
  bool enforceWriteDate = false;
  String? _serverWriteDate;

  String _bump(String? from) => switch (from) {
    '2026-12-05 09:00:00' => '2026-12-05 09:15:00',
    '2026-12-05 09:15:00' => '2026-12-05 09:30:00',
    _ => '2026-12-05 09:45:00',
  };
}

class MemoryStore implements SessionStore {
  Session? value;

  @override
  Future<Session?> read() async => value;

  @override
  Future<void> write(Session session) async => value = session;

  @override
  Future<void> clear() async => value = null;
}

class MemoryProfiles implements LoginProfileStore {
  LoginProfile? value;

  @override
  Future<LoginProfile?> read() async => value;

  @override
  Future<void> write(LoginProfile profile) async => value = profile;

  @override
  Future<void> clear() async => value = null;
}

void main() {
  testWidgets('login screen signs in and opens the job list', (tester) async {
    final api = FakeApi();
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    expect(find.text('Sunucu adresi'), findsOneWidget);

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    expect(find.text('Formlarım'), findsOneWidget);
    expect(auth.isSignedIn, isTrue);

    // Kuyruk bos: is listesi yok, "bugun isin yok" degil form diliyle konusur.
    expect(find.textContaining('Yapılacak form yok'), findsOneWidget);
  });

  testWidgets('tek acik form kendiliginden acilir (sifir tik)', (tester) async {
    final api = FakeApi()
      ..queueItems = const [
        FormQueueItem(
          id: 9,
          reference: 'FOF-9',
          subject: 'Servis formu',
          status: 'new',
          customerName: 'Musteri A',
        ),
      ];
    final auth = await signedIn(api);
    await tester.pumpWidget(SahaFormsApp(auth: auth, theme: ThemeController()));
    await tester.pumpAndSettle();

    // Kuyrukta tek form var: liste ekrani atlanip dogrudan form acilir.
    expect(find.text('Formlarım'), findsNothing);
    expect(find.text('FOF-9'), findsOneWidget);
  });

  testWidgets('iki acik form listede durur, dokununca acilir', (tester) async {
    final api = FakeApi()
      ..queueItems = const [
        FormQueueItem(id: 9, reference: 'FOF-9', subject: 'Servis formu'),
        FormQueueItem(id: 10, reference: 'FOF-10', subject: 'Ikinci form'),
      ];
    final auth = await signedIn(api);
    await tester.pumpWidget(SahaFormsApp(auth: auth, theme: ThemeController()));
    await tester.pumpAndSettle();

    expect(find.text('Formlarım'), findsOneWidget);
    expect(find.text('FOF-9'), findsOneWidget);
    expect(find.text('FOF-10'), findsOneWidget);

    await tester.tap(find.text('FOF-9'));
    await tester.pumpAndSettle();
    expect(find.text('Formlarım'), findsNothing);
  });

  testWidgets('a rejected login shows the error and stays on the form', (
    tester,
  ) async {
    final api = FakeApi(
      failWith: ApiException(
        'INVALID_CREDENTIALS',
        'E-posta veya şifre hatalı.',
      ),
    );
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'yanlis');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    expect(find.text('E-posta veya şifre hatalı.'), findsOneWidget);
    expect(find.text('Formlarım'), findsNothing);
  });

  testWidgets('single database is picked without asking', (tester) async {
    // Login fails on purpose so the form stays visible and the hint can be read.
    final api = FakeApi(
      failWith: ApiException(
        'INVALID_CREDENTIALS',
        'E-posta veya şifre hatalı.',
      ),
    );
    String? usedDatabase;
    final auth = AuthController(
      apiFactory: (_, database) {
        usedDatabase = database;
        return api;
      },
      store: MemoryStore(),
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    // No dropdown, no second tap: the only database is used and shown.
    expect(find.text('Veritabanı'), findsNothing);
    expect(find.text('Veritabanı: saha_demo'), findsOneWidget);
    expect(usedDatabase, 'saha_demo');
  });

  testWidgets('several databases ask for a choice before signing in', (
    tester,
  ) async {
    final api = FakeApi(databasesResult: const ['saha_demo', 'test_uzman']);
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    expect(find.text('Veritabanı'), findsOneWidget);
    expect(auth.isSignedIn, isFalse);
    expect(find.text('Formlarım'), findsNothing);
  });

  testWidgets('a server without a resolved database opens the name field', (
    tester,
  ) async {
    // /web/database/list is closed (list_db = False) and the login answers
    // 404 "No database is selected": the form has to offer the name.
    final api = FakeApi(
      failWith: ApiException(
        'NO_DATABASE',
        'Sunucuda veritabanı seçili değil. Veritabanı adını yazıp tekrar dene.',
      ),
      databasesResult: const [],
    );
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Sunucuda veritabanı seçili değil. Veritabanı adını yazıp tekrar dene.',
      ),
      findsOneWidget,
    );
    expect(find.widgetWithText(TextFormField, 'Veritabanı'), findsOneWidget);
  });

  testWidgets(
    'signing in with "remember" refills the whole form after logout',
    (tester) async {
      final api = FakeApi();
      final profiles = MemoryProfiles();
      final auth = AuthController(
        apiFactory: (_, _) => api,
        store: MemoryStore(),
        profiles: profiles,
      );

      await tester.pumpWidget(SahaFormsApp(auth: auth));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextFormField).at(0),
        'test.uzmantem.com',
      );
      await tester.enterText(
        find.byType(TextFormField).at(1),
        'worker@example.com',
      );
      await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
      await tester.tap(find.text('Şifremi hatırla'));
      await tester.tap(find.text('Giriş yap'));
      await tester.pumpAndSettle();

      expect(find.text('Formlarım'), findsOneWidget);
      expect(profiles.value!.rememberPassword, isTrue);
      expect(profiles.value!.password, 'gizli');

      await tester.tap(find.byTooltip('Çıkış'));
      await tester.pumpAndSettle();

      // Back on the login screen: nothing to retype.
      expect(find.text('Sunucu adresi'), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(0))
            .controller
            ?.text,
        'https://test.uzmantem.com',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(1))
            .controller
            ?.text,
        'worker@example.com',
      );
      expect(
        tester
            .widget<TextFormField>(find.byType(TextFormField).at(2))
            .controller
            ?.text,
        'gizli',
      );
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);

      // A single tap signs back in, no database round-trip needed.
      await tester.tap(find.text('Giriş yap'));
      await tester.pumpAndSettle();
      expect(find.text('Formlarım'), findsOneWidget);
    },
  );

  testWidgets('kayıtlı girişi sil empties the prefilled form (issue #18)', (
    tester,
  ) async {
    final api = FakeApi();
    final profiles = MemoryProfiles();
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
      profiles: profiles,
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Şifremi hatırla'));
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Çıkış'));
    await tester.pumpAndSettle();

    // The saved login arrived filled in, and the erase action is offered.
    expect(profiles.value, isNotNull);
    expect(find.text('Kayıtlı girişi sil'), findsOneWidget);

    await tester.tap(find.text('Kayıtlı girişi sil'));
    await tester.pumpAndSettle();

    // The profile is gone from the store and the form is blank again:
    // the next worker cannot sign in as the previous one by accident.
    expect(profiles.value, isNull);
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(0))
          .controller
          ?.text,
      isEmpty,
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller
          ?.text,
      isEmpty,
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller
          ?.text,
      isEmpty,
    );
    expect(find.text('Kayıtlı girişi sil'), findsNothing);
  });

  testWidgets('without "remember" the password is not kept across logout', (
    tester,
  ) async {
    final api = FakeApi();
    final profiles = MemoryProfiles();
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
      profiles: profiles,
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.byType(TextFormField).at(0),
      'test.uzmantem.com',
    );
    await tester.enterText(
      find.byType(TextFormField).at(1),
      'worker@example.com',
    );
    await tester.enterText(find.byType(TextFormField).at(2), 'gizli');
    await tester.tap(find.text('Giriş yap'));
    await tester.pumpAndSettle();

    expect(find.text('Formlarım'), findsOneWidget);
    expect(profiles.value!.rememberPassword, isFalse);
    expect(profiles.value!.password, isNull);

    await tester.tap(find.byTooltip('Çıkış'));
    await tester.pumpAndSettle();

    // Server and e-mail come back, the password stays empty.
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(0))
          .controller
          ?.text,
      'https://test.uzmantem.com',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(1))
          .controller
          ?.text,
      'worker@example.com',
    );
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller
          ?.text,
      isEmpty,
    );
  });

  testWidgets('changing the server drops the autofilled password', (
    tester,
  ) async {
    final api = FakeApi();
    final profiles = MemoryProfiles()
      ..value = const LoginProfile(
        server: 'https://test.uzmantem.com',
        login: 'worker@example.com',
        database: 'saha_demo',
        rememberPassword: true,
        password: 'gizli',
      );
    final auth = AuthController(
      apiFactory: (_, _) => api,
      store: MemoryStore(),
      profiles: profiles,
    );

    await tester.pumpWidget(SahaFormsApp(auth: auth));
    await tester.pumpAndSettle();

    // The saved login arrives filled in.
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller
          ?.text,
      'gizli',
    );

    // A different server must not send the remembered password to it.
    await tester.enterText(
      find.byType(TextFormField).at(0),
      'baska.sunucu.com',
    );
    await tester.pump();
    expect(
      tester
          .widget<TextFormField>(find.byType(TextFormField).at(2))
          .controller
          ?.text,
      isEmpty,
    );
    expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
  });
}

/// Signed-in controller over [api], for tests that do not drive the login form.
Future<AuthController> signedIn(FakeApi api) async {
  final auth = AuthController(apiFactory: (_, _) => api, store: MemoryStore());
  await auth.restore();
  await auth.signIn(
    server: 'test.uzmantem.com',
    login: 'worker@example.com',
    password: 'x',
  );
  return auth;
}
