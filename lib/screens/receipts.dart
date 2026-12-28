import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../format.dart';
import '../receipts.dart';
import '../store.dart';
import 'common.dart';
import 'media.dart';

/// Bonnetjes op de klus-pagina, onder de kilometers en onkosten.
class ReceiptsSection extends StatelessWidget {
  final Job job;
  const ReceiptsSection({super.key, required this.job});

  @override
  Widget build(BuildContext context) {
    final list = store.receiptsFor(job.key);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final r in list)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              leading: _Thumb(r, size: 44),
              title: Text(r.note.isEmpty ? r.kind.label : r.note),
              subtitle: Text(r.note.isEmpty ? 'Bonnetje' : r.kind.label),
              trailing: Text(euro(r.amount),
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              onTap: () => editReceipt(context, job, receipt: r),
            ),
          ),
        ),
      const SizedBox(height: 4),
      TextButton.icon(
        onPressed: () => addReceipt(context, job),
        icon: const Icon(Icons.receipt_long_outlined, size: 18),
        label: const Text('Bonnetje toevoegen'),
      ),
    ]);
  }
}

class _Thumb extends StatelessWidget {
  final Receipt receipt;
  final double size;
  const _Thumb(this.receipt, {required this.size});

  @override
  Widget build(BuildContext context) {
    final p = store.photosFor(receipt.id).firstOrNull;
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: p == null
          ? Container(
              width: size,
              height: size,
              color: const Color(0xFF26272B),
              child: const Icon(Icons.receipt_long_outlined, color: muted))
          : StoredImage(p.id,
              width: size, height: size, cacheWidth: 200, fit: BoxFit.cover),
    );
  }
}

/// Foto maken of kiezen. null = geannuleerd.
Future<Uint8List?> _pickPhoto(BuildContext context) async {
  final source = kIsWeb
      ? ImageSource.gallery
      : await showModalBottomSheet<ImageSource>(
          context: context,
          builder: (c) => SafeArea(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              ListTile(
                  leading: const Icon(Icons.photo_camera_outlined),
                  title: const Text('Foto maken'),
                  onTap: () => Navigator.pop(c, ImageSource.camera)),
              ListTile(
                  leading: const Icon(Icons.photo_library_outlined),
                  title: const Text('Uit galerij'),
                  onTap: () => Navigator.pop(c, ImageSource.gallery)),
            ]),
          ),
        );
  if (source == null) return null;
  try {
    final x = await ImagePicker()
        .pickImage(source: source, maxWidth: 1800, imageQuality: 80);
    return await x?.readAsBytes();
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Foto kiezen mislukt: $e')));
    }
    return null;
  }
}

Future<void> addReceipt(BuildContext context, Job job) async {
  final photo = await _pickPhoto(context);
  if (photo == null || !context.mounted) return;
  await editReceipt(context, job, photo: photo);
}

/// Nieuw bonnetje met [photo], of een bestaand [receipt] wijzigen.
Future<void> editReceipt(BuildContext context, Job job,
        {Receipt? receipt, Uint8List? photo}) =>
    showDialog<void>(
        context: context,
        barrierDismissible: false, // anders ben je je invoer kwijt
        builder: (_) => _ReceiptDialog(job, receipt, photo));

class _ReceiptDialog extends StatefulWidget {
  final Job job;
  final Receipt? receipt;
  final Uint8List? photo;
  const _ReceiptDialog(this.job, this.receipt, this.photo);

  @override
  State<_ReceiptDialog> createState() => _ReceiptDialogState();
}

class _ReceiptDialogState extends State<_ReceiptDialog> {
  late final _amount = TextEditingController(
      text: widget.receipt == null ? '' : nf(widget.receipt!.amount, 2));
  late final _note = TextEditingController(text: widget.receipt?.note);
  late ReceiptKind _kind = widget.receipt?.kind ?? ReceiptKind.parking;
  late ReceiptVat? _vat = widget.receipt?.vat;
  late Uint8List? _photo = widget.photo;
  String? _error;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _change() async {
    final b = await _pickPhoto(context);
    if (b != null && mounted) setState(() => _photo = b);
  }

