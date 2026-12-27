import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../store.dart';
import '../sync.dart';
import 'common.dart';
import 'database.dart';
import 'settings.dart';

/// Op de presentatiepagina net voor een eigen database gekozen: dan meteen
/// dat formulier tonen.
bool _openForm = false;

/// Verwerkt de keuze die via de link van de presentatiepagina meekwam. Ben je
/// al ingelogd, dan verandert er niets.
Future<void> applyStartChoice(String? choice) async {
  if (sync.loggedIn) return;
  if (choice == 'offline') await store.setSkipLogin(true);
  if (choice == 'database') {
    _openForm = true;
    await store.setSkipLogin(false);
  }
}

enum _View { choice, database, account }

/// Vóór het eerste gebruik kiezen: offline of met een eigen database. De keuze
/// wordt onthouden; daarna staat hij onder Instellingen → Account en gegevens.
///
/// In de browser ook als je bent uitgelogd: een leeg dashboard met "Alles
/// verwerkt" leek alsof je gegevens weg waren. Op Android alleen als de app
/// nog helemaal leeg is.
class LoginGate extends StatefulWidget {
  final Widget child;

  /// Alleen voor tests.
  final bool? web;
  const LoginGate({super.key, required this.child, this.web});

  @override
  State<LoginGate> createState() => _LoginGateState();
}

class _LoginGateState extends State<LoginGate> {
  // Eén keer bepalen: wie zijn laatste notitie weggooit krijgt geen vraag.
  late final bool _active = (widget.web ?? kIsWeb) || store.isUnused;
  _View _picked = _View.choice;

  /// Is er al een eigen database gekoppeld, dan hoort de inlog daarbij.
  _View get _view => store.database != null ? _View.database : _picked;

  @override
  void initState() {
    super.initState();
    if (_openForm) _picked = _View.database;
    _openForm = false;
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([store, sync]),
        builder: (context, _) =>
            !_active || sync.loggedIn || store.skipLogin
                ? widget.child
                : Scaffold(
                    body: SafeArea(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 480),
                          child: ListView(
                            shrinkWrap: true,
                            padding: const EdgeInsets.all(24),
                            children: [
                              Text(
                                appName,
                                style: TextStyle(
                                    fontSize: 28,
                                    fontWeight: FontWeight.w600,
                                    color:
                                        Theme.of(context).colorScheme.primary),
                              ),
                              const SizedBox(height: 6),
                              ...switch (_view) {
                                _View.choice => _choice(),
                                _View.database => _database(),
                                _View.account => _account(),
                              },
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
      );

  void _show(_View v) => setState(() => _picked = v);

  Future<void> _offline() => store.setSkipLogin(true);

  Widget _text(String t) => Text(t, style: const TextStyle(color: muted));

  List<Widget> _choice() => [
        _text('Hoe wil je $appName gebruiken? Je kunt dit later wijzigen bij '
            'Instellingen, onder Account en gegevens.'),
        const SizedBox(height: 20),
        _BigChoice(
            main: true,
            title: 'Offline gebruiken',
            text: offlineNote,
            onTap: _offline),
        const SizedBox(height: 12),
        _BigChoice(
            title: 'Eigen database toevoegen',
            text: 'Dezelfde gegevens op je telefoon en laptop, in je eigen '
                'Supabase.',
            onTap: () => _show(_View.database)),
        const SizedBox(height: 12),
        TextButton(
            onPressed: () => _show(_View.account),
            child: const Text('Ik heb al een account')),
      ];

  List<Widget> _database() => [
        _text(store.database == null
            ? 'Koppel je eigen database bij Supabase en log in. Wat al op dit '
                'apparaat staat, gaat mee naar je database.'
            : 'Je bent niet ingelogd. Log in bij je eigen database om je '
                'gegevens te zien.'),
        const SizedBox(height: 20),
        const DatabaseForm(),
        const SizedBox(height: 8),
        TextButton(
            onPressed: _offline, child: const Text('Toch offline gebruiken')),
        if (store.database == null)
          TextButton(
              onPressed: () => _show(_View.choice), child: const Text('Terug')),
      ];

  List<Widget> _account() => [
        _text('Je bent niet ingelogd${kIsWeb ? ' in deze browser' : ''}. Log in '
            'om je ${isNoteFriend ? 'notities' : 'klussen, notities en uren'} '
            'te zien.'),
        const SizedBox(height: 20),
        const LoginForm(),
        const SizedBox(height: 8),
        TextButton(
            onPressed: () => _show(_View.choice), child: const Text('Terug')),
      ];
}

/// Grote knop met uitleg eronder.
class _BigChoice extends StatelessWidget {
  final bool main;
  final String title, text;
  final VoidCallback onTap;
  const _BigChoice(
      {this.main = false,
      required this.title,
      required this.text,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final c = Theme.of(context).colorScheme;
    final fg = main ? c.onPrimary : c.onSurface;
    return Material(
      color: main ? c.primary : Colors.transparent,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: main ? BorderSide.none : BorderSide(color: c.outline, width: 1.5)),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 20),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(title,
                style: TextStyle(
                    fontSize: 20, fontWeight: FontWeight.w700, color: fg)),
            const SizedBox(height: 4),
            Text(text, style: TextStyle(color: fg)),
          ]),
        ),
      ),
    );
  }
}
