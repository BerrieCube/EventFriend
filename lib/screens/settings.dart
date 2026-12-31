import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_mode.dart';
import '../background.dart';
import '../config.dart';
import '../format.dart';
import '../moneybird.dart';
import '../rest.dart';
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
import 'moneybird.dart';
import 'rates.dart';

/// Vanaf deze breedte staan de onderdelen links en de inhoud rechts.
const settingsSideWidth = 800.0;

/// Eén onderdeel van de instellingen: een regel op het hoofdscherm die een
/// eigen scherm opent.
class _Section {
  final IconData icon;
  final String title;

  /// Korte stand van zaken, onder de titel.
  final String Function() status;
  final List<Widget> Function(BuildContext) items;
  const _Section(this.icon, this.title, this.status, this.items);
}

/// Alleen de onderdelen die op dit apparaat iets bevatten.
List<_Section> _sections() => [
      _Section(Icons.cloud_outlined, 'Account en gegevens', () {
        final user = sync.user;
        return user == null
            ? 'Niet ingelogd: gegevens staan alleen op dit apparaat'
            : '${user.email ?? 'Ingelogd'}\n${lastSyncLabel()}';
      }, _accountItems),
      if (!isNoteFriend)
        _Section(
            Icons.event_available_outlined,
            'Klussen en reistijd',
            () => '${count(store.calendars.length, 'agenda', 'agenda\'s')} · '
                'vertrektijd ${store.autoTravel ? 'aan' : 'uit'}',
            _jobItems),
      if (!isNoteFriend && device.supported)
        _Section(
            Icons.notifications_outlined,
            'Meldingen',
            () => 'Wijzigingen ${store.notifyChanges ? 'aan' : 'uit'} · '
                'calltime ${_reminderLabel(store.reminderMinutes).toLowerCase()}',
            _notificationItems),
      _Section(
          Icons.sticky_note_2_outlined,
          'Notities',
          () => '${Store.spaces.map(store.spaceName).join(', ')} · '
              'pincode ${store.hasPin ? 'aan' : 'uit'}',
          (context) => [
                ...notesSettingsItems(context),
                if (device.supported) ...[
                  const SectionTitle('Buiten de app'),
                  const _NotesAppCard(),
                ],
              ]),
      if (!isNoteFriend)
        _Section(
            Icons.tab_outlined,
            'Weergave',
            () => '${store.enabledTabs.length} van ${Store.allTabs.length} '
                'tabs aan',
            _displayItems),
      _Section(Icons.help_outline, 'Over en hulp', () => 'Versie $appVersion',
          _aboutItems),
    ];

/// Bijwerken als er in de opslag of bij het synchroniseren iets verandert.
Widget _live(WidgetBuilder builder) => ListenableBuilder(
    listenable: Listenable.merge([store, sync]),
    builder: (context, _) => builder(context));

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  /// Wat er op een breed scherm rechts staat.
  int _open = 0;

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= settingsSideWidth;
    return Scaffold(
      appBar: AppBar(title: const Text('Instellingen')),
      body: _live((context) {
        final sections = _sections();
        if (!wide) return _list(sections, wide: false);
        final open = sections[_open];
        return Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          SizedBox(width: 340, child: _list(sections, wide: true)),
          const VerticalDivider(width: 1),
          Expanded(
            child: Align(
              alignment: Alignment.topLeft,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 720),
                child: ListView(
                  // Per onderdeel weer bovenaan beginnen.
                  key: ValueKey(open.title),
                  padding: const EdgeInsets.all(16),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
                      child: Text(open.title,
                          style: const TextStyle(
                              fontSize: 20, fontWeight: FontWeight.w600)),
                    ),
                    ...open.items(context),
                  ],
                ),
              ),
            ),
          ),
        ]);
      }),
    );
  }

  Widget _list(List<_Section> sections, {required bool wide}) =>
      ListView(padding: const EdgeInsets.all(16), children: [
        if (store.unreadable.isNotEmpty) ...[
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
        ],
        for (final (i, s) in sections.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              clipBehavior: Clip.antiAlias,
              child: ListTile(
                selected: wide && i == _open,
                selectedTileColor: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: .14),
                leading: Icon(s.icon),
                title: Text(s.title),
                subtitle: Text(s.status()),
                trailing: wide ? null : const Icon(Icons.chevron_right),
                onTap: () => wide
                    ? setState(() => _open = i)
                    : _push(context, _SectionScreen(s)),
              ),
            ),
          ),
      ]);
}

class _SectionScreen extends StatelessWidget {
  final _Section section;
  const _SectionScreen(this.section);

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: Text(section.title)),
        body: _live((context) => ListView(
            padding: const EdgeInsets.all(16),
            children: section.items(context))),
      );
}

