import 'package:firebase_auth/firebase_auth.dart';
import 'package:flutter/material.dart';

import '../services/social_api.dart';
import '../theme/theme_controller.dart';
import '../services/content_api.dart';
import '../widgets/image_provider_for_path.dart';
import 'open_profile.dart';

const Color _green = Color(0xFF1A454F);
const Color _gold = Color(0xFFE5AE4D);

Color _ink(NovellyThemeData t) => t.isDark ? Colors.white : const Color(0xFF12343B);

String _relative(DateTime date) {
  final days = DateTime.now().difference(date).inDays;
  if (days <= 0) return 'Today';
  if (days == 1) return '1 day ago';
  if (days < 7) return '$days days ago';
  if (days < 30) return '${days ~/ 7} weeks ago';
  if (days < 365) return '${days ~/ 30} months ago';
  return '${days ~/ 365} years ago';
}

class StarRow extends StatelessWidget {
  const StarRow({super.key, required this.rating, this.size = 16});

  final double rating;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: List.generate(5, (index) {
        final diff = rating - index;
        final icon = diff >= 0.75
            ? Icons.star_rounded
            : diff >= 0.25
            ? Icons.star_half_rounded
            : Icons.star_outline_rounded;
        return Icon(icon, color: _gold, size: size);
      }),
    );
  }
}

/// Follow / Following toggle. Updates optimistically and rolls back on error.
class FollowButton extends StatefulWidget {
  const FollowButton({
    super.key,
    required this.uid,
    required this.initialFollowing,
    this.onChanged,
    this.compact = false,
    this.api,
  });

  final String uid;
  final bool initialFollowing;

  /// Called with the new state and the target's new follower count (when known).
  final void Function(bool following, int? followerCount)? onChanged;
  final bool compact;
  final SocialApi? api;

  @override
  State<FollowButton> createState() => _FollowButtonState();
}

class _FollowButtonState extends State<FollowButton> {
  late bool _following = widget.initialFollowing;
  bool _busy = false;

  @override
  void didUpdateWidget(FollowButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid ||
        oldWidget.initialFollowing != widget.initialFollowing) {
      _following = widget.initialFollowing;
    }
  }

  Future<void> _toggle() async {
    if (_busy) return;
    final wanted = !_following;
    setState(() {
      _busy = true;
      _following = wanted;
    });
    try {
      final api = widget.api ?? SocialApi();
      final count = wanted
          ? await api.follow(widget.uid)
          : await api.unfollow(widget.uid);
      widget.onChanged?.call(wanted, count);
    } catch (error) {
      if (!mounted) return;
      setState(() => _following = !wanted);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not update follow: $error')),
      );
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final icon = Icon(
      _following ? Icons.check_rounded : Icons.person_add_alt_1_rounded,
      size: 16,
    );
    final label = Text(_following ? 'Following' : 'Follow');
    final height = widget.compact ? 32.0 : 38.0;
    return SizedBox(
      height: height,
      child: _following
          ? OutlinedButton.icon(
              onPressed: _busy ? null : _toggle,
              icon: icon,
              label: label,
              style: OutlinedButton.styleFrom(
                foregroundColor: _green,
                side: const BorderSide(color: _green),
              ),
            )
          : FilledButton.icon(
              onPressed: _busy ? null : _toggle,
              icon: icon,
              label: label,
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
              ),
            ),
    );
  }
}

/// Rating summary, sort control, review list and write/edit/delete for one target.
class ReviewsSection extends StatefulWidget {
  const ReviewsSection({
    super.key,
    required this.target,
    required this.targetId,
    this.title = 'Reviews',
    this.onChanged,
    this.api,
  });

  final ReviewTarget target;
  final String targetId;
  final String title;

  /// Called after the list (re)loads with the current average and count.
  final void Function(double average, int count)? onChanged;
  final SocialApi? api;

  @override
  State<ReviewsSection> createState() => _ReviewsSectionState();
}

