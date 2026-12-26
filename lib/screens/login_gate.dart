import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';

import '../app_mode.dart';
import '../store.dart';
import '../sync.dart';
import 'common.dart';
import 'settings.dart';

/// Webversie: zonder inlog eerst een duidelijk inlogscherm. Een leeg
/// dashboard met "Alles verwerkt" leek alsof je gegevens weg waren.
class LoginGate extends StatelessWidget {
  final Widget child;

  /// Alleen voor tests.
  final bool? web;
  const LoginGate({super.key, required this.child, this.web});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([store, sync]),
        builder: (context, _) => !(web ?? kIsWeb) ||
                sync.loggedIn ||
                store.skipLogin
            ? child
            : Scaffold(
                body: SafeArea(
                  child: Center(
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 420),
                      child: ListView(
                        shrinkWrap: true,
                        padding: const EdgeInsets.all(24),
                        children: [
                          Text(
                            isNoteFriend ? 'NoteFriend' : 'EventFriend',
                            style: TextStyle(
                                fontSize: 28,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.primary),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Je bent niet ingelogd in deze browser. Log in '
                            'om je ${isNoteFriend ? 'notities' : 'klussen, notities en uren'} te zien.',
                            style: const TextStyle(color: muted),
                          ),
                          const SizedBox(height: 20),
                          const LoginForm(),
                          const SizedBox(height: 8),
                          TextButton(
                            onPressed: () => store.setSkipLogin(true),
                            child: const Text('Doorgaan zonder account'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
      );
}
