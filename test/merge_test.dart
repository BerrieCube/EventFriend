import 'package:eventfriend/merge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final base = <String, dynamic>{
    'id': 'n',
    'title': 'Lijst',
    'text': 'A',
    'content': null,
    'tags': ['x', 'y'],
    'lockscreen': false,
    'order': 1,
    'updated': '1',
  };
  Map<String, dynamic> w(Map<String, dynamic> m) => {...base, ...m};

  test('verschillende velden worden samengevoegd', () {
    final r = merge3('note', base, w({'text': 'A B', 'updated': '2'}),
        w({'lockscreen': true, 'updated': '3'}),
        localNewer: false);
    expect(r.data['text'], 'A B');
    expect(r.data['lockscreen'], true);
    expect(r.data['updated'], '3');
    expect(r.loser, isNull);
  });

  test('beide tekst gewijzigd: nieuwste blijft, andere wordt bewaard', () {
    final l = w({'text': 'mijn tekst'}), s = w({'text': 'assistent'});
    final a = merge3('note', base, l, s, localNewer: false);
    expect(a.data['text'], 'assistent');
    expect(a.loser!['text'], 'mijn tekst');
    final b = merge3('note', base, l, s, localNewer: true);
    expect(b.data['text'], 'mijn tekst');
    expect(b.loser!['text'], 'assistent');
  });

  test('dezelfde wijziging aan beide kanten geeft geen kopie', () {
    final r = merge3('note', base, w({'text': 'B'}), w({'text': 'B'}),
        localNewer: true);
    expect(r.loser, isNull);
  });

  test('labels: toevoegen en weghalen van twee kanten', () {
    final r = merge3(
        'note',
        base,
        w({
          'tags': ['x', 'nieuw']
        }),
        w({
          'tags': ['x', 'y', 'z']
        }),
        localNewer: true);
    expect(r.data['tags'], unorderedEquals(['x', 'nieuw', 'z']));
  });

  test('1 en 1.0 en ontbrekend/null zijn gelijk', () {
    expect(sameJson({'a': 1, 'b': null}, {'a': 1.0}), isTrue);
    expect(
        sameJson({
          'a': [1, 2]
        }, {
          'a': [2, 1]
        }),
        isFalse);
  });
}