class _ReviewsSectionState extends State<ReviewsSection> {
  late final SocialApi _api = widget.api ?? SocialApi();
  ReviewPage? _page;
  String? _error;
  bool _loading = true;
  bool _topRated = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(ReviewsSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.targetId != widget.targetId ||
        oldWidget.target != widget.target) {
      _load();
    }
  }

  Future<void> _load() async {
    if (widget.targetId.isEmpty) {
      setState(() {
        _loading = false;
        _page = null;
      });
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final page = await _api.fetchReviews(
        widget.target,
        widget.targetId,
        topRated: _topRated,
      );
      if (!mounted) return;
      setState(() {
        _page = page;
        _loading = false;
      });
      widget.onChanged?.call(page.average, page.count);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _error = '$error';
        _loading = false;
      });
    }
  }

  Future<void> _write() async {
    final mine = _page?.mine;
    final result = await showModalBottomSheet<_ReviewDraft>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => _ReviewSheet(initial: mine, title: widget.title),
    );
    if (result == null || !mounted) return;
    try {
      await _api.saveReview(
        widget.target,
        widget.targetId,
        rating: result.rating,
        body: result.body,
      );
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not save your review: $error')),
      );
    }
  }

  Future<void> _delete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Delete your review?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await _api.deleteReview(widget.target, widget.targetId);
      await _load();
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not delete your review: $error')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<NovellyThemeData>(
      valueListenable: NovellyThemeController.instance,
      builder: (context, theme, _) {
        final page = _page;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    widget.title,
                    style: TextStyle(
                      color: _ink(theme),
                      fontSize: 19,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (page != null && page.items.length > 1)
                  PopupMenuButton<bool>(
                    tooltip: 'Sort reviews',
                    icon: Icon(Icons.sort_rounded, color: _ink(theme)),
                    onSelected: (top) {
                      _topRated = top;
                      _load();
                    },
                    itemBuilder: (_) => [
                      CheckedPopupMenuItem(
                        value: false,
                        checked: !_topRated,
                        child: const Text('Most recent'),
                      ),
                      CheckedPopupMenuItem(
                        value: true,
                        checked: _topRated,
                        child: const Text('Highest rated'),
                      ),
                    ],
                  ),
              ],
            ),
            if (page != null) ...[
              Row(
                children: [
                  StarRow(rating: page.average, size: 18),
                  const SizedBox(width: 8),
                  Text(
                    page.count == 0
                        ? 'No reviews yet'
                        : '${page.average.toStringAsFixed(1)} · '
                              '${page.count} ${page.count == 1 ? 'review' : 'reviews'}',
                    style: TextStyle(color: theme.mutedColor, fontSize: 13),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (page.canReview)
                Row(
                  children: [
                    FilledButton.icon(
                      onPressed: _write,
                      icon: Icon(
                        page.mine == null
                            ? Icons.rate_review_outlined
                            : Icons.edit_outlined,
                        size: 16,
                      ),
                      label: Text(
                        page.mine == null ? 'Write a review' : 'Edit your review',
                      ),
                      style: FilledButton.styleFrom(
                        backgroundColor: _green,
                        foregroundColor: Colors.white,
                      ),
                    ),
                    if (page.mine != null) ...[
                      const SizedBox(width: 8),
                      TextButton(
                        onPressed: _delete,
                        child: const Text('Delete'),
                      ),
                    ],
                  ],
                )
              else
                Text(
                  'You can’t review your own work.',
                  style: TextStyle(color: theme.mutedColor, fontSize: 12),
                ),
              const SizedBox(height: 10),
              for (final review in page.items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: _ReviewTile(
                    review: review,
                    isMine: review.reviewerUid == page.mine?.reviewerUid,
                    theme: theme,
                  ),
                ),
            ] else if (_loading)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(child: CircularProgressIndicator()),
              )
            else if (_error != null)
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Could not load reviews: $_error',
                      style: TextStyle(color: theme.mutedColor, fontSize: 12),
                    ),
                  ),
                  TextButton(onPressed: _load, child: const Text('Retry')),
                ],
              ),
          ],
        );
      },
    );
  }
}

class _ReviewTile extends StatelessWidget {
  const _ReviewTile({
    required this.review,
    required this.isMine,
    required this.theme,
  });

