import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:saha_forms_mobile_app/core/api/form_models.dart';
import 'package:saha_forms_mobile_app/core/api/mobile_api.dart';
import 'package:saha_forms_mobile_app/core/api/models.dart';

const _loginBody = {
  'ok': true,
  'data': {
    'access_token': 'access-1',
    'refresh_token': 'refresh-1',
    'expires_in': 43200,
    'user': {
      'id': 12,
      'name': 'Saha Personeli',
      'login': 'worker@example.com',
      'employee_id': 7,
      'role': 'worker',
    },
  },
};

Map<String, dynamic> _formPayload({String status = 'new'}) {
  return {
    'ok': true,
    'data': {
      'id': 9,
      'reference': 'FOF-9',
      'status': status,
      'service_type': 'pest',
      'signed': status == 'completed',
      'customer_signed': true,
      'staff_signed': true,
      'fields': [
        {
          'name': 'solution',
          'label': 'Solution',
          'type': 'html',
          'required': false,
          'readonly': false,
          'relation': null,
          'selection': <dynamic>[],
        },
      ],
      'values': {'solution': '<p>tamam</p>'},
      'lines': {
        'field': 'pesticide_ids',
        'fields': [
          {
            'name': 'product_qty',
            'label': 'Quantity',
            'type': 'float',
            'required': false,
            'readonly': false,
            'relation': null,
            'selection': <dynamic>[],
          },
        ],
        'records': [
          {'product_qty': 2.5},
        ],
      },
    },
  };
}

http.Response _json(Map<String, dynamic> body, [int status = 200]) {
  return http.Response.bytes(
    utf8.encode(jsonEncode(body)),
    status,
    headers: {'content-type': 'application/json; charset=utf-8'},
  );
}

