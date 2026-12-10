import 'package:flutter/material.dart';

const pickingMessageDuration = Duration(seconds: 5);

void showPickingSnackBar(
  ScaffoldMessengerState messenger,
  String message, {
  EdgeInsetsGeometry? margin,
  bool success = false,
}) {
  messenger.clearSnackBars();
  messenger.removeCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: pickingMessageDuration,
      backgroundColor: success
          ? const Color(0xff15803d)
          : const Color(0xffb3261e),
      behavior: SnackBarBehavior.floating,
      margin: margin,
      content: Text(
        message,
        style: const TextStyle(
          color: Colors.white,
          fontWeight: FontWeight.w800,
        ),
      ),
    ),
  );
}
