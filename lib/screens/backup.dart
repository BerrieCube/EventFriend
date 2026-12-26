import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../backup.dart';
import '../format.dart';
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

  Future<void> _make() => _run('Reservekopie maken…', () async {
        final now = DateTime.now();
        final uri = await FilePicker.saveFile(
            fileName: backupName(now),
            bytes: await createBackup(),
            mimeType: 'application/zip');
        if (uri == null) return; // geannuleerd
        await store.setLastBackup(now);
        _say('Reservekopie bewaard');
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
    final overwrite = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Reservekopie terugzetten'),
        content: Text([
          '${backup.app}${backup.created == null ? '' : ', gemaakt op ${dateLong(backup.created!)} om ${hm(backup.created!)}'}. '
              'Hierin staan ${count(backup.total, 'gegeven', 'gegevens')}.',
          'Met "Aanvullen" komt alleen terug wat hier ontbreekt. '
              'Met "Alles vervangen" wordt ook nieuwer werk teruggedraaid naar deze kopie.',
          'Ben je ingelogd, dan gaat dit naar al je apparaten.',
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
    await _run('Terugzetten…', () async {
      final n = await backup.restore(overwrite: overwrite);
      _say(n == 0
          ? 'Alles stond er al'
          : '${count(n, 'gegeven', 'gegevens')} teruggezet');
    });
  }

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
                      : 'Eén bestand met al je klussen, notities, uren, foto\'s en documenten. '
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
              const Text(
                  'Bewaar het bestand op een veilige plek, bijvoorbeeld je NAS. '
                  'Het is niet versleuteld: ook je privénotities en de links van je agenda\'s staan erin. '
                  'Je wachtwoord en pincode staan er niet in.',
                  style: TextStyle(color: muted)),
            ],
          ),
        ),
      );
}
