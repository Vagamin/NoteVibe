import 'package:flutter/material.dart';

/// A shared gutter keeps bullets and checklist text aligned in both views.
class NoteListMarker extends StatelessWidget {
  static const editorFontSize = 17.0;
  static double compactGutter(BuildContext context, double noteFontScale) =>
      MediaQuery.textScalerOf(context).scale(24 * noteFontScale);

  static bool usesCompactGutter(Object? kind) =>
      kind == 'checked' || kind == 'unchecked' || kind == 'bullet';

  final String kind;
  final double fontSize;
  final double lineHeight;
  final double noteFontScale;
  final VoidCallback? onTap;

  const NoteListMarker({
    super.key,
    required this.kind,
    required this.fontSize,
    required this.lineHeight,
    required this.noteFontScale,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final textScaler = MediaQuery.textScalerOf(context);
    final size = textScaler.scale(fontSize);
    // Anchor to the text edge, not the center of the gutter: the preview
    // and editor have different font sizes and may reserve different widths.
    final textGap = textScaler.scale(7 * noteFontScale);
    final checked = kind == 'checked';
    final android = Theme.of(context).platform == TargetPlatform.android;
    final mark = SizedBox(
      width: compactGutter(context, noteFontScale),
      // Use the height of one line, even when the item wraps. A small
      // optical offset accounts for the font's extra space below the baseline.
      height: size * lineHeight,
      child: Padding(
        padding: EdgeInsetsDirectional.only(
          end: textGap,
          bottom: android ? size * 0.04 : 0,
          top: android ? 0 : size * 0.18,
        ),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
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
