import 'package:flutter/material.dart';

import '../format.dart';
import '../store.dart';
import 'common.dart';
import 'contacts.dart';
import 'docs.dart';
import 'hours.dart';
import 'jobs.dart';
import 'notes.dart';

/// Vergrootglas in de titelbalk: zoeken door alles.
class SearchAction extends StatelessWidget {
  const SearchAction({super.key});

  @override
  Widget build(BuildContext context) => IconButton(
      tooltip: 'Zoeken in alles',
      icon: const Icon(Icons.search),
      onPressed: () => openSearch(context));
}

Future<void> openSearch(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute(builder: (_) => const SearchScreen()));

/// Klussen, notities, documenten, contacten en uren in één keer.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key});

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _ctrl = TextEditingController();

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          titleSpacing: 0,
          title: TextField(
            controller: _ctrl,
            autofocus: true,
            textInputAction: TextInputAction.search,
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontSize: 18),
            decoration: const InputDecoration(
                hintText: 'Klus, notitie, document, naam…',
                filled: false,
                border: InputBorder.none),
          ),
          actions: [
            if (_ctrl.text.isNotEmpty)
              IconButton(
                  tooltip: 'Leegmaken',
                  icon: const Icon(Icons.close),
                  onPressed: () => setState(_ctrl.clear)),
          ],
        ),
        body: StoreBuilder(builder: (context) => _results(context)),
      );

  Widget _results(BuildContext context) {
    final r = searchAll(_ctrl.text);
    if (r == null) {
      return const EmptyHint(
          icon: Icons.search,
          title: 'Zoeken in alles',
          body: 'Typ minstens twee letters. Meer woorden mag ook, '
              'bijvoorbeeld "lichtwerk callsheet".');
    }
    if (r.isEmpty) {
      return const EmptyHint(
          icon: Icons.search_off,
          title: 'Niets gevonden',
          body: 'Probeer een ander of korter woord.');
    }
    Widget head(String t, int n) => SectionTitle('$t ($n)');
    const most = 25;
    return ListView(padding: const EdgeInsets.fromLTRB(16, 0, 16, 32), children: [
      if (r.jobs.isNotEmpty) head('Klussen', r.jobs.length),
      for (final j in r.jobs.take(most)) JobCard(job: j, showDate: true),
      if (r.notes.isNotEmpty) head('Notities', r.notes.length),
      for (final n in r.notes.take(most))
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            child: ListTile(
              leading: Icon(Icons.sticky_note_2_outlined,
                  color: spaceColor(n.space)),
              title: Text(n.heading,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  [
                    if (n.jobTitle != null) n.jobTitle!,
                    n.text.replaceAll('\n', ' '),
                  ].join(' · '),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis),
              onTap: () => editNote(context, note: n),
            ),
          ),
        ),
      if (r.locked)
        Card(
          child: ListTile(
            leading: const Icon(Icons.lock_outline),
            title: Text('Ook zoeken in ${store.spaceName('private')}'),
            onTap: () async {
              if (await unlockPrivate(context) && mounted) setState(() {});
            },
          ),
        ),
      if (r.docs.isNotEmpty) head('Documenten en links', r.docs.length),
      for (final d in r.docs.take(most)) DocTile(doc: d),
      if (r.contacts.isNotEmpty) head('Contacten', r.contacts.length),
      for (final (cal, c) in r.contacts.take(most))
        ContactTile(calId: cal.id, item: c),
      if (r.hours.isNotEmpty) head('Uren', r.hours.length),
      for (final h in r.hours.take(most))
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            child: ListTile(
              leading: const Icon(Icons.schedule),
              title: Text(h.jobTitle.isEmpty ? 'Zonder klus' : h.jobTitle),
              subtitle: Text(
                  '${dateShort(h.start)} ${h.start.year} · ${duration(h.worked)}'
                  '${h.note.isEmpty ? '' : ' · ${h.note}'}'),
              onTap: () => editEntry(context, entry: h),
            ),
          ),
        ),
    ]);
  }
}

class SearchResult {
  final List<Job> jobs;
  final List<Note> notes;
  final List<Doc> docs;
  final List<(CalendarSource, ClientContact)> contacts;
  final List<TimeEntry> hours;

  /// Er staan ook notities achter de pincode die niet zijn doorzocht.
  final bool locked;
  const SearchResult(
      this.jobs, this.notes, this.docs, this.contacts, this.hours, this.locked);

  bool get isEmpty =>
      jobs.isEmpty &&
      notes.isEmpty &&
      docs.isEmpty &&
      contacts.isEmpty &&
      hours.isEmpty &&
      !locked;
}

/// null = te kort om te zoeken. Elk woord moet ergens in voorkomen.
SearchResult? searchAll(String query) {
  final words = query
      .toLowerCase()
      .split(RegExp(r'\s+'))
      .where((w) => w.isNotEmpty)
      .toList();
  if (words.join().length < 2) return null;
  bool hit(Iterable<String?> parts) {
    final t = parts.whereType<String>().join(' ').toLowerCase();
    return words.every(t.contains);
  }

  String when(DateTime d) => '${dateLong(d)} ${d.day}-${d.month}-${d.year}';
  final now = DateTime.now();
  final closed = store.hasPin && !privateUnlocked;
  return SearchResult(
    store.jobs
        .where((j) => hit([
              j.title,
              j.location,
              j.description,
              store.clientName(j),
              when(j.start)
            ]))
        .toList()
      // Dichtst bij vandaag eerst.
      ..sort((a, b) => a.start
          .difference(now)
          .abs()
          .compareTo(b.start.difference(now).abs())),
    store.notes
        .where((n) =>
            !(closed && n.space == 'private') &&
            hit([n.title, n.text, n.jobTitle, ...n.tags]))
        .toList(),
    store.allDocs.where((d) {
      final j = store.job(d.jobKey);
      return hit([d.name, d.url, j?.title, if (j != null) store.clientName(j)]);
    }).toList(),
    [
      for (final c in store.calendars.where((c) => !c.personal))
        for (final x in store.contactsOf(c.id))
          if (hit([
            c.name,
            x.contact.name,
            x.contact.role,
            x.contact.phone,
            x.contact.email
          ]))
            (c, x)
    ],
    store.hours.where((h) => hit([h.jobTitle, h.note, when(h.start)])).toList(),
    closed && store.notes.any((n) => n.space == 'private'),
  );
}
