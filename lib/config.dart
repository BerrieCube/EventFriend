/// Supabase-project van EventFriend.
/// De publishable key is bedoeld om in apps te staan; de gegevens zijn
/// afgeschermd met Row Level Security (alleen jouw account kan erbij).
library;

import 'database.dart';

/// Met --dart-define=SUPABASE_URL=… te wijzigen (alleen om te testen).
const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
    defaultValue: 'https://bzslnkuyspcxivmldkxq.supabase.co');
const supabaseKey = 'sb_publishable_8KumaoytX310tgr-LnuWXQ_GQ2GKQ4l';

/// De website: startpagina met de informatie, en daaronder friend/
/// (EventFriend), notes/ (NoteFriend) en show/ (ShowFriend).
const siteUrl = 'https://eventfriend.app/';

/// Uitleg: stap voor stap een eigen database maken (web_start/database/).
Uri databaseGuideUrl({bool web = false}) => startPageUrl('database/', web: web);

/// Een pagina onder web_start/, met [part] als plek op die pagina.
Uri startPageUrl(String page, {bool web = false, String part = ''}) {
  final url = web
      ? Uri.base.removeFragment().replace(query: '').resolve('../$page')
      : Uri.parse('$siteUrl$page');
  return part.isEmpty ? url : url.replace(fragment: part);
}

/// ShowFriend: klok en draaiboek, een losse webpagina naast EventFriend.
/// [title] maakt meteen een nieuwe show met die naam. Met [jobKey] opent
/// ShowFriend de show die al bij die klus hoort; [date] is de dag van de klus.
/// Wie is ingelogd, geeft
/// ook mee via welke database: [own], of null voor de standaardverbinding.
/// Nooit een wachtwoord, sessie of geheime sleutel. Alles na het hekje blijft
/// op het apparaat en gaat niet naar de server.
/// De ontvangende kant is `parseOpen` en `parseNew` in web_show/db.js.
Uri showFriendUrl(
    {String? title,
    String? jobKey,
    DateTime? date,
    bool web = false,
    bool loggedIn = false,
    DatabaseLink? own}) {
  final base = web
      ? Uri.base.removeFragment().resolve('../show/')
      : Uri.parse('${siteUrl}show/');
  final note = own == null ? null : showFriendNote(own);
  // Een database die ShowFriend niet kan lezen, laten we weg: anders ging de
  // hele link verloren, ook de titel.
  final open = !loggedIn
      ? null
      : own == null
          ? 'standaard'
          : note == null
              ? null
              : '${note.host}!${note.key}';
  final named = title != null && title.trim().isNotEmpty;
  final parts = [
    if (open != null) 'open=${Uri.encodeComponent(open)}',
    if (named || jobKey != null)
      'nieuw=${named ? Uri.encodeComponent(title) : ''}',
    if (jobKey != null) 'klus=${Uri.encodeComponent(jobKey)}',
    if (jobKey != null && date != null)
      'datum=${date.toIso8601String().substring(0, 10)}',
  ];
  return parts.isEmpty ? base : Uri.parse('$base#${parts.join('&')}');
}

/// Servernaam en openbare sleutel zoals ShowFriend ze accepteert (`validDb` in
/// web_show/db.js), of null.
({String host, String key})? showFriendNote(DatabaseLink own) {
  final host = Uri.parse(own.url).authority, key = own.key.trim();
  final ok = RegExp(r'^(localhost|127\.0\.0\.1)(:\d{1,5})?$').hasMatch(host) ||
      RegExp(r'^(?=.{4,120}$)([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z]{2,}$')
          .hasMatch(host);
  return ok &&
          RegExp(r'^[\w.-]{16,400}$').hasMatch(key) &&
          !isSecretKey(key)
      ? (host: host, key: key)
      : null;
}
