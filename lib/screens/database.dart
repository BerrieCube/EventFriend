import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_mode.dart';
import '../config.dart';
import '../database.dart';
import '../store.dart';
import '../sync.dart';
import 'common.dart';

/// Korte stand van zaken, voor de instellingen.
String databaseStatus() {
  final own = store.database;
  if (own == null) {
    return sync.loggedIn
        ? 'Gekoppeld'
        : 'Offline: alles staat alleen op dit apparaat';
  }
  return sync.loggedIn
      ? 'Je eigen database (${own.host})'
      : 'Je eigen database (${own.host}), niet ingelogd';
}

/// Instellingen → Account en gegevens → Database: later alsnog koppelen, of weer loskoppelen.
class DatabaseScreen extends StatelessWidget {
  const DatabaseScreen({super.key});

  Future<void> _unlink(BuildContext context) async {
    final ok = await confirm(
        context,
        'Database loskoppelen?',
        'De app werkt daarna offline. Wat op dit apparaat staat blijft staan, '
            'en je database verandert niet.',
        ok: 'Loskoppelen');
    if (!ok) return;
    await sync.connect(null);
    await store.setSkipLogin(true);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Database')),
        body: ListenableBuilder(
          listenable: Listenable.merge([store, sync]),
          builder: (context, _) {
            const grey = TextStyle(color: muted);
            final own = store.database;
            return ListView(padding: const EdgeInsets.all(16), children: [
              Text(databaseStatus(),
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              if (sync.loggedIn)
                const Text(
                    'Je telefoon en laptop houden dezelfde gegevens. Wil je een '
                    'andere database gebruiken? Log dan eerst uit, bij Account '
                    'en synchroniseren.',
                    style: grey)
              else ...[
                const Text(
                    'Met een eigen database houden je telefoon en laptop '
                    'dezelfde gegevens. Wat al op dit apparaat staat, gaat mee '
                    'naar je database.',
                    style: grey),
                const SizedBox(height: 20),
                const DatabaseForm(),
                if (own != null) ...[
                  const SizedBox(height: 8),
                  TextButton(
                      onPressed: () => _unlink(context),
                      child: const Text('Database loskoppelen')),
                ],
              ],
            ]);
          },
        ),
      );
}

/// Adres en sleutel van een eigen Supabase, plus inloggen.
class DatabaseForm extends StatefulWidget {
  const DatabaseForm({super.key});

  @override
  State<DatabaseForm> createState() => _DatabaseFormState();
}

class _DatabaseFormState extends State<DatabaseForm> {
  late final _url = TextEditingController(text: store.database?.url);
  late final _key = TextEditingController(text: store.database?.key);
  final _email = TextEditingController(), _pw = TextEditingController();
  String? _msg;
  bool _busy = false;

  Future<String?> _connect() async {
    final url = databaseUrl(_url.text), key = _key.text.trim();
    if (url == null) {
      return 'Dit is geen geldig adres. Het ziet eruit als https://….supabase.co';
    }
    if (key.isEmpty) return 'Vul de openbare sleutel in.';
    if (isSecretKey(key)) {
      _key.clear();
      return 'Dit is de geheime sleutel. Die geeft toegang tot alles en hoort '
          'niet in een app. Gebruik de openbare sleutel (publishable of anon).';
    }
    if (!_email.text.contains('@')) return 'Vul je e-mailadres in.';
    if (_pw.text.isEmpty) return 'Vul je wachtwoord in.';
    final link = DatabaseLink(url, key);
    final problem = await checkDatabase(link);
    if (problem != null) return problem;
    final now = store.database;
    if (now?.url != url || now?.key != key) await sync.connect(link);
    final wrong = await sync.signIn(_email.text.trim(), _pw.text);
    if (wrong == null) return null;
    return wrong.contains('Invalid login credentials')
        ? 'De database is gekoppeld, maar inloggen lukt niet. Klopt je '
            'e-mailadres en wachtwoord? Het account maak je zelf aan in Supabase.'
        : 'De database is gekoppeld, maar inloggen lukt niet: $wrong';
  }

  Future<void> _go() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    String? r;
    try {
      r = await _connect();
    } catch (e) {
      r = 'Dat is niet gelukt: $e';
    }
    if (mounted) {
      setState(() {
        _busy = false;
        _msg = r;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [_url, _key, _email, _pw]) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const gap = SizedBox(height: 10);
    return AutofillGroup(
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
              onPressed: () => launchUrl(
                  databaseGuideUrl(web: kIsWeb, notes: isNoteFriend),
                  mode: LaunchMode.externalApplication),
              icon: const Icon(Icons.open_in_new, size: 18),
              label: const Text('Zo maak je een eigen database')),
        ),
        gap,
        TextField(
          controller: _url,
          keyboardType: TextInputType.url,
          autocorrect: false,
          decoration: const InputDecoration(
              labelText: 'Adres van je database',
              hintText: 'https://….supabase.co'),
        ),
        gap,
        TextField(
          controller: _key,
          autocorrect: false,
          enableSuggestions: false,
          decoration: const InputDecoration(
              labelText: 'Openbare sleutel', hintText: 'sb_publishable_…'),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(4, 6, 4, 14),
          child: Text('Je vindt ze allebei in je project bij Supabase.',
              style: TextStyle(color: muted, fontSize: 13)),
        ),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          decoration: const InputDecoration(labelText: 'E-mailadres'),
        ),
        gap,
        TextField(
          controller: _pw,
          obscureText: true,
          autofillHints: const [AutofillHints.password],
          decoration: const InputDecoration(labelText: 'Wachtwoord'),
          onSubmitted: (_) => _go(),
        ),
        if (_msg != null)
          Padding(
            padding: const EdgeInsets.only(top: 10),
            child: Text(_msg!,
                style: TextStyle(color: Theme.of(context).colorScheme.error)),
          ),
        const SizedBox(height: 16),
        SizedBox(
          height: 52,
          child: FilledButton(
            onPressed: _busy ? null : _go,
            child: _busy
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('Koppelen en inloggen'),
          ),
        ),
      ]),
    );
  }
}

/// Wat je zonder database mist, voor bij de keuze.
String get offlineNote => kIsWeb && !isNoteFriend
    ? 'Alles blijft op dit apparaat. Rentman-agenda\'s ophalen kan dan alleen in de Android-app.'
    : 'Alles blijft op dit apparaat. Je kunt meteen beginnen.';
