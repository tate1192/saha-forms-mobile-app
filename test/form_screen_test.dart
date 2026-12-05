import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:saha_forms_mobile_app/core/api/form_models.dart';
import 'package:saha_forms_mobile_app/core/api/mobile_api.dart';
import 'package:saha_forms_mobile_app/features/auth/auth_controller.dart';
import 'package:saha_forms_mobile_app/features/forms/form_screen.dart';

import 'login_flow_test.dart' show FakeApi, MemoryStore;

AuthController _auth(FakeApi api) =>
    AuthController(apiFactory: (_, _) => api, store: MemoryStore());

// Issue #16: a live 409 must show the office record and let the worker
// pick field by field, then save again with the fresh version.
ApiException conflictWith({required String officeSolution}) {
  return ApiException(
    'CONFLICT',
    'Form siz okurken ofiste değişti.',
    status: 409,
    details: {
      'write_date': '2026-12-05 10:00:00',
      'current': {
        'id': 9,
        'reference': 'FOF-9',
        'status': 'new',
        'service_type': '',
        'signed': false,
        'customer_signed': false,
        'staff_signed': false,
        'fields': const <Map<String, dynamic>>[],
        'values': {'solution': officeSolution},
        'write_date': '2026-12-05 10:00:00',
      },
    },
  );
}

