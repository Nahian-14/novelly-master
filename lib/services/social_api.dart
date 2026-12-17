import 'book_api.dart';
import 'content_api.dart';

/// Things that can be reviewed. The values match the backend route segment.
enum ReviewTarget {
  book('book'),
  publisher('publisher'),
  coverArtist('cover-artist');

  const ReviewTarget(this.path);
  final String path;
}

class Review {
  const Review({
    required this.id,
    required this.reviewerUid,
    required this.reviewerName,
    required this.rating,
    required this.body,
    required this.createdAt,
    this.reviewerImageUrl,
  });

  factory Review.fromJson(Map<String, dynamic> json) => Review(
    id: json['id'] is String ? json['id'] as String : '',
    reviewerUid: json['reviewerUid'] is String
        ? json['reviewerUid'] as String
        : '',
    reviewerName: json['reviewerName'] is String &&
            (json['reviewerName'] as String).isNotEmpty
        ? json['reviewerName'] as String
        : 'Reader',
    reviewerImageUrl: json['reviewerImageUrl'] is String
        ? json['reviewerImageUrl'] as String
        : null,
    rating: json['rating'] is num ? (json['rating'] as num).toInt() : 0,
    body: json['body'] is String ? json['body'] as String : '',
    createdAt:
        DateTime.tryParse(
          json['updatedAt'] is String
              ? json['updatedAt'] as String
              : (json['createdAt'] is String
                    ? json['createdAt'] as String
                    : ''),
        ) ??
        DateTime.now(),
  );

  final String id;
  final String reviewerUid;
  final String reviewerName;
  final String? reviewerImageUrl;
  final int rating;
  final String body;
  final DateTime createdAt;
}

class ReviewPage {
  const ReviewPage({
    required this.average,
    required this.count,
    required this.canReview,
    required this.items,
    this.mine,
  });

  factory ReviewPage.fromJson(Map<String, dynamic> json) {
    final items = json['items'];
    final mine = json['mine'];
    return ReviewPage(
      average: json['average'] is num ? (json['average'] as num).toDouble() : 0,
      count: json['count'] is num ? (json['count'] as num).toInt() : 0,
      canReview: json['canReview'] == true,
      items: items is List
          ? items.whereType<Map<String, dynamic>>().map(Review.fromJson).toList()
          : const [],
      mine: mine is Map<String, dynamic> ? Review.fromJson(mine) : null,
    );
  }

  final double average;
  final int count;
  final bool canReview;
  final List<Review> items;
  final Review? mine;
}

class FollowUser {
  const FollowUser({
    required this.uid,
    required this.name,
    required this.role,
    required this.isFollowing,
    this.profileImageUrl,
  });

  factory FollowUser.fromJson(Map<String, dynamic> json) => FollowUser(
    uid: json['uid'] is String ? json['uid'] as String : '',
    name: json['name'] is String ? json['name'] as String : 'Novelly user',
    role: json['role'] is String ? json['role'] as String : '',
    profileImageUrl: json['profileImageUrl'] is String
        ? json['profileImageUrl'] as String
        : null,
    isFollowing: json['isFollowing'] == true,
  );

  final String uid;
  final String name;
  final String role;
  final String? profileImageUrl;
  final bool isFollowing;
}

/// Reviews, follows and the following feed.
class SocialApi {
  SocialApi({ContentApi? api}) : _api = api ?? ContentApi();

  final ContentApi _api;

  String _reviewPath(ReviewTarget target, String id) =>
      '/api/reviews/${target.path}/${Uri.encodeComponent(id)}';

  Map<String, dynamic> _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    throw const ContentApiException('The backend returned an invalid response.');
  }

  List<Map<String, dynamic>> _list(Object? value) {
    if (value is List) return value.whereType<Map<String, dynamic>>().toList();
    throw const ContentApiException('The backend returned an invalid response.');
  }

  Future<ReviewPage> fetchReviews(
    ReviewTarget target,
    String id, {
    bool topRated = false,
  }) async => ReviewPage.fromJson(
    _map(await _api.get('${_reviewPath(target, id)}?sort=${topRated ? 'top' : 'recent'}')),
  );

  Future<void> saveReview(
    ReviewTarget target,
    String id, {
    required int rating,
    String body = '',
  }) async {
    await _api.put(_reviewPath(target, id), {'rating': rating, 'body': body});
  }

  Future<void> deleteReview(ReviewTarget target, String id) async {
    await _api.request('DELETE', _reviewPath(target, id));
  }

  /// Returns the new follower count.
  Future<int> follow(String uid) async {
    final body = _map(
      await _api.request('PUT', '/api/follows/${Uri.encodeComponent(uid)}'),
    );
    return body['followerCount'] is num
        ? (body['followerCount'] as num).toInt()
        : 0;
  }

  Future<int> unfollow(String uid) async {
    final body = _map(
      await _api.request('DELETE', '/api/follows/${Uri.encodeComponent(uid)}'),
    );
    return body['followerCount'] is num
        ? (body['followerCount'] as num).toInt()
        : 0;
  }

  Future<List<FollowUser>> fetchFollowers(String uid) async => _list(
    await _api.get('/api/profiles/${Uri.encodeComponent(uid)}/followers'),
  ).map(FollowUser.fromJson).toList();

  Future<List<FollowUser>> fetchFollowing(String uid) async => _list(
    await _api.get('/api/profiles/${Uri.encodeComponent(uid)}/following'),
  ).map(FollowUser.fromJson).toList();

  /// Newest published books from people the signed-in user follows.
  Future<List<RemoteBook>> fetchFeed() async =>
      _list(await _api.get('/api/feed')).map(RemoteBook.fromJson).toList();
}
