import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../background.dart';
import '../format.dart';
import '../store.dart';
import '../sync.dart';
import '../travel.dart';
import 'backup.dart';
import 'calendars.dart';
import '../device.dart';
import 'common.dart';
import 'database.dart';
import 'expenses.dart';
import 'notes_settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Instellingen')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, sync]),
        builder: (context, _) {
          final u = sync.user;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Card(
                child: ListTile(
                  leading: Icon(
                      u == null ? Icons.cloud_off : Icons.cloud_done_outlined,
                      color: u == null
                          ? muted
                          : Theme.of(context).colorScheme.primary),
                  title: const Text('Account en synchroniseren'),
                  subtitle: Text(u == null
                      ? 'Niet ingelogd: gegevens staan alleen op dit apparaat'
                      : u.email ?? 'Ingelogd'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const AccountScreen())),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.storage_outlined),
                  title: const Text('Database'),
                  subtitle: Text(databaseStatus()),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const DatabaseScreen())),
                ),
              ),
              if (store.unreadable.isNotEmpty)
                Card(
                  child: ListTile(
                    leading: Icon(Icons.warning_amber,
                        color: Theme.of(context).colorScheme.error),
                    title: Text(store.unreadable.length == 1
                        ? '1 gegeven is niet te lezen'
                        : '${store.unreadable.length} gegevens zijn niet te lezen'),
                    subtitle: const Text('Overgeslagen, niet verwijderd. '
                        'De rest werkt gewoon.'),
                  ),
                ),
              const SizedBox(height: 8),
              Card(
                clipBehavior: Clip.antiAlias,
                child: SwitchListTile(
                  secondary: const Icon(Icons.sync),
                  title: const Text('Automatisch bijwerken'),
                  subtitle: Text([
                    device.supported
                        ? 'Bij terugkeren in de app en ongeveer elk kwartier op de achtergrond'
                        : 'Bij terugkeren naar dit venster',
                    lastSyncLabel(),
                  ].join('\n')),
                  value: store.autoSync,
                  onChanged: (v) async {
                    await store.setAutoSync(v);
                    await updateBackgroundTask();
                    if (v) await sync.auto();
                  },
                ),
              ),
              if (!isNoteFriend) ...[
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.event_available_outlined),
                    title: const Text('Agenda\'s'),
                    subtitle: Text('${store.calendars.length} gekoppeld'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const CalendarsScreen())),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.tab_outlined),
                    title: const Text('Tabs'),
                    subtitle: Text(
                        '${store.enabledTabs.length} van ${Store.allTabs.length} aan · op dit apparaat'),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(
                        builder: (_) => const TabsSettingsScreen())),
                  ),
                ),
              ],
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.sticky_note_2_outlined),
                  title: const Text('Notities'),
                  subtitle: Text(
                      '${Store.spaces.map(store.spaceName).join(', ')} · pincode · Google Keep importeren'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) => const NotesSettingsScreen())),
                ),
              ),
              const SizedBox(height: 8),
              Card(
                child: ListTile(
                  leading: const Icon(Icons.save_alt),
                  title: const Text('Reservekopie'),
                  subtitle: Text(store.lastBackup == null
                      ? 'Nog niet gemaakt op dit apparaat'
                      : 'Laatste: ${dateShort(store.lastBackup!)} ${hm(store.lastBackup!)}'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(
                      MaterialPageRoute(builder: (_) => const BackupScreen())),
                ),
              ),
              if (device.supported) ...[
                const SizedBox(height: 8),
                const _NotesAppCard(),
              ],
              if (!isNoteFriend) ...[
                const SizedBox(height: 8),
                Card(
                  child: ListTile(
                    leading: const Icon(Icons.home_outlined),
                    title: const Text('Thuisadres'),
                    subtitle: Text(store.homeAddress.isEmpty
                        ? 'Nog niet ingevuld (voor kilometers berekenen)'
                        : store.homeAddress),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => askHomeAddress(context),
                  ),
                ),
                const SizedBox(height: 8),
                Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(children: [
                    SwitchListTile(
                      secondary: const Icon(Icons.directions_car_outlined),
                      title: const Text('Vertrektijd berekenen'),
                      subtitle: const Text(
                          'Zoekt vanzelf de reistijd voor klussen in de komende drie dagen. '
                          'Je thuisadres en de locatie gaan dan naar de kaartdiensten.'),
                      value: store.autoTravel,
                      onChanged: (v) async {
                        if (v && store.homeAddress.isEmpty) {
                          final h = await askHomeAddress(context);
                          if (h == null || h.isEmpty) return;
                        }
                        await store.setPref('autoTravel', v);
                        await refreshTravel();
                      },
                    ),
                    if (store.autoTravel)
                      ListTile(
                        title: const Text('Speling'),
                        subtitle: const Text('Bovenop de reistijd zonder files'),
                        trailing: DropdownButton<int>(
                          value: const [0, 10, 15, 20, 30, 45, 60]
                                  .contains(store.travelMargin)
                              ? store.travelMargin
                              : 15,
                          underline: const SizedBox(),
                          items: [
                            for (final m in const [0, 10, 15, 20, 30, 45, 60])
                              DropdownMenuItem(value: m, child: Text('$m min')),
                          ],
                          onChanged: (m) => store.setPref('travelMargin', m),
                        ),
                      ),
                  ]),
                ),
                if (device.supported) ...[
                  const SizedBox(height: 8),
                  Card(
                    clipBehavior: Clip.antiAlias,
                    child: SwitchListTile(
                      secondary: const Icon(Icons.edit_calendar_outlined),
                      title: const Text('Wijzigingen in klussen'),
                      subtitle: const Text(
                          'Melding als een tijd of locatie verandert, of een klus vervalt'),
                      value: store.notifyChanges,
                      onChanged: (v) async {
                        if (v && !await device.requestPermission()) {
                          if (context.mounted) {
                            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                content: Text(
                                    'Sta meldingen toe voor $appName in de Android-instellingen.')));
                          }
                          return;
                        }
                        await store.setNotifyChanges(v);
                      },
                    ),
                  ),
                  const SizedBox(height: 8),
                  Card(
                    child: ListTile(
                      leading: const Icon(Icons.alarm),
                      title: const Text('Calltime-herinnering'),
                      subtitle:
                          const Text('Melding vóór de start van elke klus'),
                      trailing: DropdownButton<int>(
                        value: store.reminderMinutes,
                        underline: const SizedBox(),
                        items: [
                          for (final m in const [0, 30, 60, 90, 120, 180, 240])
                            DropdownMenuItem(
                                value: m,
                                child: Text(m == 0
                                    ? 'Uit'
                                    : m < 60
                                        ? '$m min'
                                        : '${nf(m / 60, m % 60 == 0 ? 0 : 1)} uur')),
                        ],
                        onChanged: (m) async {
                          if (m == null) return;
                          if (m > 0 && !await device.requestPermission()) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                                  content: Text(
                                      'Sta meldingen toe voor $appName in de Android-instellingen.')));
                            }
                            return;
                          }
                          await store.setPref('reminder', m);
                        },
                      ),
                    ),
                  ),
                ],
              ],
              if (kIsWeb) ...[
                const SizedBox(height: 8),
                const Card(
                  child: ListTile(
                    leading: Icon(Icons.keyboard_outlined),
                    title: Text('Sneltoetsen'),
                    subtitle: Text('N: nieuwe notitie\n/: zoeken\n'
                        'Ctrl+Enter: notitie opslaan en sluiten\nEsc: sluiten\n'
                        'Foto\'s en bestanden kun je slepen of plakken in een klus of notitie.'),
                  ),
                ),
              ],
              const SizedBox(height: 24),
              Center(
                child: Text('$appName · versie $appVersion',
                    style: const TextStyle(color: muted, fontSize: 12)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Welke app (EventFriend of NoteFriend) de notities op het vergrendelscherm
/// en de notitie-widget zet. Gesynchroniseerd, zodat beide apps het weten.
class _NotesAppCard extends StatelessWidget {
  const _NotesAppCard();

  @override
  Widget build(BuildContext context) => FutureBuilder<bool>(
        future: device.otherAppInstalled(),
        builder: (context, snap) {
          final other = snap.data ?? false;
          return Card(
            child: ListTile(
              leading: const Icon(Icons.lock_outline),
              title: const Text('Vergrendelscherm en widget'),
              subtitle: Text(other
                  ? 'Welke app vastgezette notities toont (EventFriend en NoteFriend staan allebei op dit apparaat)'
                  : 'Alleen $appName staat op dit apparaat, dus $appName toont ze'),
              trailing: DropdownButton<String>(
                value: device.notesApp,
                underline: const SizedBox(),
                items: const [
                  DropdownMenuItem(
                      value: 'eventfriend', child: Text('EventFriend')),
                  DropdownMenuItem(
                      value: 'notefriend', child: Text('NoteFriend')),
                ],
                onChanged: (v) async {
                  if (v == null) return;
                  await store.setPref('notesApp', v);
                  await device.refresh();
                },
              ),
            ),
          );
        },
      );
}

/// E-mailadres, wachtwoord en de inlogknop.
class LoginForm extends StatefulWidget {
  const LoginForm({super.key});

  @override
  State<LoginForm> createState() => _LoginFormState();
}

class _LoginFormState extends State<LoginForm> {
  final _email = TextEditingController();
  final _pw = TextEditingController();
  String? _msg;
  bool _busy = false;

  Future<void> _go() async {
    final e = _email.text.trim(), p = _pw.text;
    if (!e.contains('@')) {
      setState(() => _msg = 'Vul je e-mailadres in.');
      return;
    }
    if (p.length < 6) {
      setState(() => _msg = 'Het wachtwoord moet minstens 6 tekens hebben.');
      return;
    }
    setState(() {
      _busy = true;
      _msg = null;
    });
    final r = await sync.signIn(e, p);
    if (mounted) {
      setState(() {
        _busy = false;
        _msg = r;
      });
    }
  }

  @override
  void dispose() {
    _email.dispose();
    _pw.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AutofillGroup(
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            TextField(
              controller: _email,
              keyboardType: TextInputType.emailAddress,
              autofillHints: const [AutofillHints.email],
              decoration: const InputDecoration(labelText: 'E-mailadres'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pw,
              obscureText: true,
              autofillHints: const [AutofillHints.password],
              decoration: const InputDecoration(labelText: 'Wachtwoord'),
              onSubmitted: (_) => _go(),
            ),
            if (_msg != null)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Text(_msg!,
                    style:
                        TextStyle(color: Theme.of(context).colorScheme.error)),
              ),
            const SizedBox(height: 16),
            SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _busy ? null : () => _go(),
                child: _busy
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Inloggen'),
              ),
            ),
        ]),
      );
}

