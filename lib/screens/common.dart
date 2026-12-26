import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../pdf_theme.dart' show splitLinks;
import '../contacts.dart';
import '../format.dart';
import 'places.dart' show resolvePlace;
import '../app_mode.dart';
import '../store.dart';
import '../sync.dart';
import '../travel.dart';
import 'settings.dart';

const muted = Color(0xFF8A8984);

/// Tandwiel rechtsboven: naar de agenda-instellingen.
class SettingsAction extends StatelessWidget {
  const SettingsAction({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
        tooltip: 'Instellingen',
        icon: const Icon(Icons.settings_outlined),
        onPressed: () => Navigator.of(context)
            .push(MaterialPageRoute(builder: (_) => const SettingsScreen())),
      );
}

/// Trek-om-te-verversen: gegevens synchroniseren met je account en
/// (alleen in EventFriend) de agenda's opnieuw ophalen.
Future<void> refreshAll() async {
  await sync.run();
  if (!isNoteFriend) {
    await store.syncAll();
    await refreshTravel();
  }
}

/// Terugknop per tab: geeft true als het tabblad zelf iets te sluiten had
/// (bijvoorbeeld de maandkalender of een zoekopdracht).
final tabBack = <String, bool Function()>{};

/// Rij met grote ronde knoppen, zoals Route en Bellen.
class ActionRow extends StatelessWidget {
  final List<(IconData, String, VoidCallback)> actions;

  /// Eerste knop gevuld (de belangrijkste).
  final bool first;
  const ActionRow(this.actions, {super.key, this.first = false});

  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerLeft,
        heightFactor: 1,
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560), child: _row()),
      );

  Widget _row() => Row(children: [
        for (final (i, (icon, label, onTap)) in actions.indexed) ...[
          if (i > 0) const SizedBox(width: 8),
          Expanded(
            child: SizedBox(
              height: 46,
              child: (i == 0 && first
                  ? FilledButton.new
                  : OutlinedButton.new)(
                onPressed: onTap,
                style: ButtonStyle(
                    padding: const WidgetStatePropertyAll(
                        EdgeInsets.symmetric(horizontal: 6)),
                    side: i == 0 && first
                        ? null
                        : const WidgetStatePropertyAll(
                            BorderSide(color: Color(0xFF4A4539)))),
                child: FittedBox(
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(icon, size: 20),
                    const SizedBox(width: 6),
                    Text(label,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                  ]),
                ),
              ),
            ),
          ),
        ],
      ]);
}

/// Herbouwt bij elke wijziging in de opslag.
class StoreBuilder extends StatelessWidget {
  final WidgetBuilder builder;
  const StoreBuilder({super.key, required this.builder});

  @override
  Widget build(BuildContext context) =>
      ListenableBuilder(listenable: store, builder: (c, _) => builder(c));
}

/// Laat kiezen met welke app je navigeert.
Future<void> openRoute(BuildContext context, String location) async {
  final q = Uri.encodeComponent(location);
  final options = <(IconData, String, Uri)>[
    (
      Icons.map_outlined,
      'Google Maps',
      Uri.parse('https://www.google.com/maps/dir/?api=1&destination=$q')
    ),
    (Icons.navigation_outlined, 'Waze', Uri()), // zie _openWaze
    if (!kIsWeb) (Icons.apps, 'Andere app…', Uri.parse('geo:0,0?q=$q')),
  ];
  await showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Text(location,
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted)),
        ),
        for (final o in options)
          ListTile(
            leading: Icon(o.$1),
            title: Text(o.$2),
            onTap: () {
              Navigator.pop(c);
              if (o.$2 == 'Waze') {
                _openWaze(location);
              } else {
                launchUrl(o.$3, mode: LaunchMode.externalApplication);
              }
            },
          ),
        ListTile(
          leading: const Icon(Icons.copy),
          title: const Text('Adres kopiëren'),
          onTap: () {
            Clipboard.setData(ClipboardData(text: location));
            Navigator.pop(c);
          },
        ),
        const SizedBox(height: 8),
      ]),
    ),
  );
}

/// Waze navigeert betrouwbaar naar coördinaten; een adres als zoekterm
/// opent vaak alleen de zoekbalk. Daarom eerst het adres opzoeken.
Future<void> _openWaze(String location) async {
  final q = Uri.encodeComponent(location);
  String params;
  try {
    final p =
        (await resolvePlace(location).timeout(const Duration(seconds: 8)))!;
    params = 'll=${p.lat},${p.lon}&navigate=yes';
  } catch (_) {
    params = 'q=$q&navigate=yes';
  }
  if (!kIsWeb) {
    try {
      if (await launchUrl(Uri.parse('waze://?$params'),
          mode: LaunchMode.externalApplication)) {
        return;
      }
    } catch (_) {}
  }
  await launchUrl(Uri.parse('https://waze.com/ul?$params'),
      mode: LaunchMode.externalApplication);
}

