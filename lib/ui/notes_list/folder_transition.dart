import 'package:flutter/material.dart';

/// Slides two folder lists through the same viewport, leaving the editor alone.
class FolderTransition extends StatefulWidget {
  final String? board;
  final List<String?> boards;
  final bool enabled;
  final Widget child;

  const FolderTransition({super.key, required this.board, required this.boards,
    required this.enabled, required this.child});

  @override
  State<FolderTransition> createState() => _FolderTransitionState();
}

class _FolderTransitionState extends State<FolderTransition> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 280), value: 1)
    ..addStatusListener((status) {
      if (status == AnimationStatus.completed && _previous != null) setState(() => _previous = null);
    });
  FolderTransition? _previous;
  double _direction = 1;

  @override
  void didUpdateWidget(covariant FolderTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _previous = null;
      _controller.value = 1;
    } else if (oldWidget.enabled && oldWidget.board != widget.board) {
      final from = widget.boards.indexOf(oldWidget.board);
      final to = widget.boards.indexOf(widget.board);
      final distance = to - from;
      final wraps = widget.boards.length > 2 && from >= 0 && to >= 0 &&
          distance.abs() > 1 && distance.abs() == widget.boards.length - 1;
      _direction = (distance >= 0) != wraps ? 1 : -1;
      _previous = oldWidget;
      _controller.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) {
    final previous = _previous;
    final progress = _controller.drive(CurveTween(curve: Curves.easeOutCubic));
    Widget page(FolderTransition page, {required bool outgoing}) => SlideTransition(
      key: ValueKey(page.board),
      position: previous == null ? const AlwaysStoppedAnimation(Offset.zero) : progress.drive(Tween(
        begin: Offset(outgoing ? 0 : _direction, 0),
        end: Offset(outgoing ? -_direction : 0, 0),
      )),
      child: IgnorePointer(ignoring: outgoing, child: ExcludeSemantics(excluding: outgoing, child: page.child)),
    );
    return ClipRect(child: Stack(fit: StackFit.expand, children: [
      if (previous != null) page(previous, outgoing: true),
      page(widget, outgoing: false),
    ]));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
