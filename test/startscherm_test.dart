import 'package:eventfriend/device.dart';
import 'package:eventfriend/store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  Job job(String title, DateTime start, {int hours = 8, String loc = ''}) =>
      Job(
          key: 'a|$title',
          calId: 'a',
          title: title,
          location: loc,
          description: '',
          start: start,
          end: start.add(Duration(hours: hours)));
  final now = DateTime(2026, 12, 27, 12);

  group('widget volgende klus', () {
    test('lopende klus eerst, de rest daarna', () {
      final d = nextJobWidgetData([
        job('Voorbij', DateTime(2026, 12, 26, 8)),
        job('Gala', DateTime(2026, 12, 27, 9), loc: 'Zaal 1'),
        job('Opbouw\tzaal\n2', DateTime(2026, 12, 28, 8)),
        job('Show', DateTime(2026, 12, 31, 16), hours: 10),
      ], now);
      expect(d['next_title'], 'Gala');
      expect(d['next_time'], 'Vandaag 09:00–17:00');
      expect(d['next_loc'], 'Zaal 1');
      final more = d['next_more']!.split('\n');
      expect(more, hasLength(2));
      // Tab en nieuwe regel scheiden de velden, dus niet in de titel.
      expect(more.first.split('\t'), hasLength(2));
      expect(more.first, startsWith('Opbouw zaal 2\t'));
      expect(more.first, endsWith(' · 08:00–16:00'));
      expect(more.last, endsWith(' · 16:00–02:00'));
    });

    test('één klus: niets daarna', () {
      expect(nextJobWidgetData([job('Gala', now)], now)['next_more'], '');
    });

    test('geen klussen: oude gegevens worden leeggemaakt', () {
      expect(nextJobWidgetData([], now), {
        'next_title': 'Geen klussen gepland',
        'next_time': '',
        'next_loc': '',
        'next_more': '',
      });
    });
  });
}
