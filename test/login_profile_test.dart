import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:saha_forms_mobile_app/features/auth/session_store.dart';

/// Minimal keystore stand-in: one in-memory record, delete calls counted.
class StubStorage implements FlutterSecureStorage {
  StubStorage(this.raw);

  String? raw;
  int deleteCalls = 0;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    switch (invocation.memberName) {
      case #read:
        return Future<String?>.value(raw);
      case #write:
        raw = invocation.namedArguments[#value] as String?;
        return Future<void>.value();
      case #delete:
        deleteCalls += 1;
        raw = null;
        return Future<void>.value();
    }
    return super.noSuchMethod(invocation);
  }
}

void main() {
  group('SecureLoginProfileStore', () {
    test('a type-broken record is dropped, not thrown (issue #18)', () async {
      // `server: 5` parses fine but the String cast throws a TypeError,
      // which is an Error: the old `on Exception` let it escape and crash
      // AuthController.restore() at boot.
      final storage = StubStorage(jsonEncode({'server': 5, 'login': 'a@b.c'}));
      expect(await SecureLoginProfileStore(storage: storage).read(), isNull);
      expect(storage.deleteCalls, 1);
      expect(storage.raw, isNull);
    });

    test('a non-bool remember_password is dropped', () async {
      final storage = StubStorage(
        jsonEncode({
          'server': 'https://x.com',
          'login': 'a@b.c',
          'remember_password': 'evet',
        }),
      );
      expect(await SecureLoginProfileStore(storage: storage).read(), isNull);
      expect(storage.deleteCalls, 1);
    });

    test('unparseable json is dropped', () async {
      final storage = StubStorage('düz metin');
      expect(await SecureLoginProfileStore(storage: storage).read(), isNull);
      expect(storage.deleteCalls, 1);
    });

    test('a valid record round-trips; clear() removes it', () async {
      final storage = StubStorage(null);
      final store = SecureLoginProfileStore(storage: storage);
      await store.write(
        const LoginProfile(
          server: 'https://x.com',
          login: 'a@b.c',
          database: 'saha',
          rememberPassword: true,
          password: 'gizli',
        ),
      );

      final profile = await store.read();
      expect(profile, isNotNull);
      expect(profile!.server, 'https://x.com');
      expect(profile.login, 'a@b.c');
      expect(profile.database, 'saha');
      expect(profile.rememberPassword, isTrue);
      expect(profile.password, 'gizli');

      await store.clear();
      expect(storage.raw, isNull);
      expect(await store.read(), isNull);
    });

    test(
      'a password written without the opt-in never lands in the record',
      () async {
        final storage = StubStorage(null);
        await SecureLoginProfileStore(storage: storage).write(
          const LoginProfile(
            server: 'https://x.com',
            login: 'a@b.c',
            rememberPassword: false,
            password: 'gizli',
          ),
        );

        expect(jsonDecode(storage.raw!)['password'], isNull);
      },
    );
  });

  group('SecureSessionStore', () {
    test('a type-broken session is dropped instead of thrown', () async {
      final storage = StubStorage(
        jsonEncode({'base_url': 5, 'database': 'saha'}),
      );
      expect(await SecureSessionStore(storage: storage).read(), isNull);
      expect(storage.deleteCalls, 1);
    });
  });
}
