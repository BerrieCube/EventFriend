import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../format.dart';
import '../pdf_export.dart';
import '../showfriend_logo.dart';
import '../store.dart';
import '../travel.dart';
import 'clashes.dart';
import 'common.dart';
import 'contacts.dart';
import 'dashboard.dart' show TravelLine;
import 'docs.dart';
import 'expenses.dart';
import 'hours.dart';
import 'jobs.dart';
import 'media.dart';
import 'notes.dart';
import 'receipts.dart';
import 'web_extras.dart';

/// Klus die in het tabblad Klussen naast de lijst moet openen.
final jobRequest = ValueNotifier<String?>(null);

/// Het hoofdscherm van EventFriend luistert naar [jobRequest].
bool jobRequestActive = false;

/// Vanaf deze schermbreedte staan lijst en klus naast elkaar.
const jobSideWidth = 1100.0;

void openJob(BuildContext context, String key) {
  // Op een groot scherm opent de klus naast de lijst.
  final side = JobSide.of(context);
  if (side != null) return side.open(key);
  if (jobRequestActive && MediaQuery.sizeOf(context).width >= jobSideWidth) {
    jobRequest.value = key;
    return;
  }
  withWebPath(
      jobPath(key),
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => JobDetailScreen(jobKey: key))));
}

String jobPath(String key) => '/klus/${Uri.encodeComponent(key)}';

/// Vertelt kaarten in de klussenlijst dat er een detailvak naast staat.
class JobSide extends InheritedWidget {
  final String? selected;
  final ValueChanged<String> open;
  const JobSide(
      {super.key,
      required this.selected,
      required this.open,
      required super.child});

  static JobSide? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<JobSide>();

  @override
  bool updateShouldNotify(JobSide old) => old.selected != selected;
}

class JobDetailScreen extends StatelessWidget {
  final String jobKey;

  /// Naast de lijst op een groot scherm: geen terugknop.
  final bool embedded;
  const JobDetailScreen(
      {super.key, required this.jobKey, this.embedded = false});

