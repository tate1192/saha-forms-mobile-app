import 'package:flutter/foundation.dart';

import '../../core/api/form_models.dart';
import '../../core/api/forms_queue.dart';
import '../../core/api/mobile_api.dart';
import '../../core/api/models.dart';
import '../../core/offline/outbox.dart';
import 'session_store.dart';

/// What came back from a status change: the best known job plus whether it is
/// still waiting for the network.
class StatusResult {
  const StatusResult({required this.job, this.queued = false, this.message});

  final Job job;
  final bool queued;
  final String? message;
}

/// What came back from a form save. A queued save has no server form: the
/// values are in the outbox and the screen keeps showing what the worker typed.
class FormSaveResult {
  const FormSaveResult({this.form, this.queued = false});

  final FormDetail? form;
  final bool queued;
}

/// Owns the signed-in session: restore on start, sign in, sign out.
class AuthController extends ChangeNotifier {
  AuthController({
    required this.apiFactory,
    required this.store,
    this.profiles,
    Outbox? outbox,
  }) : outbox = outbox ?? Outbox(MemoryOutboxStore());

  final MobileApiBase Function(String baseUrl, String database) apiFactory;
  final SessionStore store;

  /// Remembers the last login across sign-outs; null in tests that only care
  /// about the session.
  final LoginProfileStore? profiles;
  final Outbox outbox;

  Session? _session;
  LoginProfile? _profile;
  MobileApiBase? _api;
  String? _error;
  String? _errorCode;
  bool _busy = false;
  bool _restoring = true;
  int _pending = 0;

  Session? get session => _session;
  String? get error => _error;

  /// Machine code of the last failure (`NO_DATABASE`, `INVALID_CREDENTIALS`),
  /// so the form can react differently instead of only printing text.
  String? get errorCode => _errorCode;
  bool get busy => _busy;
  bool get restoring => _restoring;
  bool get isSignedIn => _session != null;

  /// Writes still waiting for the network, for the signed-in worker only.
  int get pendingCount => _pending;

  /// Last server the user signed in to, so the field does not start empty.
  /// Survives sign-out through the remembered login profile.
  String get lastServer => _session?.baseUrl ?? _profile?.server ?? '';

  /// Last e-mail that signed in, pre-filled on the login screen after a
  /// sign-out, like the browser's password manager.
  String get lastLogin => _session?.user.login ?? _profile?.login ?? '';

  /// Database the last successful sign-in resolved to; pre-filling it skips
  /// the database round-trip when the server is unchanged.
  String get lastDatabase => _session?.database ?? _profile?.database ?? '';

  /// True when the worker ticked "Şifremi hatırla" on the last sign-in.
  bool get remembersPassword => _profile?.rememberPassword ?? false;

  /// The remembered password; empty unless [remembersPassword] is set.
  String get savedPassword => remembersPassword ? _profile?.password ?? '' : '';

  /// Database the current session runs on; empty on single-database servers.
  String get database => _session?.database ?? '';

  /// Databases the server offers, so the login screen can pick the only one
  /// without asking. An unreachable or closed-off server yields an empty list.
  Future<List<String>> databases(String server) async {
    final baseUrl = MobileApi.normalizeBaseUrl(server);
    if (baseUrl.isEmpty) return const [];
    try {
      return await apiFactory(baseUrl, '').databases();
    } on ApiException {
      return const [];
    }
  }

  /// True when this device still carries a saved login profile.
  bool get hasSavedLogin => _profile != null;

  /// Forgets the saved login on this device (shared-phone hygiene): the
  /// profile leaves the keystore and the login screen starts empty again.
  /// The live session, if any, is untouched.
  Future<void> forgetLogin() async {
    _profile = null;
    await profiles?.clear();
    notifyListeners();
  }

  Future<void> restore() async {
    _session = await store.read();
    _profile = await profiles?.read();
    if (_session != null) {
      _api = apiFactory(_session!.baseUrl, _session!.database);
      _pending = await outbox.count(userId: _session!.user.id);
    }
    _restoring = false;
    notifyListeners();
  }

