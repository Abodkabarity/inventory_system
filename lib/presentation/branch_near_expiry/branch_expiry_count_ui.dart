import 'package:flutter/material.dart';
import '../../core/theme/app_colors.dart';

abstract final class CountUi {
  static const ink = AppColors.secondaryColor;
  static const muted = AppColors.subText;
  static const accent = AppColors.primaryColor;
  static const soft = AppColors.backgroundWidget;
  static const line = AppColors.border;
  static const background = Color(0xFFF4FAFE);
  static const navy = AppColors.secondaryColor;
  static const blue = AppColors.primaryColor;
  static const green = Color(0xFF087A52);
  static const fieldLine = Color(0xFFC7DBEA);
  static const panel = Color(0xFFF6FBFF);
  static final primaryDeep = Color.lerp(accent, ink, .32)!;
  static BoxDecoration card() => BoxDecoration(
    color: Colors.white,
    borderRadius: BorderRadius.circular(24),
    border: Border.all(color: const Color(0xFFD7E8F4)),
    boxShadow: [
      BoxShadow(
        color: primaryDeep.withValues(alpha: .10),
        blurRadius: 30,
        offset: const Offset(0, 10),
      ),
    ],
  );
  static InputDecoration input(
    String hint, {
    String? label,
    Widget? prefix,
    Widget? suffix,
  }) => InputDecoration(
    hintText: hint,
    labelText: label,
    floatingLabelBehavior: label == null ? null : FloatingLabelBehavior.always,
    labelStyle: const TextStyle(
      color: ink,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
    floatingLabelStyle: const TextStyle(
      color: ink,
      fontSize: 16,
      fontWeight: FontWeight.w600,
    ),
    hintStyle: TextStyle(color: ink.withValues(alpha: .76), fontSize: 15),
    prefixIcon: prefix,
    suffixIcon: suffix,
    filled: true,
    fillColor: Colors.white,
    isDense: true,
    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 15),
    border: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: fieldLine),
    ),
    enabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: fieldLine),
    ),
    disabledBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: const BorderSide(color: fieldLine),
    ),
    focusedBorder: OutlineInputBorder(
      borderRadius: BorderRadius.circular(11),
      borderSide: BorderSide(color: primaryDeep, width: 2),
    ),
  );
}
