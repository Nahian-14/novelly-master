import 'package:flutter/material.dart';

import '../services/commission_api.dart';
import '../social/open_profile.dart';

const Color _ink = Color(0xFF173B43);
const Color _gold = Color(0xFFC89543);
const Color _muted = Color(0xFF6E787A);
const Color _paper = Color(0xFFFAF7F2);
const Color _line = Color(0x1F173B43);

/// Commission requests. Artists see requests they received and can accept,
/// complete and mark them paid; clients see what they sent and can cancel.
class CommissionsScreen extends StatefulWidget {
  const CommissionsScreen({super.key, this.asClient = false, this.api});

  final bool asClient;
  final CommissionApi? api;

  @override
  State<CommissionsScreen> createState() => _CommissionsScreenState();
}

class _CommissionsScreenState extends State<CommissionsScreen> {
  late final CommissionApi _api = widget.api ?? CommissionApi();
  CommissionList? _data;
  String? _error;
  bool _loading = true;
  CommissionStatus? _filter;
  final Set<String> _busy = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final data = await _api.fetchMine(asClient: widget.asClient);
      if (!mounted) return;
      setState(() {
        _data = data;
        _loading = false;
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _run(Commission item, Future<Commission> Function() action) async {
    if (_busy.contains(item.id)) return;
    setState(() => _busy.add(item.id));
    try {
      await action();
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(item.id));
    }
  }

  Future<void> _confirmStatus(
    Commission item,
    CommissionStatus status,
    String question,
  ) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(question),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Back'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Yes'),
          ),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await _run(item, () => _api.setStatus(item.id, status));
  }

  String _money(int value) => '৳$value';

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final items = data == null
        ? const <Commission>[]
        : data.items
              .where((item) => _filter == null || item.status == _filter)
              .toList();
    return Scaffold(
      backgroundColor: _paper,
      appBar: AppBar(
        backgroundColor: _paper,
        foregroundColor: _ink,
        elevation: 0,
        title: Text(widget.asClient ? 'My commission requests' : 'Commissions'),
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
          children: [
            if (_loading && data == null)
              const Padding(
                padding: EdgeInsets.only(top: 80),
                child: Center(child: CircularProgressIndicator()),
              ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 40),
                child: Column(
                  children: [
                    Text('Could not load: $_error', textAlign: TextAlign.center),
                    TextButton(onPressed: _load, child: const Text('Retry')),
                  ],
                ),
              ),
            if (data != null) ...[
              if (!widget.asClient) _summary(data.summary),
              const SizedBox(height: 12),
              _filters(),
              const SizedBox(height: 8),
              if (items.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 48),
                  child: Text(
                    data.items.isEmpty
                        ? (widget.asClient
                              ? 'You have not requested any cover art yet.'
                              : 'No commission requests yet. They will show up here.')
                        : 'Nothing in this filter.',
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: _muted),
                  ),
                ),
              for (final item in items) _card(item),
            ],
          ],
        ),
      ),
    );
  }

  Widget _summary(CommissionSummary s) {
    Widget tile(String label, String value, {Color color = _ink}) => Expanded(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 8),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _line),
        ),
        child: Column(
          children: [
            FittedBox(
              child: Text(
                value,
                style: TextStyle(
                  color: color,
                  fontSize: 19,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
            const SizedBox(height: 2),
            Text(
              label,
              textAlign: TextAlign.center,
              style: const TextStyle(color: _muted, fontSize: 11),
            ),
          ],
        ),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            tile('New', '${s.requested}'),
            const SizedBox(width: 8),
            tile('In progress', '${s.accepted}'),
            const SizedBox(width: 8),
            tile('Completed', '${s.fulfilled}'),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            tile('Paid so far', _money(s.earned), color: const Color(0xFF2E7D4F)),
            const SizedBox(width: 8),
            tile('Done, awaiting payment', _money(s.unpaid), color: _gold),
          ],
        ),
      ],
    );
  }

  Widget _filters() {
    final options = <CommissionStatus?>[
      null,
      CommissionStatus.requested,
      CommissionStatus.accepted,
      CommissionStatus.fulfilled,
      CommissionStatus.declined,
    ];
    return SizedBox(
      height: 38,
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final option in options)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: ChoiceChip(
                label: Text(option?.label ?? 'All'),
                selected: _filter == option,
                onSelected: (_) => setState(() => _filter = option),
              ),
            ),
        ],
      ),
    );
  }

  Widget _card(Commission item) {
    final busy = _busy.contains(item.id);
    final otherName = widget.asClient ? item.artistName : item.clientName;
    final otherUid = widget.asClient ? item.artistUid : item.clientUid;
    return Container(
      margin: const EdgeInsets.only(top: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _line),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  item.title,
                  style: const TextStyle(
                    color: _ink,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Text(
                _money(item.price),
                style: const TextStyle(
                  color: _gold,
                  fontSize: 16,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          InkWell(
            onTap: () => openProfileByUid(context, otherUid),
            child: Text(
              '${widget.asClient ? 'Artist' : 'From'}: $otherName'
              '${!widget.asClient && item.clientRole.isNotEmpty ? ' · ${item.clientRole}' : ''}',
              style: const TextStyle(
                color: _ink,
                decoration: TextDecoration.underline,
                fontSize: 13,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${item.format} · ${item.deliverySpeed}',
            style: const TextStyle(color: _muted, fontSize: 12),
          ),
          if (item.concept.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(item.concept, style: const TextStyle(fontSize: 13, height: 1.35)),
          ],
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              _chip(item.status.label, _statusColor(item.status)),
              if (item.status == CommissionStatus.accepted ||
                  item.status == CommissionStatus.fulfilled)
                _chip(item.paid ? 'Paid' : 'Not paid yet',
                    item.paid ? const Color(0xFF2E7D4F) : _muted),
            ],
          ),
          if (busy)
            const Padding(
              padding: EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(),
            )
          else
            ..._actions(item),
        ],
      ),
    );
  }

  List<Widget> _actions(Commission item) {
    final buttons = <Widget>[];
    if (widget.asClient) {
      if (item.status == CommissionStatus.requested) {
        buttons.add(
          OutlinedButton(
            onPressed: () => _confirmStatus(
              item,
              CommissionStatus.cancelled,
              'Cancel this request?',
            ),
            child: const Text('Cancel request'),
          ),
        );
      }
    } else {
      if (item.status == CommissionStatus.requested) {
        buttons.addAll([
          FilledButton(
            onPressed: () => _run(
              item,
              () => _api.setStatus(item.id, CommissionStatus.accepted),
            ),
            style: FilledButton.styleFrom(backgroundColor: _ink),
            child: const Text('Accept'),
          ),
          OutlinedButton(
            onPressed: () => _confirmStatus(
              item,
              CommissionStatus.declined,
              'Decline this request?',
            ),
            child: const Text('Decline'),
          ),
        ]);
      } else if (item.status == CommissionStatus.accepted) {
        buttons.add(
          FilledButton(
            onPressed: () => _confirmStatus(
              item,
              CommissionStatus.fulfilled,
              'Mark as completed? ${item.clientName} will appear in your '
                  '"Worked with" list.',
            ),
            style: FilledButton.styleFrom(backgroundColor: _ink),
            child: const Text('Mark completed'),
          ),
        );
      }
      if (item.status == CommissionStatus.accepted ||
          item.status == CommissionStatus.fulfilled) {
        buttons.add(
          OutlinedButton(
            onPressed: () => _run(item, () => _api.setPaid(item.id, !item.paid)),
            child: Text(item.paid ? 'Mark as unpaid' : 'Mark as paid'),
          ),
        );
      }
    }
    if (buttons.isEmpty) return const [];
    return [
      const SizedBox(height: 10),
      Wrap(spacing: 8, runSpacing: 6, children: buttons),
    ];
  }

  Color _statusColor(CommissionStatus status) => switch (status) {
    CommissionStatus.requested => _gold,
    CommissionStatus.accepted => const Color(0xFF2B6C8F),
    CommissionStatus.fulfilled => const Color(0xFF2E7D4F),
    CommissionStatus.declined || CommissionStatus.cancelled => _muted,
  };

  Widget _chip(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.12),
      borderRadius: BorderRadius.circular(20),
    ),
    child: Text(
      label,
      style: TextStyle(color: color, fontSize: 11.5, fontWeight: FontWeight.w700),
    ),
  );
}
