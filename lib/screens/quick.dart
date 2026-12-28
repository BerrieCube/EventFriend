/// Snel vastleggen (Android): de knop in de snelle instellingen en de keuzes
/// bij lang drukken op het app-pictogram. Zie QuickNote.kt.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'common.dart';
import 'notes.dart';

const _channel = MethodChannel('eventfriend/quick');

bool get _supported =>
    !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

/// Voor het beginscherm van EventFriend en NoteFriend.
mixin QuickNotes<T extends StatefulWidget> on State<T> {
  AppLifecycleListener? _quickLife;
  (String, DateTime)? _lastQuick;

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _channel.setMethodCallHandler((c) async {
      if (c.method == 'quick') _takeQuick();
    });
    _quickLife = AppLifecycleListener(onResume: _takeQuick);
    WidgetsBinding.instance.addPostFrameCallback((_) => _takeQuick());
  }

  @override
  void dispose() {
    _quickLife?.dispose();
    if (_supported) _channel.setMethodCallHandler(null);
    super.dispose();
  }

  Future<void> _takeQuick() async {
    // Pas als de app echt voor staat: anders verschijnt het toetsenbord niet.
    // Dan volgt vanzelf een nieuwe poging via onResume.
    final state = WidgetsBinding.instance.lifecycleState;
    if (!mounted || (state != null && state != AppLifecycleState.resumed)) {
      return;
    }
    String? action;
    try {
      action = await _channel.invokeMethod<String>('take');
    } catch (e) {
      debugPrint('Snelle keuze ophalen mislukt: $e');
    }
    if (action == null || !mounted) return;
    // Twee keer geraakt (handschoenen aan): één notitie is genoeg.
    final now = DateTime.now(), last = _lastQuick;
    if (last != null &&
        last.$1 == action &&
        now.difference(last.$2) < const Duration(seconds: 2)) {
      return;
    }
    _lastQuick = (action, now);
    // Bovenop wat er al openstaat; dat blijft eronder zoals het was.
    unawaited(editNote(context,
        checklist: action == 'checklist', camera: action == 'photo'));
    if (action != 'photo') unawaited(_keyboard());
  }

  /// Bij een koude start negeert Android de eerste vraag om het toetsenbord,
  /// omdat het venster dan nog opengaat. Daarom even opnieuw vragen, tot het er
  /// één keer heeft gestaan.
  Future<void> _keyboard() async {
    for (final ms in const [400, 400, 700, 1000]) {
      await Future<void>.delayed(Duration(milliseconds: ms));
      if (!mounted || View.of(context).viewInsets.bottom > 0) return;
      // Al gesloten, of er staat iets anders open.
      if (ModalRoute.of(context)?.isCurrent ?? true) return;
      if (WidgetsBinding.instance.lifecycleState != AppLifecycleState.resumed) {
        continue;
      }
      await SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    }
  }
}

/// Uitleg en knop bij de instellingen van Notities.
class QuickNoteCard extends StatefulWidget {
  const QuickNoteCard({super.key});

  @override
  State<QuickNoteCard> createState() => _QuickNoteCardState();
}

class _QuickNoteCardState extends State<QuickNoteCard> {
  Map<String, dynamic>? _info;

  @override
  void initState() {
    super.initState();
    if (!_supported) return;
    _channel.invokeMapMethod<String, dynamic>('info').then((v) {
      if (mounted) setState(() => _info = v);
    }).catchError((Object e) => debugPrint('Snel vastleggen: $e'));
  }

  Future<void> _add() async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      if (await _channel.invokeMethod<bool>('addTile') == true) {
        messenger.showSnackBar(const SnackBar(
            content: Text('De knop staat in je snelle instellingen.')));
      }
    } catch (e) {
      messenger.showSnackBar(
          SnackBar(content: Text('Knop toevoegen mislukt: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final info = _info;
    if (info == null) return const SizedBox();
    final here = info['here'] == true, add = info['addTile'] == true;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const SectionTitle('Snel vastleggen'),
      Card(
        child: ListTile(
          leading: const Icon(Icons.bolt_outlined),
          title: Text(here
              ? 'Knop in de snelle instellingen'
              : 'Zit in NoteFriend'),
          subtitle: Text(!here
              ? 'NoteFriend staat ook op deze telefoon. Zo zie je de knop en '
                  'de snelkoppelingen niet dubbel.'
              : '${add ? 'Tik om' : 'Trek de balk bovenaan het scherm helemaal omlaag, kies bewerken om'} '
                  '"Nieuwe notitie" toe te voegen. Of druk lang op het '
                  'app-pictogram: nieuwe notitie, checklist of foto. Sleep '
                  'zo\'n keuze naar je startscherm voor een eigen knop.'),
          trailing: here && add ? const Icon(Icons.add) : null,
          onTap: here && add ? _add : null,
        ),
      ),
    ]);
  }
}
