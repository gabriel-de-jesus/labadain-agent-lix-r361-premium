/// Matches a line that ends with ":" (optionally followed by closing bold or
/// italic markers such as "**"), e.g. "hamutuk:" or "**hamutuk:**".
final RegExp _endsWithColon = RegExp(r':(\*\*|\*|__|_)?\s*$');

/// Matches a line that starts a Markdown block (list item, heading, quote,
/// table, code fence or math block). Such lines must stay on their own line.
final RegExp _startsBlock =
    RegExp(r'^([-*+]\s|\d+[.)]\s|#|>|\||```|~~~|\$\$|\\\[)');

/// Joins a line that ends with ":" with the next line, so
/// "hamutuk:\nIta presiza..." shows as "hamutuk: Ita presiza...".
/// Other newlines are kept, so "1. Enkomenda\nEnkomenda mak..." still breaks.
/// Text inside code blocks is left untouched.
/// Matches the web app's remarkSmartBreaks rule in ChatMessages.tsx.
String joinLinesAfterColon(String text) {
  final lines = text.replaceAll('\r\n', '\n').split('\n');
  final out = StringBuffer();
  var inFence = false;

  for (var i = 0; i < lines.length; i++) {
    final line = lines[i];
    final trimmed = line.trimLeft();
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      inFence = !inFence;
    }
    out.write(line);
    if (i == lines.length - 1) break;

    final next = lines[i + 1].trimLeft();
    final join = !inFence &&
        _endsWithColon.hasMatch(line) &&
        next.isNotEmpty &&
        !_startsBlock.hasMatch(next);

    if (join) {
      out.write(' ');
      lines[i + 1] = next;
    } else {
      out.write('\n');
    }
  }
  return out.toString();
}
