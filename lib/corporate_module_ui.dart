import 'package:flutter/material.dart';

/// Corporate module cards shared across SmartHr navigation hubs.
/// Only UI; actions are supplied by the existing role-aware pages.
class CorporateModuleTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String description;
  final Color accent;
  final VoidCallback onTap;
  const CorporateModuleTile({
    super.key, required this.icon, required this.title,
    required this.description, required this.accent, required this.onTap,
  });

  @override
  Widget build(BuildContext context) => Material(
    color: Colors.white,
    borderRadius: BorderRadius.circular(20),
    child: InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Ink(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFE1EAF6)),
          boxShadow: const [BoxShadow(
            color: Color(0x0C163A6B), blurRadius: 15, offset: Offset(0, 5))],
        ),
        padding: const EdgeInsets.all(12),
        child: Row(children: [
          Container(
            width: 44, height: 44,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: .11),
              borderRadius: BorderRadius.circular(15)),
            child: Icon(icon, color: accent, size: 26)),
          const SizedBox(width: 15),
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(title, style: const TextStyle(
                fontSize: 15, fontWeight: FontWeight.w800,
                color: Color(0xFF10294B))),
              const SizedBox(height: 5),
              Text(description, maxLines: 3, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, height: 1.4,
                  color: Color(0xFF60758F))),
            ],
          )),
          const SizedBox(width: 6),
          Icon(Icons.arrow_forward_ios_rounded, size: 15, color: accent),
        ]),
      ),
    ),
  );
}

class CorporateModuleGrid extends StatelessWidget {
  final List<Widget> children;
  const CorporateModuleGrid({super.key, required this.children});
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final columns = constraints.maxWidth >= 980 ? 3 :
        constraints.maxWidth >= 590 ? 2 : 1;
      return GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        itemCount: children.length,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 10, mainAxisSpacing: 10,
          mainAxisExtent: 112),
        itemBuilder: (context, index) => children[index],
      );
    },
  );
}


/// Compact responsive corporate metrics; callers provide only fetched values.
class CorporateMetricStrip extends StatelessWidget {
  final List<CorporateMetricItem> items;
  const CorporateMetricStrip({super.key, required this.items});
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, bounds) {
    final columns = bounds.maxWidth >= 850 ? 4 : bounds.maxWidth >= 480 ? 2 : 1;
    final width = (bounds.maxWidth - 12 * (columns - 1)) / columns;
    return Wrap(
      spacing: 12, runSpacing: 12,
      children: items.map((item) => Container(
          width: width,
          constraints: const BoxConstraints(minHeight: 76),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(17),
            border: Border.all(color: const Color(0xFFE1EAF6))),
          child: Row(children: [
            Container(padding: const EdgeInsets.all(11),
              decoration: BoxDecoration(
                color: item.color.withValues(alpha: .11),
                borderRadius: BorderRadius.circular(13)),
              child: Icon(item.icon, color: item.color)),
            const SizedBox(width: 12),
            Expanded(child: Column(mainAxisSize: MainAxisSize.min, mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(item.value, style: const TextStyle(fontSize: 24,
                  fontWeight: FontWeight.w800, color: Color(0xFF10294B))),
                const SizedBox(height: 4),
                Text(item.label, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12,
                    color: Color(0xFF60758F))),
              ])),
          ]),
        )).toList(),
    );
  });
}

class CorporateMetricItem {
  final String label;
  final String value;
  final IconData icon;
  final Color color;
  const CorporateMetricItem(this.label, this.value, this.icon, this.color);
}
