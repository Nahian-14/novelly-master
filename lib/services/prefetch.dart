import 'dart:async';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'book_api.dart';
import 'content_api.dart';

/// Warms things up before the user opens a tab: wakes the (free-tier) server
/// and downloads the main lists into [ResponseCache].
class AppPrefetch {
  AppPrefetch._();

  static bool _started = false;
  static bool _warming = false;
  static StreamSubscription<User?>? _subscription;

  /// Call once at app start (after Firebase is initialised).
  static void start() {
    if (_started) return;
    _started = true;
    unawaited(wakeServer());
    try {
      _subscription = FirebaseAuth.instance.authStateChanges().listen((user) {
        if (user != null) unawaited(warm());
      });
    } catch (error) {
      debugPrint('Prefetch could not watch sign-in: $error');
    }
  }

  /// A render.com free server sleeps when idle; any request wakes it.
  static Future<void> wakeServer() async {
    try {
      await http
          .get(ContentApi().uri('/health'))
          .timeout(const Duration(seconds: 60));
    } catch (_) {
      // Only a wake-up call; nothing depends on it.
    }
  }

  /// Downloads what Discover, My Books and the own profile show.
  static Future<void> warm() async {
    if (_warming) return;
    _warming = true;
    try {
      final uid = FirebaseAuth.instance.currentUser?.uid;
      final api = ContentApi();
      await Future.wait<Object?>(<Future<Object?>>[
        BookApi().fetchAllBooks(),
        BookApi().fetchMyBooks(),
        api.get('/api/publisher-books'),
        api.get('/api/profiles?role=Publisher'),
        api.get('/api/profiles?role=Cover%20Artist'),
        if (uid != null) api.get('/api/profiles/${Uri.encodeComponent(uid)}'),
      ].map((future) => future.catchError((_) => null)));
    } catch (error) {
      debugPrint('Prefetch skipped: $error');
    } finally {
      _warming = false;
    }
  }
}
