/// Telefoonfuncties buiten de app (alleen Android):
/// - notities als vaste melding op het vergrendelscherm
/// - widgets op het startscherm (volgende klus, notitie)
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:home_widget/home_widget.dart';
import 'package:installed_apps/installed_apps.dart';
import 'package:timezone/data/latest_10y.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;

import 'app_mode.dart';
import 'background.dart' show eventFriendAction, noteFriendAction;
import 'format.dart';
import 'note_text.dart';
import 'store.dart';
import 'updates.dart';

class DeviceIntegration {
  final _notifications = FlutterLocalNotificationsPlugin();
  Timer? _debounce;
  bool _ready = false;

  /// Waar een aangetikte melding naartoe moet: 'note:<id>' of 'job:<key>'.
  /// Het startscherm luistert hierop en opent de notitie of klus.
  final openRequest = ValueNotifier<String?>(null);

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  final _private = <Object>{};

  /// Schermt de app af in "recente apps" (en voor schermafbeeldingen) zolang
  /// [owner] iets toont dat achter de pincode zit.
  void setPrivate(Object owner, bool on) {
    if (!supported) return;
    final was = _private.isNotEmpty;
    on ? _private.add(owner) : _private.remove(owner);
    if (was == _private.isNotEmpty) return;
    _window
        .invokeMethod('secure', _private.isNotEmpty)
        .catchError((Object e) => debugPrint('Afschermen mislukt: $e'));
  }

  /// [background]: vanuit de achtergrondtaak, één keer bijwerken.
  Future<void> init({bool background = false}) async {
    if (!supported) return;
    try {
      tzdata.initializeTimeZones();
      await _notifications.initialize(
        settings: const InitializationSettings(
          android: AndroidInitializationSettings('@drawable/ic_stat'),
        ),
        onDidReceiveNotificationResponse: (r) => openRequest.value = r.payload,
        onDidReceiveBackgroundNotificationResponse:
            isNoteFriend ? noteFriendAction : eventFriendAction,
      );
      // App gestart door op een melding te tikken?
      final launch = background
          ? null
          : await _notifications.getNotificationAppLaunchDetails();
      if (launch?.didNotificationLaunchApp == true) {
        openRequest.value = launch!.notificationResponse?.payload;
      }
      _ready = true;
    } catch (e) {
      debugPrint('Meldingen niet beschikbaar: $e');
    }
    if (!background) {
      store.addListener(_schedule);
      await _listenLinks();
    }
    await refresh();
  }

  static const _window = MethodChannel('eventfriend/window');

  /// Klus openen op verzoek van NoteFriend.
  Future<void> _listenLinks() async {
    void open(dynamic key) {
      if (key is String && key.isNotEmpty) openRequest.value = 'job:$key';
    }

    _window.setMethodCallHandler((c) async {
      if (c.method == 'link') open(c.arguments);
    });
    try {
      open(await _window.invokeMethod('link'));
    } catch (_) {}
  }

