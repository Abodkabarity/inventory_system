import 'package:flutter/material.dart';
import '../../../core/theme/app_colors.dart';
import '../../widgets/dashboard_theme.dart';

abstract final class InventoryExpiryStyle {
  static const ink = Color(0xFF123653);
  static const muted = Color(0xFF607B94);
  static const line = Color(0xFFDCE8F3);
  static const palette = DashboardPalette(
    header: [Color(0xFF123653), Color(0xFF236C9B), Color(0xFF164B79)],
    accent: AppColors.primaryColor,
    wave: Color(0xFF49B8E8),
    edge: Color(0xFFA5E6FF),
    glow: Color(0xFF5BCCF8),
    surface: Color(0xFFF3F8FD),
    border: line,
  );
  static Widget button(
    String label,
    IconData icon,
    VoidCallback? onPressed, {
    Key? key,
    bool primary = false,
  }) => FilledButton.icon(
    key: key,
    onPressed: onPressed,
    icon: Icon(icon, size: 18),
    label: Text(label),
    style: FilledButton.styleFrom(
      foregroundColor: primary ? Colors.white : Colors.black,
      backgroundColor: primary ? const Color(0xFF167DB5) : Colors.white,
      disabledForegroundColor: const Color(0xFF73869A),
      disabledBackgroundColor: const Color(0xFFE5EDF4),
      minimumSize: const Size(0, 40),
      side: primary ? BorderSide.none : const BorderSide(color: line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(11)),
    ),
  );
  static InputDecoration input(String label, IconData icon) => InputDecoration(
    hintText: label,
    prefixIcon: Icon(icon, size: 19, color: muted),
    isDense: true,
    filled: true,
    fillColor: const Color(0xFFF7FAFD),
    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: line),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: line),
    ),
  );
}
