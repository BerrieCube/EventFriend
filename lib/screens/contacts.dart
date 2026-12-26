import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../contacts.dart';
import '../format.dart';
import '../store.dart';
import 'common.dart';
import 'job_detail.dart';

/// Contacten per opdrachtgever: zelf bewaard, plus wat er in de klussen staat.
class ContactsScreen extends StatefulWidget {
  /// Alleen deze agenda tonen (null = allemaal).
  final String? calId;
  const ContactsScreen({super.key, this.calId});

  @override
  State<ContactsScreen> createState() => _ContactsScreenState();
}

class _ContactsScreenState extends State<ContactsScreen> {
  final _q = TextEditingController();

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => StoreBuilder(builder: (context) {
        final cals = store.calendars
            .where((c) =>
                !c.personal && (widget.calId == null || c.id == widget.calId))
            .toList();
        final q = _q.text.trim().toLowerCase();
        bool hit(CalendarSource c, ClientContact x) =>
            q.isEmpty ||
            '${c.name} ${x.contact.name} ${x.contact.role} ${x.contact.phone} ${x.contact.email}'
                .toLowerCase()
                .contains(q);
        final lists = {
          for (final c in cals)
            c: store.contactsOf(c.id).where((x) => hit(c, x)).toList()
        };
        return Scaffold(
          appBar: AppBar(
              title: Text(widget.calId == null || cals.isEmpty
                  ? 'Contacten'
                  : 'Contacten ${cals.first.name}')),
          floatingActionButton: cals.isEmpty
              ? null
              : FloatingActionButton.extended(
                  onPressed: () => editContact(context,
                      calId: widget.calId ?? cals.first.id,
                      choose: widget.calId == null),
                  icon: const Icon(Icons.person_add_alt),
                  label: const Text('Contact toevoegen')),
          body: cals.isEmpty
              ? const EmptyHint(
                  icon: Icons.people_outline,
                  title: 'Nog geen opdrachtgevers',
                  body: 'Voeg eerst een agenda van een opdrachtgever toe.')
              : ListView(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
                  children: [
                    TextField(
                      controller: _q,
                      onChanged: (_) => setState(() {}),
                      decoration: const InputDecoration(
                          prefixIcon: Icon(Icons.search),
                          labelText: 'Zoeken op naam, functie of nummer'),
                    ),
                    for (final e in lists.entries)
                      if (e.value.isNotEmpty || q.isEmpty) ...[
                        if (widget.calId == null)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(4, 18, 4, 6),
                            child: Text(e.key.name,
                                style: TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color:
                                        Color(store.calendarColor(e.key.id)))),
                          )
                        else
                          const SizedBox(height: 12),
                        if (e.value.isEmpty)
                          const Text('Nog geen contacten.',
                              style: TextStyle(color: muted)),
                        for (final x in e.value)
                          ContactTile(calId: e.key.id, item: x),
                      ],
                    if (q.isNotEmpty && lists.values.every((l) => l.isEmpty))
                      const EmptyHint(
                          icon: Icons.search_off,
                          title: 'Niets gevonden',
                          body: 'Probeer een deel van de naam of het nummer.'),
                  ],
                ),
        );
      });
}

class ContactTile extends StatelessWidget {
  final String calId;
  final ClientContact item;
  const ContactTile({super.key, required this.calId, required this.item});

