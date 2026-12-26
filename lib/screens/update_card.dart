import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../app_mode.dart';
import '../device.dart';
import '../store.dart';
import '../updates.dart';
import 'common.dart';

/// "Er is een nieuwe versie", tot je hem installeert of wegtikt.
class UpdateCard extends StatelessWidget {
  final EdgeInsets padding;
  const UpdateCard(
      {super.key, this.padding = const EdgeInsets.only(bottom: 8)});

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final u = device.supported ? availableUpdate : null;
        if (u == null || store.updateDismissed == u.version) {
          return const SizedBox.shrink();
        }
        return Padding(
          padding: padding,
          child: Card(
            child: ListTile(
              contentPadding: const EdgeInsets.only(left: 16, right: 4),
              leading: Icon(Icons.system_update_outlined,
                  color: Theme.of(context).colorScheme.primary),
              title: Text('$appName ${u.version} staat klaar'),
              subtitle: const Text('Tik om hem te downloaden'),
              trailing: IconButton(
                  tooltip: 'Deze versie overslaan',
                  icon: const Icon(Icons.close),
                  onPressed: () => store.dismissUpdate(u.version)),
              onTap: () =>
                  launchUrl(u.page, mode: LaunchMode.externalApplication),
            ),
          ),
        );
      });
}