  /// Staat er al een bedrag zonder bon? Dan vragen of het dit bonnetje is.
  /// true = eraf halen, false = apart, null = terug naar het formulier.
  Future<bool?> _sameAsEntered(double entered, double amount) =>
      showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Telt dit bedrag al mee?'),
          content: Text(
              'Bij deze klus staat al ${euro(entered)} '
              '${_kind == ReceiptKind.parking ? 'parkeren' : 'overige kosten'} '
              'ingevuld, zonder bon. Hoort dit bonnetje van ${euro(amount)} '
              'daarbij? Dan telt het maar één keer mee.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Nee, komt erbij')),
            FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Ja, hoort erbij')),
          ],
        ),
      );

  Future<void> _save() async {
    final amount = parseAmount(_amount.text);
    if (amount == null || amount == 0) {
      setState(() => _error = 'Vul het bedrag in, bijvoorbeeld 12,50.');
      return;
    }
    final old = widget.receipt;
    final meta = store.meta(widget.job.key);
    if (old == null) {
      final entered = enteredFor(meta, _kind);
      if (entered > 0) {
        final same = await _sameAsEntered(entered, amount);
        if (same == null || !mounted) return;
        if (same) takeFromEntered(meta, _kind, amount);
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    final r = old ??
        Receipt(
            id: '$receiptPrefix${newId()}',
            jobKey: widget.job.key,
            amount: amount,
            kind: _kind,
            created: DateTime.now());
    r
      ..amount = amount
      ..kind = _kind
      ..vat = _vat
      ..note = _note.text.trim();
    try {
      await store.saveReceipt(r, photo: _photo);
      // Pas als het bonnetje er staat: liever even dubbel dan kwijt.
      final now = store.meta(widget.job.key);
      if (now.parking != meta.parking || now.costs != meta.costs) {
        await store.saveMeta(meta);
      }
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _error = 'Bewaren is niet gelukt: $e';
        });
      }
    }
  }

  Future<void> _delete() async {
    if (!await confirm(context, 'Bonnetje verwijderen?',
        'De foto en het bedrag worden van al je apparaten verwijderd.')) {
      return;
    }
    await store.deleteReceipt(widget.receipt!);
    if (mounted) Navigator.pop(context);
  }

  Widget _picture() {
    const height = 160.0;
    final stored = widget.receipt == null
        ? null
        : store.photosFor(widget.receipt!.id).firstOrNull;
    final Widget image;
    VoidCallback? open;
    if (_photo != null) {
      image = Image.memory(_photo!,
          height: height,
          fit: BoxFit.contain,
          errorBuilder: (_, __, ___) =>
              const Icon(Icons.broken_image_outlined, color: muted));
    } else if (stored != null) {
      image = StoredImage(stored.id, height: height, fit: BoxFit.contain);
      open = () => Navigator.of(context).push(MaterialPageRoute<void>(
          builder: (_) =>
              PhotoPager(jobKey: widget.receipt!.id, initial: stored.id)));
    } else {
      image = const SizedBox(
          height: 60,
          child: Center(
              child: Text('Geen foto op dit apparaat',
                  style: TextStyle(color: muted))));
    }
    return Column(children: [
      Tooltip(
        message: open == null ? '' : 'Groot bekijken',
        child: GestureDetector(
            onTap: open,
            child: ClipRRect(
                borderRadius: BorderRadius.circular(8), child: image)),
      ),
      TextButton(
          onPressed: _busy ? null : _change,
          child: Text(_photo == null && stored == null
              ? 'Foto toevoegen'
              : 'Andere foto')),
    ]);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Row(children: [
          const Expanded(child: Text('Bonnetje')),
          if (widget.receipt != null)
            IconButton(
                tooltip: 'Verwijderen',
                icon: const Icon(Icons.delete_outline),
                onPressed: _busy ? null : _delete),
        ]),
        content: SizedBox(
          width: 400,
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              _picture(),
              const SizedBox(height: 4),
              TextField(
                controller: _amount,
                autofocus: widget.receipt == null,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                    labelText: 'Bedrag', prefixText: '€ '),
              ),
              const SizedBox(height: 12),
              Align(
                alignment: Alignment.centerLeft,
                child: Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final k in ReceiptKind.values)
                    ChoiceChip(
                        label: Text(k.label),
                        selected: _kind == k,
                        onSelected: (_) => setState(() => _kind = k)),
                ]),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<ReceiptVat?>(
                initialValue: _vat,
                decoration: const InputDecoration(
                    labelText: 'Btw op de bon', helperText: 'Voor je factuur'),
                items: [
                  if (_vat == null)
                    const DropdownMenuItem(child: Text('Nog niet gekozen')),
                  for (final v in ReceiptVat.values)
                    DropdownMenuItem(value: v, child: Text(v.label)),
                ],
                onChanged: (v) => setState(() => _vat = v),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _note,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                    labelText: 'Omschrijving', hintText: 'mag leeg blijven'),
              ),
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(_error!,
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.error)),
                ),
            ]),
          ),
        ),
        actions: [
          TextButton(
              onPressed: _busy ? null : () => Navigator.pop(context),
              child: const Text('Annuleren')),
          FilledButton(
              onPressed: _busy ? null : _save, child: const Text('Opslaan')),
        ],
      );
}
