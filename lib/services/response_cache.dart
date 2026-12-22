import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Last successful GET responses, kept per signed-in user, in memory and on
/// the phone. A screen paints instantly from what it showed before (even right
/// after the app is reopened) and then refreshes quietly in the background.
class ResponseCache {
  ResponseCache._();

  static const _prefix = 'rc|';
  static const _maxEntryChars = 1500000;

  static final Map<String, Object?> _store = {};
  static SharedPreferences? _prefs;

  /// Loads what earlier runs saved. Call once before `runApp`; failing is fine.
  static Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _prefs = prefs;
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_prefix)) continue;
        final raw = prefs.getString(key);
        if (raw == null) continue;
        try {
          _store[key.substring(_prefix.length)] = jsonDecode(raw);
        } on FormatException {
          await prefs.remove(key);
        }
      }
    } catch (error) {
      debugPrint('Response cache could not load: $error');
    }
  }

  static String _key(String path) {
    String uid;
    try {
      uid = FirebaseAuth.instance.currentUser?.uid ?? 'anon';
    } catch (_) {
      uid = 'anon';
    }
    return '$uid|$path';
  }

  /// Only public catalogue data and profiles are saved to the phone; chats,
  /// commissions and other private responses stay in memory only.
  static bool _persistable(String path) =>
      path.startsWith('/api/books') ||
      path.startsWith('/api/publisher-books') ||
      path.startsWith('/api/profiles');

  static Object? peek(String path) => _store[_key(path)];

  static void put(String path, Object? value) {
    if (value == null) return;
    final key = _key(path);
    _store[key] = value;
    final prefs = _prefs;
    if (prefs == null || !_persistable(path)) return;
    try {
      final encoded = jsonEncode(value);
      if (encoded.length <= _maxEntryChars) {
        prefs.setString('$_prefix$key', encoded);
      }
    } catch (_) {
      // Saving to the phone is a bonus; the in-memory copy still works.
    }
  }

  /// Forgets everything (memory and phone), e.g. on sign-out.
  static Future<void> clear() async {
    _store.clear();
    final prefs = _prefs;
    if (prefs == null) return;
    for (final key in prefs.getKeys().where((k) => k.startsWith(_prefix))) {
      await prefs.remove(key);
    }
  }
}