/// Belt de contactpersoon van een klus; bij meer nummers kies je eerst wie.
Future<void> callJob(BuildContext context, Job job) async {
  final contacts = job.contacts;
  if (contacts.isEmpty) return;
  if (contacts.length == 1) return callNumber(contacts.first.number);
  final c = await showModalBottomSheet<Contact>(
    context: context,
    showDragHandle: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final p in contacts)
            ListTile(
              leading: const Icon(Icons.phone_outlined),
              title: Text(p.name.isEmpty ? p.number : p.name),
              subtitle: p.name.isEmpty
                  ? null
                  : Text([if (p.role.isNotEmpty) p.role, p.number].join(' · ')),
              onTap: () => Navigator.pop(c, p),
            ),
        ]),
      ),
    ),
  );
  if (c != null) await callNumber(c.number);
}

/// Inklokken. Staan er vandaag meer klussen, dan kies je eerst welke.
Future<bool> clockInFlow(BuildContext context) async {
  final jobs =
      store.jobsOn(DateTime.now()).where((j) => !store.isPersonal(j)).toList();
  if (jobs.length < 2) {
    await store.clockIn(job: jobs.firstOrNull);
    return true;
  }
  final r = await showModalBottomSheet<(Job?,)>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (c) => SafeArea(
      child: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text('Voor welke klus klok je in?',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
          for (final j in jobs)
            ListTile(
              leading: const Icon(Icons.play_circle_outline),
              title: Text(j.title),
              subtitle: Text(
                  '${store.clientName(j)} · ${hm(j.start)}–${hm(j.end)}'),
              onTap: () => Navigator.pop(c, (j,)),
            ),
          ListTile(
            leading: const Icon(Icons.schedule),
            title: const Text('Zonder klus'),
            onTap: () => Navigator.pop(c, (null,)),
          ),
        ]),
      ),
    ),
  );
  if (r == null) return false;
  await store.clockIn(job: r.$1);
  return true;
}

Future<void> callNumber(String number) =>
    launchUrl(Uri(scheme: 'tel', path: number));

Future<bool> confirm(BuildContext context, String title, String body,
    {String ok = 'Verwijderen'}) async {
  final r = await showDialog<bool>(
    context: context,
    builder: (c) => AlertDialog(
      title: Text(title),
      content: Text(body),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Annuleren')),
        FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok)),
      ],
    ),
  );
  return r ?? false;
}

class SectionTitle extends StatelessWidget {
  final String text;
  final Widget? trailing;
  const SectionTitle(this.text, {super.key, this.trailing});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 16, 4, 8),
        child: Row(children: [
          Expanded(
              child: Text(text,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600))),
          if (trailing != null) trailing!,
        ]),
      );
}

class EmptyHint extends StatelessWidget {
  final IconData icon;
  final String title;
  final String body;
  final Widget? action;
  const EmptyHint(
      {super.key,
      required this.icon,
      required this.title,
      required this.body,
      this.action});

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icon, size: 40, color: muted),
          const SizedBox(height: 12),
          Text(title,
              textAlign: TextAlign.center,
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 6),
          Text(body,
              textAlign: TextAlign.center,
              style: const TextStyle(color: muted)),
          if (action != null) ...[const SizedBox(height: 16), action!],
        ]),
      );
}

/// Naam van de opdrachtgever, klein en duidelijk boven de klusnaam.
class ClientLabel extends StatelessWidget {
  final Job job;
  final double size;
  const ClientLabel(this.job, {super.key, this.size = 12});

  @override
  Widget build(BuildContext context) => Text(
        store.clientName(job),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          // Eigen kleur per opdrachtgever; persoonlijk is rustig grijs.
          color: Color(store.clientColor(job)),
          fontSize: size,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.3,
        ),
      );
}

/// Kaarten in kolommen op een breed scherm, onder elkaar op de telefoon.
class TileGrid extends StatelessWidget {
  final List<Widget> children;
  final double minTileWidth;
  const TileGrid({super.key, required this.children, this.minTileWidth = 320});

  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final cols = (box.maxWidth / minTileWidth).floor().clamp(1, 4);
        if (cols == 1) return Column(children: children);
        const gap = 8.0;
        final w = (box.maxWidth - gap * (cols - 1)) / cols;
        return Wrap(
          spacing: gap,
          children: [for (final c in children) SizedBox(width: w, child: c)],
        );
      });
}

/// Selecteerbare tekst waarin webadressen aantikbaar zijn.
class LinkText extends StatefulWidget {
  final String text;
  final TextStyle? style;
  const LinkText(this.text, {super.key, this.style});

  @override
  State<LinkText> createState() => _LinkTextState();
}

class _LinkTextState extends State<LinkText> {
  final _recognizers = <TapGestureRecognizer>[];

  void _clear() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  void dispose() {
    _clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _clear();
    final link = TextStyle(
        color: Theme.of(context).colorScheme.primary,
        decoration: TextDecoration.underline);
    return SelectableText.rich(TextSpan(style: widget.style, children: [
      for (final p in splitLinks(widget.text))
        if (p.$2 == null)
          TextSpan(text: p.$1)
        else
          TextSpan(
            text: p.$1,
            style: link,
            recognizer: (TapGestureRecognizer()
              ..onTap = () => launchUrl(Uri.parse(p.$2!),
                  mode: LaunchMode.externalApplication))
              .._register(_recognizers),
          ),
    ]));
  }
}

extension on TapGestureRecognizer {
  void _register(List<TapGestureRecognizer> l) => l.add(this);
}