  Future<bool> signIn({
    required String server,
    required String login,
    required String password,
    String database = '',
    bool rememberPassword = false,
  }) async {
    _error = null;
    _errorCode = null;
    final baseUrl = MobileApi.normalizeBaseUrl(server);
    if (baseUrl.isEmpty) {
      _error = 'Sunucu adresi zorunlu.';
      notifyListeners();
      return false;
    }

    _busy = true;
    notifyListeners();
    try {
      final api = apiFactory(baseUrl, database);
      final session = await api.login(login: login, password: password);
      _api = api;
      _session = session;
      await store.write(session);
      // Remember what this worker types for the next sign-in, across
      // sign-outs. The password joins only when he asked for it.
      _profile = LoginProfile(
        server: baseUrl,
        login: login.trim(),
        database: database,
        rememberPassword: rememberPassword,
        password: rememberPassword ? password : null,
      );
      await profiles?.write(_profile!);
      _pending = await outbox.count(userId: session.user.id);
      return true;
    } on ApiException catch (caught) {
      _error = caught.message;
      _errorCode = caught.code;
      return false;
    } finally {
      _busy = false;
      notifyListeners();
    }
  }

  Future<void> signOut() async {
    final session = _session;
    final api = _api;
    _session = null;
    _api = null;
    _pending = 0;
    await store.clear();
    // The login profile (server, e-mail, maybe password) is deliberately
    // kept: the worker logs back in without retyping anything.
    notifyListeners();
    // Revoke server-side too. Best effort: the local session is already gone
    // even when there is no signal. The outbox keeps the worker's writes
    // user-scoped, so they wait for that worker instead of leaking to the next.
    if (session == null || api == null) return;
    try {
      await api.logout(
        token: session.accessToken,
        refreshToken: session.refreshToken,
      );
    } on ApiException {
      // Nothing else to do; the token expires on its own.
    }
  }

  /// API bound to the current session; null when signed out.
  MobileApiBase? get api => _api;

  /// Rotates the token pair using the stored refresh token (12h access /
  /// 30d refresh on the server, with rotation). MobileApi keeps the pinned
  /// database on the new Session.
  Future<bool> _refresh() async {
    final session = _session;
    final api = _api;
    if (session == null || api == null || session.refreshToken.isEmpty) {
      return false;
    }
    try {
      final fresh = await api.refresh(refreshToken: session.refreshToken);
      _session = fresh;
      await store.write(fresh);
      notifyListeners();
      return true;
    } on ApiException {
      return false;
    }
  }

  /// Every authenticated call goes through here: a 401 refreshes the session
  /// and retries once, so an expired token never becomes a dead end (and never
  /// causes a queued write to be dropped).
  Future<T> _call<T>(
    Future<T> Function(Session session, MobileApiBase api) body,
  ) async {
    final (session, api) = _bound();
    try {
      return await body(session, api);
    } on ApiException catch (caught) {
      if (!caught.isUnauthorized || !await _refresh()) rethrow;
      final (fresh, api2) = _bound();
      return await body(fresh, api2);
    }
  }

  Future<JobPage> jobs({String? status, int page = 1, int pageSize = 20}) =>
      _call(
        (session, api) => api.jobs(
          token: session.accessToken,
          status: status,
          page: page,
          pageSize: pageSize,
        ),
      );

  Future<Job> jobDetail(int jobId) => _call(
    (session, api) => api.jobDetail(token: session.accessToken, jobId: jobId),
  );

  /// The worker's own form queue (server module `field_operation_forms_mobile`).
  ///
  /// Throws [FormsQueueUnavailable] when the server does not carry the module:
  /// the screen turns that into "sunucu güncel değil" instead of an empty list,
  /// which would look like "bugün işin yok".
  Future<FormsQueuePage> formsQueue({
    String status = 'new,completed',
    String query = '',
    int limit = 30,
    int offset = 0,
    bool mine = true,
  }) => _call((session, api) {
    if (api is! FormsQueueApi) {
      throw const FormsQueueUnavailable();
    }
    // `FormsQueueApi` is a sibling interface, not a parent of `MobileApiBase`,
    // so the analyzer cannot promote: cast once and use the promote-able local.
    final queue = api as FormsQueueApi;
    return queue.formsQueue(
      token: session.accessToken,
      status: status,
      query: query,
      limit: limit,
      offset: offset,
      mine: mine,
    );
  });

  Future<List<FormSummary>> jobForms(int jobId) => _call(
    (session, api) => api.jobForms(token: session.accessToken, jobId: jobId),
  );

  Future<FormDetail> formDetail(int formId) => _call(
    (session, api) =>
        api.formDetail(token: session.accessToken, formId: formId),
  );

