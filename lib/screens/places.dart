import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../route.dart';
import '../store.dart';
import 'common.dart';

/// De plek bij een locatietekst: eerder gekozen, anders opgezocht en
/// onthouden. null = niet (zeker genoeg) gevonden: laat dan kiezen.
Future<Place?> resolvePlace(String location) async {
  final known = store.placeFor(location);
  if (known != null) return known;
  final found = (await searchPlaces(location)).firstOrNull;
  if (found == null || !found.sure) return null;
  await store.setPlace(location, found);
  return found;
}

/// Laat de juiste plek kiezen bij [location] en onthoudt die.
Future<Place?> pickPlace(BuildContext context, String location,
    {String title = 'Welke plek is het?'}) async {
  final p = await showDialog<Place>(
    context: context,
    builder: (_) => _PlaceDialog(location: location, title: title),
  );
  if (p != null) await store.setPlace(location, p);
  return p;
}

class _PlaceDialog extends StatefulWidget {
  final String location;
  final String title;
  const _PlaceDialog({required this.location, required this.title});

  @override
  State<_PlaceDialog> createState() => _PlaceDialogState();
}

class _PlaceDialogState extends State<_PlaceDialog> {
  late final _q = TextEditingController(text: widget.location);
  List<Place>? _found;
  String? _msg;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _search();
  }

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  Future<void> _search() async {
    final q = _q.text.trim();
    if (q.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _msg = null;
    });
    List<Place>? r;
    String? msg;
    try {
      r = await searchPlaces(q);
      if (r.isEmpty) {
        msg = 'Niets gevonden. Probeer de naam met de plaats erbij, of plak '
            'het adres uit Google Maps.';
      }
    } catch (e) {
      msg = e.toString().replaceFirst('Exception: ', '');
    }
    if (!mounted) return;
    setState(() {
      _found = r;
      _msg = msg;
      _busy = false;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(
                controller: _q,
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: 'Naam of adres',
                  suffixIcon: _busy
                      ? const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2)))
                      : IconButton(
                          tooltip: 'Zoeken',
                          icon: const Icon(Icons.search),
                          onPressed: _search),
                ),
              ),
              if (_msg != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_msg!, style: const TextStyle(color: muted)),
                ),
              const SizedBox(height: 6),
              for (final p in _found ?? const <Place>[])
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.place_outlined),
                  title: Text(p.name, style: const TextStyle(fontSize: 14)),
                  onTap: () => Navigator.pop(context, p),
                ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => launchUrl(
                      Uri.https('www.google.com', '/maps/search/',
                          {'api': '1', 'query': _q.text.trim()}),
                      mode: LaunchMode.externalApplication),
                  icon: const Icon(Icons.map_outlined, size: 18),
                  label: const Text('Opzoeken in Google Maps'),
                ),
              ),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Annuleren')),
        ],
      );
}
