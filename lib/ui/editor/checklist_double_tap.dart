import 'package:flutter/gestures.dart';

/// Only joins the gesture arena over checklist text, so ordinary text keeps
/// Quill's native double-click selection and checkbox taps stay immediate.
class ChecklistDoubleTapRecognizer extends DoubleTapGestureRecognizer {
  bool Function(Offset)? canToggleAt;

  @override
  bool isPointerAllowed(PointerDownEvent event) =>
      canToggleAt?.call(event.position) == true && super.isPointerAllowed(event);
}
