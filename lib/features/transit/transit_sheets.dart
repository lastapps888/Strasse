import 'package:flutter/material.dart' hide Text;
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:strasse/features/transit/transit_style.dart';

class StopSheet extends StatelessWidget {
  const StopSheet({super.key, required this.stop});
  final TransitStop stop;

  @override
  Widget build(BuildContext context) {
    final modeLabels = stop.modes.map(transitModeLabel).toSet().toList();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(
              transitModeIcon(stop.modes.isEmpty ? '' : stop.modes.first),
              color: context.cs.primary,
              size: 28,
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stop.name, style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w800)),
                  if (modeLabels.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Text(modeLabels.join(' · '), style: context.tt.bodyMedium),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class LineSheet extends StatelessWidget {
  const LineSheet({super.key, required this.line});
  final TransitLine line;

  @override
  Widget build(BuildContext context) {
    final color = transitModeColor(line.mode);
    final route = [if (line.from != null) line.from!, if (line.to != null) line.to!].join(' → ');
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(children: [
              CircleAvatar(backgroundColor: color, child: Icon(transitModeIcon(line.mode), color: Colors.white)),
              const SizedBox(width: 12),
              Expanded(child: Text('${transitModeLabel(line.mode)} ${line.ref}'.trim(), style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
            ]),
            if (line.name != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(line.name!)),
            if (route.isNotEmpty && route != line.name) Padding(padding: const EdgeInsets.only(top: 6), child: Text(route)),
            if (line.operator != null) Padding(padding: const EdgeInsets.only(top: 6), child: Text(line.operator!, style: context.tt.bodySmall)),
          ],
        ),
      ),
    );
  }
}
