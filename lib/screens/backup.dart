import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../backup.dart';
import '../format.dart';
import '../shows.dart';
import '../store.dart';
import 'common.dart';

class BackupScreen extends StatefulWidget {
  const BackupScreen({super.key});

  @override
  State<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends State<BackupScreen> {
  String? _busy;

  void _say(String t) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(t)));
    }
  }

  Future<void> _run(String label, Future<void> Function() f) async {
    setState(() => _busy = label);
    try {
      await f();
    } on FormatException catch (e) {
      _say(e.message);
    } catch (e) {
      _say('Dat is niet gelukt: $e');
    } finally {
      if (mounted) setState(() => _busy = null);
    }
  }

  Future<void> _tell(String title, List<String> lines) => showDialog<void>(
        context: context,
        builder: (c) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(lines.join('\n\n'))),
          actions: [
            FilledButton(
                onPressed: () => Navigator.pop(c), child: const Text('Oké')),
          ],
        ),
      );

  Future<void> _make() => _run('Reservekopie maken…', () async {
        final now = DateTime.now();
        Map<String, dynamic>? shows;
        String? missing;
        if (!isNoteFriend) {
          try {
            shows = await fetchShows();
          } on ShowsError catch (e) {
            missing = e.message;
          }
        }
        final uri = await FilePicker.saveFile(
            fileName: backupName(now),
            bytes: await createBackup(shows: shows),
            mimeType: 'application/zip');
        // Een browser meldt niet waar het bestand staat: daar is null gewoon goed.
        if (uri == null && !kIsWeb) return; // geannuleerd
        await store.setLastBackup(now);
        if (missing != null && mounted) {
          await _tell('Je shows zitten er niet in', [
            'De rest is gewoon bewaard. De shows van ShowFriend konden niet mee: $missing',
          ]);
          return;
        }
        _say(shows == null || shows.isEmpty
            ? 'Reservekopie bewaard'
            : 'Reservekopie bewaard, met ${count(shows.length, 'show', 'shows')}');
      });

  Future<void> _restore() async {
    final files = await FilePicker.pickFiles(
        type: FileType.custom, allowedExtensions: ['zip']);
    if (files.isEmpty || !mounted) return;
    Backup? b;
    await _run('Bestand lezen…', () async {
      b = Backup.read(await files.first.xFile.readAsBytes());
    });
    final backup = b;
    if (backup == null || !mounted) return;
    final shows = isNoteFriend ? null : backup.shows;
    var items = <ShowItem>[];
    String? noShows; // waarom de shows nu niet terug kunnen
    if (shows != null && shows.isNotEmpty) {
      await _run('Shows vergelijken…', () async {
        try {
          items = await compareShows(shows);
        } on ShowsError catch (e) {
          noShows = e.message;
        }
      });
      if (!mounted) return;
    }
    final overwrite = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        scrollable: true,
        title: const Text('Reservekopie terugzetten'),
        content: Text([
          '${backup.app}${backup.created == null ? '' : ', gemaakt op ${dateLong(backup.created!)} om ${hm(backup.created!)}'}. '
              'Hierin staan ${count(backup.total, 'gegeven', 'gegevens')}.',
          'Met "Aanvullen" komt alleen terug wat hier ontbreekt. '
              'Met "Alles vervangen" wordt ook nieuwer werk teruggedraaid naar deze kopie.',
          'Ben je ingelogd, dan gaat dit naar al je apparaten.',
          if (!isNoteFriend) _aboutShows(shows, items, noShows),
        ].join('\n\n')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Annuleren')),
          TextButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Alles vervangen')),
          FilledButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Aanvullen')),
        ],
      ),
    );
    if (overwrite == null || !mounted) return;
    if (overwrite &&
        !await confirm(
            context,
            'Echt alles vervangen?',
            'Wijzigingen van na deze reservekopie gaan verloren. '
                'Maak eerst een nieuwe kopie als je twijfelt.',
            ok: 'Vervangen')) {
      return;
    }
    // Shows worden nooit vanzelf vervangen: daarover een eigen vraag.
    var chosen = const <String, ShowItem>{};
    final different = [
      for (final i in items)
        if (i.state == ShowState.different) i
    ];
    if (different.isNotEmpty) {
      if (!mounted) return;
      final c = await showDialog<Map<String, ShowItem>>(
          context: context, builder: (_) => ShowChoiceDialog(different));
      if (c == null || !mounted) return;
      chosen = c;
    }
    await _run('Terugzetten…', () async {
      final n = await backup.restore(overwrite: overwrite);
      final text = n == 0
          ? 'Alles stond er al'
          : '${count(n, 'gegeven', 'gegevens')} teruggezet';
      if (shows == null || shows.isEmpty) return _say(text);
      final lines = <String>[];
      if (noShows != null) {
        lines.add('Je shows zijn niet teruggezet: $noShows');
      } else {
        try {
          lines.addAll(_report(await restoreShows(shows, overwrite: chosen),
              shows.length - items.length));
        } on ShowsError catch (e) {
          lines.add('Je shows zijn niet teruggezet: ${e.message}');
        }
      }
      if (lines.isEmpty) return _say(text);
      if (mounted) await _tell('Klaar', ['Je gegevens: ${text.toLowerCase()}.', ...lines]);
    });
  }

  static String _aboutShows(
      Map<String, Object?>? shows, List<ShowItem> items, String? problem) {
    if (shows == null) return 'Er zitten geen shows van ShowFriend in.';
    if (shows.isEmpty) return 'Er stonden geen shows in je account.';
    final head = 'Er ${shows.length == 1 ? 'zit' : 'zitten'} ook '
        '${count(shows.length, 'show', 'shows')} in.';
    if (problem != null) return '$head Die kunnen nu niet terug: $problem';
    int n(ShowState s) => items.where((i) => i.state == s).length;
    final gone = n(ShowState.gone), other = n(ShowState.different);
    return [
      head,
      if (gone == 0 && other == 0) 'Die staan er al.',
      if (gone > 0)
        '$gone ${gone == 1 ? 'is' : 'zijn'} weg en ${gone == 1 ? 'komt' : 'komen'} terug, met nieuwe links.',
      if (other > 0)
        '$other ${other == 1 ? 'is' : 'zijn'} nu anders; daarover krijg je zo een vraag.',
    ].join(' ');
  }

  static List<String> _report(ShowsResult r, int unknown) => [
        if (r.back.isNotEmpty)
          'Terug, met nieuwe links: ${r.back.join(', ')}. Deel de links opnieuw.',
        if (r.beside.isNotEmpty) 'Ernaast gezet: ${r.beside.join(', ')}.',
        if (r.replaced.isNotEmpty) 'Overschreven: ${r.replaced.join(', ')}.',
        if (r.refused.isNotEmpty)
          'Toch niet overschreven, want intussen begonnen of gewijzigd: '
              '${r.refused.join(', ')}. De versie uit de kopie staat ernaast.',
        if (r.failed.isNotEmpty)
          'Niet gelukt: ${r.failed.join(', ')}, want ${r.reason} '
              'Zet de kopie later nog eens terug; wat er al staat komt er niet dubbel bij.',
        if (unknown > 0)
          '${count(unknown, 'show komt', 'shows komen')} uit een nieuwere ShowFriend en ${unknown == 1 ? 'is' : 'zijn'} overgeslagen.',
      ];

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Reservekopie')),
        body: StoreBuilder(
          builder: (context) => ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(
                  isNoteFriend
                      ? 'Eén bestand met al je notities, labels en foto\'s. EventFriend maakt een kopie waar ook je klussen en uren in staan.'
                      : 'Eén bestand met al je klussen, notities, uren, foto\'s en documenten, en de shows van ShowFriend in je account. '
                          'Synchroniseren is geen reservekopie: verwijder je iets, dan verdwijnt het op al je apparaten.',
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 16),
              SizedBox(
                height: 52,
                child: FilledButton.icon(
                  onPressed: _busy == null ? _make : null,
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Reservekopie maken'),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                  store.lastBackup == null
                      ? 'Nog geen reservekopie gemaakt op dit apparaat.'
                      : 'Laatste op dit apparaat: ${dateLong(store.lastBackup!)} om ${hm(store.lastBackup!)}',
                  style: const TextStyle(color: muted)),
              const SizedBox(height: 16),
              OutlinedButton.icon(
                onPressed: _busy == null ? _restore : null,
                icon: const Icon(Icons.settings_backup_restore),
                label: const Text('Reservekopie terugzetten'),
              ),
              if (_busy != null)
                Padding(
                  padding: const EdgeInsets.only(top: 20),
                  child: Row(children: [
                    const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2)),
                    const SizedBox(width: 12),
                    Text(_busy!),
                  ]),
                ),
              const SizedBox(height: 24),
              Text(
                  'Bewaar het bestand op een veilige plek, bijvoorbeeld je NAS. '
                  'Het is niet versleuteld: ook je privénotities en de links van je agenda\'s staan erin. '
                  'Je wachtwoord en pincode staan er niet in'
                  '${isNoteFriend ? '' : ', en de bedienlinks van je shows ook niet'}.',
                  style: const TextStyle(color: muted)),
            ],
          ),
        ),
      );
}