  @override
  Widget build(BuildContext context) {
    final c = item.contact, j = item.job;
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Card(
        child: ListTile(
          contentPadding: const EdgeInsets.only(left: 16, right: 4),
          title: Text(c.title),
          subtitle: Text([
            [
              if (c.role.isNotEmpty) c.role,
              if (c.phone.isNotEmpty && c.name.isNotEmpty) c.phone,
              if (c.email.isNotEmpty) c.email,
            ].join(' · '),
            if (j != null) 'Uit ${j.title}, ${dateShort(j.start)}',
          ].where((s) => s.isNotEmpty).join('\n')),
          onTap: () => item.saved
              ? editContact(context, calId: calId, edit: c)
              : openJob(context, j!.key),
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (!item.saved)
              IconButton(
                  tooltip: 'Bewaren als contact',
                  icon: const Icon(Icons.bookmark_add_outlined),
                  onPressed: () =>
                      editContact(context, calId: calId, edit: c, add: true)),
            if (c.email.isNotEmpty)
              IconButton(
                  tooltip: 'Mailen',
                  icon: const Icon(Icons.mail_outline),
                  onPressed: () =>
                      launchUrl(Uri(scheme: 'mailto', path: c.email))),
            if (c.phone.isNotEmpty)
              IconButton(
                  tooltip: 'Bellen',
                  color: Theme.of(context).colorScheme.primary,
                  icon: const Icon(Icons.phone_outlined),
                  onPressed: () => callNumber(c.phone)),
          ]),
        ),
      ),
    );
  }
}

/// Contact toevoegen of wijzigen. [add]: gevonden in een klus, nog niet bewaard.
Future<void> editContact(BuildContext context,
    {required String calId,
    SavedContact? edit,
    bool add = false,
    bool choose = false}) async {
  final name = TextEditingController(text: edit?.name),
      role = TextEditingController(text: edit?.role),
      phone = TextEditingController(text: edit?.phone),
      email = TextEditingController(text: edit?.email);
  var cal = calId;
  String? error;
  final isNew = edit == null || add;
  bool same(SavedContact c) =>
      edit != null &&
      c.name == edit.name &&
      c.role == edit.role &&
      c.phone == edit.phone &&
      c.email == edit.email;
  await showDialog(
    context: context,
    barrierDismissible: false,
    builder: (c) => StatefulBuilder(
      builder: (c, setS) => AlertDialog(
        title: Text(isNew ? 'Contact toevoegen' : 'Contact wijzigen'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            if (choose) ...[
              DropdownButtonFormField<String>(
                initialValue: cal,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Opdrachtgever'),
                items: [
                  for (final x in store.calendars.where((x) => !x.personal))
                    DropdownMenuItem(value: x.id, child: Text(x.name)),
                ],
                onChanged: (v) => cal = v!,
              ),
              const SizedBox(height: 8),
            ],
            TextField(
                controller: name,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(labelText: 'Naam')),
            const SizedBox(height: 8),
            TextField(
                controller: role,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                    labelText: 'Functie', hintText: 'bijv. projectleider')),
            const SizedBox(height: 8),
            TextField(
                controller: phone,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(labelText: 'Telefoon')),
            const SizedBox(height: 8),
            TextField(
                controller: email,
                keyboardType: TextInputType.emailAddress,
                decoration: const InputDecoration(labelText: 'E-mail')),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(error!,
                    style: TextStyle(color: Theme.of(c).colorScheme.error)),
              ),
          ]),
        ),
        actions: [
          if (!isNew)
            TextButton(
                onPressed: () {
                  store.saveContacts(
                      cal, store.savedContacts(cal)..removeWhere(same));
                  Navigator.pop(c);
                },
                child: const Text('Verwijderen')),
          TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Annuleren')),
          FilledButton(
            onPressed: () {
              final n = SavedContact(
                  name: name.text.trim(),
                  role: role.text.trim(),
                  phone: phone.text.trim(),
                  email: email.text.trim());
              if (n.title.isEmpty) {
                setS(() => error = 'Vul een naam, nummer of e-mailadres in.');
                return;
              }
              final l = store.savedContacts(cal);
              final i = isNew ? -1 : l.indexWhere(same);
              i < 0 ? l.add(n) : l[i] = n;
              l.sort((a, b) =>
                  a.title.toLowerCase().compareTo(b.title.toLowerCase()));
              store.saveContacts(cal, l);
              Navigator.pop(c);
            },
            child: const Text('Opslaan'),
          ),
        ],
      ),
    ),
  );
}
