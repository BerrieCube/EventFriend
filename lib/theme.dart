/// Gedeeld uiterlijk van EventFriend en NoteFriend: donker met amber.
library;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_quill/flutter_quill.dart'
    show FlutterQuillLocalizations;

import 'theme_fields.dart';

const amber = Color(0xFFEF9F27);
const bg = Color(0xFF0F1012);
const card = Color(0xFF1B1C1F);
const line = Color(0xFF45464C); // randen van invulvelden

const supportedLocales = [Locale('nl'), Locale('en')];

const localizationsDelegates = <LocalizationsDelegate<dynamic>>[
  GlobalMaterialLocalizations.delegate,
  GlobalCupertinoLocalizations.delegate,
  GlobalWidgetsLocalizations.delegate,
  FlutterQuillLocalizations.delegate,
];

ThemeData appTheme() {
  final scheme = ColorScheme.fromSeed(
    seedColor: amber,
    brightness: Brightness.dark,
  ).copyWith(
    primary: amber,
    onPrimary: const Color(0xFF412402),
    surface: bg,
    surfaceContainerLowest: bg,
    surfaceContainerLow: card,
    surfaceContainer: card,
    surfaceContainerHigh: const Color(0xFF232428),
  );
  return ThemeData(
    useMaterial3: true,
    // Zelf meegeleverd: op het web scherp vet en compleet zonder internet.
    fontFamily: 'Roboto',
    colorScheme: scheme,
    scaffoldBackgroundColor: bg,
    cardTheme: const CardThemeData(
      color: card,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.all(Radius.circular(12))),
    ),
    appBarTheme: const AppBarTheme(
        backgroundColor: bg,
        surfaceTintColor: Colors.transparent,
        systemOverlayStyle: appOverlayStyle),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: const Color(0xFF141518),
      indicatorColor: amber.withValues(alpha: 0.18),
      iconTheme: WidgetStateProperty.resolveWith((s) => IconThemeData(
          color: s.contains(WidgetState.selected)
              ? amber
              : const Color(0xFF8A8984))),
      labelTextStyle: WidgetStateProperty.resolveWith((s) => TextStyle(
          fontSize: 12,
          color: s.contains(WidgetState.selected)
              ? amber
              : const Color(0xFF8A8984))),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF26272B),
      border: const FieldBorder(
          borderRadius: BorderRadius.all(Radius.circular(10)),
          borderSide: BorderSide(color: line)),
      activeIndicatorBorder: WidgetStateBorderSide.resolveWith((s) =>
          s.contains(WidgetState.error)
              ? BorderSide(color: scheme.error)
              : s.contains(WidgetState.focused)
                  ? const BorderSide(color: amber, width: 2)
                  : const BorderSide(color: line)),
    ),
    dialogTheme: const DialogThemeData(
        backgroundColor: Color(0xFF1B1C1F),
        surfaceTintColor: Colors.transparent),
    bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: Color(0xFF1B1C1F),
        surfaceTintColor: Colors.transparent),
  );
}

/// Lijsten zijn altijd een beetje te verschuiven, ook als ze kort of leeg
/// zijn: zo werkt trek-om-te-verversen overal.
class AppScrollBehavior extends MaterialScrollBehavior {
  const AppScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) =>
      AlwaysScrollableScrollPhysics(parent: super.getScrollPhysics(context));
}

/// Statusbalk en Android-navigatiebalk: doorzichtig met lichte iconen, zodat
/// het donkere thema (en de tabbalk) er doorheen loopt. Zonder dit tekent
/// Android 15/16 een witte navigatiebalk op schermen zonder titelbalk.
const appOverlayStyle = SystemUiOverlayStyle(
  statusBarColor: Color(0x00000000),
  statusBarIconBrightness: Brightness.light,
  statusBarBrightness: Brightness.dark,
  systemNavigationBarColor: Color(0x00000000),
  systemNavigationBarDividerColor: Color(0x00000000),
  systemNavigationBarIconBrightness: Brightness.light,
  systemNavigationBarContrastEnforced: false,
);

/// Bij het opstarten aanroepen (beide apps).
void applySystemBars() {
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(appOverlayStyle);
}

/// Om de hele app heen: geldt ook voor schermen zonder titelbalk.
Widget withSystemBars(BuildContext context, Widget? child) =>
    AnnotatedRegion<SystemUiOverlayStyle>(
        value: appOverlayStyle, child: child ?? const SizedBox());
