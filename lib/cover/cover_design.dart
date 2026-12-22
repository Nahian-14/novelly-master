import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../widgets/image_provider_for_path.dart';
import '../widgets/skeleton.dart';

@immutable
class CoverDesign {
  const CoverDesign({
    this.id = '',
    required this.title,
    required this.creator,
    required this.color,
    this.author = '',
    this.year = '',
    this.imageBytes,
    this.imageContentType = 'image/jpeg',
    this.imageUrl,
    this.isDraft = false,
  });

  final String id;
  final String title;
  final String creator;
  final Color color;
  final String author;
  final String year;
  final Uint8List? imageBytes;
  final String imageContentType;
  final String? imageUrl;
  final bool isDraft;

  CoverDesign copyWith({
    String? id,
    String? title,
    String? creator,
    Color? color,
    String? author,
    String? year,
    Uint8List? imageBytes,
    String? imageContentType,
    String? imageUrl,
    bool? isDraft,
  }) => CoverDesign(
    id: id ?? this.id,
    title: title ?? this.title,
    creator: creator ?? this.creator,
    color: color ?? this.color,
    author: author ?? this.author,
    year: year ?? this.year,
    imageBytes: imageBytes ?? this.imageBytes,
    imageContentType: imageContentType ?? this.imageContentType,
    imageUrl: imageUrl ?? this.imageUrl,
    isDraft: isDraft ?? this.isDraft,
  );
}

class CoverArtistWorkspace {
  CoverArtistWorkspace._();

  static final Map<String, CoverArtistWorkspace> _workspaces = {};

  static CoverArtistWorkspace forAccount(
    String accountId, {
    List<CoverDesign> initialCovers = const [],
    List<CoverDesign> initialDrafts = const [],
  }) {
    final key = accountId.trim().isEmpty ? 'local-cover-artist' : accountId;
    return _workspaces.putIfAbsent(key, () {
      final workspace = CoverArtistWorkspace._();
      workspace.covers.addAll(initialCovers);
      workspace.drafts.addAll(initialDrafts);
      return workspace;
    });
  }

  static void clearForTesting() => _workspaces.clear();

  final List<CoverDesign> covers = [];
  final List<CoverDesign> drafts = [];
}

class CoverDesignArtwork extends StatelessWidget {
  const CoverDesignArtwork({
    required this.design,
    this.compact = false,
    this.fit = BoxFit.cover,
    this.fullSize = false,
    super.key,
  });

  final CoverDesign design;
  final bool compact;

  /// Download the original upload instead of a smaller copy (full-screen view).
  final bool fullSize;

  /// `BoxFit.contain` shows the whole picture instead of cropping its edges.
  final BoxFit fit;

