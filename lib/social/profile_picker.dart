import 'dart:async';

import 'package:flutter/material.dart';

import '../services/content_api.dart';
import '../widgets/image_provider_for_path.dart';

class PickedProfile {
  const PickedProfile({required this.uid, required this.name, this.imageUrl});
  final String uid;
  final String name;
  final String? imageUrl;
}

typedef ProfileSearch = Future<List<PickedProfile>> Function(String query);

/// Searches registered profiles of one role ('Publisher', 'Writer' or
/// 'Cover Artist'); partial names match.
Future<List<PickedProfile>> searchRegisteredProfiles(
  String role,
  String query,
) async {
  final path = query.isEmpty
      ? '/api/profiles?role=${Uri.encodeQueryComponent(role)}'
      : '/api/profiles?role=${Uri.encodeQueryComponent(role)}'
            '&q=${Uri.encodeQueryComponent(query)}';
  final result = await ContentApi().get(path);
  if (result is! List) {
    throw const ContentApiException('The backend returned an invalid response.');
  }
  return result
      .whereType<Map<String, dynamic>>()
      .where((item) => item['uid'] is String && item['name'] is String)
      .map(
        (item) => PickedProfile(
          uid: item['uid'] as String,
          name: item['name'] as String,
          imageUrl: item['profileImageUrl'] is String
              ? item['profileImageUrl'] as String
              : null,
        ),
      )
      .toList();
}

/// Opens a search dialog and returns the chosen registered profile, or null.
Future<PickedProfile?> pickRegisteredProfile(
  BuildContext context, {
  required String role,
  required String title,
  ProfileSearch? search,
}) => showDialog<PickedProfile>(
  context: context,
  builder: (_) => _ProfilePickerDialog(
    title: title,
    search: search ?? (query) => searchRegisteredProfiles(role, query),
  ),
);

class _ProfilePickerDialog extends StatefulWidget {
  const _ProfilePickerDialog({required this.title, required this.search});

  final String title;
  final ProfileSearch search;

  @override
  State<_ProfilePickerDialog> createState() => _ProfilePickerDialogState();
}

class _ProfilePickerDialogState extends State<_ProfilePickerDialog> {
  final _query = TextEditingController();
  Timer? _debounce;
  int _requestId = 0;
  List<PickedProfile> _matches = const [];
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _run();
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _changed(String _) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 300), _run);
  }

  Future<void> _run() async {
    final id = ++_requestId;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final found = await widget.search(_query.text.trim());
      if (!mounted || id != _requestId) return;
      setState(() {
        _matches = found;
        _loading = false;
      });
    } catch (error) {
      if (!mounted || id != _requestId) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 380,
        height: 360,
        child: Column(
          children: [
            TextField(
              controller: _query,
              autofocus: true,
              onChanged: _changed,
              decoration: const InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: 'Type part of a name',
                isDense: true,
              ),
            ),
            const SizedBox(height: 8),
            if (_loading) const LinearProgressIndicator(minHeight: 2),
            Expanded(
              child: _error != null
                  ? Center(child: Text('Could not search: $_error'))
                  : (!_loading && _matches.isEmpty)
                  ? const Center(child: Text('No registered match found.'))
                  : ListView(
                      children: [
                        for (final match in _matches)
                          ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              backgroundImage:
                                  match.imageUrl == null || match.imageUrl!.isEmpty
                                  ? null
                                  : imageProviderForPath(match.imageUrl!),
                              child:
                                  match.imageUrl == null || match.imageUrl!.isEmpty
                                  ? const Icon(Icons.person_outline)
                                  : null,
                            ),
                            title: Text(match.name),
                            onTap: () => Navigator.of(context).pop(match),
                          ),
                      ],
                    ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
      ],
    );
  }
}
