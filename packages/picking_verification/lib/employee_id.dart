import 'package:flutter/services.dart';

final _nonDigit = RegExp(r'[^0-9]');

// Keep IDs as exact strings, including leading zeros. Bounds match existing APIs.
bool isEmployeeId(String value, {int minLength = 1, int maxLength = 120}) =>
    value.length >= minLength &&
    value.length <= maxLength &&
    !_nonDigit.hasMatch(value);

bool isScannerEmployeeId(String value) =>
    isEmployeeId(value, minLength: 2, maxLength: 80);

class EmployeeIdInputFormatter extends TextInputFormatter {
  final int maxLength;
  const EmployeeIdInputFormatter({this.maxLength = 120});

  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) =>
      newValue.text.isEmpty || isEmployeeId(newValue.text, maxLength: maxLength)
      ? newValue
      : oldValue;
}