/// Per show die anders is dan in de kopie: ernaast zetten (standaard) of
/// overschrijven. Geeft de shows om te overschrijven, of null bij annuleren.
class ShowChoiceDialog extends StatefulWidget {
  final List<ShowItem> items;
  const ShowChoiceDialog(this.items, {super.key});

  @override
  State<ShowChoiceDialog> createState() => _ShowChoiceDialogState();
}

class _ShowChoiceDialogState extends State<ShowChoiceDialog> {
  final _replace = <String, ShowItem>{};

  Future<void> _done() async {
    if (_replace.isNotEmpty) {
      final names = _replace.values.map((i) => '"${i.nameNow}"').join(', ');
      if (!await confirm(
          context,
          _replace.length == 1
              ? 'Deze show overschrijven?'
              : '${_replace.length} shows overschrijven?',
          '$names: het draaiboek van nu gaat verloren en wordt dat uit de '
              'reservekopie. De links blijven werken.',
          ok: 'Overschrijven')) {
        return;
      }
    }
    if (mounted) Navigator.pop(context, _replace);
  }

  Widget _show(ShowItem i) {
    final at = i.changed;
    return Padding(
      padding: const EdgeInsets.only(top: 16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(i.nameNow, style: const TextStyle(fontWeight: FontWeight.w600)),
        if (at != null)
          Text('Laatst gewijzigd op ${dateLong(at)} om ${hm(at)}',
              style: const TextStyle(color: muted, fontSize: 13)),
        const SizedBox(height: 6),
        if (i.canOverwrite)
          Wrap(spacing: 6, runSpacing: 6, children: [
            ChoiceChip(
                label: Text(i.hasCopy ? 'Zo laten' : 'Kopie ernaast'),
                selected: !_replace.containsKey(i.id),
                onSelected: (_) => setState(() => _replace.remove(i.id))),
            ChoiceChip(
                label: const Text('Overschrijven'),
                selected: _replace.containsKey(i.id),
                onSelected: (_) => setState(() => _replace[i.id] = i)),
          ])
        else
          Text(
              '${i.running ? 'Deze show is begonnen.' : 'Deze show komt uit een nieuwere ShowFriend.'} '
              '${i.hasCopy ? 'Er verandert niets.' : 'Er komt alleen een kopie naast.'}'),
        if (i.hasCopy)
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: Text('De versie uit de reservekopie staat er al naast.',
                style: TextStyle(color: muted, fontSize: 13)),
          ),
      ]),
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Shows die anders zijn'),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                      'In je account staat nu een andere versie dan in de '
                      'reservekopie. Een kopie krijgt "(uit reservekopie)" '
                      'achter de naam.'),
                  for (final i in widget.items) _show(i),
                ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuleren')),
          FilledButton(onPressed: _done, child: const Text('Terugzetten')),
        ],
      );
}
