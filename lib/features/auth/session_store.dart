import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../../core/api/models.dart';

abstract class SessionStore {
  Future<Session?> read();
  Future<void> write(Session session);
  Future<void> clear();
}

/// Tokens live in the platform keystore (Keychain / EncryptedSharedPreferences),
/// never in shared preferences: a rooted phone or a backup must not hand them
/// over.
class SecureSessionStore implements SessionStore {
  SecureSessionStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'saha.mobile.session';
  final FlutterSecureStorage _storage;

  @override
  Future<Session?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('session');
      final json = decoded.cast<String, dynamic>();
      // A type-broken entry (e.g. `base_url: 5`) throws a TypeError, which is
      // an Error not an Exception: catch broadly, drop the record, never let
      // a corrupt keystore value crash the app on boot.
      if (json['base_url'] is! String ||
          (json['database'] != null && json['database'] is! String)) {
        throw const FormatException('session fields');
      }
      return Session.fromStored(json);
    } on Object {
      await _storage.delete(key: _key);
      return null;
    }
  }

  @override
  Future<void> write(Session session) =>
      _storage.write(key: _key, value: jsonEncode(session.toJson()));

  @override
  Future<void> clear() => _storage.delete(key: _key);
}

/// The last login the worker used, kept apart from the session so it survives
/// sign-out: the login screen arrives filled in (server, e-mail, database and,
/// only if he ticked "Şifremi hatırla", the password) instead of empty.
class LoginProfile {
  const LoginProfile({
    required this.server,
    required this.login,
    this.database = '',
    this.rememberPassword = false,
    this.password,
  });

  /// Normalized base url the sign-in succeeded against.
  final String server;
  final String login;
  final String database;
  final bool rememberPassword;

  /// Only set while [rememberPassword] is true.
  final String? password;
}

abstract class LoginProfileStore {
  Future<LoginProfile?> read();
  Future<void> write(LoginProfile profile);

  /// Forgets the saved login entirely (the "kayıtlı girişi sil" action):
  /// a shared phone must be able to drop the previous worker's credentials.
  Future<void> clear();
}

/// Same keystore as the session: a remembered password must not land in plain
/// shared preferences. `signOut` never touches this entry.
class SecureLoginProfileStore implements LoginProfileStore {
  SecureLoginProfileStore({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  static const _key = 'saha.mobile.login_profile';
  final FlutterSecureStorage _storage;

  @override
  Future<LoginProfile?> read() async {
    final raw = await _storage.read(key: _key);
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) throw const FormatException('profile');
      final json = decoded.cast<String, dynamic>();
      // Types are checked per field: a broken value (`server: 5`) would make
      // the cast below throw a TypeError, which is an Error, not an Exception
      // — restore() must never crash the app at boot over a corrupt record.
      final server = json['server'];
      final login = json['login'];
      final database = json['database'];
      final remember = json['remember_password'];
      final password = json['password'];
      if (server is! String ||
          login is! String ||
          (database != null && database is! String) ||
          (remember != null && remember is! bool) ||
          (password != null && password is! String)) {
        throw const FormatException('profile fields');
      }
      return LoginProfile(
        server: server,
        login: login,
        database: database ?? '',
        rememberPassword: remember ?? false,
        password: password,
      );
    } on Object {
      await _storage.delete(key: _key);
      return null;
    }
  }

  @override
  Future<void> clear() => _storage.delete(key: _key);

  @override
  Future<void> write(LoginProfile profile) => _storage.write(
    key: _key,
    value: jsonEncode({
      'server': profile.server,
      'login': profile.login,
      'database': profile.database,
      'remember_password': profile.rememberPassword,
      // The password is stored only while the worker opted in; writing the
      // profile again with the tick off drops it.
      if (profile.rememberPassword && profile.password != null)
        'password': profile.password,
    }),
  );
}