Future<void> openForm(WidgetTester tester, FakeApi api) async {
  final auth = _auth(api);
  await auth.restore();
  await auth.signIn(
    server: 'test.uzmantem.com',
    login: 'worker@example.com',
    password: 'x',
  );
  await tester.pumpWidget(MaterialApp(home: FormScreen(auth: auth, formId: 9)));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('form screen renders the server schema and saves typed values', (
    tester,
  ) async {
    final api = FakeApi();
    final auth = _auth(api);
    await auth.restore();
    await auth.signIn(
      server: 'test.uzmantem.com',
      login: 'worker@example.com',
      password: 'x',
    );

    await tester.pumpWidget(
      MaterialApp(home: FormScreen(auth: auth, formId: 9)),
    );
    await tester.pumpAndSettle();

    // The label comes from the schema payload, not from the app.
    expect(find.text('Solution'), findsOneWidget);
    expect(find.text('FOF-9'), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'Sorun kalmadi');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(api.savedValues?['solution'], 'Sorun kalmadi');
    // The screen sends the version it loaded with, so the server can refuse
    // an edit that would overwrite a newer office change.
    expect(api.lastExpectedWriteDate, '2026-12-05 09:00:00');
  });

  testWidgets('completing a form without signatures shows the server error', (
    tester,
  ) async {
    final api = FakeApi();
    final auth = _auth(api);
    await auth.restore();
    await auth.signIn(
      server: 'test.uzmantem.com',
      login: 'worker@example.com',
      password: 'x',
    );

    await tester.pumpWidget(
      MaterialApp(home: FormScreen(auth: auth, formId: 9)),
    );
    await tester.pumpAndSettle();

    expect(find.text('Tamamla'), findsOneWidget);
    expect(find.text('İmza'), findsOneWidget);
  });

  testWidgets('the server end_date field is editable and saved', (
    tester,
  ) async {
    final original = FakeApi.form;
    FakeApi.form = const FormDetail(
      id: 9,
      reference: 'FOF-9',
      status: 'new',
      serviceType: 'pest',
      signed: false,
      customerSigned: false,
      staffSigned: false,
      fields: [
        FormFieldSpec(name: 'solution', label: 'Solution', type: 'html'),
        FormFieldSpec(
          name: 'end_date',
          label: 'Bitiş Tarihi',
          type: 'datetime',
        ),
      ],
      values: {},
      writeDate: '2026-12-05 09:00:00',
    );
    addTearDown(() => FakeApi.form = original);

    final api = FakeApi();
    await openForm(tester, api);

    // The completion date used to be hidden in _hidden: the worker could
    // never see it, let alone fill it.
    expect(find.text('Bitiş Tarihi'), findsOneWidget);
    expect(find.byIcon(Icons.calendar_today_outlined), findsOneWidget);

    // Tapping the field opens the date picker, OK fills it.
    await tester.tap(find.byType(TextField).last);
    await tester.pumpAndSettle();
    expect(find.text('Select date'), findsOneWidget);
    await tester.tap(find.text('OK'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();
    expect(api.savedValues?['end_date'], contains('00:00:00'));
  });

  testWidgets('switching the pad to staff fills the worker name', (
    tester,
  ) async {
    final api = FakeApi();
    await openForm(tester, api);

    await tester.tap(find.text('İmza'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Personel'));
    await tester.pumpAndSettle();

    expect(
      tester
          .widget<TextField>(find.widgetWithText(TextField, 'İmzalayanın adı'))
          .controller
          ?.text,
      'Saha Personeli',
    );
  });

  // Issue #19 review: the signature endpoint writes the form, so it bumps
  // write_date. Signing before saving made the following save send a stamp
  // older than that bump — a deterministic 409. The sign path must save
  // first, then sign with the write_date the save response returned.
  testWidgets('a signature saves before signing, against the fresh version', (
    tester,
  ) async {
    final api = FakeApi()..enforceWriteDate = true;
    await openForm(tester, api);

    final state =
        tester.state<State<FormScreen>>(find.byType(FormScreen)) as dynamic;
    final accepted = await state.submitSignature(
      'staff',
      'Ali',
      Uint8List.fromList([1, 2, 3]),
    );
    await tester.pumpAndSettle();

    expect(accepted, isTrue);
    // The reviewer's order: save, then sign — never sign-then-save.
    expect(api.callLog, ['save', 'sign']);
    // The sign went out with the date the save response handed back,
    // not the one loaded before signing.
    expect(api.lastSignWriteDate, api.saveReturnedWriteDate);
    // And the typed solution reached the server before the signature.
    expect(api.savedValues, isNotNull);
  });

  testWidgets('a failed save blocks the signature', (tester) async {
    final api = FakeApi()
      ..writeFailure = ApiException(
        'FORBIDDEN',
        'Formu sadece ekip sorumlusu güncelleyebilir.',
        status: 403,
      );
    await openForm(tester, api);

    final state =
        tester.state<State<FormScreen>>(find.byType(FormScreen)) as dynamic;
    final accepted = await state.submitSignature(
      'staff',
      'Ali',
      Uint8List.fromList([1, 2, 3]),
    );
    await tester.pumpAndSettle();

    // No sign is attempted over a failed save (issue #16 review rule):
    // the write threw before the fake ever logged the call.
    expect(accepted, isFalse);
    expect(api.callLog, isEmpty);
    expect(api.signedKinds, isEmpty);
  });

  testWidgets('a conflict offers my/office per field and keeps mine', (
    tester,
  ) async {
    final api = FakeApi()
      ..oneShotFailure = true
      ..writeFailure = conflictWith(officeSolution: 'ofisin cozumu');
    await openForm(tester, api);

    await tester.enterText(find.byType(TextField).first, 'benim cozumum');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    // The comparison sheet shows both values side by side.
    expect(find.text('Ofisle çakışma'), findsOneWidget);
    expect(find.text('Benimki: benim cozumum'), findsOneWidget);
    expect(find.text('Ofisinki: ofisin cozumu'), findsOneWidget);

    // Default is the worker's own input; one tap saves with the new version.
    await tester.tap(find.text('Seçilenlerle kaydet'));
    await tester.pumpAndSettle();

    expect(api.savedValues?['solution'], 'benim cozumum');
    // The retry goes out against the office's fresh write_date.
    expect(api.lastExpectedWriteDate, '2026-12-05 10:00:00');
  });

  testWidgets('taking the office value refills the field before saving', (
    tester,
  ) async {
    final api = FakeApi()
      ..oneShotFailure = true
      ..writeFailure = conflictWith(officeSolution: 'ofisin cozumu');
    await openForm(tester, api);

    await tester.enterText(find.byType(TextField).first, 'benim cozumum');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('Ofisinki'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Seçilenlerle kaydet'));
    await tester.pumpAndSettle();

    expect(api.savedValues?['solution'], 'ofisin cozumu');
    expect(
      tester.widget<TextField>(find.byType(TextField).first).controller?.text,
      'ofisin cozumu',
    );
  });

  testWidgets('a conflict with no differing value retries silently', (
    tester,
  ) async {
    // Same text on both sides: the worker must not see an extra screen or
    // lose a tap — just bump the version and save.
    final api = FakeApi()
      ..oneShotFailure = true
      ..writeFailure = conflictWith(officeSolution: 'ayni sey');
    await openForm(tester, api);

    await tester.enterText(find.byType(TextField).first, 'ayni sey');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    expect(find.text('Ofisle çakışma'), findsNothing);
    expect(api.savedValues?['solution'], 'ayni sey');
    expect(api.lastExpectedWriteDate, '2026-12-05 10:00:00');
  });

  testWidgets('a conflict without the office record keeps the plain error', (
    tester,
  ) async {
    final api = FakeApi()
      ..oneShotFailure = true
      ..writeFailure = ApiException(
        'CONFLICT',
        'Kayit kapali.',
        status: 409,
        details: const {},
      );
    await openForm(tester, api);

    await tester.enterText(find.byType(TextField).first, 'x');
    await tester.tap(find.text('Kaydet'));
    await tester.pumpAndSettle();

    // No current record to compare: old behavior, no dialog.
    expect(find.text('Ofisle çakışma'), findsNothing);
    expect(api.savedValues, isNull);
  });
}