void _push(BuildContext context, Widget screen) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (_) => screen));

/// Regel die een eigen scherm (of pagina) opent.
Widget _link(IconData icon, String title, String subtitle, VoidCallback onTap,
        {IconData trailing = Icons.chevron_right}) =>
    Card(
      clipBehavior: Clip.antiAlias,
      child: ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(subtitle),
        trailing: Icon(trailing),
        onTap: onTap,
      ),
    );

const _gap = SizedBox(height: 8);

List<Widget> _accountItems(BuildContext context) => [
      _link(
          sync.user == null ? Icons.cloud_off : Icons.cloud_done_outlined,
          'Account en synchroniseren',
          sync.user == null
              ? 'Niet ingelogd: gegevens staan alleen op dit apparaat'
              : sync.user!.email ?? 'Ingelogd',
          () => _push(context, const AccountScreen())),
      _gap,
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
      _gap,
      _link(Icons.storage_outlined, 'Database', databaseStatus(),
          () => _push(context, const DatabaseScreen())),
      _gap,
      _link(
          Icons.save_alt,
          'Reservekopie',
          store.lastBackup == null
              ? 'Nog niet gemaakt op dit apparaat'
              : 'Laatste: ${dateShort(store.lastBackup!)} ${hm(store.lastBackup!)}',
          () => _push(context, const BackupScreen())),
    ];

