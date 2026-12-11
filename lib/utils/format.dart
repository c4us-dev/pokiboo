import 'package:intl/intl.dart';

final NumberFormat _milliers = NumberFormat.decimalPattern('fr_FR');

/// Montant lisible : 1250.0 -> "1 250 FCFA". Accepte num, String ou null.
String fcfa(Object? valeur) {
  final n = valeur is num ? valeur : num.tryParse('${valeur ?? ''}'.replaceAll(',', '.')) ?? 0;
  // Espace insécable classique (U+00A0) : rendu aussi par les polices des reçus PDF
  return '${_milliers.format(n.round()).replaceAll('\u202F', '\u00A0')}\u00A0FCFA';
}

/// Statut actif d'un produit, d'une catégorie ou d'un business, qu'il vienne du serveur
/// (`active: true/false`) ou de la base du téléphone (`isActive: 1/0`). Absent = actif.
bool estActif(dynamic o) {
  final v = o is Map ? (o['active'] ?? o['isActive']) : null;
  if (v == null) return true;
  if (v is bool) return v;
  if (v is num) return v != 0;
  return v.toString().toLowerCase() != 'false' && v.toString() != '0';
}
