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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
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
            const SizedBox(height: 12),
            Text(
              'Arrêt référencé dans OpenStreetMap. Les horaires et prochains passages dépendent des données GTFS publiées par le réseau de transport.',
              style: context.tt.bodySmall?.copyWith(color: context.cs.onSurfaceVariant),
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

  Color _lineColor() {
    final hex = line.colorHex?.replaceFirst('#', '');
    final value = hex == null ? null : int.tryParse(hex, radix: 16);
    return value == null ? transitModeColor(line.mode) : Color(0xFF000000 | value);
  }

  @override
  Widget build(BuildContext context) {
    final route = [if (line.from != null) line.from!, if (line.to != null) line.to!].join(' → ');
    final title = line.ref.isNotEmpty
        ? '${transitModeLabel(line.mode)} ${line.ref}'
        : (line.name?.isNotEmpty == true ? line.name! : transitModeLabel(line.mode));
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: _lineColor(),
                  child: Icon(transitModeIcon(line.mode), color: Colors.white),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(title, style: context.tt.titleLarge?.copyWith(fontWeight: FontWeight.w800))),
              ],
            ),
            if (line.name != null && line.name!.isNotEmpty && line.name != title)
              Padding(padding: const EdgeInsets.only(top: 10), child: Text(line.name!, style: context.tt.bodyMedium)),
            if (route.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.route_outlined, size: 18, color: context.cs.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(child: Text(route)),
                  ],
                ),
              ),
            if (line.operator != null && line.operator!.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.business_outlined, size: 18, color: context.cs.onSurfaceVariant),
                    const SizedBox(width: 8),
                    Expanded(child: Text(line.operator!)),
                  ],
                ),
              ),
            const SizedBox(height: 12),
            Text(
              'Tracé et couleur publiés par le réseau dans OpenStreetMap. Les horaires et passages ne sont pas inclus dans cette fiche.',
              style: context.tt.bodySmall?.copyWith(color: context.cs.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}