/// Uitloggen, met de keuze om ook de gegevens van dit apparaat te halen.
Future<void> _signOut(BuildContext context) async {
  final pending = store.dirty.length;
  final wipe = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Uitloggen'),
      content: Text([
        if (pending > 0)
          'Let op: ${count(pending, 'wijziging is', 'wijzigingen zijn')} nog niet verzonden. '
              'Synchroniseer eerst, anders ben je die kwijt als je wist.',
        'Is dit niet je eigen apparaat? Kies dan "Uitloggen en wissen". '
            'Je gegevens blijven in je account en op je andere apparaten.',
        if (!isNoteFriend && !kIsWeb)
          'Afgelopen Rentman-klussen die niet meer in de agenda staan, staan alleen op dit apparaat. Die ben je na wissen kwijt.',
      ].join('\n\n')),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c), child: const Text('Annuleren')),
        TextButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Uitloggen en wissen')),
        FilledButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Uitloggen')),
      ],
    ),
  );
  if (wipe == null || !context.mounted) return;
  if (wipe &&
      !await confirm(
          context,
          'Gegevens van dit apparaat wissen?',
          pending > 0
              ? 'Er zijn nog niet-verzonden wijzigingen. Die gaan definitief verloren.'
              : 'Dit kan niet ongedaan worden gemaakt op dit apparaat.',
          ok: 'Wissen')) {
    return;
  }
  await sync.signOut(wipe: wipe);
}