List<Widget> _jobItems(BuildContext context) => [
      _link(Icons.euro, 'Tarieven', '${ratesStatus(null)} · voor je voorbeeldfactuur',
          () => _push(context, const RatesScreen())),
      _gap,
      _link(
          Icons.receipt_long_outlined,
          'Moneybird',
          moneybird.linked
              ? 'Conceptfacturen naar ${moneybird.adminName}'
              : 'Niet gekoppeld',
          () => _push(context, const MoneybirdScreen())),
      _gap,
      _link(
          Icons.event_available_outlined,
          'Agenda\'s',
          '${store.calendars.length} gekoppeld',
          () => _push(context, const CalendarsScreen())),
      _gap,
      _link(
          Icons.home_outlined,
          'Thuisadres',
          store.homeAddress.isEmpty
              ? 'Nog niet ingevuld (voor kilometers berekenen)'
              : store.homeAddress,
          () => askHomeAddress(context),
          trailing: Icons.edit_outlined),
      _gap,
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(children: [
          SwitchListTile(
            secondary: const Icon(Icons.directions_car_outlined),
            title: const Text('Vertrektijd berekenen'),
            subtitle: const Text(
                'Zoekt vanzelf de reistijd voor klussen in de komende drie dagen, en vult '
                'lege kilometers en reistijd in als je een voorbeeldfactuur opent. '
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
      _gap,
      Card(
        child: ListTile(
          leading: const Icon(Icons.hotel_outlined),
          title: const Text('Rust tussen klussen'),
          subtitle: const Text(
              'Waarschuwing in de app als er minder tussen twee dagen zit. '
              'Een dubbele boeking zie je altijd.'),
          trailing: DropdownButton<int>(
            value: restChoices.contains(minRestHours) ? minRestHours : 11,
            underline: const SizedBox(),
            items: [
              for (final h in restChoices)
                DropdownMenuItem(value: h, child: Text(h == 0 ? 'Uit' : '$h uur')),
            ],
            onChanged: (h) => store.setPref('minRest', h),
          ),
        ),
      ),
    ];

String _reminderLabel(int minutes) => minutes == 0
    ? 'Uit'
    : minutes < 60
        ? '$minutes min'
        : '${nf(minutes / 60, minutes % 60 == 0 ? 0 : 1)} uur';

/// Vraagt zo nodig toestemming voor meldingen; legt anders uit waar dat kan.
Future<bool> _mayNotify(BuildContext context) async {
  if (await device.requestPermission()) return true;
  if (context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
            'Sta meldingen toe voor $appName in de Android-instellingen.')));
  }
  return false;
}

List<Widget> _notificationItems(BuildContext context) => [
      Card(
        clipBehavior: Clip.antiAlias,
        child: SwitchListTile(
          secondary: const Icon(Icons.edit_calendar_outlined),
          title: const Text('Wijzigingen in klussen'),
          subtitle: const Text(
              'Melding als een tijd of locatie verandert, of een klus vervalt'),
          value: store.notifyChanges,
          onChanged: (v) async {
            if (v && !await _mayNotify(context)) return;
            await store.setNotifyChanges(v);
          },
        ),
      ),
      _gap,
      Card(
        child: ListTile(
          leading: const Icon(Icons.alarm),
          title: const Text('Calltime-herinnering'),
          subtitle: const Text('Melding vóór de start van elke klus'),
          trailing: DropdownButton<int>(
            value: store.reminderMinutes,
            underline: const SizedBox(),
            items: [
              for (final m in const [0, 30, 60, 90, 120, 180, 240])
                DropdownMenuItem(value: m, child: Text(_reminderLabel(m))),
            ],
            onChanged: (m) async {
              if (m == null) return;
              if (m > 0 && !await _mayNotify(context)) return;
              await store.setPref('reminder', m);
            },
          ),
        ),
      ),
    ];

List<Widget> _aboutItems(BuildContext context) {
  void open(String part) => launchUrl(
      startPageUrl('${isNoteFriend ? 'notefriend' : 'eventfriend'}/',
          web: kIsWeb, part: part),
      mode: LaunchMode.externalApplication);
  return [
    Card(
      child: ListTile(
        leading: const Icon(Icons.info_outline),
        title: Text(appName),
        subtitle: Text('Versie $appVersion'),
      ),
    ),
    _gap,
    _link(Icons.menu_book_outlined, 'Uitleg',
        'Wat $appName kan en hoe je het gebruikt', () => open(''),
        trailing: Icons.open_in_new),
    _gap,
    _link(Icons.feedback_outlined, 'Feedback geven',
        'Laat weten wat je mist of wat niet goed werkt', () => open('feedback'),
        trailing: Icons.open_in_new),
    if (kIsWeb) ...[
      _gap,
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
  ];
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

/// Vraagt hoe je wilt uitloggen: true = ook wissen, null = niet uitloggen.
Future<bool?> askSignOut(BuildContext context) {
  final pending = store.dirty.length;
  final (:unsent, :unkept) = store.pastOnlyHere;
  final past = unsent + unkept;
  return showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: const Text('Uitloggen'),
      content: Text([
        if (pending > 0)
          'Let op: ${count(pending, 'wijziging is', 'wijzigingen zijn')} nog niet verzonden. '
              'Synchroniseer eerst, anders ben je die kwijt als je wist.',
        'Is dit niet je eigen apparaat? Kies dan "Uitloggen en wissen". '
            'Je gegevens blijven in je account en op je andere apparaten.',
        if (past > 0)
          '${count(past, 'afgelopen klus staat', 'afgelopen klussen staan')} nog niet in je account. '
              'Wat ook niet meer in de agenda staat, ben je na wissen kwijt.',
        if (unkept > 0)
          'Wil je zo\'n klus houden? Zet er een notitie bij en ververs daarna je agenda\'s.',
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
}

/// Uitloggen, met de keuze om ook de gegevens van dit apparaat te halen.
Future<void> _signOut(BuildContext context) async {
  final wipe = await askSignOut(context);
  if (wipe == null || !context.mounted) return;
  final pending = store.dirty.length;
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

const _tabNames = {
  'today': ('Vandaag', Icons.home_outlined),
  'jobs': ('Klussen', Icons.calendar_month_outlined),
  'hours': ('Uren', Icons.schedule),
  'notes': ('Notities', Icons.sticky_note_2_outlined),
  'tools': ('Tools', Icons.handyman_outlined),
};

/// Tabs aan/uit zetten (per apparaat).
List<Widget> _displayItems(BuildContext context) {
  final on = store.enabledTabs;
  return [
    const Text(
        'Kies welke tabs je onderin (of op het web links) ziet. Dit geldt '
        'alleen voor dit apparaat. Instellingen blijven altijd bereikbaar via het tandwiel.',
        style: TextStyle(color: muted)),
    const SizedBox(height: 12),
    Card(
      clipBehavior: Clip.antiAlias,
      child: Column(children: [
        for (final t in Store.allTabs)
          SwitchListTile(
            secondary: Icon(_tabNames[t]!.$2),
            title: Text(_tabNames[t]!.$1),
            value: on.contains(t),
            onChanged: on.length == 1 && on.contains(t)
                ? null
                : (v) => store.setTabEnabled(t, v),
          ),
      ]),
    ),
  ];
}

/// Wanneer er voor het laatst is gesynchroniseerd, ook op de achtergrond.
String lastSyncLabel() {
  final t = store.lastSyncTime;
  if (sync.user == null) return 'Log in om bij te werken';
  if (t == null) return 'Nog niet gesynchroniseerd';
  final day = sameDay(t, DateTime.now()) ? 'vandaag' : dateShort(t);
  return 'Laatst gesynchroniseerd: $day ${hm(t)}';
}
