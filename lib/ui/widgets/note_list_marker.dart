import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// A shared gutter keeps bullets and checklist text aligned in both views.
class NoteListMarker extends StatelessWidget {
  final String kind;
  final double fontSize;
  final double lineHeight;
  final VoidCallback? onTap;

  const NoteListMarker({
    super.key,
    required this.kind,
    required this.fontSize,
    required this.lineHeight,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final size = MediaQuery.textScalerOf(context).scale(fontSize);
    final checked = kind == 'checked';
    final android = defaultTargetPlatform == TargetPlatform.android;
    final mark = SizedBox(
      width: size * 1.65,
      // Use the height of one line, even when the item wraps. A small
      // optical offset accounts for the font's extra space below the baseline.
      height: size * lineHeight,
      child: Padding(
        padding: android
            ? EdgeInsets.only(bottom: size * 0.16)
            : EdgeInsets.only(top: size * 0.18),
        child: Align(
          alignment: const Alignment(-0.25, 0),
          // Position a single fixed-size slot, not the different-sized glyphs.
          child: SizedBox.square(
            dimension: size * 0.91,
            child: kind == 'bullet'
                ? Center(
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: colors.primary,
                        shape: BoxShape.circle,
                      ),
                      child: SizedBox.square(dimension: size * 0.42),
                    ),
                  )
                : DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(size * 0.23),
                      border: Border.all(
                        color: checked ? colors.primary : colors.outline,
                        width: 1.4,
                      ),
                      color: checked ? colors.primary : null,
                    ),
                    child: checked
                        ? Center(
                            child: Icon(
                              Icons.check_rounded,
                              size: size * 0.73,
                              color: colors.onPrimary,
                            ),
                          )
                        : null,
                  ),
          ),
        ),
      ),
    );
    if (kind == 'bullet') return ExcludeSemantics(child: mark);
    return Semantics(
      checked: checked,
      label: 'Пункт списка',
      onTap: onTap,
      child: onTap == null
          ? mark
          : MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                onTap: onTap,
                child: mark,
              ),
            ),
    );
  }
}
