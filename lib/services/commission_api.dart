import 'content_api.dart';

enum CommissionStatus {
  requested,
  accepted,
  declined,
  fulfilled,
  cancelled;

  static CommissionStatus parse(Object? value) => CommissionStatus.values
      .firstWhere((s) => s.name == value, orElse: () => CommissionStatus.requested);

  String get label => switch (this) {
    CommissionStatus.requested => 'New request',
    CommissionStatus.accepted => 'In progress',
    CommissionStatus.declined => 'Declined',
    CommissionStatus.fulfilled => 'Completed',
    CommissionStatus.cancelled => 'Cancelled',
  };
}

class Commission {
  const Commission({
    required this.id,
    required this.artistUid,
    required this.artistName,
    required this.clientUid,
    required this.clientName,
    required this.clientRole,
    required this.title,
    required this.concept,
    required this.format,
    required this.deliverySpeed,
    required this.price,
    required this.status,
    required this.paid,
    required this.createdAt,
  });

  factory Commission.fromJson(Map<String, dynamic> json) {
    String text(String key) => json[key] is String ? json[key] as String : '';
    return Commission(
      id: text('id'),
      artistUid: text('artistUid'),
      artistName: text('artistName'),
      clientUid: text('clientUid'),
      clientName: text('clientName'),
      clientRole: text('clientRole'),
      title: text('title'),
      concept: text('concept'),
      format: text('format'),
      deliverySpeed: text('deliverySpeed'),
      price: json['price'] is num ? (json['price'] as num).toInt() : 0,
      status: CommissionStatus.parse(json['status']),
      paid: json['paid'] == true,
      createdAt: DateTime.tryParse(text('createdAt')) ?? DateTime.now(),
    );
  }

  final String id;
  final String artistUid;
  final String artistName;
  final String clientUid;
  final String clientName;
  final String clientRole;
  final String title;
  final String concept;
  final String format;
  final String deliverySpeed;
  final int price;
  final CommissionStatus status;
  final bool paid;
  final DateTime createdAt;
}

class CommissionSummary {
  const CommissionSummary({
    this.requested = 0,
    this.accepted = 0,
    this.declined = 0,
    this.fulfilled = 0,
    this.earned = 0,
    this.unpaid = 0,
  });

  factory CommissionSummary.fromJson(Map<String, dynamic> json) {
    int n(String key) => json[key] is num ? (json[key] as num).toInt() : 0;
    return CommissionSummary(
      requested: n('requested'),
      accepted: n('accepted'),
      declined: n('declined'),
      fulfilled: n('fulfilled'),
      earned: n('earned'),
      unpaid: n('unpaid'),
    );
  }

  final int requested;
  final int accepted;
  final int declined;
  final int fulfilled;
  final int earned;
  final int unpaid;
}

class CommissionList {
  const CommissionList({required this.items, required this.summary});
  final List<Commission> items;
  final CommissionSummary summary;
}

class CommissionApi {
  CommissionApi({ContentApi? api}) : _api = api ?? ContentApi();

  final ContentApi _api;

  Map<String, dynamic> _map(Object? value) {
    if (value is Map<String, dynamic>) return value;
    throw const ContentApiException('The backend returned an invalid response.');
  }

  Future<Commission> create({
    required String artistUid,
    required String title,
    required String concept,
    required bool isCustomArt,
    required String format,
    required String deliverySpeed,
  }) async => Commission.fromJson(
    _map(
      await _api.post('/api/commissions', {
        'artistUid': artistUid,
        'title': title,
        'concept': concept,
        'isCustomArt': isCustomArt,
        'format': format,
        'deliverySpeed': deliverySpeed,
      }),
    ),
  );

  Future<CommissionList> fetchMine({bool asClient = false}) async {
    final body = _map(
      await _api.get('/api/commissions/mine?as=${asClient ? 'client' : 'artist'}'),
    );
    final items = body['items'];
    return CommissionList(
      items: items is List
          ? items.whereType<Map<String, dynamic>>().map(Commission.fromJson).toList()
          : const [],
      summary: body['summary'] is Map<String, dynamic>
          ? CommissionSummary.fromJson(body['summary'] as Map<String, dynamic>)
          : const CommissionSummary(),
    );
  }

  Future<Commission> setStatus(String id, CommissionStatus status) async =>
      Commission.fromJson(
        _map(
          await _api.patch('/api/commissions/${Uri.encodeComponent(id)}/status', {
            'status': status.name,
          }),
        ),
      );

  Future<Commission> setPaid(String id, bool paid) async => Commission.fromJson(
    _map(
      await _api.patch('/api/commissions/${Uri.encodeComponent(id)}/paid', {
        'paid': paid,
      }),
    ),
  );
}