  final Review review;
  final bool isMine;
  final NovellyThemeData theme;

  @override
  Widget build(BuildContext context) {
    final image = review.reviewerImageUrl;
    return Container(
      padding: const EdgeInsets.all(11),
      decoration: BoxDecoration(
        color: theme.isDark ? const Color(0xFF11262B) : const Color(0xFFFAFBFB),
        border: Border.all(
          color: _green.withValues(alpha: theme.isDark ? 0.45 : 0.2),
        ),
        borderRadius: BorderRadius.circular(14),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(
            radius: 17,
            backgroundColor: const Color(0xFFE8F1F2),
            backgroundImage: image == null || image.isEmpty
                ? null
                : imageProviderForPath(image),
            child: image == null || image.isEmpty
                ? const Icon(Icons.person, color: _green, size: 20)
                : null,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        isMine ? '${review.reviewerName} (you)' : review.reviewerName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _ink(theme),
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    Text(
                      _relative(review.createdAt),
                      style: TextStyle(color: theme.mutedColor, fontSize: 11),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                StarRow(rating: review.rating.toDouble(), size: 14),
                if (review.body.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(
                    review.body,
                    style: TextStyle(
                      color: theme.isDark ? Colors.white70 : const Color(0xFF55595C),
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ReviewDraft {
  const _ReviewDraft(this.rating, this.body);
  final int rating;
  final String body;
}

class _ReviewSheet extends StatefulWidget {
  const _ReviewSheet({required this.initial, required this.title});

  final Review? initial;
  final String title;

  @override
  State<_ReviewSheet> createState() => _ReviewSheetState();
}

class _ReviewSheetState extends State<_ReviewSheet> {
  late int _rating = widget.initial?.rating ?? 0;
  late final TextEditingController _body = TextEditingController(
    text: widget.initial?.body ?? '',
  );

  @override
  void dispose() {
    _body.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 4, 20, 20 + bottom),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.initial == null ? 'Write a review' : 'Edit your review',
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 10),
          Row(
            children: List.generate(5, (index) {
              final value = index + 1;
              return IconButton(
                tooltip: '$value ${value == 1 ? 'star' : 'stars'}',
                onPressed: () => setState(() => _rating = value),
                icon: Icon(
                  value <= _rating ? Icons.star_rounded : Icons.star_outline_rounded,
                  color: _gold,
                  size: 34,
                ),
              );
            }),
          ),
          TextField(
            controller: _body,
            maxLines: 5,
            minLines: 3,
            maxLength: 2000,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              hintText: 'Share your thoughts (optional)',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: _rating == 0
                  ? null
                  : () => Navigator.pop(
                      context,
                      _ReviewDraft(_rating, _body.text.trim()),
                    ),
              style: FilledButton.styleFrom(
                backgroundColor: _green,
                foregroundColor: Colors.white,
              ),
              child: const Text('Submit'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Follow button plus tappable follower / following counts for one profile.
/// Loads the numbers itself when they aren't supplied.
class FollowBar extends StatefulWidget {
  const FollowBar({
    super.key,
    required this.uid,
    this.initialFollowing,
    this.initialFollowers,
    this.initialFollowingCount,
    this.showButton = true,
  });

  final String uid;
  final bool? initialFollowing;
  final int? initialFollowers;
  final int? initialFollowingCount;
  final bool showButton;

  @override
  State<FollowBar> createState() => _FollowBarState();
}

class _FollowBarState extends State<FollowBar> {
  bool? _following;
  int? _followers;
  int? _followingCount;

  @override
  void initState() {
    super.initState();
    _following = widget.initialFollowing;
    _followers = widget.initialFollowers;
    _followingCount = widget.initialFollowingCount;
    if (_following == null || _followers == null) _load();
  }

  @override
  void didUpdateWidget(FollowBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.uid != widget.uid ||
        oldWidget.initialFollowing != widget.initialFollowing ||
        oldWidget.initialFollowers != widget.initialFollowers ||
        oldWidget.initialFollowingCount != widget.initialFollowingCount) {
      _following = widget.initialFollowing;
      _followers = widget.initialFollowers;
      _followingCount = widget.initialFollowingCount;
      if (_following == null || _followers == null) _load();
    }
  }

  Future<void> _load() async {
    if (widget.uid.isEmpty) return;
    try {
      final result = await ContentApi().get(
        '/api/profiles/${Uri.encodeComponent(widget.uid)}',
      );
      if (result is! Map<String, dynamic> || !mounted) return;
      setState(() {
        _following = result['isFollowing'] == true;
        _followers = result['followerCount'] is int
            ? result['followerCount'] as int
            : 0;
        _followingCount = result['followingCount'] is int
            ? result['followingCount'] as int
            : 0;
      });
    } catch (_) {
      // The counts are decorative; leave them hidden if loading fails.
    }
  }

  void _open(FollowListKind kind) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => FollowListScreen(
          uid: widget.uid,
          kind: kind,
          onOpenProfile: (context, user) => openProfileByUid(context, user.uid),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.uid.isEmpty) return const SizedBox.shrink();
    final isSelf = widget.uid == FirebaseAuth.instance.currentUser?.uid;
    return Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 8,
      children: [
        if (widget.showButton && !isSelf && _following != null)
          FollowButton(
            uid: widget.uid,
            initialFollowing: _following!,
            onChanged: (following, count) => setState(() {
              _following = following;
              if (count != null) _followers = count;
            }),
          ),
        if (_followers != null)
          TextButton(
            onPressed: () => _open(FollowListKind.followers),
            child: Text('${_followers!} ${_followers == 1 ? 'follower' : 'followers'}'),
          ),
        if (_followingCount != null)
          TextButton(
            onPressed: () => _open(FollowListKind.following),
            child: Text('${_followingCount!} following'),
          ),
      ],
    );
  }
}

enum FollowListKind { followers, following }

/// Lists who follows a profile, or who the profile follows.
class FollowListScreen extends StatefulWidget {
  const FollowListScreen({
    super.key,
    required this.uid,
    required this.kind,
    required this.onOpenProfile,
    this.api,
  });

  final String uid;
  final FollowListKind kind;
  final void Function(BuildContext context, FollowUser user) onOpenProfile;
  final SocialApi? api;

  @override
  State<FollowListScreen> createState() => _FollowListScreenState();
}

class _FollowListScreenState extends State<FollowListScreen> {
  late final SocialApi _api = widget.api ?? SocialApi();
  late Future<List<FollowUser>> _future = _fetch();

  Future<List<FollowUser>> _fetch() => widget.kind == FollowListKind.followers
      ? _api.fetchFollowers(widget.uid)
      : _api.fetchFollowing(widget.uid);

  @override
  Widget build(BuildContext context) {
    final title = widget.kind == FollowListKind.followers
        ? 'Followers'
        : 'Following';
    return Scaffold(
      appBar: AppBar(title: Text(title)),
      body: FutureBuilder<List<FollowUser>>(
        future: _future,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }
          if (snapshot.hasError) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Could not load: ${snapshot.error}'),
                    TextButton(
                      onPressed: () => setState(() => _future = _fetch()),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            );
          }
          final users = snapshot.data ?? const [];
          if (users.isEmpty) {
            return Center(child: Text('No ${title.toLowerCase()} yet.'));
          }
          final myUid = FirebaseAuth.instance.currentUser?.uid;
          return ListView.separated(
            itemCount: users.length,
            separatorBuilder: (_, _) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final user = users[index];
              final image = user.profileImageUrl;
              return ListTile(
                onTap: () => widget.onOpenProfile(context, user),
                leading: CircleAvatar(
                  backgroundImage: image == null || image.isEmpty
                      ? null
                      : imageProviderForPath(image),
                  child: image == null || image.isEmpty
                      ? const Icon(Icons.person)
                      : null,
                ),
                title: Text(user.name, overflow: TextOverflow.ellipsis),
                subtitle: Text(user.role),
                trailing: user.uid == myUid
                    ? null
                    : FollowButton(
                        uid: user.uid,
                        initialFollowing: user.isFollowing,
                        compact: true,
                      ),
              );
            },
          );
        },
      ),
    );
  }
}
