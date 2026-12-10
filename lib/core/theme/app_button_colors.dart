import 'package:flutter/material.dart';

/// Colored fills use white; white/transparent buttons use black.
abstract final class AppButtonColors {
  static Color foreground(Color? background) =>
      background == null ||
          background.a == 0 ||
          Color.alphaBlend(background, Colors.white) == Colors.white
      ? Colors.black
      : Colors.white;
  static const plain = ButtonStyle(
    foregroundColor: WidgetStatePropertyAll(Colors.black),
  );
}
