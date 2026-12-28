import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../receipts.dart';
import '../store.dart';
import 'common.dart';

/// Foto of afbeelding uit de opslag; wordt pas gelezen als hij in beeld komt.
class StoredImage extends StatefulWidget {
  final String kind; // 'photo' of 'doc'
  final String id;
  final int? cacheWidth;
  final double? width, height;
  final BoxFit? fit;
  const StoredImage(this.id,
      {super.key,
      this.kind = 'photo',
      this.cacheWidth,
      this.width,
      this.height,
      this.fit});

  @override
  State<StoredImage> createState() => _StoredImageState();
}

class _StoredImageState extends State<StoredImage> {
  Uint8List? _bytes;
  bool _missing = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(StoredImage old) {
    super.didUpdateWidget(old);
    if (old.id != widget.id || old.kind != widget.kind) {
      _bytes = null;
      _load();
    }
  }

  void _load() {
    _missing = false;
    _bytes = store.cachedMedia(widget.kind, widget.id);
    if (_bytes != null) return;
    final id = widget.id;
    store.mediaBytes(widget.kind, id).then((b) {
      if (mounted && widget.id == id) {
        setState(() {
          _bytes = b;
          _missing = b == null;
        });
      }
    });
  }

  Widget _empty(IconData? icon) => Container(
      width: widget.width,
      height: widget.height,
      color: const Color(0xFF26272B),
      alignment: Alignment.center,
      child: icon == null ? null : Icon(icon, color: muted));

  @override
  Widget build(BuildContext context) {
    final b = _bytes;
    if (b == null) {
      return _empty(_missing ? Icons.broken_image_outlined : null);
    }
    return Image.memory(b,
        width: widget.width,
        height: widget.height,
        fit: widget.fit,
        cacheWidth: widget.cacheWidth,
        gaplessPlayback: true,
        errorBuilder: (_, __, ___) => _empty(Icons.broken_image_outlined));
  }
}

/// Inzoomen met twee vingers of dubbeltik.
class ZoomImage extends StatefulWidget {
  final String kind, id;
  final ValueChanged<bool> onZoomChanged;
  const ZoomImage(
      {super.key,
      this.kind = 'photo',
      required this.id,
      required this.onZoomChanged});

  @override
  State<ZoomImage> createState() => _ZoomImageState();
}

class _ZoomImageState extends State<ZoomImage> {
  final _t = TransformationController();

  @override
  void dispose() {
    _t.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => GestureDetector(
        onDoubleTap: () {
          final zoomed = _t.value.getMaxScaleOnAxis() > 1.01;
          _t.value = zoomed
              ? Matrix4.identity()
              : (Matrix4.identity()..scaleByDouble(2.5, 2.5, 1, 1));
          widget.onZoomChanged(!zoomed);
        },
        child: InteractiveViewer(
          transformationController: _t,
          maxScale: 8,
          onInteractionEnd: (_) =>
              widget.onZoomChanged(_t.value.getMaxScaleOnAxis() > 1.01),
          child: Center(child: StoredImage(widget.id, kind: widget.kind)),
        ),
      );
}

/// Foto's van een klus of notitie groot bekijken en doorvegen.
class PhotoPager extends StatefulWidget {
  final String jobKey; // klus, of note:<id>
  final String initial;
  const PhotoPager({super.key, required this.jobKey, required this.initial});

  @override
  State<PhotoPager> createState() => _PhotoPagerState();
}

class _PhotoPagerState extends State<PhotoPager> {
  late List<Photo> _photos = store.photosFor(widget.jobKey);
  late int _i =
      _photos.indexWhere((p) => p.id == widget.initial).clamp(0, 1 << 20);
  late final _pager = PageController(initialPage: _i);
  late final _caption =
      TextEditingController(text: _photos.isEmpty ? '' : _photos[_i].caption);
  bool _zoomed = false;

  /// Een bonnetje heeft een eigen omschrijving, en wordt als geheel verwijderd.
  bool get _receipt => widget.jobKey.startsWith(receiptPrefix);
  bool get _forJob => !widget.jobKey.startsWith('note:') && !_receipt;

  void _saveCaption() {
    if (_photos.isEmpty) return;
    final p = _photos[_i], c = _caption.text.trim();
    if (c != p.caption) {
      p.caption = c;
      store.savePhoto(p);
    }
  }

  @override
  void dispose() {
    _saveCaption();
    _caption.dispose();
    _pager.dispose();
    super.dispose();
  }

  Future<void> _delete() async {
    if (!await confirm(context, 'Foto verwijderen?',
        'De foto wordt van al je apparaten verwijderd.')) {
      return;
    }
    final id = _photos[_i].id;
    setState(() {
      _photos = [..._photos]..removeAt(_i);
      _i = _i.clamp(0, _photos.isEmpty ? 0 : _photos.length - 1);
      _caption.text = _photos.isEmpty ? '' : _photos[_i].caption;
    });
    await store.deletePhoto(id);
    if (_photos.isEmpty && mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: Colors.black,
        appBar: AppBar(
          backgroundColor: Colors.black,
          title: Text(
              _photos.length > 1 ? 'Foto ${_i + 1} van ${_photos.length}' : ''),
          actions: [
            if (!_receipt)
              IconButton(
                tooltip: 'Verwijderen',
                icon: const Icon(Icons.delete_outline),
                onPressed: _photos.isEmpty ? null : _delete),
          ],
        ),
        body: Column(children: [
          Expanded(
            child: PageView.builder(
              controller: _pager,
              physics: _zoomed
                  ? const NeverScrollableScrollPhysics()
                  : const PageScrollPhysics(),
              itemCount: _photos.length,
              onPageChanged: (i) {
                _saveCaption();
                setState(() {
                  _i = i;
                  _caption.text = _photos[i].caption;
                });
              },
              itemBuilder: (_, i) => ZoomImage(
                key: ValueKey(_photos[i].id),
                id: _photos[i].id,
                onZoomChanged: (z) {
                  if (z != _zoomed) setState(() => _zoomed = z);
                },
              ),
            ),
          ),
          if (_forJob)
            SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _caption,
                  decoration: const InputDecoration(
                      labelText: 'Bijschrift (komt mee in de PDF)'),
                ),
              ),
            ),
        ]),
      );
}
