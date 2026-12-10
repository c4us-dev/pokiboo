import 'package:intl/intl.dart';

final NumberFormat _milliers = NumberFormat.decimalPattern('fr_FR');

/// Montant lisible : 1250.0 -> "1 250 FCFA". Accepte num, String ou null.
String fcfa(Object? valeur) {
  final n = valeur is num ? valeur : num.tryParse('${valeur ?? ''}'.replaceAll(',', '.')) ?? 0;
  // Espace insécable classique (U+00A0) : rendu aussi par les polices des reçus PDF
  return '${_milliers.format(n.round()).replaceAll('\u202F', '\u00A0')}\u00A0FCFA';
}
