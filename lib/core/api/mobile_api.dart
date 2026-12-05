import 'dart:convert';

import 'package:http/http.dart' as http;

import 'form_models.dart';
import 'forms_queue.dart';
import 'models.dart';

/// A failed API call, already carrying the message to show to the user.
class ApiException implements Exception {
  ApiException(this.code, this.message, {this.status = 0, this.details});

  final String code;
  final String message;
  final int status;

  /// Extra payload from `error.details`: on a conflict the server puts the
  /// current record and its `write_date` here so the worker can be told what
  /// changed instead of just "request failed".
  final Map<String, dynamic>? details;

  @override
  String toString() => message;

  /// The request never reached the server: no signal, DNS down, timeout.
  /// Safe to queue and replay; anything else was answered by Odoo.
  bool get isOffline => code == 'NETWORK';

  /// The bearer token expired or was revoked. Refreshing the session may fix
  /// it; a queued write must never be dropped for this reason.
  bool get isUnauthorized => status == 401;

  /// The server answered "no" but the reason can go away on its own: auth,
  /// request timeout or rate limiting. Keep the write and retry later.
  bool get isTransient => status == 401 || status == 408 || status == 429;

  /// Optimistic-concurrency refusal: the office edited the record after the
  /// worker loaded it. 409 is also used for closed jobs/forms, hence the code.
  bool get isConflict => code == 'CONFLICT';
}

/// Every call the app makes against the Odoo module `field_operation_mobile`.
abstract class MobileApiBase {
  /// Databases the server publishes on `/web/database/list`.
  ///
  /// Empty means the server hides the list (`list_db = False`) or is not an
  /// Odoo at all; the caller then has to live with the server's own default.
  Future<List<String>> databases();

  Future<Session> login({
    required String login,
    required String password,
    String deviceName,
  });

  /// Rotates the token pair using the stored refresh token.
  Future<Session> refresh({required String refreshToken});

  /// Revokes both tokens server-side on sign out.
  Future<void> logout({required String token, required String refreshToken});

  Future<JobPage> jobs({
    required String token,
    String? status,
    int page,
    int pageSize,
  });

  /// [clientRequestId] is the offline queue's idempotency key. It travels as
  /// `X-Client-Request-Id` so the server can recognise a replay of a write
  /// whose response was lost; it is null for writes made while online.
  ///
  /// [expectedWriteDate] is the `write_date` the worker's screen was loaded
  /// with. The server answers 409 CONFLICT if the office edited the record
  /// meanwhile. Offline replays deliberately leave it null (see README).
  Future<Job> updateJobStatus({
    required String token,
    required int jobId,
    required String status,
    String? clientRequestId,
    String? expectedWriteDate,
  });

  Future<Job> jobDetail({required String token, required int jobId});

  Future<List<FormSummary>> jobForms({
    required String token,
    required int jobId,
  });

  Future<FormDetail> formDetail({required String token, required int formId});

  Future<FormDetail> saveForm({
    required String token,
    required int formId,
    required Map<String, dynamic> values,
    List<Map<String, dynamic>>? lines,
    String? clientRequestId,
    String? expectedWriteDate,
  });

  Future<void> signForm({
    required String token,
    required int formId,
    required String kind,
    required String name,
    required String imageBase64,
    String? clientRequestId,
    String? expectedWriteDate,
  });

  Future<FormDetail> completeForm({
    required String token,
    required int formId,
    String? clientRequestId,
    String? expectedWriteDate,
  });

  Future<List<MapEntry<int, String>>> lookup({
    required String token,
    required String model,
    String query,
  });
}

class MobileApi implements MobileApiBase, FormsQueueApi {
  MobileApi({required String baseUrl, this.database = '', http.Client? client})
    : baseUrl = normalizeBaseUrl(baseUrl),
      _client = client ?? http.Client();

  final String baseUrl;
  final http.Client _client;

  /// Odoo database to pin every request to. Odoo resolves it from the
  /// `X-Odoo-Database` header; without it a server with several databases
  /// answers 404 "No database is selected".
  final String database;

  /// `truncservis.com`, `https://truncservis.com/` → `https://truncservis.com`.
  static String normalizeBaseUrl(String value) {
    var cleaned = value.trim();
    if (cleaned.isEmpty) return '';
    if (!RegExp(r'^https?://', caseSensitive: false).hasMatch(cleaned)) {
      cleaned = 'https://$cleaned';
    }
    while (cleaned.endsWith('/')) {
      cleaned = cleaned.substring(0, cleaned.length - 1);
    }
    return cleaned;
  }

