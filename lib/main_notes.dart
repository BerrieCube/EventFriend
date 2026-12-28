/// NoteFriend: alleen het notitiegedeelte van EventFriend, als aparte app.
/// Zelfde code, zelfde account en dezelfde synchronisatie.
///
/// Bouwen: flutter build apk --flavor notefriend -t lib/main_notes.dart
///         tool/build_web.sh (webversie onder /notes/)
library;

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import 'app_mode.dart';
import 'background.dart';
import 'device.dart';
import 'screens/common.dart' show tabBack;
import 'screens/login_gate.dart';
import 'screens/notes.dart';
import 'screens/quick.dart';
import 'screens/web_extras.dart';
import 'shared.dart';
import 'store.dart';
import 'sync.dart';
import 'theme.dart';
import 'updates.dart';

Future<void> main() async {
  appMode = AppMode.noteFriend;
  readWebStart();
  WidgetsFlutterBinding.ensureInitialized();
  applySystemBars();
  await takeOverData();
  await store.init();
  await sync.init();
  await applyStartChoice(webChoice);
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
        onGenerateInitialRoutes: (_) => [
          MaterialPageRoute(
              settings: const RouteSettings(name: '/'),
              builder: (_) => const LoginGate(child: NoteFriendHome()))
        ],
        onGenerateRoute: (_) => MaterialPageRoute(
            builder: (_) => const LoginGate(child: NoteFriendHome())),
      );
}

class NoteFriendHome extends StatefulWidget {
  const NoteFriendHome({super.key});

  @override
  State<NoteFriendHome> createState() => _NoteFriendHomeState();
}

class _NoteFriendHomeState extends State<NoteFriendHome> with QuickNotes {
  /// Gedeelde inhoud die al openstaat.
  final _openShares = <String>{};
  late final AppLifecycleListener _life;

  @override
  void initState() {
    super.initState();
    listenShares(_takeShares);
    _life = AppLifecycleListener(onResume: _takeShares);
    device.openRequest.addListener(_open);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final p = webStart;
      webStart = const [];
      if (p.length == 2 && p.first == 'notitie') {
        final n = store.notes.where((n) => n.id == p[1]).firstOrNull;
        if (n != null && mounted) editNote(context, note: n);
      }
      _open();
      _takeShares();
    });
  }

  /// Vanuit een andere app gedeeld: elk als nieuwe notitie openen, bovenop wat
  /// er al openstaat.
  Future<void> _takeShares() async {
    for (final s in await pendingShares(_openShares.contains)) {
      if (!mounted) return;
      if (_openShares.add(s.id)) unawaited(_showShare(s));
    }
  }

  Future<void> _showShare(SharedContent s) async {
    await editNote(context, shared: s);
    if (s.handled) await shareDone(s.id);
    _openShares.remove(s.id);
  }

  @override
  void dispose() {
    device.openRequest.removeListener(_open);
    listenShares(null);
    _life.dispose();
    super.dispose();
  }

  /// Aangetikte melding op het vergrendelscherm: open die notitie.
  void _open() {
    final p = device.openRequest.value;
    if (p == null || !mounted) return;
    device.openRequest.value = null;
    if (p == 'update') {
      final u = availableUpdate;
      if (u != null) launchUrl(u.page, mode: LaunchMode.externalApplication);
    }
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