void main() {
  group('MobileApi', () {
    test('normalizes the server the user typed', () {
      expect(
        MobileApi.normalizeBaseUrl('truncservis.com'),
        'https://truncservis.com',
      );
      expect(MobileApi.normalizeBaseUrl('HTTPS://x.com/'), 'HTTPS://x.com');
      expect(MobileApi.normalizeBaseUrl('  '), '');
    });

    test('login posts to the module endpoint and parses the session', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode(_loginBody), 200);
        }),
      );

      final session = await api.login(
        login: 'worker@example.com',
        password: 'gizli',
      );

      expect(
        captured.url.toString(),
        'https://test.uzmantem.com/api/mobile/v1/auth/login',
      );
      expect(jsonDecode(captured.body)['login'], 'worker@example.com');
      expect(session.accessToken, 'access-1');
      expect(session.baseUrl, 'https://test.uzmantem.com');
      expect(session.user.employeeId, 7);
    });

    test('databases() reads the server database list', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'jsonrpc': '2.0',
              'result': ['test_uzman', 'saha_demo'],
            }),
            200,
          );
        }),
      );

      expect(await api.databases(), ['saha_demo', 'test_uzman']);
      expect(
        captured.url.toString(),
        'https://test.uzmantem.com/web/database/list',
      );
    });

    test('databases() is empty when the server hides the list', () async {
      final api = MobileApi(
        baseUrl: 'test.uzmantem.com',
        client: MockClient(
          (request) async => _json({
            'jsonrpc': '2.0',
            'error': {
              'code': 0,
              'message': 'Odoo Server Error',
              'data': {'name': 'odoo.exceptions.AccessDenied'},
            },
          }),
        ),
      );

      expect(await api.databases(), isEmpty);
    });

    test('a pinned database travels as X-Odoo-Database', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'test.uzmantem.com',
        database: 'saha_demo',
        client: MockClient((request) async {
          captured = request;
          return http.Response(jsonEncode(_loginBody), 200);
        }),
      );

      final session = await api.login(
        login: 'worker@example.com',
        password: 'gizli',
      );

      expect(captured.headers['X-Odoo-Database'], 'saha_demo');
      expect(session.database, 'saha_demo');
    });

    test('a rejected login surfaces the server message', () async {
      final api = MobileApi(
        baseUrl: 'test.uzmantem.com',
        client: MockClient(
          (request) async => _json({
            'ok': false,
            'error': {
              'code': 'INVALID_CREDENTIALS',
              'message': 'E-posta veya şifre hatalı.',
            },
          }, 401),
        ),
      );

      await expectLater(
        api.login(login: 'x@y.com', password: 'yanlis'),
        throwsA(
          isA<ApiException>()
              .having((error) => error.code, 'code', 'INVALID_CREDENTIALS')
              .having(
                (error) => error.message,
                'message',
                'E-posta veya şifre hatalı.',
              ),
        ),
      );
    });

    test('jobs sends the bearer token and parses the page', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'jobs': [
                  {
                    'id': 5,
                    'reference': 'FO/2026/0005',
                    'subject': 'Kendi isim',
                    'status': 'planned',
                    'start': '2026-12-05 09:00:00',
                    'customer': {
                      'id': 1,
                      'name': 'Musteri A',
                      'phone': '0212',
                      'address': 'Istanbul',
                    },
                    'team': {'id': 1, 'name': 'Ekip 1'},
                  },
                ],
                'pagination': {
                  'page': 1,
                  'page_size': 20,
                  'total': 1,
                  'has_more': false,
                },
              },
            }),
            200,
          );
        }),
      );

      final page = await api.jobs(token: 'access-1');

      expect(captured.headers['Authorization'], 'Bearer access-1');
      expect(captured.url.queryParameters['page_size'], '20');
      expect(page.jobs.single.subject, 'Kendi isim');
      expect(page.jobs.single.customer?.name, 'Musteri A');
      expect(page.hasMore, isFalse);
    });

    test('status update posts the target status', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'id': 5,
                'reference': 'FO/5',
                'subject': 'x',
                'status': 'done',
              },
            }),
            200,
          );
        }),
      );

      final job = await api.updateJobStatus(
        token: 'access-1',
        jobId: 5,
        status: 'done',
      );

      expect(captured.url.path, '/api/mobile/v1/jobs/5/status');
      expect(jsonDecode(captured.body)['status'], 'done');
      expect(job.status, 'done');
      expect(job.isClosed, isTrue);
    });

    test('form endpoints hit the right paths', () async {
      final calls = <String>[];
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          return _json(
            _formPayload(
              status: request.url.path.endsWith('/complete')
                  ? 'completed'
                  : 'new',
            ),
          );
        }),
      );

      await api.jobForms(token: 't', jobId: 5);
      final detail = await api.formDetail(token: 't', formId: 9);
      expect(detail.fields.map((field) => field.name), contains('solution'));

      await api.saveForm(token: 't', formId: 9, values: {'solution': 'x'});
      await api.signForm(
        token: 't',
        formId: 9,
        kind: 'staff',
        name: 'Ali',
        imageBase64: 'abc',
      );
      final completed = await api.completeForm(token: 't', formId: 9);

      expect(completed.status, 'completed');
      expect(calls, [
        'GET /api/mobile/v1/jobs/5/forms',
        'GET /api/mobile/v1/forms/9',
        'POST /api/mobile/v1/forms/9',
        'POST /api/mobile/v1/forms/9/signature',
        'POST /api/mobile/v1/forms/9/complete',
      ]);
    });

    test('lookup maps id/name pairs', () async {
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient(
          (request) async => _json({
            'ok': true,
            'data': {
              'records': [
                {'id': 3, 'name': 'Urun A'},
              ],
            },
          }),
        ),
      );

      final records = await api.lookup(
        token: 't',
        model: 'product.product',
        query: 'a',
      );
      expect(records.single.key, 3);
      expect(records.single.value, 'Urun A');
    });

    test('a network failure becomes a readable error', () async {
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async => throw const SocketishFailure()),
      );

      await expectLater(
        api.jobs(token: 'access-1'),
        throwsA(
          isA<ApiException>().having((error) => error.code, 'code', 'NETWORK'),
        ),
      );
    });

    test('refresh rotates the pair and logout revokes both', () async {
      final calls = <String>[];
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          return _json(_loginBody);
        }),
      );

      final session = await api.refresh(refreshToken: 'refresh-1');
      expect(session.accessToken, 'access-1');
      expect(session.refreshToken, 'refresh-1');
      expect(session.baseUrl, 'https://test.uzmantem.com');

      await api.logout(token: 'access-1', refreshToken: 'refresh-1');

      expect(calls, [
        'POST /api/mobile/v1/auth/refresh',
        'POST /api/mobile/v1/auth/logout',
      ]);
    });

    test('a 401 is transient and must never drop a queued write', () async {
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient(
          (request) async => _json({
            'ok': false,
            'error': {
              'code': 'UNAUTHORIZED',
              'message': 'Oturum geçersiz veya süresi dolmuş.',
            },
          }, 401),
        ),
      );

      await expectLater(
        api.jobs(token: 'expired'),
        throwsA(
          isA<ApiException>()
              .having((error) => error.isUnauthorized, 'isUnauthorized', isTrue)
              .having((error) => error.isTransient, 'isTransient', isTrue),
        ),
      );
    });

    test('a replay carries its idempotency key', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'id': 5,
                'reference': 'FO/5',
                'subject': 'x',
                'status': 'done',
              },
            }),
            200,
          );
        }),
      );

      await api.updateJobStatus(
        token: 'access-1',
        jobId: 5,
        status: 'done',
        clientRequestId: '1700000000000000-0',
      );
      expect(captured.headers['X-Client-Request-Id'], '1700000000000000-0');

      await api.updateJobStatus(token: 'access-1', jobId: 5, status: 'done');
      expect(captured.headers.containsKey('X-Client-Request-Id'), isFalse);
    });
  });

  group('Server timestamps', () {
    test('a naive Odoo datetime is UTC, not device local time', () {
      // fields.Datetime.to_string has no Z; parsing it as local shifted every
      // start/end by the UTC offset on the device.
      final parsed = parseServerDate('2026-12-05 09:00:00');
      expect(parsed, isNotNull);
      expect(parsed!.toUtc(), DateTime.utc(2026, 12, 5, 9));

      expect(
        parseServerDate('2026-12-05T09:00:00Z')!.toUtc(),
        DateTime.utc(2026, 12, 5, 9),
      );
      expect(
        parseServerDate('2026-12-05T09:00:00+03:00')!.toUtc(),
        DateTime.utc(2026, 12, 5, 6),
      );
      expect(parseServerDate(null), isNull);
      expect(parseServerDate(''), isNull);
    });

    test('Job.fromJson uses the UTC-aware parser', () {
      final job = Job.fromJson(const {
        'id': 5,
        'reference': 'FO/5',
        'subject': 'x',
        'status': 'planned',
        'start': '2026-12-05 09:00:00',
      });
      expect(job.start?.toUtc(), DateTime.utc(2026, 12, 5, 9));
    });

    test('a job parses the separate address block and contact', () {
      final job = Job.fromJson(const {
        'id': 5,
        'status': 'progress',
        'customer': {'name': 'Musteri A'},
        'address': {
          'street': 'Baglar Cad. 12',
          'district': 'Kadikoy',
          'city': 'Istanbul',
          'lat': '40.98',
          'lng': 29.03,
        },
        'contact': {'name': 'Ayse T.', 'phone': '555 111 22 33'},
      });

      expect(job.serviceAddress, 'Baglar Cad. 12, Kadikoy, Istanbul');
      expect(job.contact?.name, 'Ayse T.');
      expect(job.latitude, closeTo(40.98, 0.001));
      expect(job.longitude, closeTo(29.03, 0.001));
      expect(job.callPhone, '555 111 22 33');
    });

    test('a job without an address block falls back to the customer', () {
      final job = Job.fromJson(const {
        'id': 5,
        'status': 'progress',
        'customer': {'name': 'M', 'phone': '111', 'address': 'Istanbul'},
      });
      expect(job.serviceAddress, 'Istanbul');
      expect(job.displayAddress, 'Istanbul');
      expect(job.callPhone, '111');
      expect(job.contact, isNull);
    });

    test('an empty contact block inherits the customer phone', () {
      final job = Job.fromJson(const {
        'id': 5,
        'customer': {'name': 'M', 'phone': '222'},
        'address': {'street': 'Sokak'},
        'contact': {'name': 'Ayse'},
      });
      expect(job.contact?.phone, '222');
      expect(job.callPhone, '222');
    });
  });

  group('Optimistic concurrency', () {
    test('a write sends X-Expected-Write-Date only when given', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'id': 5,
                'reference': 'FO/5',
                'subject': 'x',
                'status': 'done',
              },
            }),
            200,
          );
        }),
      );

      await api.updateJobStatus(
        token: 'access-1',
        jobId: 5,
        status: 'done',
        expectedWriteDate: '2026-12-05 09:00:00',
      );
      expect(captured.headers['X-Expected-Write-Date'], '2026-12-05 09:00:00');

      await api.updateJobStatus(token: 'access-1', jobId: 5, status: 'done');
      expect(captured.headers.containsKey('X-Expected-Write-Date'), isFalse);
    });

    test('a 409 CONFLICT carries the current record in details', () async {
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        client: MockClient(
          (request) async => _json({
            'ok': false,
            'error': {
              'code': 'CONFLICT',
              'message': 'Form siz okurken ofiste değişti.',
              'details': {
                'write_date': '2026-12-05 10:00:00',
                'current': {'id': 9, 'status': 'new'},
              },
            },
          }, 409),
        ),
      );

      await expectLater(
        api.saveForm(token: 't', formId: 9, values: const {'solution': 'x'}),
        throwsA(
          isA<ApiException>()
              .having((error) => error.isConflict, 'isConflict', isTrue)
              .having((error) => error.status, 'status', 409)
              .having(
                (error) => error.details?['write_date'],
                'write_date',
                '2026-12-05 10:00:00',
              )
              .having(
                (error) => (error.details?['current'] as Map)['id'],
                'current.id',
                9,
              ),
        ),
      );
    });

    test('write_date is parsed as a raw string on jobs and forms', () {
      final job = Job.fromJson(const {
        'id': 5,
        'reference': 'FO/5',
        'subject': 'x',
        'status': 'planned',
        'write_date': '2026-12-05 09:00:00',
      });
      expect(job.writeDate, '2026-12-05 09:00:00');
      expect(job.copyWith(status: 'progress').writeDate, '2026-12-05 09:00:00');

      final form = FormDetail.fromJson(const {
        'id': 9,
        'reference': 'FOF-9',
        'status': 'new',
        'service_type': '',
        'signed': false,
        'customer_signed': false,
        'staff_signed': false,
        'fields': [],
        'values': {},
        'write_date': '2026-12-05 09:30:00',
      });
      expect(form.writeDate, '2026-12-05 09:30:00');

      final summary = FormSummary.fromJson(const {
        'id': 9,
        'reference': 'FOF-9',
        'status': 'new',
        'service_type': '',
        'signed': false,
        'write_date': '2026-12-05 09:30:00',
      });
      expect(summary.writeDate, '2026-12-05 09:30:00');
    });
  });

  group('forms queue (field_operation_forms_mobile)', () {
    test('asks for my queue and parses the rows', () async {
      late http.Request captured;
      final api = MobileApi(
        baseUrl: 'https://test.uzmantem.com',
        database: 'test_uzman',
        client: MockClient((request) async {
          captured = request;
          return http.Response(
            jsonEncode({
              'ok': true,
              'data': {
                'forms': [
                  {
                    'id': 9,
                    'reference': 'FOF-9',
                    'subject': 'Servis formu',
                    'status': 'new',
                    'service_type': 'pest',
                    'signed': false,
                    'customer': {
                      'id': 3,
                      'name': 'Musteri A',
                      'phone': '0212 000 00 00',
                      'city': 'Istanbul',
                    },
                    'address': {'id': 4, 'name': 'Sube', 'city': 'Kadikoy'},
                    'operation': {
                      'id': 5,
                      'reference': 'FO/5',
                      'subject': 'Isim',
                    },
                    'start_date': '2026-12-05 08:30:00',
                    'write_date': '2026-12-05 08:31:00',
                  },
                ],
                'total': 1,
                'counts': {'new': 1, 'completed': 0},
                'has_more': false,
                'offset': 0,
              },
            }),
            200,
          );
        }),
      );

      final page = await api.formsQueue(token: 'access-1');

      expect(captured.url.path, '/api/mobile/v1/forms');
      expect(captured.url.queryParameters['status'], 'new,completed');
      expect(captured.url.queryParameters['mine'], '1');
      expect(captured.headers['Authorization'], 'Bearer access-1');
      expect(page.total, 1);
      expect(page.countOf('new'), 1);
      expect(page.forms.single.reference, 'FOF-9');
      expect(page.forms.single.customerName, 'Musteri A');
      expect(page.forms.single.city, 'Kadikoy'); // servis adresi daha spesifik
      expect(page.forms.single.operationSubject, 'Isim');
      expect(page.forms.single.isOpen, isTrue);
    });

    test(
      'a server without the module is reported, not shown as empty',
      () async {
        final api = MobileApi(
          baseUrl: 'https://test.uzmantem.com',
          database: 'test_uzman',
          client: MockClient((request) async {
            return http.Response(
              jsonEncode({
                'ok': false,
                'error': {'code': 'NOT_FOUND', 'message': 'Yol bulunamadi.'},
              }),
              404,
            );
          }),
        );

        await expectLater(
          api.formsQueue(token: 'access-1'),
          throwsA(isA<ApiException>()),
        );
      },
    );
  });
}

class SocketishFailure implements Exception {
  const SocketishFailure();
}
