import 'dart:io';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart' hide Text;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:strasse/core/i18n/tr_text.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:strasse/app/theme/app_theme.dart';
import 'package:strasse/app/widgets/common.dart';
import 'package:strasse/app/widgets/vehicle_icons.dart';
import 'package:strasse/core/i18n/translator.dart';
import 'package:strasse/data/providers/providers.dart';
import 'package:strasse/domain/domain.dart';
import 'package:strasse/features/settings/settings_model.dart';
import 'package:strasse/features/settings/settings_widgets.dart';

/// Véhicule : type (profil de calcul réel), pictogramme sur la carte, dimensions du camion, coût et alerte de vitesse.
class VehicleSettingsPage extends ConsumerWidget {
  const VehicleSettingsPage({super.key});

  static const List<Color> _vehicleColors = [
    Color(0xFF2F8CFF), Color(0xFF5B8F57), Color(0xFFE53935), Color(0xFFFF9800),
    Color(0xFF7E57C2), Color(0xFF00897B), Color(0xFF263238), Color(0xFFFFFFFF),
    Color(0xFFE91E63), Color(0xFF795548), Color(0xFF607D8B), Color(0xFFFFD54F),
  ];

  static const Map<VehicleType, String> _details = {
    VehicleType.car: 'Profil voiture de Valhalla.',
    VehicleType.microcar: 'Profil voiture, autoroutes évitées et vitesse modélisée plafonnée à 45 km/h. Les voies rapides non classées autoroute restent possibles : vérifiez les panneaux.',
    VehicleType.motorcycle: 'Profil moto de Valhalla (routes sinueuses acceptées, chemins évités).',
    VehicleType.bicycle: 'Active le mode vélo par défaut (profil vélo de Valhalla, options dans Options d\'itinéraire).',
    VehicleType.electric: 'Même calcul que la voiture : Valhalla ne gère ni l\'autonomie ni les bornes de recharge. L\'estimation d\'énergie utilise vos kWh/100 km.',
    VehicleType.van: 'Profil poids lourd avec des dimensions de fourgon courantes (2,7 m de haut, 2,1 m de large, 6 m, 3,5 t).',
    VehicleType.truck: 'Profil poids lourd avec vos dimensions : hauteur, largeur, longueur et poids sont transmis à Valhalla pour éviter les passages interdits connus d\'OpenStreetMap.',
  };