  @override
  Widget build(BuildContext context) {
    if (design.imageBytes != null) {
      return Container(
        margin: EdgeInsets.all(compact ? 8 : 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          border: Border.all(color: design.color.withValues(alpha: .48)),
          borderRadius: BorderRadius.circular(compact ? 5 : 7),
        ),
        child: Image.memory(
          design.imageBytes!,
          width: double.infinity,
          height: double.infinity,
          fit: fit,
        ),
      );
    }
    if (design.imageUrl != null && design.imageUrl!.isNotEmpty) {
      return Container(
        margin: EdgeInsets.all(compact ? 8 : 12),
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(
          border: Border.all(color: design.color.withValues(alpha: .48)),
          borderRadius: BorderRadius.circular(compact ? 5 : 7),
        ),
        child: CachedNetworkImage(
          imageUrl: fullSize ? design.imageUrl! : thumbnailUrl(design.imageUrl!),
          width: double.infinity,
          height: double.infinity,
          fit: fit,
          fadeInDuration: const Duration(milliseconds: 150),
          placeholder: (_, _) => const SkeletonBox(radius: 0),
          errorWidget: (_, _, _) => const Icon(Icons.broken_image_outlined),
        ),
      );
    }
    return AspectRatio(
      aspectRatio: compact ? .74 : .7,
      child: Container(
        margin: EdgeInsets.all(compact ? 8 : 12),
        decoration: BoxDecoration(
          color: design.color.withValues(alpha: .12),
          border: Border.all(color: design.color.withValues(alpha: .48)),
          borderRadius: BorderRadius.circular(compact ? 5 : 7),
        ),
        child: Stack(
          children: [
            Positioned.fill(
              child: Padding(
                padding: EdgeInsets.all(compact ? 8 : 12),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: design.color.withValues(alpha: .32),
                    ),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        Icons.auto_awesome_outlined,
                        color: design.color,
                        size: compact ? 18 : 28,
                      ),
                      SizedBox(height: compact ? 7 : 11),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 5),
                        child: Text(
                          design.title,
                          maxLines: compact ? 2 : 3,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: design.color,
                            fontFamily: 'Georgia',
                            fontSize: compact ? 9 : 14,
                            fontWeight: FontWeight.w600,
                            height: 1.15,
                          ),
                        ),
                      ),
                      SizedBox(height: compact ? 5 : 8),
                      Container(
                        width: compact ? 23 : 34,
                        height: 1,
                        color: design.color.withValues(alpha: .65),
                      ),
                      if (!compact) ...[
                        const SizedBox(height: 7),
                        Text(
                          design.creator,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: design.color, fontSize: 9),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            Positioned(
              top: compact ? 3 : 5,
              left: compact ? 3 : 5,
              child: Icon(
                Icons.auto_awesome,
                color: design.color.withValues(alpha: .5),
                size: compact ? 8 : 11,
              ),
            ),
            Positioned(
              right: compact ? 3 : 5,
              bottom: compact ? 3 : 5,
              child: Icon(
                Icons.auto_awesome,
                color: design.color.withValues(alpha: .5),
                size: compact ? 8 : 11,
              ),
            ),
          ],
        ),
      ),
    );
  }
}


/// Opens one cover full-screen so it can be inspected: pinch to zoom, drag to
/// move, double-tap to reset, tap the cross (or swipe back) to close.
Future<void> showCoverViewer(BuildContext context, CoverDesign design) {
  return Navigator.of(context).push(
    PageRouteBuilder<void>(
      opaque: true,
      barrierColor: Colors.black,
      pageBuilder: (_, _, _) => _CoverViewer(design: design),
      transitionsBuilder: (_, animation, _, child) =>
          FadeTransition(opacity: animation, child: child),
    ),
  );
}

class _CoverViewer extends StatefulWidget {
  const _CoverViewer({required this.design});

  final CoverDesign design;

  @override
  State<_CoverViewer> createState() => _CoverViewerState();
}

class _CoverViewerState extends State<_CoverViewer> {
  final _controller = TransformationController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _toggleZoom() {
    final zoomed = _controller.value.getMaxScaleOnAxis() > 1.01;
    _controller.value = zoomed
        ? Matrix4.identity()
        : Matrix4.diagonal3Values(2.5, 2.5, 1);
  }

  @override
  Widget build(BuildContext context) {
    final design = widget.design;
    final byline = [
      if (design.author.isNotEmpty) design.author,
      if (design.year.isNotEmpty) design.year,
    ].join(' · ');
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: GestureDetector(
                onDoubleTap: _toggleZoom,
                child: InteractiveViewer(
                  transformationController: _controller,
                  minScale: 1,
                  maxScale: 6,
                  child: Center(
                    child: CoverDesignArtwork(
                      design: design,
                      fit: BoxFit.contain,
                      fullSize: true,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 4,
              right: 4,
              child: IconButton(
                tooltip: 'Close',
                onPressed: () => Navigator.of(context).maybePop(),
                icon: const Icon(Icons.close_rounded, color: Colors.white),
                style: IconButton.styleFrom(backgroundColor: Colors.black54),
              ),
            ),
            Positioned(
              left: 16,
              right: 16,
              bottom: 12,
              child: IgnorePointer(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      design.title,
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (byline.isNotEmpty)
                      Text(
                        byline,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 13,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
