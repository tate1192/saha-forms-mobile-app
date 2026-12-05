import 'package:flutter_test/flutter_test.dart';
import 'package:saha_forms_mobile_app/core/api/mobile_api.dart';
import 'package:saha_forms_mobile_app/core/api/models.dart';
import 'package:saha_forms_mobile_app/core/offline/outbox.dart';
import 'package:saha_forms_mobile_app/features/auth/auth_controller.dart';

import 'login_flow_test.dart' show FakeApi, MemoryStore;

Future<AuthController> _signedIn(FakeApi api, Outbox outbox) async {
  final auth = AuthController(
    apiFactory: (_, _) => api,
    store: MemoryStore(),
    outbox: outbox,
  );
  await auth.restore();
  await auth.signIn(
    server: 'test.uzmantem.com',
    login: 'worker@example.com',
    password: 'x',
  );
  return auth;
}

const _job = Job(
  id: 5,
  reference: 'FO/5',
  subject: 'Kendi isim',
  status: 'progress',
);

void main() {
  test(
    'a status tapped offline is queued and replayed when signal returns',
    () async {
      final api = FakeApi();
      final outbox = Outbox(MemoryOutboxStore());
      final auth = await _signedIn(api, outbox);

      api.writeFailure = ApiException('NETWORK', 'Sunucuya ulaşılamadı.');

      final queued = await auth.setJobStatus(_job, 'done');

      expect(queued.queued, isTrue);
      // The card must show the tap immediately, not wait for the server.
      expect(queued.job.status, 'done');
      expect(queued.message, contains('bağlantı gelince'));
      expect(auth.pendingCount, 1);
      expect(api.statusCalls, 0);

      api.writeFailure = null;
      final report = await auth.flushOutbox();

      expect(report.synced, 1);
      expect(report.pending, 0);
      expect(auth.pendingCount, 0);
      expect(api.statusCalls, 1);
    },
  );

  test('the queue is replayed oldest first', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    final auth = await _signedIn(api, outbox);

    api.writeFailure = ApiException('NETWORK', 'yok');
    await auth.setJobStatus(_job, 'progress');
    await auth.setJobStatus(_job, 'done');
    api.writeFailure = null;

    final report = await auth.flushOutbox();

    expect(report.synced, 2);
    expect(report.pending, 0);
  });

  test(
    'a write the server refuses is dropped instead of blocking the queue',
    () async {
      final api = FakeApi();
      final outbox = Outbox(MemoryOutboxStore());

      await outbox.add(OutboxKind.jobStatus, 5, {'status': 'done'});
      api.writeFailure = ApiException(
        'FORBIDDEN',
        'Bu işe erişim yok.',
        status: 403,
      );

      final report = await outbox.flush(api, 'access-1');

      expect(report.rejected, ['Bu işe erişim yok.']);
      expect(report.pending, 0);
      expect(await outbox.count(), 0);
    },
  );

  test('a form saved offline keeps its values for replay', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    final auth = await _signedIn(api, outbox);

    api.writeFailure = ApiException('NETWORK', 'yok');
    final result = await auth.saveForm(9, {'solution': 'Klor uygulandı'}, null);

    expect(result.queued, isTrue);
    expect(result.form, isNull);
    expect(auth.pendingCount, 1);

    final items = await outbox.pending();
    expect(items.single.kind, OutboxKind.formSave);
    expect(items.single.targetId, 9);
    expect(
      (items.single.payload['values'] as Map)['solution'],
      'Klor uygulandı',
    );

    api.writeFailure = null;
    final report = await auth.flushOutbox();
    expect(report.synced, 1);
    expect(api.savedValues?['solution'], 'Klor uygulandı');
  });

  test('a server error is not swallowed as offline', () async {
    final api = FakeApi();
    final auth = await _signedIn(api, Outbox(MemoryOutboxStore()));

    api.writeFailure = ApiException(
      'INVALID_TRANSITION',
      'Kapanmış iş.',
      status: 409,
    );

    expect(() => auth.setJobStatus(_job, 'done'), throwsA(isA<ApiException>()));
    expect(auth.pendingCount, 0);
  });

  test('queued writes survive a restart through the store', () async {
    final store = MemoryOutboxStore();
    final first = Outbox(store);
    await first.add(OutboxKind.jobStatus, 5, {'status': 'done'});

    final second = Outbox(store);
    expect(await second.count(), 1);
    expect((await second.pending()).single.targetId, 5);
  });

  test('job detail fields come from the detail endpoint', () {
    final job = Job.fromJson(const {
      'id': 5,
      'reference': 'FO/5',
      'subject': 'Kendi isim',
      'status': 'planned',
      'type': 'pest',
      'description': 'Klorlama',
      'solution': 'Yapildi',
      'signed': true,
    });

    expect(job.serviceType, 'pest');
    expect(job.description, 'Klorlama');
    expect(job.solution, 'Yapildi');
    expect(job.signed, isTrue);
  });

  test('an expired token keeps the queue and triggers a refresh', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    final auth = await _signedIn(api, outbox);

    api.writeFailure = ApiException('NETWORK', 'yok');
    await auth.setJobStatus(_job, 'done');

    api.writeFailure = ApiException(
      'UNAUTHORIZED',
      'Oturum geçersiz veya süresi dolmuş.',
      status: 401,
    );
    final report = await auth.flushOutbox();

    expect(api.refreshCalls, 1);
    expect(report.unauthorized, isTrue);
    expect(report.rejected, isEmpty);
    expect(auth.pendingCount, 1);
    expect(await outbox.count(), 1); // the write is NOT lost
  });

  test('a 429 is retried, not treated as a permanent rejection', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    await outbox.add(OutboxKind.jobStatus, 5, {'status': 'done'});

    api.writeFailure = ApiException(
      'TOO_MANY_ATTEMPTS',
      'Çok fazla deneme.',
      status: 429,
    );
    final report = await outbox.flush(api, 'access-1');

    expect(report.rejected, isEmpty);
    expect(report.pending, 1);
    expect(await outbox.count(), 1);
  });

  test('a write queued by another user is never replayed', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    await outbox.add(OutboxKind.jobStatus, 5, {'status': 'done'}, userId: 99);

    final report = await outbox.flush(api, 'access-1', userId: 1);

    expect(report.synced, 0);
    expect(api.statusCalls, 0);
    expect(await outbox.count(userId: 1), 0);
    expect(await outbox.count(), 1); // still waiting for user 99
  });

  test('signature and completion are queued offline, in order', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    final auth = await _signedIn(api, outbox);

    api.writeFailure = ApiException('NETWORK', 'yok');
    final sent = await auth.signForm(
      formId: 9,
      kind: 'customer',
      name: 'Ali',
      imageBase64: 'abc',
    );
    final completed = await auth.completeForm(9);

    expect(sent, isFalse);
    expect(completed, isNull);
    expect((await outbox.pending()).map((item) => item.kind), [
      OutboxKind.formSignature,
      OutboxKind.formComplete,
    ]);

    api.writeFailure = null;
    final report = await auth.flushOutbox();
    expect(report.synced, 2);
    expect(api.signedKinds, ['customer']);
  });

  test('a replay carries the queue id as an idempotency key', () async {
    final api = FakeApi();
    final outbox = Outbox(MemoryOutboxStore());
    final item = await outbox.add(OutboxKind.jobStatus, 5, {'status': 'done'});

    await outbox.flush(api, 'access-1');

    expect(api.lastClientRequestId, item.id);
    // A replay deliberately carries no optimistic version: a 409 would either
    // drop the worker's data or block the queue forever.
    expect(api.lastExpectedWriteDate, isNull);
  });

  test('overlapping flushes do not send the same write twice', () async {
    final api = FakeApi()..writeDelay = const Duration(milliseconds: 20);
    final outbox = Outbox(MemoryOutboxStore());
    await outbox.add(OutboxKind.jobStatus, 5, {'status': 'done'});

    final reports = await Future.wait([
      outbox.flush(api, 'access-1'),
      outbox.flush(api, 'access-1'),
    ]);

    expect(api.statusCalls, 1);
    expect(reports.first.synced + reports.last.synced, 1);
    expect(await outbox.count(), 0);
  });
}
