import 'package:flutter/material.dart';

/// A softly pulsing grey block shown where content is still loading, so a
/// screen never looks empty while data arrives.
class SkeletonBox extends StatefulWidget {
  const SkeletonBox({this.height, this.width, this.radius = 10, super.key});

  final double? height;
  final double? width;
  final double radius;

  @override
  State<SkeletonBox> createState() => _SkeletonBoxState();
}

class _SkeletonBoxState extends State<SkeletonBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1100),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final base = dark ? const Color(0xFF3A3A3A) : const Color(0xFFE4E0D8);
    final light = dark ? const Color(0xFF4A4A4A) : const Color(0xFFF0ECE4);
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => Container(
        height: widget.height,
        width: widget.width,
        decoration: BoxDecoration(
          color: Color.lerp(base, light, _controller.value),
          borderRadius: BorderRadius.circular(widget.radius),
        ),
      ),
    );
  }
}

/// A grid of [SkeletonBox] book cards (cover + two text lines).
class SkeletonBookGrid extends StatelessWidget {
  const SkeletonBookGrid({
    required this.columns,
    this.count = 6,
    this.spacing = 12,
    this.aspectRatio = 0.95,
    super.key,
  });

  final int columns;
  final int count;
  final double spacing;
  final double aspectRatio;

  @override
  Widget build(BuildContext context) {
    return GridView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: columns,
        crossAxisSpacing: spacing,
        mainAxisSpacing: spacing,
        childAspectRatio: aspectRatio,
      ),
      itemCount: count,
      itemBuilder: (context, _) => const Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: SkeletonBox(width: double.infinity)),
          SizedBox(height: 8),
          SkeletonBox(height: 12, width: 110, radius: 6),
          SizedBox(height: 6),
          SkeletonBox(height: 10, width: 70, radius: 6),
        ],
      ),
    );
  }
}