  void _schedule() {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 800), refresh);
  }

  /// Vraagt toestemming voor meldingen (Android 13+). Geeft false bij weigering.
  Future<bool> requestPermission() async {
    if (!supported) return false;
    try {
      final android = _notifications.resolvePlatformSpecificImplementation<
          AndroidFlutterLocalNotificationsPlugin>();
      return await android?.requestNotificationsPermission() ?? true;
    } catch (e) {
      debugPrint('Toestemming vragen mislukt: $e');
      return false;
    }
  }

  Future<void>? _refreshing;
  bool _again = false;

  /// Meldingen, herinneringen en widgets gelijk maken aan de gegevens.
  /// Loopt er al een ronde, dan volgt er daarna nog één.
  Future<void> refresh() async {
    if (!supported) return;
    if (_refreshing != null) {
      _again = true;
      return _refreshing;
    }
    return _refreshing = () async {
      do {
        _again = false;
        await _refreshOnce();
      } while (_again);
    }()
        .whenComplete(() => _refreshing = null);
  }

  Future<void> _refreshOnce() async {
    final notes = await handlesNotes();
    await _refreshLockscreen(notes);
    if (!isNoteFriend) await _refreshReminders();
    await _refreshNoteReminders(notes);
    if (!isNoteFriend) await _refreshJobChanges();
    await _refreshUpdate();
    await _refreshWidgets(notes);
  }

  /// Gesynchroniseerde instelling: welke app notities op het
  /// vergrendelscherm en de notitie-widget zet ('eventfriend'/'notefriend').
  String get notesApp => store.pref('notesApp', 'eventfriend') as String;

  /// Verzorgt deze app de notities op vergrendelscherm en widget?
  /// Ja als hij gekozen is, of als de andere app niet geïnstalleerd is
  /// (anders zou niemand het doen).
  Future<bool> handlesNotes() async {
    final mine = isNoteFriend ? 'notefriend' : 'eventfriend';
    if (notesApp == mine) return true;
    return !await otherAppInstalled();
  }

  Future<bool> otherAppInstalled() async {
    if (!supported) return false;
    try {
      return await InstalledApps.isAppInstalled(
              isNoteFriend ? eventFriendPackage : noteFriendPackage) ??
          false;
    } catch (_) {
      return false;
    }
  }

  static int stableId(String s) => Store.stableId(s);

  /// Een kanaal kan achteraf niet belangrijker worden gemaakt, vandaar een
  /// nieuw kanaal. Het oude was "stil" en zulke meldingen laat Android vaak
  /// niet op het vergrendelscherm zien.
  static const _oldLockChannel = 'lockscreen_notes';
  static const _lockChannel = 'lockscreen_notes_2';

  /// Vergelijkt met wat er echt in beeld staat. Alleen wat nieuw of gewijzigd
  /// is wordt getoond en alleen wat weg moet verdwijnt, dus niets knippert.
  Future<void> _refreshLockscreen(bool mine) async {
    if (!_ready) return;
    final active = {
      for (final a in await _notifications.getActiveNotifications())
        if (a.id != null &&
            (a.channelId == _lockChannel || a.channelId == _oldLockChannel))
          a.id!: a
    };
    final notes =
        mine ? store.notes.where((n) => n.lockscreen).toList() : <Note>[];
    final want = <int>{};
    // Na het bijwerken één keer opnieuw tonen: dan komen de knoppen erbij.
    final redraw = store.lockVersion < 2;
    for (final n in notes) {
      final id = stableId('note|${n.id}');
      want.add(id);
      final title = n.title.trim().isNotEmpty
          ? n.title.trim()
          : (n.jobTitle ?? 'Notitie');
      var body = withoutChecked(n.text);
      if (body.length > 3000) body = '${body.substring(0, 3000)}…';
      final now = active[id];
      if (!redraw &&
          now != null &&
          now.channelId == _lockChannel &&
          now.title == title &&
          (now.body ?? '') == body) {
        continue;
      }
      await _notifications.show(
        id: id,
        title: title,
        body: body,
        payload: 'note:${n.id}',
        notificationDetails: NotificationDetails(
          android: AndroidNotificationDetails(
            _lockChannel,
            'Notities op het vergrendelscherm',
            channelDescription:
                'Notities die je zelf op het vergrendelscherm hebt vastgezet',
            // Normaal belang, maar zonder geluid of trilling.
            importance: Importance.defaultImportance,
            priority: Priority.defaultPriority,
            ongoing: true,
            autoCancel: false,
            onlyAlertOnce: true,
            showWhen: false,
            playSound: false,
            enableVibration: false,
            visibility: NotificationVisibility.public,
            category: AndroidNotificationCategory.reminder,
            styleInformation:
                BigTextStyleInformation(body, contentTitle: title),
            actions: [
              for (final (item, text) in Store.openItems(n))
                AndroidNotificationAction(
                    'check|$item',
                    '✓ ${text.length > 28 ? '${text.substring(0, 27)}…' : text}',
                    cancelNotification: false),
            ],
          ),
        ),
      );
    }
    for (final id in active.keys) {
      if (!want.contains(id)) await _notifications.cancel(id: id);
    }
    if (redraw) await store.setLockVersion(2);
    if (!_oldChannelGone) {
      _oldChannelGone = true;
      await _notifications
          .resolvePlatformSpecificImplementation<
              AndroidFlutterLocalNotificationsPlugin>()
          ?.deleteNotificationChannel(channelId: _oldLockChannel);
    }
  }

  bool _oldChannelGone = false;

  /// Calltime-herinneringen voor de klussen van de komende 14 dagen.
  Future<void> _refreshReminders() async {
    if (!_ready) return;
    final before = store.reminderMinutes;
    final now = DateTime.now();
    final want = <int, (Job, DateTime)>{};
    if (before > 0) {
      for (final j in store.planningJobs) {
        final at = j.start.subtract(Duration(minutes: before));
        if (at.isAfter(now) && at.isBefore(now.add(const Duration(days: 14)))) {
          want[stableId('rem|${j.key}|${j.start}|$before')] = (j, at);
        }
      }
    }
    // Wat staat er al ingepland bij Android?
    final pending = {
      for (final p in await _notifications.pendingNotificationRequests())
        if ((p.payload ?? '').startsWith('job:')) p.id: p
    };
    for (final id in pending.keys) {
      if (!want.containsKey(id)) await _notifications.cancel(id: id);
    }
    for (final e in want.entries) {
      final (j, at) = e.value;
      final title = 'Om ${hm(j.start)}: ${j.title}';
      final body = [
        store.clientName(j),
        if (j.location.isNotEmpty) j.location,
      ].join(' · ');
      final p = pending[e.key];
      if (p != null && p.title == title && p.body == body) continue;
      Future<void> schedule(AndroidScheduleMode mode) =>
          _notifications.zonedSchedule(
            id: e.key,
            title: title,
            body: body,
            payload: 'job:${j.key}',
            scheduledDate: tz.TZDateTime.from(at, tz.UTC),
            androidScheduleMode: mode,
            notificationDetails: const NotificationDetails(
              android: AndroidNotificationDetails(
                'calltime',
                'Calltime-herinneringen',
                channelDescription: 'Melding vóór de start van een klus',
                importance: Importance.high,
                priority: Priority.high,
                category: AndroidNotificationCategory.reminder,
              ),
            ),
          );
      try {
        await schedule(AndroidScheduleMode.exactAllowWhileIdle);
      } catch (_) {
        // Geen toestemming voor exacte wekkers: iets minder precies.
        await schedule(AndroidScheduleMode.inexactAllowWhileIdle);
      }
    }
  }

  /// Titel en tekst van een herinnering; privé achter pincode blijft geheim.
  (String, String) _reminderText(Note n) {
    if (n.space == 'private' && store.hasPin) {
      return ('Herinnering', 'Notitie in ${store.spaceName('private')}');
    }
    final body = withoutChecked(n.text).trim();
    final title = n.heading;
    return (
      title,
      body == title
          ? 'Herinnering'
          : body.length > 500
              ? '${body.substring(0, 500)}…'
              : body
    );
  }

  /// Herinneringen bij notities. [mine]: deze app verzorgt de notities.
  Future<void> _refreshNoteReminders(bool mine) async {
    if (!_ready) return;
    NotificationDetails details(String body) => NotificationDetails(
          android: AndroidNotificationDetails(
            'note_reminder',
            'Herinneringen bij notities',
            channelDescription:
                'Op het tijdstip dat je bij een notitie instelt',
            importance: Importance.high,
            priority: Priority.high,
            category: AndroidNotificationCategory.reminder,
            styleInformation: BigTextStyleInformation(body),
          ),
        );
    final now = DateTime.now();
    final due = <(Note, DateTime)>[
      if (mine)
        for (final n in store.notes)
          if (store.reminderFor(n.id) case final DateTime at) (n, at)
    ]..sort((a, b) => a.$2.compareTo(b.$2));
    final planned = store.plannedReminders;
    String key(Note n, DateTime at) =>
        '${n.id}|${at.toUtc().toIso8601String()}';

    // Net gemist (bijvoorbeeld op de computer ingesteld en te laat
    // binnengekomen): alsnog tonen, één keer.
    final keep = <String>{};
    for (final (n, at) in due.where((d) => !d.$2.isAfter(now))) {
      final k = key(n, at);
      keep.add(k);
      if (planned.contains(k) ||
          now.difference(at) > const Duration(hours: 12)) {
        continue;
      }
      final (title, body) = _reminderText(n);
      await _notifications.show(
          id: stableId('nrem|$k'),
          title: title,
          body: body,
          payload: 'note:${n.id}',
          notificationDetails: details(body));
    }

    final want = {
      for (final (n, at) in due.where((d) => d.$2.isAfter(now)).take(50))
        stableId('nrem|${key(n, at)}'): (n, at)
    };
    final pending = {
      for (final p in await _notifications.pendingNotificationRequests())
        if ((p.payload ?? '').startsWith('note:')) p.id: p
    };
    for (final id in pending.keys) {
      if (!want.containsKey(id)) await _notifications.cancel(id: id);
    }
    for (final e in want.entries) {
      final (n, at) = e.value;
      final (title, body) = _reminderText(n);
      keep.add(key(n, at));
      final p = pending[e.key];
      if (p != null && p.title == title && p.body == body) continue;
      Future<void> schedule(AndroidScheduleMode mode) =>
          _notifications.zonedSchedule(
              id: e.key,
              title: title,
              body: body,
              payload: 'note:${n.id}',
              scheduledDate: tz.TZDateTime.from(at, tz.UTC),
              androidScheduleMode: mode,
              notificationDetails: details(body));
      try {
        await schedule(AndroidScheduleMode.exactAllowWhileIdle);
      } catch (_) {
        await schedule(AndroidScheduleMode.inexactAllowWhileIdle);
      }
    }
    if (keep.length != planned.length || !planned.containsAll(keep)) {
      await store.setPlannedReminders(keep);
    }
  }

  /// Eén stille melding per nieuwe versie.
  Future<void> _refreshUpdate() async {
    if (!_ready) return;
    final u = availableUpdate;
    if (u == null ||
        store.updateNotified == u.version ||
        store.updateDismissed == u.version) {
      return;
    }
    await store.setUpdateNotified(u.version);
    await _notifications.show(
      id: stableId('update'),
      title: '$appName ${u.version} staat klaar',
      body: 'Tik om hem te downloaden.',
      payload: 'update',
      notificationDetails: const NotificationDetails(
        android: AndroidNotificationDetails(
          'updates',
          'Nieuwe versies',
          channelDescription: 'Als er een nieuwe versie van de app klaarstaat',
          importance: Importance.low,
          priority: Priority.low,
        ),
      ),
    );
  }

  /// Eén melding per gewijzigde of vervallen klus.
  Future<void> _refreshJobChanges() async {
    if (!_ready) return;
    final open = store.jobChanges.where((c) => !c.notified).toList();
    if (open.isEmpty) return;
    if (store.notifyChanges) {
      for (final c in open) {
        final body = [
          if (store.calendar(c.calId) case final cal?) cal.name,
          c.text
        ].join('\n');
        await _notifications.show(
          id: stableId('chg|${c.jobKey}'),
          title: c.heading,
          body: body,
          payload: c.cancelled ? 'changes' : 'job:${c.jobKey}',
          notificationDetails: NotificationDetails(
            android: AndroidNotificationDetails(
              'job_changes',
              'Wijzigingen in klussen',
              channelDescription:
                  'Als een tijd of locatie verandert, of een klus vervalt',
              importance: Importance.high,
              priority: Priority.high,
              category: AndroidNotificationCategory.event,
              styleInformation: BigTextStyleInformation(body),
            ),
          ),
        );
      }
    }
    await store.markNotified(open);
  }

  Future<void> _refreshWidgets(bool mine) async {
    try {
      if (!isNoteFriend) await _refreshNextJobWidget();
      final other = isNoteFriend ? 'EventFriend' : 'NoteFriend';
      final note = store.notes.where((n) => n.widget).firstOrNull;
      await HomeWidget.saveWidgetData<String>(
          'note_title',
          note == null || !mine
              ? 'Notitie'
              : (note.title.trim().isNotEmpty
                  ? note.title.trim()
                  : (note.jobTitle ?? 'Notitie')));
      await HomeWidget.saveWidgetData<String>(
          'note_text',
          !mine
              ? 'De notitie-widget wordt nu verzorgd door $other. '
                  'Gebruik die widget, of kies $appName bij Instellingen, Notities.'
              : (note == null ? null : withoutChecked(note.text)) ??
                  'Open een notitie in $appName en zet "Op widget" aan.');
      await HomeWidget.updateWidget(
          qualifiedAndroidName: 'nl.eventfriend.eventfriend.NoteWidget');
    } catch (e) {
      debugPrint('Widgets bijwerken mislukt: $e');
    }
  }

  Future<void> _refreshNextJobWidget() async {
    final data = nextJobWidgetData(store.planningJobs, DateTime.now());
    for (final e in data.entries) {
      await HomeWidget.saveWidgetData<String>(e.key, e.value);
    }
    await HomeWidget.updateWidget(
        qualifiedAndroidName: 'nl.eventfriend.eventfriend.NextJobWidget');
  }
}

/// Teksten voor de widget "volgende klus": de lopende of eerstvolgende klus, en
/// in `next_more` wat er daarna komt (per regel: titel, tab, datum en tijd).
/// Hoeveel daarvan te zien is, hangt af van het formaat (WidgetViews.java).
Map<String, String> nextJobWidgetData(Iterable<Job> jobs, DateTime now) {
  String when(Job j) => sameDay(j.start, now)
      ? 'Vandaag ${hm(j.start)}–${hm(j.end)}'
      : '${dateShort(j.start)} · ${hm(j.start)}–${hm(j.end)}';
  String oneLine(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();

  final open = jobs.where((j) => j.end.isAfter(now)).take(9).toList();
  if (open.isEmpty) {
    return {
      'next_title': 'Geen klussen gepland',
      'next_time': '',
      'next_loc': '',
      'next_more': '',
    };
  }
  final next = open.first;
  return {
    'next_title': next.title,
    'next_time': when(next),
    'next_loc': next.location,
    'next_more': [
      for (final j in open.skip(1)) '${oneLine(j.title)}\t${when(j)}',
    ].join('\n'),
  };
}

final device = DeviceIntegration();
