import 'package:flutter/material.dart';

/// Shared contrast rules: dark fills use white; white/transparent buttons black.
abstract final class AppButtonColors {
  static Color foreground(Color? background) =>
      background == null ||
          background.a == 0 ||
          ThemeData.estimateBrightnessForColor(
                Color.alphaBlend(background, Colors.white),
              ) ==
              Brightness.light
      ? Colors.black
      : Colors.white;
  static const plain = ButtonStyle(
    foregroundColor: WidgetStatePropertyAll(Colors.black),
  );
}
