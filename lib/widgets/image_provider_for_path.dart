import 'dart:io';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/widgets.dart';

import '../services/content_api.dart';

/// Adds `?w=` to our own image URLs so the server sends a smaller copy
/// (covers in grids and lists don't need the full-size upload).
String thumbnailUrl(String url, {int width = 720}) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.path.startsWith('/public/media/')) return url;
  if (uri.queryParameters.containsKey('w')) return url;
  return uri
      .replace(queryParameters: {...uri.queryParameters, 'w': '$width'})
      .toString();
}

/// Network images are cached on the phone's disk, so a cover downloaded once
/// appears instantly next time, even after the app restarts.
ImageProvider<Object> imageProviderForPath(
  String path, {
  bool fullSize = false,
  int width = 720,
}) {
  final uri = Uri.tryParse(path);
  String network(String url) =>
      fullSize ? url : thumbnailUrl(url, width: width);
  if (uri?.hasAuthority == true) return CachedNetworkImageProvider(network(path));
  if (path.startsWith('/public/media/')) {
    return CachedNetworkImageProvider(network(ContentApi().absoluteUrl(path)));
  }
  return FileImage(File(path));
}
