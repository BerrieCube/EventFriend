/// Supabase-project van EventFriend.
/// De publishable key is bedoeld om in apps te staan; de gegevens zijn
/// afgeschermd met Row Level Security (alleen jouw account kan erbij).
library;

/// Met --dart-define=SUPABASE_URL=… te wijzigen (alleen om te testen).
const supabaseUrl = String.fromEnvironment('SUPABASE_URL',
    defaultValue: 'https://bzslnkuyspcxivmldkxq.supabase.co');
const supabaseKey = 'sb_publishable_8KumaoytX310tgr-LnuWXQ_GQ2GKQ4l';

/// Uitleg: stap voor stap een eigen database maken (web_start/database/).
/// NoteFriend staat in de browser een map dieper dan EventFriend.
Uri databaseGuideUrl({bool web = false, bool notes = false}) =>
    startPageUrl('database/', web: web, notes: notes);

/// Een pagina onder web_start/, met [part] als plek op die pagina.
Uri startPageUrl(String page,
    {bool web = false, bool notes = false, String part = ''}) {
  final url = web
      ? Uri.base
          .removeFragment()
          .replace(query: '')
          .resolve('${notes ? '../' : ''}start/$page')
      : Uri.parse('https://berriecube.github.io/EventFriend/start/$page');
  return part.isEmpty ? url : url.replace(fragment: part);
}

/// ShowFriend: klok en draaiboek, een losse webpagina naast EventFriend.
/// [title] maakt meteen een nieuwe show met die naam; dat deel van het adres
/// blijft op het apparaat en gaat niet naar de server.
Uri showFriendUrl({String? title, bool web = false}) {
  final base = web
      ? Uri.base.removeFragment().resolve('show/')
      : Uri.parse('https://berriecube.github.io/EventFriend/show/');
  return title == null
      ? base
      : Uri.parse('$base#nieuw=${Uri.encodeComponent(title)}');
}
