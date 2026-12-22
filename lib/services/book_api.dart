import 'dart:convert';

import 'package:firebase_auth/firebase_auth.dart';
import 'package:http/http.dart' as http;

import 'response_cache.dart';

class BookApiException implements Exception {
  const BookApiException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// A book as stored in the database.
class RemoteBook {
  const RemoteBook({
    required this.id,
    required this.title,
    required this.authorName,
    this.status = 'draft',
    this.creatorUid,
    this.imageUrl,
    this.imageBase64,
    this.description = '',
    this.pageCount,
    this.genre,
    this.isbn = '',
    this.publication = '',
    this.goodreadsLink = '',
    this.shelfCategory = '',
    this.ratingAverage = 0,
    this.ratingCount = 0,
    this.publisherUid,
    this.coverArtistUid,
    this.coverArtistName = '',
  });

  factory RemoteBook.fromJson(Map<String, dynamic> json) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    return RemoteBook(
      id: text('id'),
      title: text('title'),
      authorName: text('authorName'),
      status: text('status').isEmpty ? 'published' : text('status'),
      creatorUid: json['creatorUid'] is String
          ? json['creatorUid'] as String
          : null,
      imageUrl: json['imageUrl'] is String && json['imageUrl']!.isNotEmpty
          ? json['imageUrl'] as String
          : null,
      imageBase64: json['imageBase64'] is String
          ? json['imageBase64'] as String
          : null,
      description: text('description'),
      pageCount: json['pageCount'] is int ? json['pageCount'] as int : null,
      genre: json['genre'] is String ? json['genre'] as String : null,
      isbn: text('isbn'),
      publication: text('publication'),
      goodreadsLink: text('goodreadsLink'),
      shelfCategory: text('shelfCategory'),
      publisherUid: json['publisherUid'] is String
          ? json['publisherUid'] as String
          : null,
      coverArtistUid: json['coverArtistUid'] is String
          ? json['coverArtistUid'] as String
          : null,
      coverArtistName: text('coverArtistName'),
      ratingAverage: json['ratingAverage'] is num
          ? (json['ratingAverage'] as num).toDouble()
          : 0,
      ratingCount: json['ratingCount'] is int
          ? json['ratingCount'] as int
          : 0,
    );
  }

  final String id;
  final String title;
  final String authorName;
  final String status;
  final String? creatorUid;
  final String? imageUrl;
  final String? imageBase64;
  final String description;
  final int? pageCount;
  final String? genre;
  final String isbn;
  final String publication;
  final String goodreadsLink;
  final String shelfCategory;
  final double ratingAverage;
  final int ratingCount;
  final String? publisherUid;
  final String? coverArtistUid;
  final String coverArtistName;
}

class BookApi {
  BookApi({http.Client? client, String? baseUrl})
    : _client = client ?? http.Client(),
      _baseUrl = baseUrl ?? const String.fromEnvironment('API_BASE_URL');

  final http.Client _client;
  final String _baseUrl;

  Uri _uri(String path) {
    final base = Uri.tryParse(_baseUrl);
    if (base == null || !base.hasAuthority) {
      throw const BookApiException(
        'API_BASE_URL is not set. Run Flutter with '
        '--dart-define=API_BASE_URL=http://10.0.2.2:3000',
      );
    }
    return base.resolve(path);
  }

