import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:eventfriend/merge.dart';
import 'package:eventfriend/note_color.dart';
import 'package:eventfriend/screens/common.dart' show muted;
import 'package:eventfriend/store.dart';
import 'package:eventfriend/sync.dart';
import 'package:flutter/material.dart' show Color;
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/fake_supabase.dart';

/// Kleur van een notitie: blijft staan, ook als een oudere app-versie of een
/// assistent het veld weglaat.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Map<String, dynamic> raw([Map<String, dynamic> m = const {}]) => {
        'id': 'x',
        'text': 'tekst',
        'jobKey': null,
        'jobTitle': null,
        'created': '2026-01-01T00:00:00.000',
        'updated': '2026-01-01T00:00:00.000',
        'lockscreen': false,
        'widget': false,
        'title': 'T',
        'content': null,
        'pinned': false,
        'tags': <String>['a'],
        'order': 1.0,
        'archived': false,
        'trashed': null,
        'space': 'work',
        ...m
      };

  test('zonder kleur: byte voor byte gelijk', () {
    expect(jsonEncode(Note.fromMap(raw()).toMap()), jsonEncode(raw()));
    final n = Note.fromMap(raw())..setColor(null);
    expect(jsonEncode(n.toMap()), jsonEncode(raw()));
  });

  test('kleur kiezen, wijzigen en weghalen', () {
    final n = Note.fromMap(raw())..setColor('red');
    expect(n.toMap()['color'], 'red');
    n.setColor(null);
    expect(n.toMap()['color'], Note.noColor);
    expect(noteColorOf(n.color), isNull);
    expect(noteColorOf('Rood')!.id, 'red');
    expect(noteColorOf('#ff0000'), isNull);
    // Een kleur uit een nieuwere versie blijft bewaard.
    expect(Note.fromMap(raw({'color': 'mint'})).toMap()['color'], 'mint');
    expect(Note.fromMap(raw({'color': 5})).color, isNull);
  });

  test('samenvoegen: weggelaten is niet weggehaald', () {
    final base = raw({'color': 'red'});
    String? c(Map<String, dynamic> l, Map<String, dynamic> r,
            {bool localNewer = false}) =>
        merge3('note', base, l, r, localNewer: localNewer).data['color'];
    expect(c(base, raw({'text': 'aangevuld'})), 'red');
    expect(c(raw(), {...base, 'text': 'elders'}, localNewer: true), 'red');
    expect(c(raw({'color': 'blue'}), raw({'text': 'aangevuld'})), 'blue');
    expect(c(base, raw({'color': Note.noColor})), Note.noColor);
    expect(c(raw({'color': 'blue'}), raw({'color': 'green'})), 'green');
  });

  test('tekst is goed leesbaar op elke kleur', () {
    double contrast(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (max(x, y) + .05) / (min(x, y) + .05);
    }

    for (final c in noteColors) {
      expect(contrast(const Color(0xFFD9D7D0), c.background), greaterThan(7),
          reason: c.name);
      expect(contrast(mutedOnColor, c.background), greaterThan(4.5),
          reason: c.name);
      // Amber: vastgezet, herinnering.
      expect(contrast(const Color(0xFFEF9F27), c.background), greaterThan(4.5),
          reason: c.name);
    }
    expect(contrast(muted, noteColors.first.background), lessThan(4.5),
        reason: 'daarom een lichtere tint voor bijschriften');
  });

  group('met de server', () {
    late FakeSupabase server;
    late Directory dir;

    setUpAll(() async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      server = FakeSupabase();
      await server.start();
      dir = await Directory.systemTemp.createTemp('ef_kleur');
      await store.init(path: dir.path);
      await sync.init(url: server.url);
      expect(await sync.signIn('test@example.com', 'geheim'), isNull);
    });
    tearDownAll(() async {
      sync.cancelAuto();
      await Supabase.instance.dispose();
      await store.close();
      await server.stop();
      await dir.delete(recursive: true);
    });

    Map<String, dynamic> without(String id) =>
        {...server.data('note', id)!}..remove('color');

    test('weggelaten door assistent: kleur blijft en gaat terug', () async {
      await store.saveNote(Note.fromMap(raw({'color': 'red'})));
      await sync.run();
      expect(server.data('note', 'x')!['color'], 'red');

      server.assistant('note', 'x', {...without('x'), 'text': 'aangevuld'});
      await sync.run();
      expect(store.note('x')!.text, 'aangevuld');
      expect(store.note('x')!.color, 'red');
      expect(server.data('note', 'x')!['color'], 'red');
      expect(server.data('note', 'x')!['text'], 'aangevuld');
      expect(store.dirty, isEmpty);

      // Daarna komt het tot rust.
      server.log.clear();
      await sync.run();
      expect(store.dirty, isEmpty);
      expect(server.log.where((l) => l.contains(' PATCH ')), isEmpty);
    });

    test('ook met een eigen wijziging tegelijk', () async {
      server.assistant('note', 'x', {...without('x'), 'title': 'Nieuw'});
      await store.saveNote(store.note('x')!..tags = ['b']);
      await sync.run();
      final n = store.note('x')!;
      expect((n.title, n.color, n.tags.single), ('Nieuw', 'red', 'b'));
      expect(server.data('note', 'x')!['color'], 'red');
    });

    test('weggehaald blijft weg, ook als het veld wegvalt', () async {
      await store.saveNote(store.note('x')!..setColor(null));
      await sync.run();
      expect(server.data('note', 'x')!['color'], Note.noColor);
      server.assistant('note', 'x', {...without('x'), 'text': 'nog iets'});
      await sync.run();
      expect(noteColorOf(store.note('x')!.color), isNull);
    });

    test('assistent kiest zelf een kleur', () async {
      server.assistant(
          'note', 'x', {...server.data('note', 'x')!, 'color': 'groen'});
      await sync.run();
      expect(noteColorOf(store.note('x')!.color)!.id, 'green');
    });

    test('notitie zonder kleur wordt niet onnodig geüpload', () async {
      server.assistant('note', 'y', raw({'id': 'y'}));
      server.log.clear();
      await sync.run();
      expect(store.note('y')!.color, isNull);
      expect(store.dirty, isEmpty);
      expect(server.data('note', 'y')!.containsKey('color'), isFalse);
      expect(server.log.where((l) => l.contains(' PATCH ')), isEmpty);
    });

    test('reservekopie van vóór de kleur zet hem echt terug', () async {
      await store.saveNote(Note.fromMap(raw({'id': 'z', 'color': 'blue'})));
      await sync.run();
      await store.restoreRecord('note', 'z', raw({'id': 'z'}),
          overwrite: true);
      await sync.run();
      expect(noteColorOf(store.note('z')!.color), isNull);
      expect(server.data('note', 'z')!['color'], Note.noColor);
    });

    test('eerdere tekst terugzetten laat de kleur staan', () async {
      await store.saveNote(Note.fromMap(raw({'id': 'v', 'color': 'blue'})));
      await store.saveNote(store.note('v')!..text = 'anders');
      final old = (await store.versionsOf('v')).first;
      await store.saveNote(store.note('v')!..text = old.text);
      expect(store.note('v')!.color, 'blue');
    });
  });
}
