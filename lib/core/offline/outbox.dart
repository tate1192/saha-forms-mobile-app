import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../api/mobile_api.dart';

/// What kind of write is waiting to reach the server.
enum OutboxKind { jobStatus, formSave, formSignature, formComplete }

String _kindName(OutboxKind kind) => kind.name;

OutboxKind? _kindFrom(String? name) {
  for (final kind in OutboxKind.values) {
    if (kind.name == name) return kind;
  }
  return null;
}

/// One write the app could not deliver yet.
///
/// The payload is whatever the endpoint needs; the client never parses it back,
/// it is replayed verbatim and dropped as soon as the server accepts it.
class OutboxItem {
  const OutboxItem({
    required this.id,
    required this.kind,
    required this.targetId,
    required this.payload,
    required this.createdAt,
    this.userId,
    this.attempts = 0,
    this.lastError,
  });

  final String id;
  final OutboxKind kind;
  final int targetId;
  final Map<String, dynamic> payload;
  final DateTime createdAt;

  /// User who queued the write. A shared device must never replay one
  /// worker's pending writes with another worker's token.
  final int? userId;
  final int attempts;
  final String? lastError;

  OutboxItem retried(String error) => OutboxItem(
    id: id,
    kind: kind,
    targetId: targetId,
    payload: payload,
    createdAt: createdAt,
    userId: userId,
    attempts: attempts + 1,
    lastError: error,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': _kindName(kind),
    'target_id': targetId,
    'payload': payload,
    'created_at': createdAt.toIso8601String(),
    'user_id': userId,
    'attempts': attempts,
    'last_error': lastError,
  };

  static OutboxItem? fromJson(Map<String, dynamic> json) {
    final kind = _kindFrom(json['kind'] as String?);
    if (kind == null) return null;
    return OutboxItem(
      id: json['id'] as String? ?? '',
      kind: kind,
      targetId: json['target_id'] as int? ?? 0,
      payload: (json['payload'] as Map?)?.cast<String, dynamic>() ?? const {},
      createdAt:
          DateTime.tryParse(json['created_at'] as String? ?? '') ??
          DateTime.fromMillisecondsSinceEpoch(0),
      userId: json['user_id'] as int?,
      attempts: json['attempts'] as int? ?? 0,
      lastError: json['last_error'] as String?,
    );
  }
}

/// Queue storage. Shared preferences is enough: the queue holds a handful of
/// small writes, and losing one is a bug the user can see, not silent data loss.
abstract class OutboxStore {
  Future<List<OutboxItem>> load();
  Future<void> save(List<OutboxItem> items);
}

class PrefsOutboxStore implements OutboxStore {
  PrefsOutboxStore({Future<SharedPreferences> Function()? prefs})
    : _prefs = prefs ?? SharedPreferences.getInstance;

  static const key = 'saha.mobile.outbox';

  final Future<SharedPreferences> Function() _prefs;

  @override
  Future<List<OutboxItem>> load() async {
    final prefs = await _prefs();
    final raw = prefs.getStringList(key) ?? const [];
    final items = <OutboxItem>[];
    for (final line in raw) {
      try {
        final item = OutboxItem.fromJson(
          (jsonDecode(line) as Map).cast<String, dynamic>(),
        );
        if (item != null) items.add(item);
      } on Exception {
        // A corrupted line must not stop the rest of the queue.
      }
    }
    return items;
  }

  @override
  Future<void> save(List<OutboxItem> items) async {
    final prefs = await _prefs();
    await prefs.setStringList(key, [
      for (final item in items) jsonEncode(item.toJson()),
    ]);
  }
}

class MemoryOutboxStore implements OutboxStore {
  List<OutboxItem> items;

  MemoryOutboxStore([this.items = const []]);

  @override
  Future<List<OutboxItem>> load() async => List.of(items);

  @override
  Future<void> save(List<OutboxItem> value) async => items = List.of(value);
}

/// Outcome of one flush attempt.
class OutboxReport {
  const OutboxReport({
    this.synced = 0,
    this.rejected = const [],
    this.pending = 0,
    this.offline = false,
    this.unauthorized = false,
  });

  final int synced;

  /// Writes the server refused for good (validation, closed job, forbidden).
  /// They are gone from the queue: retrying cannot help.
  final List<String> rejected;

  final int pending;
  final bool offline;

  /// A 401 stopped the replay. The caller should refresh the session and
  /// flush again; the queue itself is intact.
  final bool unauthorized;

  bool get isEmpty => synced == 0 && rejected.isEmpty && pending == 0;
}

class Outbox {
  Outbox(this.store, {DateTime Function()? now}) : _now = now ?? DateTime.now;

  final OutboxStore store;
  final DateTime Function() _now;

  List<OutboxItem> _items = const [];
  bool _loaded = false;
  bool _flushing = false;
  int _seq = 0;

  Future<List<OutboxItem>> pending() async {
    await _ensureLoaded();
    return List.unmodifiable(_items);
  }

