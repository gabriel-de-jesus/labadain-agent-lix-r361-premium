import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:markdown/markdown.dart' as md;

/// LaTeX support for [MarkdownBody], matching the web app (remark-math + KaTeX).
///
/// Supported delimiters:
///   $$ ... $$  and  \[ ... \]   -> display formula (may span several lines)
///   $ ... $    and  \( ... \)   -> inline formula
///
/// Usage:
///   MarkdownBody(
///     data: text,
///     inlineSyntaxes: mathInlineSyntaxes,
///     builders: mathBuilders,
///   )

const String _displayTag = 'math-display';
const String _inlineTag = 'math-inline';

class _MathSyntax extends md.InlineSyntax {
  _MathSyntax(super.pattern, {required this.display});

  final bool display;

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final tex = match[1]!.trim();
    if (tex.isEmpty) return false;
    parser.addNode(md.Element.text(display ? _displayTag : _inlineTag, tex));
    return true;
  }
}

/// Order matters: "$$" must be tried before "$".
final List<md.InlineSyntax> mathInlineSyntaxes = [
  _MathSyntax(r'\$\$([\s\S]+?)\$\$', display: true),
  _MathSyntax(r'\\\[([\s\S]+?)\\\]', display: true),
  _MathSyntax(r'\\\(([\s\S]+?)\\\)', display: false),
  // "$x$": no space right after the opening "$" or right before the closing
  // "$", and no digit right after it, so prices like "$5 and $10" stay text.
  _MathSyntax(r'\$(?!\s)((?:\\\$|[^$\n])+?)(?<!\s)\$(?!\d)', display: false),
];

class _MathBuilder extends MarkdownElementBuilder {
  _MathBuilder({required this.display});

  final bool display;

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final tex = element.textContent;
    final style = parentStyle ?? preferredStyle ?? DefaultTextStyle.of(context).style;

    Widget math = Math.tex(
      tex,
      mathStyle: display ? MathStyle.display : MathStyle.text,
      textStyle: style,
      // If the formula cannot be parsed, show the original text instead of an error.
      onErrorFallback: (_) => Text(display ? '\$\$$tex\$\$' : '\$$tex\$', style: style),
    );

    if (display) {
      // Wide formulas scroll sideways instead of overflowing the chat bubble.
      math = Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: math,
        ),
      );
    }

    // Returned as text so the formula flows inside the paragraph.
    return Text.rich(
      WidgetSpan(alignment: PlaceholderAlignment.middle, child: math),
    );
  }
}

final Map<String, MarkdownElementBuilder> mathBuilders = {
  _displayTag: _MathBuilder(display: true),
  _inlineTag: _MathBuilder(display: false),
};
