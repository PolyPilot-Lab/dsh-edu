// Notes the app writes into a message for the model alone: a voice call's
// "this is a call" and where a cut-in landed, her persona for a host without
// her preset. DSH has no field for words the model reads but the person never
// said, so the notes ride in the message inside <dsh-note> and every place
// that shows a sent message leaves them out.

const _open = '<dsh-note>';
final _notes = RegExp(r'<dsh-note>[\s\S]*?</dsh-note>\n?');
final _leading = RegExp(r'^(?:<dsh-note>[\s\S]*?</dsh-note>\n?)+');

/// [note], for the model only. A closing tag inside it (a persona can say
/// anything) is written `<\/dsh-note>`, so the note ends where it should.
String appNote(String note) => '$_open${note.replaceAll('</dsh-note>', r'<\/dsh-note>')}</dsh-note>';

// Teaching notes follow the question so the host can title the session from
// the first words. Their separator belongs to the note, not the question.
String _trailingNote(String text) {
  if (!text.endsWith('</dsh-note>')) return '';
  final start = text.lastIndexOf('\n$_open');
  return start < 0 ? '' : text.substring(start);
}

/// [text] as the person said it: the app's notes left out.
String withoutAppNotes(String text) {
  if (!text.contains(_open)) return text;
  return text.substring(0, text.length - _trailingNote(text).length).replaceAll(_notes, '');
}

/// Fallback titles collapse line breaks and can end partway through a note.
String withoutTitleNotes(String text) {
  final visible = withoutAppNotes(text);
  final start = visible.indexOf(_open);
  return (start < 0 ? visible : visible.substring(0, start)).trim();
}

/// Keep the model context around an edited retry without putting it in the editor.
String withAppNotesOf(String original, String edited) {
  final leading = _leading.firstMatch(original)?[0] ?? '';
  return '$leading$edited${_trailingNote(original.substring(leading.length))}';
}
