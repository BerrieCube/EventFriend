/// Kleuren voor losse notities: donkere tinten waarop de tekst goed leesbaar
/// blijft. De heldere kleuren (streep en label) zijn van de omgevingen.
library;

import 'package:flutter/material.dart';

class NoteColor {
  /// Zo staat de kleur in de notitie (veld `color`).
  final String id;
  final String name;

  /// Achtergrond van de notitie en rand van het kaartje.
  final Color background, border;
  const NoteColor(this.id, this.name, this.background, this.border);
}

const noteColors = [
  NoteColor('red', 'Rood', Color(0xFF4A2226), Color(0xFF75383E)),
  NoteColor('orange', 'Oranje', Color(0xFF4A2D17), Color(0xFF75492A)),
  NoteColor('yellow', 'Geel', Color(0xFF423A14), Color(0xFF6B5F28)),
  NoteColor('green', 'Groen', Color(0xFF1F3D2A), Color(0xFF376547)),
  NoteColor('blue', 'Blauw', Color(0xFF1D3550), Color(0xFF34577D)),
  NoteColor('purple', 'Paars', Color(0xFF38284F), Color(0xFF5B447C)),
  NoteColor('gray', 'Grijs', Color(0xFF3A3C42), Color(0xFF5B5E66)),
];

/// Kleur bij de opgeslagen waarde; null = geen (of een onbekende) kleur. Een
/// assistent mag ook de Nederlandse naam invullen.
NoteColor? noteColorOf(String? value) {
  final v = value?.trim().toLowerCase();
  if (v == null) return null;
  for (final c in noteColors) {
    if (c.id == v || c.name.toLowerCase() == v) return c;
  }
  return null;
}

/// Bijschriften op een gekleurde achtergrond: lichter dan het gewone grijs.
const mutedOnColor = Color(0xFFBDBBB5);

/// Rij met kleuren om uit te kiezen, vooraan "Geen kleur".
class NoteColorPicker extends StatelessWidget {
  final String? value;

  /// Bij meerdere notities met verschillende kleuren: niets aangevinkt.
  final bool mixed;
  final ValueChanged<String?> onPick;
  const NoteColorPicker(
      {super.key,
      required this.value,
      required this.onPick,
      this.mixed = false});

  @override
  Widget build(BuildContext context) {
    final current = noteColorOf(value);
    Widget dot(NoteColor? c) {
      final on = !mixed && c == current;
      final name = c?.name ?? 'Geen kleur';
      return Semantics(
        button: true,
        selected: on,
        label: name,
        excludeSemantics: true,
        child: Tooltip(
          message: name,
          child: InkResponse(
            radius: 24,
            onTap: () => onPick(c?.id),
            child: SizedBox.square(
              dimension: 44,
              child: Center(
                child: Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: c?.background,
                    border: Border.all(
                        width: on ? 2 : 1,
                        color: on
                            ? Theme.of(context).colorScheme.primary
                            : c?.border ?? const Color(0xFF5B5E66)),
                  ),
                  child: on
                      ? Icon(Icons.check,
                          size: 18,
                          color: Theme.of(context).colorScheme.primary)
                      : c == null
                          ? const Icon(Icons.format_color_reset_outlined,
                              size: 18, color: mutedOnColor)
                          : null,
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Wrap(children: [dot(null), for (final c in noteColors) dot(c)]);
  }
}
