import 'package:flutter/material.dart';

/// Layered faces and a bevel remain visible even on touch screens. Hover uses
/// a small perspective lift and respects the operating system's motion setting.
class PickingDepthSurface extends StatefulWidget {
  final Widget child;
  final Color color;
  final double radius, depth;
  final bool animate;
  final String? identity;
  const PickingDepthSurface({
    super.key,
    required this.child,
    required this.color,
    this.radius = 24,
    this.depth = 7,
    this.animate = true,
    this.identity,
  });
  @override
  State<PickingDepthSurface> createState() => _PickingDepthSurfaceState();
}

class _PickingDepthSurfaceState extends State<PickingDepthSurface> {
  bool hovered = false;
  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context), c = widget.color;
    return MouseRegion(
      onEnter: (_) => setState(() => hovered = true),
      onExit: (_) => setState(() => hovered = false),
      child: TweenAnimationBuilder<double>(
        tween: Tween(end: hovered && !reduced && widget.animate ? 1 : 0),
        duration: reduced ? Duration.zero : const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
        builder: (context, m, child) => Transform(
          key: widget.identity == null
              ? null
              : ValueKey('depth-${widget.identity}'),
          alignment: Alignment.center,
          transformHitTests: false,
          transform: Matrix4.identity()
            ..setEntry(3, 2, .0008)
            ..translateByDouble(0, -4 * m, 0, 1)
            ..rotateX(.012 * m)
            ..rotateY(-.012 * m)
            ..scaleByDouble(1 + .009 * m, 1 + .009 * m, 1, 1),
          child: Padding(
            padding: EdgeInsets.only(bottom: widget.depth),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  top: widget.depth,
                  bottom: -widget.depth,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(widget.radius),
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Color.lerp(c, Colors.white, .73)!,
                          Color.lerp(c, Colors.white, .38)!,
                        ],
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: c.withValues(alpha: .14 + .05 * m),
                          blurRadius: 24 + 8 * m,
                          offset: Offset(0, 11 + 4 * m),
                        ),
                        const BoxShadow(
                          color: Color(0x090c173b),
                          blurRadius: 5,
                          offset: Offset(0, 3),
                        ),
                      ],
                    ),
                  ),
                ),
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(widget.radius),
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [
                        Colors.white,
                        Color.lerp(c, Colors.white, .975)!,
                        Color.lerp(c, Colors.white, .91)!,
                      ],
                    ),
                    border: Border.all(
                      color: Color.lerp(c, Colors.white, .72)!,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.white.withValues(alpha: .85),
                        blurRadius: 1,
                        offset: const Offset(0, -1),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(widget.radius - 1),
                    child: child,
                  ),
                ),
              ],
            ),
          ),
        ),
        child: widget.child,
      ),
    );
  }
}

class PickingRaisedIcon extends StatelessWidget {
  final Color color;
  final IconData icon;
  final double size;
  const PickingRaisedIcon({
    super.key,
    required this.color,
    required this.icon,
    this.size = 48,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size + 8,
    height: size + 7,
    child: Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: 5,
          top: 6,
          width: size,
          height: size,
          child: Container(
            decoration: BoxDecoration(
              color: Color.lerp(color, Colors.black, .18),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [
                BoxShadow(
                  color: color.withValues(alpha: .21),
                  blurRadius: 13,
                  offset: const Offset(3, 6),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: 0,
          top: 0,
          width: size,
          height: size,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(color, Colors.white, .38)!,
                  color,
                  Color.lerp(color, Colors.black, .08)!,
                ],
              ),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.white.withValues(alpha: .6)),
            ),
            child: Stack(
              children: [
                Positioned(
                  top: 2,
                  left: 4,
                  right: 6,
                  child: Container(
                    height: 14,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      gradient: LinearGradient(
                        colors: [
                          Colors.white.withValues(alpha: .32),
                          Colors.white.withValues(alpha: 0),
                        ],
                      ),
                    ),
                  ),
                ),
                Center(
                  child: Icon(icon, color: Colors.white, size: size * .52),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}

class PickingProgressRing extends StatelessWidget {
  final int done, total;
  final Color color;
  final double size;
  const PickingProgressRing({
    super.key,
    required this.done,
    required this.total,
    required this.color,
    this.size = 53,
  });
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: Stack(
      alignment: Alignment.center,
      children: [
        Container(
          width: size - 9,
          height: size - 9,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            boxShadow: [
              BoxShadow(
                color: color.withValues(alpha: .14),
                blurRadius: 9,
                offset: const Offset(2, 4),
              ),
              const BoxShadow(
                color: Colors.white,
                offset: Offset(-2, -2),
                blurRadius: 4,
              ),
            ],
          ),
        ),
        SizedBox(
          width: size,
          height: size,
          child: CircularProgressIndicator(
            value: total == 0 ? 0 : (done / total).clamp(0, 1),
            strokeWidth: 4.5,
            strokeCap: StrokeCap.round,
            color: color,
            backgroundColor: color.withValues(alpha: .10),
          ),
        ),
        Text(
          '${total == 0 ? 0 : (100 * done / total).round()}%',
          style: TextStyle(
            color: color,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ],
    ),
  );
}
