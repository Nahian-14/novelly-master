import 'package:firebase_auth/firebase_auth.dart';

/// Last successful GET responses, kept in memory per signed-in user, so a
/// screen can paint instantly with what it showed before and then refresh
/// quietly in the background.
class ResponseCache {
  ResponseCache._();

  static final Map<String, Object?> _store = {};

  static String _key(String path) {
    String uid;
    try {
      uid = FirebaseAuth.instance.currentUser?.uid ?? 'anon';
    } catch (_) {
      uid = 'anon';
    }
    return '$uid|$path';
  }

  static Object? peek(String path) => _store[_key(path)];

  static void put(String path, Object? value) {
    if (value != null) _store[_key(path)] = value;
  }

  static void clear() => _store.clear();
}