  /// Field networks stall instead of failing. Without a bound, a hanging
  /// request never becomes a NETWORK error and the write never reaches the
  /// offline queue.
  static const _requestTimeout = Duration(seconds: 20);

  Uri _uri(String path) => Uri.parse('$baseUrl/api/mobile/v1$path');

  Map<String, String> _headers(String? token) => {
    'Content-Type': 'application/json',
    if (database.isNotEmpty) 'X-Odoo-Database': database,
    if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
  };

  /// `/web/database/list` is Odoo's own JSON-RPC endpoint; it is the only way
  /// to learn the database name before a session exists.
  @override
  Future<List<String>> databases() async {
    late http.Response response;
    try {
      response = await _client
          .post(
            Uri.parse('$baseUrl/web/database/list'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'jsonrpc': '2.0',
              'method': 'call',
              'params': <String, dynamic>{},
            }),
          )
          .timeout(const Duration(seconds: 10));
    } on Exception {
      throw ApiException(
        'NETWORK',
        'Sunucuya ulaşılamadı. Adresi ve bağlantıyı kontrol et.',
      );
    }
    if (response.statusCode != 200) return const [];
    final Object? payload;
    try {
      payload = jsonDecode(utf8.decode(response.bodyBytes));
    } on Exception {
      return const [];
    }
    // AccessDenied (``list_db = False``) arrives as an ``error`` member.
    if (payload is! Map || payload['result'] is! List) return const [];
    return (payload['result'] as List).whereType<String>().toList()..sort();
  }

  @override
  Future<Session> login({
    required String login,
    required String password,
    String deviceName = 'saha-mobile-app',
  }) async {
    final data = await _send(
      'POST',
      '/auth/login',
      body: {'login': login, 'password': password, 'device_name': deviceName},
    );
    return Session.fromJson(baseUrl, data, database: database);
  }

  @override
  Future<Session> refresh({required String refreshToken}) async {
    final data = await _send(
      'POST',
      '/auth/refresh',
      body: {'refresh_token': refreshToken},
    );
    // Keep the database: the refreshed pair must stay on the same tenant.
    return Session.fromJson(baseUrl, data, database: database);
  }

  @override
  Future<void> logout({
    required String token,
    required String refreshToken,
  }) async {
    await _send(
      'POST',
      '/auth/logout',
      token: token,
      body: {'refresh_token': refreshToken},
    );
  }

  @override
  Future<JobPage> jobs({
    required String token,
    String? status,
    int page = 1,
    int pageSize = 20,
  }) async {
    final query = {
      'page': '$page',
      'page_size': '$pageSize',
      if (status != null && status.isNotEmpty) 'status': status,
    };
    final data = await _send('GET', '/jobs', token: token, query: query);
    return JobPage.fromJson(data);
  }

  @override
  Future<Job> updateJobStatus({
    required String token,
    required int jobId,
    required String status,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    final data = await _send(
      'POST',
      '/jobs/$jobId/status',
      token: token,
      body: {'status': status},
      clientRequestId: clientRequestId,
      expectedWriteDate: expectedWriteDate,
    );
    return Job.fromJson(data);
  }

  @override
  Future<Job> jobDetail({required String token, required int jobId}) async {
    final data = await _send('GET', '/jobs/$jobId', token: token);
    return Job.fromJson(data);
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
    final data = await _send(
      'GET',
      '/forms',
      token: token,
      query: {
        if (status.isNotEmpty) 'status': status,
        if (query.isNotEmpty) 'q': query,
        'limit': '$limit',
        'offset': '$offset',
        'mine': mine ? '1' : '0',
      },
    );
    return FormsQueuePage.fromJson(data);
  }

  @override
  Future<List<FormSummary>> jobForms({
    required String token,
    required int jobId,
  }) async {
    final data = await _send('GET', '/jobs/$jobId/forms', token: token);
    return (data['forms'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => FormSummary.fromJson(item.cast<String, dynamic>()))
        .toList();
  }

  @override
  Future<FormDetail> formDetail({
    required String token,
    required int formId,
  }) async {
    final data = await _send('GET', '/forms/$formId', token: token);
    return FormDetail.fromJson(data);
  }

  @override
  Future<FormDetail> saveForm({
    required String token,
    required int formId,
    required Map<String, dynamic> values,
    List<Map<String, dynamic>>? lines,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    final data = await _send(
      'POST',
      '/forms/$formId',
      token: token,
      body: _saveBody(values, lines),
      clientRequestId: clientRequestId,
      expectedWriteDate: expectedWriteDate,
    );
    return FormDetail.fromJson(data);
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
    await _send(
      'POST',
      '/forms/$formId/signature',
      token: token,
      body: {'kind': kind, 'name': name, 'image': imageBase64},
      clientRequestId: clientRequestId,
      expectedWriteDate: expectedWriteDate,
    );
  }

  @override
  Future<FormDetail> completeForm({
    required String token,
    required int formId,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    final data = await _send(
      'POST',
      '/forms/$formId/complete',
      token: token,
      clientRequestId: clientRequestId,
      expectedWriteDate: expectedWriteDate,
    );
    return FormDetail.fromJson(data);
  }

  @override
  Future<List<MapEntry<int, String>>> lookup({
    required String token,
    required String model,
    String query = '',
  }) async {
    final data = await _send(
      'GET',
      '/meta/lookup',
      token: token,
      query: {'model': model, 'q': query},
    );
    return (data['records'] as List? ?? const [])
        .whereType<Map>()
        .map(
          (item) =>
              MapEntry(item['id'] as int? ?? 0, item['name'] as String? ?? ''),
        )
        .toList();
  }

  Map<String, dynamic> _saveBody(
    Map<String, dynamic> values,
    List<Map<String, dynamic>>? lines,
  ) {
    final body = <String, dynamic>{'values': values};
    if (lines != null) body['lines'] = lines;
    return body;
  }

  Future<Map<String, dynamic>> _send(
    String method,
    String path, {
    String? token,
    Map<String, dynamic>? body,
    Map<String, String>? query,
    String? clientRequestId,
    String? expectedWriteDate,
  }) async {
    final uri = _uri(path).replace(queryParameters: query);
    final headers = _headers(token);
    if (clientRequestId != null && clientRequestId.isNotEmpty) {
      headers['X-Client-Request-Id'] = clientRequestId;
    }
    if (expectedWriteDate != null && expectedWriteDate.isNotEmpty) {
      headers['X-Expected-Write-Date'] = expectedWriteDate;
    }
    late http.Response response;
    try {
      response = method == 'GET'
          ? await _client.get(uri, headers: headers).timeout(_requestTimeout)
          : await _client
                .post(uri, headers: headers, body: jsonEncode(body ?? {}))
                .timeout(_requestTimeout);
    } on Exception {
      throw ApiException(
        'NETWORK',
        'Sunucuya ulaşılamadı. Adresi ve bağlantıyı kontrol et.',
      );
    }
    return _unwrap(response);
  }

  Map<String, dynamic> _unwrap(http.Response response) {
    final body = utf8.decode(response.bodyBytes);
    // Odoo answers HTML when no database could be resolved (several databases
    // and no ``X-Odoo-Database`` header). That is not a broken response: the
    // database name is missing, and the user can supply it.
    if (response.statusCode == 404 &&
        body.contains('No database is selected')) {
      throw ApiException(
        'NO_DATABASE',
        'Sunucuda veritabanı seçili değil. Veritabanı adını yazıp tekrar dene.',
        status: response.statusCode,
      );
    }

    Map<String, dynamic> payload;
    try {
      // Turkish text arrives as UTF-8; ``response.body`` decodes as latin1
      // when the server omits the charset, which mangles every message.
      payload = (jsonDecode(body) as Map).cast<String, dynamic>();
    } on Exception {
      throw ApiException(
        'BAD_RESPONSE',
        'Sunucudan geçersiz yanıt geldi (${response.statusCode}).',
        status: response.statusCode,
      );
    }

    if (payload['ok'] == true) {
      return (payload['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    }

    final error =
        (payload['error'] as Map?)?.cast<String, dynamic>() ?? const {};
    throw ApiException(
      error['code'] as String? ?? 'ERROR',
      error['message'] as String? ?? 'İstek başarısız oldu.',
      status: response.statusCode,
      details: (error['details'] as Map?)?.cast<String, dynamic>(),
    );
  }
}
