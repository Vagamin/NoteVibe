import 'package:flutter/material.dart';

class NoteVibeHeading extends StatelessWidget {
  final TextStyle? style;
  const NoteVibeHeading({super.key, this.style});

  @override
  Widget build(BuildContext context) {
    final s = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final text = Text(
      'NoteVibe',
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: (style ?? Theme.of(context).textTheme.titleLarge)?.copyWith(
        fontWeight: FontWeight.w700,
        letterSpacing: -0.2,
      ),
    );

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Container(
          width: 24,
          height: 24,
          margin: const EdgeInsets.only(right: 7),
          decoration: BoxDecoration(
            color: s.primary.withValues(alpha: isDark ? 0.2 : 0.12),
            borderRadius: BorderRadius.circular(6),
          ),
          child: Center(
            child: Icon(Icons.edit_note_rounded, size: 18, color: s.primary),
          ),
        ),
        Flexible(child: text),
      ],
    );
  }
}