class AccountScreen extends StatelessWidget {
  const AccountScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Account')),
      body: ListenableBuilder(
        listenable: Listenable.merge([store, sync]),
        builder: (context, _) {
          final u = sync.user;
          if (u != null) {
            final last = store.lastSyncTime;
            final pending = store.dirty.length;
            return ListView(padding: const EdgeInsets.all(16), children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Ingelogd als',
                            style: TextStyle(color: muted)),
                        Text(u.email ?? '',
                            style: const TextStyle(
                                fontSize: 17, fontWeight: FontWeight.w600)),
                        const SizedBox(height: 12),
                        Text(last == null
                            ? 'Nog niet gesynchroniseerd'
                            : 'Laatst gesynchroniseerd: ${dateShort(last)} ${hm(last)}'),
                        if (pending > 0)
                          Text('Nog te verzenden: ${count(pending, 'wijziging', 'wijzigingen')}',
                              style: const TextStyle(color: muted)),
                        if (sync.lastError != null)
                          Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: Text(sync.lastError!,
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.error)),
                          ),
                      ]),
                ),
              ),
              const SizedBox(height: 12),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: sync.busy ? null : sync.run,
                  icon: sync.busy
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.sync),
                  label: const Text('Nu synchroniseren'),
                ),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                  onPressed: () => _signOut(context),
                  child: const Text('Uitloggen')),
              const SizedBox(height: 16),
              const Text(
                'Agenda\'s, eigen klussen, notities, foto\'s en uren worden gedeeld '
                'tussen je telefoon en de webversie. Zonder bereik werkt alles '
                'gewoon door; wijzigingen gaan mee zodra je weer online bent.',
                style: TextStyle(color: muted),
              ),
            ]);
          }
          return ListView(padding: const EdgeInsets.all(16), children: [
            const Text(
              'Log in om je gegevens te delen tussen je telefoon en de webversie, '
              'en om Rentman-agenda\'s in de browser te kunnen zien.',
              style: TextStyle(color: muted),
            ),
            const SizedBox(height: 16),
            const LoginForm(),
            if (store.database == null) ...[
              const SizedBox(height: 8),
              TextButton(
                  onPressed: () => Navigator.of(context).pushReplacement(
                      MaterialPageRoute(
                          builder: (_) => const DatabaseScreen())),
                  child: const Text('Eigen database koppelen')),
            ],
          ]);
        },
      ),
    );
  }
}