  /// Saves the form, or parks it in the outbox when the phone has no signal.
  ///
  /// [expectedWriteDate] is only used for the live call. A queued replay
  /// deliberately omits it: a 409 there would either drop the worker's data
  /// or block the queue forever. Offline conflict resolution is a separate
  /// feature; the queue keeps last-write-wins behaviour, unchanged.
  Future<FormSaveResult> saveForm(
    int formId,
    Map<String, dynamic> values,
    List<Map<String, dynamic>>? lines, {
    String? expectedWriteDate,
  }) async {
    try {
      final form = await _call(
        (session, api) => api.saveForm(
          token: session.accessToken,
          formId: formId,
          values: values,
          lines: lines,
          expectedWriteDate: expectedWriteDate,
        ),
      );
      return FormSaveResult(form: form);
    } on ApiException catch (caught) {
      if (!caught.isOffline) rethrow;
      await outbox.add(OutboxKind.formSave, formId, {
        'values': values,
        'lines': ?lines,
      }, userId: _session!.user.id);
      await _refreshPending();
      return const FormSaveResult(queued: true);
    }
  }

  /// Returns true when the signature reached the server, false when queued.
  Future<bool> signForm({
    required int formId,
    required String kind,
    required String name,
    required String imageBase64,
    String? expectedWriteDate,
  }) async {
    try {
      await _call(
        (session, api) => api.signForm(
          token: session.accessToken,
          formId: formId,
          kind: kind,
          name: name,
          imageBase64: imageBase64,
          expectedWriteDate: expectedWriteDate,
        ),
      );
      return true;
    } on ApiException catch (caught) {
      if (!caught.isOffline) rethrow;
      await outbox.add(OutboxKind.formSignature, formId, {
        'kind': kind,
        'name': name,
        'image': imageBase64,
      }, userId: _session!.user.id);
      await _refreshPending();
      return false;
    }
  }

  /// Returns null when the completion itself had to be queued. The queued
  /// save/signature before it are replayed first, so the server sees the
  /// signatures before completeForm checks them.
  Future<FormDetail?> completeForm(
    int formId, {
    String? expectedWriteDate,
  }) async {
    try {
      return await _call(
        (session, api) => api.completeForm(
          token: session.accessToken,
          formId: formId,
          expectedWriteDate: expectedWriteDate,
        ),
      );
    } on ApiException catch (caught) {
      if (!caught.isOffline) rethrow;
      await outbox.add(
        OutboxKind.formComplete,
        formId,
        <String, dynamic>{},
        userId: _session!.user.id,
      );
      await _refreshPending();
      return null;
    }
  }

  Future<List<MapEntry<int, String>>> lookup(String model, String query) =>
      _call(
        (session, api) =>
            api.lookup(token: session.accessToken, model: model, query: query),
      );

  /// Changes the job status; without a signal the change is queued and the
  /// card is updated locally so the worker sees his tap registered.
  Future<StatusResult> setJobStatus(Job job, String status) async {
    try {
      final updated = await _call(
        (session, api) => api.updateJobStatus(
          token: session.accessToken,
          jobId: job.id,
          status: status,
          expectedWriteDate: job.writeDate,
        ),
      );
      return StatusResult(job: updated);
    } on ApiException catch (caught) {
      if (!caught.isOffline) rethrow;
      await outbox.add(OutboxKind.jobStatus, job.id, {
        'status': status,
        'reference': job.reference,
      }, userId: _session!.user.id);
      await _refreshPending();
      return StatusResult(
        job: job.copyWith(status: status),
        queued: true,
        message: 'Bağlantı yok. İşaretlendi, bağlantı gelince gönderilecek.',
      );
    }
  }

  /// Sends everything waiting in the outbox. Safe to call on every screen open,
  /// app resume and pull to refresh.
  Future<OutboxReport> flushOutbox() async {
    final session = _session;
    final api = _api;
    if (session == null || api == null || _pending == 0) {
      return OutboxReport(pending: _pending);
    }
    var report = await outbox.flush(
      api,
      session.accessToken,
      userId: session.user.id,
    );
    // A 401 stops the replay with the queue intact; refresh and try once more.
    if (report.unauthorized && await _refresh()) {
      final fresh = _session!;
      report = await outbox.flush(
        api,
        fresh.accessToken,
        userId: fresh.user.id,
      );
    }
    _pending = await outbox.count(userId: session.user.id);
    notifyListeners();
    return report;
  }

  (Session, MobileApiBase) _bound() {
    final session = _session;
    final api = _api;
    if (session == null || api == null) {
      throw ApiException('NO_SESSION', 'Oturum yok.');
    }
    return (session, api);
  }

  Future<void> _refreshPending() async {
    final session = _session;
    _pending = session == null
        ? 0
        : await outbox.count(userId: session.user.id);
    notifyListeners();
  }
}
