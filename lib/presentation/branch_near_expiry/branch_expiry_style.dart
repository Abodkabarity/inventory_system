import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

abstract final class ExpiryStyle {
  static const ink = AppColors.secondaryColor;
  static const muted = Color(0xFF64748B);
  static const teal = Color(0xFF286D8E);
  static const primary = AppColors.primaryColor;
  static const amber = Color(0xFFB87919);
  static const line = Color(0xFFE4ECEF);
  static const background = Color(0xFFF5F7FA);
  static const radius = BorderRadius.all(Radius.circular(16));

  static BoxDecoration card({Color color = Colors.white}) => BoxDecoration(
    color: color,
    borderRadius: radius,
    border: Border.all(color: line),
  );
  static InputDecoration input(String hint, {IconData? icon}) =>
      InputDecoration(
        hintText: hint,
        prefixIcon: icon == null ? null : Icon(icon, size: 20),
        filled: true,
        fillColor: const Color(0xFFF8FAFC),
        isDense: true,
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: line),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: line),
        ),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 14,
          vertical: 16,
        ),
      );
  static String qty(num q) => q == q.roundToDouble()
      ? q.toInt().toString()
      : q.toStringAsFixed(3).replaceFirst(RegExp(r'0+$'), '');
}

class ExpiryBadge extends StatelessWidget {
  final String text;
  final Color color;
  final IconData? icon;
  const ExpiryBadge(
    this.text, {
    super.key,
    this.color = ExpiryStyle.teal,
    this.icon,
  });
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    decoration: BoxDecoration(
      color: color.withValues(alpha: .09),
      borderRadius: BorderRadius.circular(8),
    ),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null) ...[
          Icon(icon, color: color, size: 14),
          const SizedBox(width: 5),
        ],
        Text(
          text,
          style: TextStyle(
            color: color,
            fontSize: 11,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    ),
  );
}