/// Tabs aan/uit zetten (per apparaat).
class TabsSettingsScreen extends StatelessWidget {
  const TabsSettingsScreen({super.key});

  static const _names = {
    'today': ('Vandaag', Icons.home_outlined),
    'jobs': ('Klussen', Icons.calendar_month_outlined),
    'hours': ('Uren', Icons.schedule),
    'notes': ('Notities', Icons.sticky_note_2_outlined),
    'tools': ('Tools', Icons.handyman_outlined),
  };

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Tabs')),
      body: StoreBuilder(builder: (context) {
        final on = store.enabledTabs;
        return ListView(padding: const EdgeInsets.all(16), children: [
          const Text(
              'Kies welke tabs je onderin (of op het web links) ziet. Dit geldt '
              'alleen voor dit apparaat. Instellingen blijven altijd bereikbaar via het tandwiel.',
              style: TextStyle(color: muted)),
          const SizedBox(height: 12),
          Card(
            child: Column(children: [
              for (final t in Store.allTabs)
                SwitchListTile(
                  secondary: Icon(_names[t]!.$2),
                  title: Text(_names[t]!.$1),
                  value: on.contains(t),
                  onChanged: on.length == 1 && on.contains(t)
                      ? null
                      : (v) => store.setTabEnabled(t, v),
                ),
            ]),
          ),
        ]);
      }),
    );
  }
}

/// Wanneer er voor het laatst is gesynchroniseerd, ook op de achtergrond.
String lastSyncLabel() {
  final t = store.lastSyncTime;
  if (sync.user == null) return 'Log in om bij te werken';
  if (t == null) return 'Nog niet gesynchroniseerd';
  final day = sameDay(t, DateTime.now()) ? 'vandaag' : dateShort(t);
  return 'Laatst gesynchroniseerd: $day ${hm(t)}';
}
