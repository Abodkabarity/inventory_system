import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

abstract final class ExpiryDashboard {
  static const ink = Color(0xFF092657);
  static const muted = Color(0xFF425D7D);
  static const line = Color(0xFFCCE4FD);
  static const blue = Color(0xFF0066C7);
  static const primary = AppColors.primaryColor;
  static BoxDecoration panel({BorderRadius? radius}) => BoxDecoration(
    color: Colors.white.withValues(alpha: .95),
    borderRadius: radius ?? BorderRadius.circular(26),
    border: Border.all(color: const Color(0xFFE0EFFF)),
    boxShadow: [
      BoxShadow(
        color: primary.withValues(alpha: .09),
        blurRadius: 22,
        offset: const Offset(0, 7),
      ),
    ],
  );
  static Widget icon(IconData icon, Color color, {double size = 64}) =>
      Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(size * .31),
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color.lerp(color, Colors.white, .33)!, color],
          ),
          border: Border.all(
            color: Colors.white.withValues(alpha: .75),
            width: 1.5,
          ),
          boxShadow: [
            BoxShadow(
              color: color.withValues(alpha: .16),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Icon(icon, color: Colors.white, size: size * .48),
      );
  static Widget button({
    Key? key,
    required String label,
    required IconData icon,
    required VoidCallback? onPressed,
    bool outlined = false,
  }) => Container(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(13),
      gradient: LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: outlined
            ? [Colors.white, const Color(0xFFF5FBFF)]
            : [primary, blue],
      ),
      border: Border.all(
        color: outlined ? line : Colors.white.withValues(alpha: .6),
      ),
      boxShadow: [
        BoxShadow(
          color: blue.withValues(alpha: outlined ? .05 : .18),
          blurRadius: 8,
          offset: const Offset(0, 3),
        ),
      ],
    ),
    child: FilledButton.icon(
      key: key,
      onPressed: onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: Colors.transparent,
        shadowColor: Colors.transparent,
        disabledBackgroundColor: Colors.white.withValues(alpha: .55),
        foregroundColor: outlined ? ink : Colors.white,
        disabledForegroundColor: muted.withValues(alpha: .6),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      icon: Icon(icon, size: 21),
      label: Text(
        label,
        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
      ),
    ),
  );
  static InputDecoration input(String hint, IconData icon) => InputDecoration(
    hintText: hint,
    hintStyle: const TextStyle(color: muted, fontSize: 14),
    prefixIcon: Icon(icon, color: ink, size: 22),
    filled: true,
    fillColor: const Color(0xFFF5FAFF),
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: line),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: line),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(14),
      borderSide: const BorderSide(color: primary, width: 2),
    ),
  );
}

class ExpiryDashboardWaves extends CustomPainter {
  final bool header;
  const ExpiryDashboardWaves({this.header = false});
  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: header
              ? [
                  const Color(0xFFF1FAFF),
                  const Color(0xFFE0F3FF),
                  const Color(0xFF8BCFF8),
                ]
              : [const Color(0xFFF9FCFF), const Color(0xFFF2FAFF)],
        ).createShader(rect),
    );
    final w = size.width, h = size.height;
    final path = Path();
    if (header) {
      path.moveTo(w * .41, h);
      path.cubicTo(w * .52, -h * .3, w * .57, h * 1.25, w * .71, 0);
      path.lineTo(w, 0);
      path.lineTo(w, h);
      path.close();
    } else {
      path.moveTo(w * .46, h);
      path.cubicTo(w * .65, h - 130, w * .76, h + 100, w, h - 110);
      path.lineTo(w, h);
      path.close();
    }
    canvas.drawPath(
      path,
      Paint()
        ..shader = const LinearGradient(
          colors: [Color(0x334EB0DE), Color(0x664EB0DE)],
        ).createShader(rect),
    );
    final line = Path();
    if (header) {
      line.moveTo(w * .54, h);
      line.cubicTo(w * .63, h * .05, w * .67, h * 1.2, w * .75, 0);
    } else {
      line.moveTo(w * .52, h);
      line.cubicTo(w * .7, h - 85, w * .82, h + 25, w, h - 85);
    }
    canvas.drawPath(
      line,
      Paint()
        ..color = Colors.white.withValues(alpha: .9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant ExpiryDashboardWaves oldDelegate) =>
      header != oldDelegate.header;
}
