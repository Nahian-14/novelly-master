import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../cover/cover_artist_profile.dart';
import '../main_page/writer_profile.dart';
import '../publisher/publisher_profile.dart';
import '../services/content_api.dart';

/// Loads a public profile and opens the screen that matches its role.
Future<void> openProfileByUid(BuildContext context, String uid) async {
  if (uid.isEmpty || uid == FirebaseAuth.instance.currentUser?.uid) return;
  final navigator = Navigator.of(context);
  final messenger = ScaffoldMessenger.of(context);
  try {
    final result = await ContentApi().get(
      '/api/profiles/${Uri.encodeComponent(uid)}',
    );
    if (result is! Map<String, dynamic>) {
      throw const ContentApiException('The backend returned an invalid profile.');
    }
    final role = result['role'];
    final Widget screen;
    if (role == 'Publisher') {
      screen = PublisherProfileScreen(profile: PublisherProfile.fromJson(result));
    } else if (role == 'Cover Artist') {
      screen = CoverArtistProfileScreen(profile: WriterProfile.fromJson(result));
    } else {
      screen = WriterProfileScreen(profile: WriterProfile.fromJson(result));
    }
    await navigator.push(MaterialPageRoute<void>(builder: (_) => screen));
  } catch (error) {
    messenger.showSnackBar(SnackBar(content: Text('Could not open profile: $error')));
  }
}
