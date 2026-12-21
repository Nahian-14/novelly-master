import '../main_page/book_detail.dart';

/// A profile connected to another through published books or completed
/// commissions. Built by the backend, never typed in by hand.
class LinkedProfile {
  const LinkedProfile({
    required this.uid,
    required this.name,
    required this.role,
    this.imageUrl,
    this.projects = 1,
  });

  factory LinkedProfile.fromJson(Map<String, dynamic> json) => LinkedProfile(
    uid: json['uid'] is String ? json['uid'] as String : '',
    name: json['name'] is String ? json['name'] as String : 'Novelly user',
    role: json['role'] is String ? json['role'] as String : '',
    imageUrl: json['profileImageUrl'] is String
        ? json['profileImageUrl'] as String
        : null,
    projects: json['projects'] is int ? json['projects'] as int : 1,
  );

  final String uid;
  final String name;
  final String role;
  final String? imageUrl;
  final int projects;

  bool get isPublisher => role == 'Publisher' || role == 'Writer and Publisher';
}

/// A published book that names this profile as its publisher or cover artist.
class LinkedBook {
  const LinkedBook({
    required this.id,
    required this.title,
    required this.authorUid,
    required this.authorName,
    required this.linkedAs,
    this.imageUrl,
    this.year = '',
    this.description = '',
    this.genre = '',
    this.pageCount,
    this.isbn = '',
    this.publication = '',
    this.goodreadsLink = '',
    this.rating = 0,
    this.reviewCount = 0,
  });

  factory LinkedBook.fromJson(Map<String, dynamic> json) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    final published = text('publishedAt');
    return LinkedBook(
      id: text('id'),
      title: text('title'),
      authorUid: text('authorUid'),
      authorName: text('authorName'),
      linkedAs: text('linkedAs'),
      imageUrl: json['imageUrl'] is String ? json['imageUrl'] as String : null,
      year: published.length >= 4 ? published.substring(0, 4) : '',
      description: text('description'),
      genre: text('genre'),
      pageCount: json['pageCount'] is int ? json['pageCount'] as int : null,
      isbn: text('isbn'),
      publication: text('publication'),
      goodreadsLink: text('goodreadsLink'),
      rating: json['ratingAverage'] is num
          ? (json['ratingAverage'] as num).toDouble()
          : 0,
      reviewCount: json['ratingCount'] is int ? json['ratingCount'] as int : 0,
    );
  }

  /// What the book details page needs to open this book (reviews are live).
  BookDetail toDetail() => BookDetail(
    title: title,
    author: authorName.isEmpty ? 'Unknown author' : authorName,
    rating: rating,
    id: id,
    creatorUid: authorUid.isEmpty ? null : authorUid,
    isPublished: true,
    reviewCount: reviewCount,
    pageCount: pageCount,
    genres: genre.isEmpty ? const [] : [genre],
    description: description,
    coverImagePath: imageUrl,
    isbn: isbn.isEmpty ? null : isbn,
    publication: publication.isEmpty ? null : publication,
    goodreadsLink: goodreadsLink.isEmpty ? null : goodreadsLink,
    reviews: const [],
  );

  final String id;
  final String title;
  final String authorUid;
  final String authorName;
  final String linkedAs;
  final String? imageUrl;
  final String year;
  final String description;
  final String genre;
  final int? pageCount;
  final String isbn;
  final String publication;
  final String goodreadsLink;
  final double rating;
  final int reviewCount;
}

List<LinkedProfile> parseLinkedProfiles(Object? value) => value is List
    ? value
          .whereType<Map<String, dynamic>>()
          .map(LinkedProfile.fromJson)
          .where((item) => item.uid.isNotEmpty)
          .toList()
    : const [];

List<LinkedBook> parseLinkedBooks(Object? value) => value is List
    ? value
          .whereType<Map<String, dynamic>>()
          .map(LinkedBook.fromJson)
          .where((item) => item.id.isNotEmpty)
          .toList()
    : const [];
