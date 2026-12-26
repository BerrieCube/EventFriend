/// Automatisch bijwerken: bij terugkeren in de app (Android en web) en op
/// Android ongeveer elk kwartier op de achtergrond, ook als de app dicht is.
library;

import 'dart:async';
import 'dart:ui';

import 'package:flutter/widgets.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:workmanager/workmanager.dart';

import 'app_mode.dart';
import 'device.dart';
import 'platform/data_owner.dart';
import 'store.dart';
import 'sync.dart';
import 'updates.dart';

const _taskName = 'auto-sync';

/// Elke app heeft een eigen ingang: de achtergrondtaak start zonder main().
@pragma('vm:entry-point')
void eventFriendBackground() {
  appMode = AppMode.eventFriend;
  _dispatch();
}

@pragma('vm:entry-point')
void noteFriendBackground() {
  appMode = AppMode.noteFriend;
  _dispatch();
}

/// Knop "✓ item" onder een vastgezette notitie, zonder de app te openen.
@pragma('vm:entry-point')
void eventFriendAction(NotificationResponse r) {
  appMode = AppMode.eventFriend;
  _noteAction(r);
}

@pragma('vm:entry-point')
void noteFriendAction(NotificationResponse r) {
  appMode = AppMode.noteFriend;
  _noteAction(r);
}

Future<void> _noteAction(NotificationResponse r) async {
  final action = r.actionId ?? '', payload = r.payload ?? '';
  if (!action.startsWith('check|') || !payload.startsWith('note:')) return;
  final cmd = '$action|${payload.substring(5)}';
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  dataOwner.onYield = _finish;
  // Leeft de app nog, dan doet die het zelf.
  if (!await dataOwner.tryAcquire(
      ask: cmd, syncTimeout: const Duration(seconds: 15))) {
    return;
  }
  try {
    await store.init(media: false);
    await runNoteAction(cmd);
    await device.init(background: true);
    try {
      if (!store.closed && await sync.initBackground() && !store.closed) {
        await sync.run(quiet: true);
      }
    } catch (e) {
      debugPrint('Afvinken nog niet verzonden: $e');
    }
  } finally {
    await _finish();
    _finishing = null; // deze isolate kan nog een keer worden gebruikt
    dataOwner.release();
  }
}

/// "check|<nummer van de tekst>|<notitie>"
Future<void> runNoteAction(String cmd) async {
  final p = cmd.split('|');
  if (p.length < 3) return;
  await store.checkItem(p.sublist(2).join('|'), int.tryParse(p[1]) ?? -1);
}

void _dispatch() {
  Workmanager().executeTask((task, input) async {
    try {
      await _backgroundSync();
    } catch (e) {
      debugPrint('Achtergrondsync: $e');
    }
    // Altijd "gelukt": bij pech volgt over een kwartier vanzelf de volgende.
    return true;
  }, onTaskStopped: (task, reason) async {
    await _finish();
    dataOwner.release();
  });
}

Future<void> _backgroundSync() async {
  WidgetsFlutterBinding.ensureInitialized();
  DartPluginRegistrant.ensureInitialized();
  dataOwner.onYield = _finish;
  if (!await dataOwner.tryAcquire()) {
    debugPrint('Achtergrondsync: app is open en heeft het zelf gedaan');
    return;
  }
  try {
    await store.init(media: false);
    if (!store.autoSync || store.closed) return;
    try {
      if (await sync.initBackground() && !store.closed) {
        await sync.run(quiet: true);
        if (!isNoteFriend) {
          await store.syncAll(olderThan: const Duration(minutes: 55));
        }
      }
    } catch (e) {
      // Geen internet of niet ingelogd: stil overslaan.
      debugPrint('Achtergrondsync overgeslagen: $e');
    }
    if (store.closed) return;
    await checkForUpdate();
    if (store.closed) return;
    // Ook zonder nieuwe gegevens: na een herstart zijn de meldingen weg.
    await device.init(background: true);
    debugPrint('Achtergrondsync klaar');
  } finally {
    await _finish();
    dataOwner.release();
  }
}

/// Netjes afsluiten: sessie bewaard, alles op schijf.
Future<void>? _finishing;
Future<void> _finish() => _finishing ??= () async {
      store.closed = true; // vanaf nu schrijft er niets meer
      await sync.settleSession();
      await store.close();
    }();

// ---------------------------------------------------------------- In de app

bool _started = false;

/// Vóór het openen van de gegevens aanroepen: wacht zo nodig tot een lopende
/// achtergrondtaak is afgesloten.
Future<void> takeOverData() async {
  dataOwner
    ..onYield = store.close
    ..onAction = (cmd) async {
      await runNoteAction(cmd);
      await device.refresh();
    }
    ..onSyncRequest = () async {
      // Nog aan het opstarten: dan synchroniseert de app zo meteen zelf al.
      if (!_started || !store.autoSync) return;
      await sync.run(quiet: true);
      if (!isNoteFriend) {
        await store.syncAll(olderThan: const Duration(minutes: 55));
      }
      await device.refresh();
    };
  await dataOwner.takeOver();
}

/// Na het opstarten: luisteren naar terugkeren in de app en de
/// achtergrondtaak inplannen.
void startAutoSync() {
  _started = true;
  AppLifecycleListener(
      onResume: () {
        sync.auto();
        if (device.supported) checkForUpdate();
      },
      onHide: sync.cancelAuto);
  if (device.supported) unawaited(checkForUpdate());
  unawaited(updateBackgroundTask());
}

/// Achtergrondtaak aan- of uitzetten volgens de instelling.
Future<void> updateBackgroundTask() async {
  if (!device.supported) return;
  try {
    final w = Workmanager();
    await w.initialize(
        isNoteFriend ? noteFriendBackground : eventFriendBackground);
    if (!store.autoSync) {
      await w.cancelByUniqueName(_taskName);
      return;
    }
    await w.registerPeriodicTask(
      _taskName,
      _taskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  } catch (e) {
    debugPrint('Achtergrondtaak inplannen mislukt: $e');
  }
}
