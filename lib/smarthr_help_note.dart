import 'package:flutter/material.dart';

/// Optional short guidance: hidden until the user taps the down arrow.
class SmartHrHelpNote extends StatelessWidget {
  const SmartHrHelpNote(this.message, {super.key, this.title = 'More info'});
  final String message;
  final String title;
  @override
  Widget build(BuildContext context) => Card(
    margin: const EdgeInsets.symmetric(vertical: 6),
    elevation: 0,
    child: ExpansionTile(
      leading: const Icon(Icons.info_outline_rounded, size: 19),
      title: Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
      tilePadding: const EdgeInsets.symmetric(horizontal: 12),
      childrenPadding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      children: [Align(alignment: Alignment.centerLeft,
        child: Text(message, style: Theme.of(context).textTheme.bodySmall))],
    ),
  );
}
