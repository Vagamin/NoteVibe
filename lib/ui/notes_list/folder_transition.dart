import 'package:flutter/material.dart';

/// Fade only the live list, without duplicating rows or intercepting input.
class FolderTransition extends StatefulWidget {
  final String? board;
  final bool enabled;
  final Widget child;

  const FolderTransition({super.key, required this.board, required this.enabled, required this.child});

  @override
  State<FolderTransition> createState() => _FolderTransitionState();
}

class _FolderTransitionState extends State<FolderTransition> with SingleTickerProviderStateMixin {
  late final _controller = AnimationController(vsync: this, duration: const Duration(milliseconds: 150), value: 1);
  late final _opacity = _controller.drive(CurveTween(curve: Curves.easeOutCubic))
      .drive(Tween(begin: 0.78, end: 1.0));

  @override
  void didUpdateWidget(covariant FolderTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled) {
      _controller.value = 1;
    } else if (oldWidget.enabled && oldWidget.board != widget.board) {
      _controller.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) => FadeTransition(opacity: _opacity, child: widget.child);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
