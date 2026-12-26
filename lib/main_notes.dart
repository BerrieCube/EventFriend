/// NoteFriend: alleen het notitiegedeelte van EventFriend, als aparte app.
/// Zelfde code, zelfde account en dezelfde synchronisatie.
///
/// Bouwen: flutter build apk --flavor notefriend -t lib/main_notes.dart
///         tool/build_web.sh (webversie onder /notes/)
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_mode.dart';
import 'background.dart';
import 'device.dart';
import 'screens/common.dart' show tabBack;
import 'screens/login_gate.dart';
import 'screens/notes.dart';
import 'store.dart';
import 'sync.dart';
import 'theme.dart';

Future<void> main() async {
  appMode = AppMode.noteFriend;
  WidgetsFlutterBinding.ensureInitialized();
  applySystemBars();
  await takeOverData();
  await store.init();
  await sync.init();
  unawaited(device.init());
  runApp(const NoteFriendApp());
  startAutoSync();
  sync.auto(starting: true).whenComplete(store.cleanupTrash);
}

class NoteFriendApp extends StatelessWidget {
  const NoteFriendApp({super.key});

  @override
  Widget build(BuildContext context) => MaterialApp(
        title: 'NoteFriend',
        debugShowCheckedModeBanner: false,
        locale: const Locale('nl'),
        supportedLocales: supportedLocales,
        localizationsDelegates: localizationsDelegates,
        theme: appTheme(),
        scrollBehavior: const AppScrollBehavior(),
      builder: withSystemBars,
        home: const LoginGate(child: NoteFriendHome()),
      );
}

class NoteFriendHome extends StatefulWidget {
  const NoteFriendHome({super.key});

  @override
  State<NoteFriendHome> createState() => _NoteFriendHomeState();
}

class _NoteFriendHomeState extends State<NoteFriendHome> {
  @override
  void initState() {
    super.initState();
    device.openRequest.addListener(_open);
    WidgetsBinding.instance.addPostFrameCallback((_) => _open());
  }

  @override
  void dispose() {
    device.openRequest.removeListener(_open);
    super.dispose();
  }

  /// Aangetikte melding op het vergrendelscherm: open die notitie.
  void _open() {
    final p = device.openRequest.value;
    if (p == null || !mounted) return;
    device.openRequest.value = null;
    if (!p.startsWith('note:')) return;
    final n = store.notes.where((n) => n.id == p.substring(5)).firstOrNull;
    if (n == null) return;
    Navigator.of(context).popUntil((r) => r.isFirst);
    editNote(context, note: n, job: store.job(n.jobKey));
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          // Eerst zoeken of selectie sluiten, dan pas de app uit.
          if (!didPop && tabBack['notes']?.call() != true) {
            SystemNavigator.pop();
          }
        },
        child: const NotesScreen(),
      );
}
