// Focus helpers for dismissing editable text inputs without disturbing route
// or desktop shortcut focus scopes.

import 'package:flutter/widgets.dart';

/// Releases focus only when [FocusManager.instance.primaryFocus] belongs to an
/// editable text input.
///
/// Unlike calling `FocusManager.instance.primaryFocus?.unfocus()` directly,
/// this never climbs out of [FocusScopeNode]s or clears non-editable focus
/// holders such as desktop shortcut hosts and text selections.
bool dismissEditableFocus() {
  final focus = FocusManager.instance.primaryFocus;
  if (focus == null || focus is FocusScopeNode) return false;
  final context = focus.context;
  if (context == null || !context.mounted) return false;
  final editor = context.findAncestorStateOfType<EditableTextState>();
  if (editor == null || editor.widget.readOnly || !identical(editor.widget.focusNode, focus)) {
    return false;
  }
  focus.unfocus();
  return true;
}
