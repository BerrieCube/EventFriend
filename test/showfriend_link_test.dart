import 'dart:convert';

import 'package:eventfriend/config.dart';
import 'package:eventfriend/database.dart';
import 'package:flutter_test/flutter_test.dart';

/// Zelfde voorbeelden als "link vanuit EventFriend" in
/// web_show/test/db.test.js.
void main() {
  const show = 'https://eventfriend.app/show/';
  const host = 'abcdefghijklmnopqrst.supabase.co';
  const key = 'sb_publishable_0123456789abcdef';
  const own = DatabaseLink('https://$host', key);
  String jwt(String role) =>
      'x.${base64Url.encode(utf8.encode('{"role":"$role"}')).replaceAll('=', '')}.y234567890';
  String link({String? title, bool loggedIn = true, DatabaseLink? own}) =>
      showFriendUrl(title: title, loggedIn: loggedIn, own: own).toString();

  test('niet ingelogd: de link van altijd', () {
    expect(link(loggedIn: false), show);
    expect(link(loggedIn: false, title: 'Gala'), '$show#nieuw=Gala');
    expect(link(loggedIn: false, title: 'Gala', own: own), '$show#nieuw=Gala',
        reason: 'gekoppeld maar uitgelogd: database niet meegeven');
  });

  test('ingelogd bij de standaarddatabase', () {
    expect(link(), '$show#open=standaard');
    expect(link(title: 'Gala'), '$show#open=standaard&nieuw=Gala');
  });

  test('ingelogd bij een eigen database', () {
    expect(link(own: own), '$show#open=$host!$key');
    expect(link(own: own, title: 'Gala'), '$show#open=$host!$key&nieuw=Gala');
    expect(showFriendNote(own), (host: host, key: key));
    // Oudere openbare sleutel, eigen domein, en lokaal met poort.
    expect(link(own: DatabaseLink('https://db.voorbeeld.nl', jwt('anon'))),
        '$show#open=db.voorbeeld.nl!${jwt('anon')}');
    expect(showFriendNote(const DatabaseLink('http://127.0.0.1:54321', key)),
        (host: '127.0.0.1:54321', key: key));
  });

  test('titel met vreemde tekens blijft heel en voegt geen velden toe', () {
    for (final t in const [
      'A & B = 50% #1',
      'Zorg&open=evil.nl!x',
      'Café “Ünïcode” 🎬 + één/twee?',
    ]) {
      final f = link(title: t).split('#');
      expect(f, hasLength(2));
      final parts = f[1].split('&');
      expect(parts, hasLength(2));
      expect(Uri.decodeComponent(parts[1].substring('nieuw='.length)), t);
    }
  });

  test('vanuit een klus: sleutel en datum gaan heel mee', () {
    const job = 'cal1|a&b=c#1@rentman';
    String at(bool loggedIn, String title) => showFriendUrl(
            title: title,
            jobKey: job,
            date: DateTime(2027, 3, 18, 8),
            loggedIn: loggedIn)
        .toString();
    final rest = '&klus=${Uri.encodeComponent(job)}&datum=2027-03-18';
    expect(at(true, 'Gala'), '$show#open=standaard&nieuw=Gala$rest');
    expect(at(false, 'Gala'), '$show#nieuw=Gala$rest');
    expect(at(false, ' '), '$show#nieuw=$rest');
  });

  test('lege titel maakt geen naamloze show', () {
    expect(link(title: ' '), '$show#open=standaard');
    expect(link(title: '', loggedIn: false), show);
  });

  test('geheime sleutel of onleesbaar adres gaat nooit mee', () {
    for (final d in [
      const DatabaseLink('https://$host', 'sb_secret_0123456789abcdef'),
      DatabaseLink('https://$host', jwt('service_role')),
      const DatabaseLink('https://db.voorbeeld.nl:8443', key),
      const DatabaseLink('https://$host', 'kort'),
    ]) {
      expect(showFriendNote(d), isNull);
      expect(link(own: d, title: 'Gala'), '$show#nieuw=Gala');
    }
  });
}
