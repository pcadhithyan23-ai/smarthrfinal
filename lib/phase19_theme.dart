import 'package:flutter/material.dart';

ThemeData phase19Theme(BuildContext context) {
  final base = Theme.of(context);
  if (base.brightness == Brightness.dark) {
    return base;
  }
  const blue = Color(0xFF0756B8);
  const ink = Color(0xFF10294B);
  final border = OutlineInputBorder(
    borderRadius: BorderRadius.circular(13),
    borderSide: const BorderSide(color: Color(0xFFD5E4F8)),
  );
  return base.copyWith(
    scaffoldBackgroundColor: const Color(0xFFF1F5FC),
    colorScheme: base.colorScheme.copyWith(primary: blue),
    appBarTheme: base.appBarTheme.copyWith(
      backgroundColor: blue,
      foregroundColor: Colors.white,
    ),
    cardTheme: base.cardTheme.copyWith(
      color: Colors.white,
      elevation: 2,
      shadowColor: const Color(0x140E2954),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Color(0xFFDCE7F5)),
      ),
    ),
    inputDecorationTheme: base.inputDecorationTheme.copyWith(
      filled: true,
      fillColor: Colors.white,
      border: border,
      enabledBorder: border,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    chipTheme: base.chipTheme.copyWith(
      backgroundColor: const Color(0xFFF3F7FD),
      selectedColor: const Color(0xFFDDEAFF),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      labelStyle: const TextStyle(
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
        color: ink,
      ),
      side: const BorderSide(color: Color(0xFFD6E3F5)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(999)),
    ),
    dialogTheme: base.dialogTheme.copyWith(
      backgroundColor: Colors.white,
      surfaceTintColor: Colors.transparent,
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 20),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: const BorderSide(color: Color(0xFFD6E3F5)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: blue,
        foregroundColor: Colors.white,
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: blue,
        side: const BorderSide(color: Color(0xFFCBD5E8)),
        minimumSize: const Size(0, 44),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
      ),
    ),
  );
}