  Future<Map<String, String>> _headers() async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) {
      throw const BookApiException('You are signed out. Please sign in again.');
    }
    final token = await user.getIdToken();
    return {
      'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
    };
  }

  /// Books from the last successful fetch, or null if there was none yet.
  List<RemoteBook>? cachedMyBooks() => _cachedList('/api/books/mine');

  List<RemoteBook>? cachedAllBooks() => _cachedList('/api/books');

  List<RemoteBook>? _cachedList(String path) {
    final body = ResponseCache.peek(path);
    if (body is! List) return null;
    return body
        .whereType<Map<String, dynamic>>()
        .map(RemoteBook.fromJson)
        .toList();
  }

  Future<List<RemoteBook>> fetchMyBooks() => _fetchList('/api/books/mine');

  Future<List<RemoteBook>> fetchAllBooks({String query = ''}) => _fetchList(
    '/api/books${query.trim().isEmpty ? '' : '?q=${Uri.encodeQueryComponent(query.trim())}'}',
  );

  Future<RemoteBook> fetchBook(String id) async {
    final response = await _client
        .get(
          _uri('/api/books/${Uri.encodeComponent(id)}'),
          headers: await _headers(),
        )
        .timeout(const Duration(seconds: 45));
    final body = _decode(response);
    if (body is! Map<String, dynamic>) {
      throw const BookApiException('The backend returned an invalid response.');
    }
    return RemoteBook.fromJson(body);
  }

  Future<RemoteBook> createBook({
    required String title,
    String description = '',
    int? pageCount,
    String? genre,
    String isbn = '',
    String publication = '',
    String goodreadsLink = '',
    String shelfCategory = '',
    String? imageBase64,
    String? imageContentType,
    String? publisherUid,
    String? coverArtistUid,
  }) async {
    final response = await _client
        .post(
          _uri('/api/books'),
          headers: await _headers(),
          body: jsonEncode({
            'title': title,
            'description': description,
            'pageCount': pageCount,
            'genre': genre,
            'isbn': isbn,
            'publication': publication,
            'goodreadsLink': goodreadsLink,
            'shelfCategory': shelfCategory,
            'publisherUid': ?publisherUid,
            'coverArtistUid': ?coverArtistUid,
            'imageBase64': ?imageBase64,
            'imageBase64ContentType': ?imageContentType,
          }),
        )
        .timeout(const Duration(seconds: 45));
    final body = _decode(response);
    if (body is! Map<String, dynamic>) {
      throw const BookApiException('The backend returned an invalid response.');
    }
    return RemoteBook.fromJson(body);
  }

  Future<RemoteBook> publishBook(String id) async {
    final response = await _client
        .patch(
          _uri('/api/books/${Uri.encodeComponent(id)}/publish'),
          headers: await _headers(),
        )
        .timeout(const Duration(seconds: 45));
    final body = _decode(response);
    if (body is! Map<String, dynamic>) {
      throw const BookApiException('The backend returned an invalid response.');
    }
    return RemoteBook.fromJson(body);
  }

  /// Links an existing book to a registered publisher / cover artist.
  /// Pass an empty string to remove a link, or null to leave it unchanged.
  Future<RemoteBook> setBookLinks(
    String id, {
    String? publisherUid,
    String? coverArtistUid,
  }) async {
    final response = await _client
        .patch(
          _uri('/api/books/${Uri.encodeComponent(id)}/links'),
          headers: await _headers(),
          body: jsonEncode({
            'publisherUid': ?publisherUid,
            'coverArtistUid': ?coverArtistUid,
          }),
        )
        .timeout(const Duration(seconds: 45));
    final body = _decode(response);
    if (body is! Map<String, dynamic>) {
      throw const BookApiException('The backend returned an invalid response.');
    }
    return RemoteBook.fromJson(body);
  }

  Future<void> deleteBook(String id) async {
    final response = await _client
        .delete(
          _uri('/api/books/${Uri.encodeComponent(id)}'),
          headers: await _headers(),
        )
        .timeout(const Duration(seconds: 45));
    if (response.statusCode == 204 || response.statusCode == 200) return;
    var message = 'Could not delete the book (HTTP ${response.statusCode}).';
    try {
      final body = jsonDecode(response.body);
      if (body is Map<String, dynamic> && body['error'] is String) {
        message = body['error'] as String;
      }
    } on FormatException {
      // keep the generic message
    }
    throw BookApiException(message);
  }

  Future<List<RemoteBook>> _fetchList(String path) async {
    final response = await _client
        .get(_uri(path), headers: await _headers())
        .timeout(const Duration(seconds: 45));
    final body = _decode(response);
    if (body is! List) {
      throw const BookApiException('The backend returned an invalid response.');
    }
    ResponseCache.put(path, body);
    return body
        .whereType<Map<String, dynamic>>()
        .map(RemoteBook.fromJson)
        .toList();
  }

  Object? _decode(http.Response response) {
    final Object? body;
    try {
      body = jsonDecode(response.body);
    } on FormatException {
      throw BookApiException(
        'The backend returned an invalid response (HTTP ${response.statusCode}).',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final message = body is Map<String, dynamic> ? body['error'] : null;
      throw BookApiException(
        message is String
            ? message
            : 'Database request failed (HTTP ${response.statusCode}).',
      );
    }
    return body;
  }
}