  Future<void> _addPhoto(BuildContext context, ImageSource source) async {
    try {
      final picker = ImagePicker();
      final files = source == ImageSource.gallery
          ? await picker.pickMultiImage(maxWidth: 1800, imageQuality: 80)
          : [
              if (await picker.pickImage(
                      source: source, maxWidth: 1800, imageQuality: 80)
                  case final x?)
                x
            ];
      for (final x in files) {
        await store.addPhoto(jobKey, await x.readAsBytes());
      }
    } catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Foto toevoegen mislukt: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return StoreBuilder(builder: (context) {
      final job = store.job(jobKey);
      if (job == null) {
        return Scaffold(
            appBar: AppBar(automaticallyImplyLeading: !embedded),
            body: const Center(child: Text('Deze klus bestaat niet meer.')));
      }
      final notes = store.notesFor(job.key);
      final photos = store.photosFor(job.key);
      final hours = store.hours.where((h) => h.jobKey == job.key).toList();
      final personal = store.isPersonal(job);
      Tab tab(String t, int n) => Tab(text: n == 0 ? t : '$t $n');

      return DefaultTabController(
        length: personal ? 3 : 4,
        child: Scaffold(
          appBar: AppBar(
            automaticallyImplyLeading: !embedded,
            title: embedded ? null : const Text('Klus'),
            actions: [
              if (!personal)
                IconButton(
                    tooltip: 'Klok en draaiboek in ShowFriend',
                    icon: const ShowFriendLogo(),
                    onPressed: () => openShowFriend(job: job)),
              PopupMenuButton<String>(
                tooltip: 'Meer',
                onSelected: (v) async {
                  if (v == 'pdf') exportJobPdf(context, job);
                  if (v == 'edit') editManualJob(context, job: job);
                  if (v == 'del' &&
                      await confirm(context, 'Klus verwijderen?',
                          [
                            'De klus wordt verwijderd. Notities en foto\'s blijven in de app.',
                            if (store.receiptsFor(job.key).length case final n
                                when n > 0)
                              n == 1
                                  ? 'Het bonnetje wordt wel verwijderd.'
                                  : 'De $n bonnetjes worden wel verwijderd.',
                          ].join(' '))) {
                    await store.deleteJob(job.key);
                    if (context.mounted && !embedded) Navigator.pop(context);
                  }
                },
                itemBuilder: (_) => [
                  const PopupMenuItem(
                      value: 'pdf', child: Text('Notities, foto\'s en bonnetjes als PDF')),
                  if (job.isManual) ...const [
                    PopupMenuItem(value: 'edit', child: Text('Klus wijzigen')),
                    PopupMenuItem(value: 'del', child: Text('Verwijderen')),
                  ],
                ],
              ),
            ],
          ),
          body: FileTarget(
            label: 'Loslaten om bij deze klus te zetten',
            onFiles: (files) async {
              final messenger = ScaffoldMessenger.of(context);
              final ok = withinLimit(context, files, 50);
              for (final (name, bytes) in ok) {
                isImageFile(name)
                    ? await store.addPhoto(job.key, bytes)
                    : await store.addFile(name, bytes, job: job);
              }
              if (ok.isNotEmpty) {
                messenger.showSnackBar(SnackBar(
                    content: Text(
                        '${count(ok.length, 'bestand', 'bestanden')} toegevoegd')));
              }
            },
            child: Column(children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClientLabel(job, size: 14),
                      const SizedBox(height: 2),
                      Text(job.title,
                          maxLines: 3,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 22,
                              height: 1.2,
                              fontWeight: FontWeight.w600)),
                      const SizedBox(height: 4),
                      Text(
                          sameDay(job.start, job.end)
                              ? '${dateLong(job.start)} · ${hm(job.start)}–${hm(job.end)}'
                              : '${dateLong(job.start)} ${hm(job.start)} – ${dateLong(job.end)} ${hm(job.end)}',
                          style: const TextStyle(color: muted)),
                      if (job.location.isNotEmpty)
                        Text(job.location,
                            style: const TextStyle(color: muted)),
                      ClashLines(job.key, dismiss: true),
                      const SizedBox(height: 12),
                      ActionRow([
                        if (job.location.isNotEmpty)
                          (
                            Icons.navigation_outlined,
                            'Route',
                            () => openRoute(context, job.location)
                          ),
                        if (job.contacts.isNotEmpty)
                          (
                            Icons.phone_outlined,
                            'Bellen',
                            () => callJob(context, job)
                          ),
                        (
                          Icons.edit_note,
                          'Notitie',
                          () => editNote(context, job: job)
                        ),
                      ], first: true),
                    ]),
              ),
              TabBar(tabs: [
                const Tab(text: 'Info'),
                if (!personal) tab('Uren', hours.length),
                tab('Notities', notes.length),
                tab('Foto\'s', photos.length),
              ]),
              Expanded(
                child: TabBarView(children: [
                  _info(context, job, personal),
                  if (!personal) _hours(context, job, hours),
                  _notes(context, job, notes),
                  _photos(context, job, photos),
                ]),
              ),
            ]),
          ),
        ),
      );
    });
  }

  static const _pad = EdgeInsets.fromLTRB(16, 4, 16, 32);

  Widget _info(BuildContext context, Job job, bool personal) {
    final docs = store.docsFor(job.key), contacts = job.contacts;
    final leave = departureFor(job);
    return ListView(padding: _pad, children: [
      if (!personal &&
          job.location.isNotEmpty &&
          job.start.isAfter(DateTime.now())) ...[
        const SizedBox(height: 8),
        Card(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
            child:
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (leave != null)
                Text('Vertrek om ${hm(leave)}',
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600)),
              TravelLine(job: job),
            ]),
          ),
        ),
      ],
      if (contacts.isNotEmpty) ...[
        SectionTitle('Contact',
            trailing: personal || job.isManual
                ? null
                : TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => ContactsScreen(calId: job.calId))),
                    child: Text('Alle van ${store.clientName(job)}',
                        overflow: TextOverflow.ellipsis))),
        for (final p in contacts)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Card(
              child: ListTile(
                title: Text(p.name.isEmpty ? p.number : p.name),
                subtitle: p.name.isEmpty
                    ? null
                    : Text(
                        [if (p.role.isNotEmpty) p.role, p.number].join(' · ')),
                trailing: Icon(Icons.phone_outlined,
                    color: Theme.of(context).colorScheme.primary),
                onTap: () => callNumber(p.number),
              ),
            ),
          ),
      ],
      if (job.description.isNotEmpty) ...[
        SectionTitle(job.isManual ? 'Omschrijving' : 'Info uit de agenda'),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: LinkText(job.description),
          ),
        ),
      ],
      SectionTitle('Callsheet en documenten',
          trailing: IconButton(
              tooltip: 'Document toevoegen',
              icon: const Icon(Icons.upload_file),
              onPressed: () => pickAndAddFile(context, job: job))),
      if (docs.isEmpty)
        Text(
            'Voeg de callsheet (PDF) toe. Hij wordt ${docRetention.inDays} dagen na de klus automatisch verwijderd.',
            style: const TextStyle(color: muted)),
      for (final d in docs) DocTile(doc: d, siblings: docs),
      if (!personal) ...[
        SectionTitle('Kilometers en onkosten',
            trailing: TextButton.icon(
                onPressed: () => addReceipt(context, job),
                icon: const Icon(Icons.receipt_long_outlined, size: 18),
                label: const Text('Bonnetje'))),
        ExpensesCard(job: job),
        ReceiptsSection(job: job),
      ],
    ]);
  }

  Widget _hours(BuildContext context, Job job, List<TimeEntry> hours) {
    final total = hours.fold(Duration.zero, (s, h) => s + h.worked);
    final running = store.running;
    return ListView(padding: _pad, children: [
      const SizedBox(height: 8),
      Row(children: [
        Expanded(
            child: Text('Totaal ${duration(total)}',
                style: const TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w600))),
        if (running == null)
          TextButton.icon(
              onPressed: () => store.clockIn(job: job),
              icon: const Icon(Icons.login, size: 18),
              label: const Text('Inklokken'))
        else if (running.jobKey == job.key)
          TextButton.icon(
              onPressed: store.clockOut,
              icon: const Icon(Icons.logout, size: 18),
              label: const Text('Uitklokken')),
        TextButton.icon(
            onPressed: () => editEntry(context, job: job),
            icon: const Icon(Icons.add, size: 18),
            label: const Text('Uren')),
      ]),
      const SizedBox(height: 8),
      if (hours.isEmpty)
        const Text('Nog geen uren bij deze klus.',
            style: TextStyle(color: muted)),
      for (final h in hours)
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Card(
            child: ListTile(
              title: Text(
                  '${dateShort(h.start)} · ${hm(h.start)}–${h.end == null ? 'nu' : hm(h.end!)}'),
              subtitle: h.pauseMin == 0 && h.note.isEmpty
                  ? null
                  : Text([
                      if (h.pauseMin > 0) '${h.pauseMin} min pauze',
                      if (h.note.isNotEmpty) h.note,
                    ].join(' · ')),
              trailing: Text(duration(h.worked),
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              onTap: () => editEntry(context, entry: h),
            ),
          ),
        ),
    ]);
  }

  Widget _notes(BuildContext context, Job job, List<Note> notes) =>
      ListView(padding: _pad, children: [
        const SizedBox(height: 8),
        if (notes.isEmpty)
          EmptyHint(
              icon: Icons.sticky_note_2_outlined,
              title: 'Nog geen notities',
              body: 'Notities bij deze klus zie je ook in NoteFriend.',
              action: FilledButton.icon(
                  onPressed: () => editNote(context, job: job),
                  icon: const Icon(Icons.add),
                  label: const Text('Notitie maken'))),
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: NoteCard(
                note: n,
                selected: false,
                onTap: () => editNote(context, note: n, job: job)),
          ),
      ]);

  Widget _photos(BuildContext context, Job job, List<Photo> photos) =>
      ListView(padding: _pad, children: [
        const SizedBox(height: 8),
        ActionRow([
          if (!kIsWeb)
            (
              Icons.photo_camera_outlined,
              'Foto maken',
              () => _addPhoto(context, ImageSource.camera)
            ),
          (
            Icons.photo_library_outlined,
            kIsWeb ? 'Foto\'s toevoegen' : 'Uit galerij',
            () => _addPhoto(context, ImageSource.gallery)
          ),
        ]),
        const SizedBox(height: 12),
        if (photos.isEmpty)
          const Text(
              kIsWeb
                  ? 'Nog geen foto\'s. Je kunt ze ook hierheen slepen of plakken.'
                  : 'Nog geen foto\'s bij deze klus.',
              style: TextStyle(color: muted)),
        LayoutBuilder(
          builder: (context, box) => GridView.count(
            crossAxisCount: (box.maxWidth / 130).floor().clamp(3, 8),
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 6,
            crossAxisSpacing: 6,
            children: [
              for (final p in photos)
                GestureDetector(
                  onTap: () => Navigator.of(context).push(MaterialPageRoute(
                      builder: (_) =>
                          PhotoPager(jobKey: job.key, initial: p.id))),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child:
                        StoredImage(p.id, cacheWidth: 400, fit: BoxFit.cover),
                  ),
                ),
            ],
          ),
        ),
      ]);
}
