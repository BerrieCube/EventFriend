import 'dart:io';
import 'dart:typed_data';

import 'package:eventfriend/backup.dart';
import 'package:eventfriend/store.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hive_flutter/hive_flutter.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  Uint8List bytes(int n, int v) => Uint8List.fromList(List.filled(n, v));

  setUp(() async => dir = await Directory.systemTemp.createTemp('ef_g'));
  tearDown(() async {
    await store.close();
    await dir.delete(recursive: true);
  });

  group('foto\'s los van hun gegevens', () {
    /// Zet gegevens neer zoals versie 0.1.25 en ouder ze bewaarde.
    Future<void> oldData() async {
      Hive.init(dir.path);
      final photos = await Hive.openBox('photos'),
          docs = await Hive.openBox('docs');
      await photos.put('p1', {
        'id': 'p1',
        'jobKey': 'note:n',
        'caption': 'Rek',
        'created': '2026-01-01T10:00:00',
        'bytes': bytes(1000, 7)
      });
      await docs.put('d1', {
        'id': 'd1',
        'type': 'file',
        'name': 'callsheet.pdf',
        'created': '2026-01-01T10:00:00',
        'bytes': bytes(500, 9)
      });
      await docs.put('l1', {
        'id': 'l1',
        'type': 'link',
        'name': 'Site',
        'url': 'https://example.com',
        'created': '2026-01-01T10:00:00',
        'bytes': null
      });
      await Hive.close();
    }

    test('bestaande foto\'s en bestanden blijven, ook na opnieuw openen',
        () async {
      await oldData();
      for (var i = 0; i < 2; i++) {
        await store.init(path: dir.path);
        expect(store.noteImages('n').single.caption, 'Rek');
        expect(await store.mediaBytes('photo', 'p1'), bytes(1000, 7));
        expect(await store.mediaBytes('doc', 'd1'), bytes(500, 9));
        expect(store.libraryDocs, hasLength(2));
        expect(Hive.box('photos').get('p1').containsKey('bytes'), isFalse);
        expect(store.dirty, isEmpty, reason: 'niets opnieuw uploaden');
        await store.close();
      }
      await store.init(path: dir.path);
    });

    test('halverwege onderbroken: gaat de volgende keer verder', () async {
      await oldData();
      final blobs = await Hive.openLazyBox('blobs');
      await blobs.put('photo|p1', bytes(10, 1)); // half geschreven kopie
      await Hive.close();
      await store.init(path: dir.path);
      expect(await store.mediaBytes('photo', 'p1'), bytes(1000, 7));
    });

    test('toevoegen, weghalen en de voorraad in het geheugen', () async {
      await store.init(path: dir.path);
      await store.addPhoto('k', bytes(2000, 3));
      final id = store.photosFor('k').single.id;
      expect(await store.mediaBytes('photo', id), bytes(2000, 3));
      expect(store.cachedMedia('photo', id), isNotNull);
      await store.deletePhoto(id);
      expect(store.hasMedia('photo', id), isFalse);
      expect(await store.mediaBytes('photo', id), isNull);
    });
  });

  group('pincode', () {
    test('oude leesbare pincode wordt omgezet', () async {
      Hive.init(dir.path);
      await (await Hive.openBox('sync')).put('privatePin', '1234');
      await Hive.close();
      await store.init(path: dir.path);
      final box = Hive.box('sync');
      expect(box.get('privatePin'), isNull);
      expect('${box.toMap()}', isNot(contains('1234')));
      await box.flush();
      expect(String.fromCharCodes(File('${dir.path}/sync.hive').readAsBytesSync()),
          isNot(contains('1234')),
          reason: 'ook niet als restje op schijf');
      expect(store.hasPin, isTrue);
      expect(await store.checkPin('1235'), isFalse);
      expect(await store.checkPin('1234'), isTrue);
    });

    test('na vijf fouten wachten, ook met de goede code', () async {
      await store.init(path: dir.path);
      await store.setPin('4321');
      for (var i = 0; i < 4; i++) {
        await store.checkPin('0');
      }
      expect(store.pinWait, Duration.zero);
      await store.checkPin('0');
      expect(store.pinWait.inSeconds, inInclusiveRange(28, 30));
      expect(await store.checkPin('4321'), isFalse);
      await Hive.box('sync').put('pinUntil', '2020-01-01T00:00:00');
      expect(await store.checkPin('4321'), isTrue);
      expect(Hive.box('sync').get('pinFails'), isNull);
      await store.setPin(null);
      expect(store.hasPin, isFalse);
    });
  });

  group('reservekopie', () {
    Note note(String id, String text) => Note(
        id: id,
        title: id,
        text: text,
        created: DateTime(2026),
        updated: DateTime(2026));

    Future<void> fill() async {
      await store.saveNote(note('a', 'een'));
      await store.addPhoto('note:a', bytes(3000, 5));
      await store.setPin('1234');
      await store.setPref('home', 'Domplein 9');
      await store.saveManualJob(Job(
          key: 'manual|1',
          calId: 'manual',
          title: 'Gala',
          location: '',
          description: '',
          start: DateTime(2026),
          end: DateTime(2026, 1, 2)));
      // Afgelopen klus uit een agenda, staat nergens anders.
      await Hive.box('jobs').put('cal|9', {
        'key': 'cal|9',
        'calId': 'cal',
        'title': 'Oud',
        'location': '',
        'description': '',
        'start': '2025-01-01T08:00:00',
        'end': '2025-01-01T17:00:00'
      });
    }

    test('heen en terug op een leeg apparaat', () async {
      await store.init(path: dir.path);
      await fill();
      final zip = await createBackup();
      expect(String.fromCharCodes(zip), isNot(contains('pinHash')));
      await store.wipe();
      expect([store.notes.length, store.jobs.length, store.hasPin],
          [0, 0, false]);
      expect(store.dirty, isEmpty, reason: 'wissen gaat niet naar het account');

      final b = Backup.read(zip);
      expect(b.app, 'EventFriend');
      expect(await b.restore(overwrite: false), b.total);
      expect(store.note('a')!.text, 'een');
      expect(store.jobs.map((j) => j.title).toSet(), {'Gala', 'Oud'});
      expect(store.homeAddress, 'Domplein 9');
      expect(await store.mediaBytes('photo', store.noteImages('a').single.id),
          bytes(3000, 5));
      expect(store.dirty.keys, contains('note|a'));
      expect(store.dirty.keys, isNot(contains('job|cal|9')));
    });

    test('standaard blijft nieuwer werk staan', () async {
      await store.init(path: dir.path);
      await fill();
      final b = Backup.read(await createBackup());
      await store.saveNote(store.note('a')!..text = 'nieuwer');
      await store.deleteJob('manual|1');
      expect(await b.restore(overwrite: false), 1);
      expect(store.note('a')!.text, 'nieuwer');
      expect(store.job('manual|1'), isNotNull);
      expect(await b.restore(overwrite: true), 1);
      expect(store.note('a')!.text, 'een');
    });

    test('verkeerd bestand', () async {
      await store.init(path: dir.path);
      expect(() => Backup.read(bytes(100, 1)), throwsFormatException);
    });
  });
}