  Future<int> count({int? userId}) async {
    await _ensureLoaded();
    return _visibleCount(userId);
  }

  /// Items queued before user scoping existed have no owner. Count them for
  /// whoever is signed in so an upgrade never strands pending writes.
  int _visibleCount(int? userId) => _items
      .where(
        (item) =>
            userId == null || item.userId == null || item.userId == userId,
      )
      .length;

  Future<OutboxItem> add(
    OutboxKind kind,
    int targetId,
    Map<String, dynamic> payload, {
    int? userId,
  }) async {
    await _ensureLoaded();
    final item = OutboxItem(
      // Unique per enqueue: time plus a counter keeps two writes in the same
      // millisecond apart.
      id: '${_now().microsecondsSinceEpoch}-${_seq++}',
      kind: kind,
      targetId: targetId,
      payload: payload,
      createdAt: _now(),
      userId: userId,
    );
    _items = [..._items, item];
    await store.save(_items);
    return item;
  }

  Future<void> remove(String id) async {
    await _ensureLoaded();
    _items = [
      for (final item in _items)
        if (item.id != id) item,
    ];
    await store.save(_items);
  }

  /// Replays the queue oldest first and stops at the first failure that could
  /// resolve itself, so the order the worker tapped things in survives.
  /// Only writes belonging to [userId] are sent on a shared device.
  Future<OutboxReport> flush(
    MobileApiBase api,
    String token, {
    int? userId,
  }) async {
    await _ensureLoaded();
    // App resume, pull-to-refresh and screen open can all fire at once. Two
    // overlapping flushes would replay the same queued write twice.
    if (_flushing) {
      return OutboxReport(pending: _visibleCount(userId));
    }
    _flushing = true;
    try {
      return await _flushItems(api, token, userId: userId);
    } finally {
      _flushing = false;
    }
  }

  Future<OutboxReport> _flushItems(
    MobileApiBase api,
    String token, {
    int? userId,
  }) async {
    var synced = 0;
    final rejected = <String>[];
    for (final item in List.of(_items)) {
      // Another worker's pending writes stay put until that worker signs in.
      if (userId != null && item.userId != null && item.userId != userId) {
        continue;
      }
      try {
        await _dispatch(api, token, item);
        await remove(item.id);
        synced += 1;
      } on ApiException catch (caught) {
        if (caught.isOffline) {
          return OutboxReport(
            synced: synced,
            rejected: rejected,
            pending: _visibleCount(userId),
            offline: true,
          );
        }
        // Token expired. Dropping the write would lose field data; tell the
        // caller to refresh and flush again instead.
        if (caught.isUnauthorized) {
          return OutboxReport(
            synced: synced,
            rejected: rejected,
            pending: _visibleCount(userId),
            unauthorized: true,
          );
        }
        // Permanent 4xx: the server understood and said no. Only these can be
        // dropped; 408/429 and every 5xx are retryable (isTransient).
        if (caught.status >= 400 &&
            caught.status < 500 &&
            !caught.isTransient) {
          await remove(item.id);
          rejected.add(caught.message);
          continue;
        }
        // 5xx, 408, 429 and unknown failures: keep it and stop.
        final index = _items.indexWhere((entry) => entry.id == item.id);
        if (index >= 0) {
          _items[index] = item.retried(caught.message);
          await store.save(_items);
        }
        return OutboxReport(
          synced: synced,
          rejected: rejected,
          pending: _visibleCount(userId),
        );
      }
    }
    return OutboxReport(
      synced: synced,
      rejected: rejected,
      pending: _visibleCount(userId),
    );
  }

  Future<void> _dispatch(
    MobileApiBase api,
    String token,
    OutboxItem item,
  ) async {
    // The queue id is the idempotency key: a replay after a lost response
    // carries the same value, so the server can recognise the duplicate.
    final id = item.id;
    switch (item.kind) {
      case OutboxKind.jobStatus:
        await api.updateJobStatus(
          token: token,
          jobId: item.targetId,
          status: item.payload['status'] as String? ?? '',
          clientRequestId: id,
        );
      case OutboxKind.formSave:
        await api.saveForm(
          token: token,
          formId: item.targetId,
          values:
              (item.payload['values'] as Map?)?.cast<String, dynamic>() ??
              const {},
          lines: (item.payload['lines'] as List?)
              ?.whereType<Map>()
              .map((line) => line.cast<String, dynamic>())
              .toList(),
          clientRequestId: id,
        );
      case OutboxKind.formSignature:
        await api.signForm(
          token: token,
          formId: item.targetId,
          kind: item.payload['kind'] as String? ?? 'customer',
          name: item.payload['name'] as String? ?? '',
          imageBase64: item.payload['image'] as String? ?? '',
          clientRequestId: id,
        );
      case OutboxKind.formComplete:
        await api.completeForm(
          token: token,
          formId: item.targetId,
          clientRequestId: id,
        );
    }
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    _items = await store.load();
    _loaded = true;
  }
}