  Future<void> _importCustomPng(BuildContext context, WidgetRef ref) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['png'],
      );
      if (result == null || result.files.isEmpty) return;
      final selected = result.files.single;
      final bytes = await selected.readAsBytes();
      if (bytes.length < 24 || bytes.length > 4 * 1024 * 1024) {
        throw const FormatException('Le PNG doit peser moins de 4 Mo.');
      }
      const signature = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
      for (var i = 0; i < signature.length; i++) {
        if (bytes[i] != signature[i]) {
          throw const FormatException('Le fichier sélectionné n’est pas un PNG valide.');
        }
      }
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      final width = frame.image.width;
      final height = frame.image.height;
      frame.image.dispose();
      await codec.dispose();
      if (width < 16 || height < 16 || width > 2048 || height > 2048) {
        throw const FormatException('L’image doit mesurer entre 16 et 2 048 pixels de côté.');
      }

      final directory = await getApplicationSupportDirectory();
      final filename = 'vehicle_cursor_${DateTime.now().millisecondsSinceEpoch}.png';
      final destination = File(p.join(directory.path, filename));
      await destination.writeAsBytes(bytes, flush: true);
      await _set(ref, (settings) => settings.copyWith(vehicleCustomImagePath: destination.path));
      if (context.mounted) showMessage(context, 'Icône PNG importée et enregistrée sur cet appareil.');
    } catch (error) {
      if (context.mounted) {
        showMessage(context, 'Import PNG impossible : ${error.toString().replaceFirst('FormatException: ', '')}');
      }
    }
  }

  Future<void> _removeCustomPng(BuildContext context, WidgetRef ref, String path) async {
    try {
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {}
    await _set(ref, (settings) => settings.copyWith(clearVehicleCustomImagePath: true));
    if (context.mounted) showMessage(context, 'Icône personnalisée supprimée.');
  }

  Future<void> _set(WidgetRef ref, AppSettings Function(AppSettings) f) => ref.read(settingsProvider.notifier).update(f);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(settingsProvider);
    final cs = context.cs;
    final electric = s.vehicleType == VehicleType.electric;
    final truck = s.vehicleType == VehicleType.truck;
    return SettingsPageScaffold(
      title: 'Véhicule et vitesse',
      children: [
        const SectionTitle('Type de véhicule'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final t in VehicleType.values)
                ChoiceChip(
                  label: Text(t.label),
                  selected: s.vehicleType == t,
                  onSelected: (_) => _set(
                    ref,
                    (x) => x.copyWith(
                      vehicleType: t,
                      vehicleIcon: defaultIconFor(t),
                      clearVehicleCustomImagePath: true,
                      defaultMode: t == VehicleType.bicycle ? TravelMode.bike : (x.defaultMode == TravelMode.bike ? TravelMode.car : x.defaultMode),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(padding: const EdgeInsets.fromLTRB(20, 10, 20, 0), child: Text(_details[s.vehicleType] ?? '', style: context.tt.bodySmall?.copyWith(color: cs.onSurfaceVariant))),
        if (truck) ...[
          const SectionTitle('Dimensions du camion'),
          _slider(context, 'Hauteur', s.truckHeightM, 1.5, 6.0, 'm', (v) => _set(ref, (x) => x.copyWith(truckHeightM: v))),
          _slider(context, 'Largeur', s.truckWidthM, 1.5, 4.0, 'm', (v) => _set(ref, (x) => x.copyWith(truckWidthM: v))),
          _slider(context, 'Longueur', s.truckLengthM, 3.0, 25.0, 'm', (v) => _set(ref, (x) => x.copyWith(truckLengthM: v))),
          _slider(context, 'Poids', s.truckWeightT, 1.0, 60.0, 't', (v) => _set(ref, (x) => x.copyWith(truckWeightT: v))),
        ],
        const SectionTitle('Icône sur la carte'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final i in VehicleIcon.values)
                Semantics(
                  label: tr(i.label),
                  selected: s.vehicleIcon == i,
                  button: true,
                  child: InkWell(
                    borderRadius: BorderRadius.circular(16),
                    onTap: () => _set(ref, (x) => x.copyWith(vehicleIcon: i, clearVehicleCustomImagePath: true)),
                    child: Container(
                      width: 78,
                      padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(16),
                        color: s.vehicleIcon == i ? cs.primaryContainer : cs.surfaceContainerHighest.withOpacity(0.5),
                        border: Border.all(color: s.vehicleIcon == i ? cs.primary : Colors.transparent, width: 1.6),
                      ),
                      child: Column(children: [
                        VehicleGlyph(i, color: Color(s.vehicleIconColor), size: 44),
                        const SizedBox(height: 4),
                        Text(i.label, textAlign: TextAlign.center, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11)),
                      ]),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SectionTitle('Couleur du véhicule'),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (final color in _vehicleColors)
                Tooltip(
                  message: '#${color.value.toRadixString(16).padLeft(8, '0').toUpperCase()}',
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: () => _set(ref, (x) => x.copyWith(vehicleIconColor: color.value)),
                    child: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: s.vehicleIconColor == color.value ? cs.primary : cs.outlineVariant,
                          width: s.vehicleIconColor == color.value ? 3 : 1,
                        ),
                      ),
                      child: s.vehicleIconColor == color.value
                          ? Icon(
                              Icons.check_rounded,
                              size: 20,
                              color: color.computeLuminance() > 0.55 ? Colors.black : Colors.white,
                            )
                          : null,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SectionTitle('Icône personnalisée'),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Row(
                children: [
                  if (s.vehicleCustomImagePath != null)
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: Image.file(
                        File(s.vehicleCustomImagePath!),
                        width: 54,
                        height: 54,
                        fit: BoxFit.contain,
                        errorBuilder: (_, __, ___) => const SizedBox(
                          width: 54,
                          height: 54,
                          child: Icon(Icons.broken_image_outlined),
                        ),
                      ),
                    )
                  else
                    const SizedBox(
                      width: 54,
                      height: 54,
                      child: Icon(Icons.add_photo_alternate_outlined, size: 30),
                    ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Importer mon propre PNG', style: TextStyle(fontWeight: FontWeight.w700)),
                        Text(
                          s.vehicleCustomImagePath == null
                              ? 'Image transparente conseillée · 2 048 px maximum · 4 Mo maximum'
                              : p.basename(s.vehicleCustomImagePath!),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: context.tt.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Importer un PNG',
                    onPressed: () => _importCustomPng(context, ref),
                    icon: const Icon(Icons.file_upload_outlined),
                  ),
                  if (s.vehicleCustomImagePath != null)
                    IconButton(
                      tooltip: 'Supprimer le PNG',
                      onPressed: () => _removeCustomPng(context, ref, s.vehicleCustomImagePath!),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
                ],
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text(
            'Le PNG personnalisé remplace le pictogramme pendant le guidage. Il reste stocké localement sur cet appareil.',
            style: context.tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
        SectionTitle(electric ? 'Coût de l\'énergie (facultatif)' : 'Coût du carburant (facultatif)'),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
          child: Text('Sans ces deux valeurs, aucun coût n\'est affiché. Les péages ne sont jamais chiffrés : aucune source de tarifs fiable n\'est utilisée.', style: context.tt.bodySmall?.copyWith(color: cs.onSurfaceVariant)),
        ),
        _slider(context, electric ? 'Consommation (kWh/100 km)' : 'Consommation (L/100 km)', s.fuelConsumption, 0, electric ? 40 : 30, '', (v) => _set(ref, (x) => x.copyWith(fuelConsumption: double.parse(v.toStringAsFixed(1)))), zeroLabel: 'non renseignée'),
        _slider(context, electric ? 'Prix du kWh (€)' : 'Prix du litre (€)', s.fuelPrice, 0, electric ? 1.0 : 3.0, '€', (v) => _set(ref, (x) => x.copyWith(fuelPrice: double.parse(v.toStringAsFixed(2)))), zeroLabel: 'non renseigné', decimals: 2),
        const SectionTitle('Vitesse pendant le guidage'),
        SwitchRow(title: 'Afficher la vitesse', subtitle: 'Vitesse mesurée par le GPS, avec la limite affichée quand elle est connue.', value: s.showSpeed, onChanged: (v) => _set(ref, (x) => x.copyWith(showSpeed: v))),
        SwitchRow(
          title: 'Alerte de dépassement',
          subtitle: 'Signal visuel discret lorsque vous dépassez la limite connue.',
          value: s.speedAlertEnabled,
          onChanged: (v) => _set(ref, (x) => x.copyWith(speedAlertEnabled: v)),
        ),
        SwitchRow(
          title: 'Alertes de contrôle de vitesse',
          subtitle: 'Selon la loi du pays : en France, uniquement des « zones de danger » ; en Allemagne, Suisse et Autriche, aucune alerte. Données OpenStreetMap, non vérifiées.',
          value: s.speedCameraAlerts,
          onChanged: (v) => _set(ref, (x) => x.copyWith(speedCameraAlerts: v)),
        ),
        if (s.speedAlertEnabled) ...[
          SwitchRow(title: 'Bip sonore', subtitle: 'Un court signal, au plus une fois toutes les 30 secondes.', value: s.speedAlertSound, onChanged: (v) => _set(ref, (x) => x.copyWith(speedAlertSound: v))),
          _slider(context, 'Marge avant alerte', s.speedAlertMarginKmh.toDouble(), 0, 15, 'km/h', (v) => _set(ref, (x) => x.copyWith(speedAlertMarginKmh: v.round())), decimals: 0),
        ],
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
          child: Text(
            'La limite affichée est une indication cartographique. La signalisation sur place et le code de la route local font foi.',
            style: context.tt.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
      ],
    );
  }

  Widget _slider(BuildContext context, String label, double value, double min, double max, String unit, ValueChanged<double> onChanged, {String? zeroLabel, int decimals = 1}) {
    final shown = (value == 0 && zeroLabel != null) ? zeroLabel : '${value.toStringAsFixed(decimals)} $unit'.trim();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('$label : $shown'),
          Slider(value: value.clamp(min, max), min: min, max: max, onChanged: onChanged),
        ],
      ),
    );
  }
}
