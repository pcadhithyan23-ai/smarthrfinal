import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Keyboard navigation stays inside the current form/card or dialog.
class SmartHrKeyboardField extends StatefulWidget {
  const SmartHrKeyboardField({super.key, this.controller, this.decoration = const InputDecoration(), this.keyboardType, this.textInputAction, this.onSubmitted, this.onChanged, this.autofocus = false, this.obscureText = false, this.readOnly = false, this.enabled, this.maxLength, this.maxLines = 1, this.style, this.onTap});
  final TextEditingController? controller;
  final InputDecoration decoration;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final ValueChanged<String>? onSubmitted, onChanged;
  final bool autofocus, obscureText, readOnly;
  final bool? enabled;
  final int? maxLength, maxLines;
  final TextStyle? style;
  final VoidCallback? onTap;
  @override
  State<SmartHrKeyboardField> createState() => _SmartHrKeyboardFieldState();
}
class _SmartHrKeyboardFieldState extends State<SmartHrKeyboardField> {
  final FocusNode node = FocusNode();
  bool submitting = false;
  bool get search => '${widget.decoration.labelText ?? ''} ${widget.decoration.hintText ?? ''}'.toLowerCase().contains('search') || widget.decoration.prefixIcon is Icon && (widget.decoration.prefixIcon as Icon).icon == Icons.search;
  bool get multiline => widget.maxLines != 1;
  @override
  void dispose() { node.dispose(); super.dispose(); }
  Element? formRoot() {
    Element? card;
    Element? dialog;
    context.visitAncestorElements((e) {
      if (e.widget is AlertDialog) { dialog = e; return false; }
      if (e.widget is Card && card == null) card = e;
      if (e.widget is Scaffold) return false;
      return true;
    });
    return dialog ?? card;
  }
  List<_SmartHrKeyboardFieldState> fields(Element root) {
    final result = <_SmartHrKeyboardFieldState>[];
    void walk(Element e) {
      if (e is StatefulElement && e.state is _SmartHrKeyboardFieldState) {
        final s = e.state as _SmartHrKeyboardFieldState;
        if (!s.search && !s.widget.readOnly && s.widget.enabled != false) result.add(s);
        return;
      }
      e.visitChildren(walk);
    }
    walk(root); return result;
  }
  static const labels = {'save','save loan','save changes','save work entry','submit','submit ot request','submit leave request','create shift','create','add','add holiday','submit and lock details','final submit & lock profile','save details','update','apply','save correction','submit correction','save assignment'};
  VoidCallback? action(Element root) {
    final candidates = <VoidCallback>[];
    void walk(Element e) {
      final w = e.widget;
      if (w is ButtonStyleButton) {
        final texts = <String>[];
        void read(Element child) { if (child.widget is Text) { final t = child.widget as Text; if (t.data != null) texts.add(t.data!.trim().toLowerCase()); } child.visitChildren(read); }
        e.visitChildren(read);
        if (w.onPressed != null && texts.any(labels.contains)) candidates.add(w.onPressed!);
        return;
      }
      e.visitChildren(walk);
    }
    walk(root);
    return candidates.length == 1 ? candidates.single : null;
  }
  void submit(String value) {
    if (widget.onSubmitted != null) { widget.onSubmitted!(value); return; }
    if (search || widget.readOnly || widget.enabled == false || submitting) return;
    final root = formRoot();
    if (root == null) { node.nextFocus(); return; }
    final list = fields(root);
    final i = list.indexOf(this);
    if (i >= 0 && i + 1 < list.length) { list[i + 1].node.requestFocus(); return; }
    final callback = action(root);
    if (callback == null) return;
    submitting = true;
    try { callback(); } finally { Future<void>.delayed(const Duration(milliseconds: 800), () { if (mounted) submitting = false; }); }
  }
  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {const SingleActivator(LogicalKeyboardKey.enter, control: true): () => submit(widget.controller?.text ?? '')},
    child: TextField(controller: widget.controller, focusNode: node, decoration: widget.decoration, keyboardType: widget.keyboardType, textInputAction: widget.textInputAction ?? (multiline ? TextInputAction.newline : search ? TextInputAction.search : TextInputAction.done), onEditingComplete: multiline ? null : () {}, onSubmitted: submit, onChanged: widget.onChanged, autofocus: widget.autofocus, obscureText: widget.obscureText, readOnly: widget.readOnly, enabled: widget.enabled, maxLength: widget.maxLength, maxLines: widget.maxLines, style: widget.style, onTap: widget.onTap),
  );
}
