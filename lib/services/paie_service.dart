import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import '../utils/format.dart';

/// Paie des employés (salaire de base + ristourne) et tableau de bord du business.
/// Mêmes adresses que le web : les chiffres sont calculés par le serveur.
class PaieService {
  static const _delai = Duration(seconds: 12);

  /// Paie du mois (AAAA-MM). Lève une exception lisible sans connexion.
  Future<Map<String, dynamic>> mois(String structureId, String mois) async {
    final r = await http.get(Uri.parse('$baseUrl/paie/$structureId?mois=$mois')).timeout(_delai);
    return _lire(r) as Map<String, dynamic>;
  }

  /// Paiement (avance ou solde) ; renvoie le paiement enregistré (pour le reçu).
  Future<Map<String, dynamic>> payer(String structureId, Map<String, dynamic> paiement) async {
    final r = await http
        .post(Uri.parse('$baseUrl/paie/$structureId/paiements'),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode(paiement))
        .timeout(_delai);
    return _lire(r) as Map<String, dynamic>;
  }

  Future<void> annuler(String paiementId, String userId) async {
    final r = await http.delete(Uri.parse('$baseUrl/paie/paiements/$paiementId?userId=$userId')).timeout(_delai);
    if (r.statusCode != 204) _lire(r);
  }

  /// Ce que l'employé a reçu pour le mois ; null sans connexion.
  Future<Map<String, dynamic>?> employe(String userId, String mois) async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/paie/employe/$userId?mois=$mois')).timeout(_delai);
      return _lire(r) as Map<String, dynamic>;
    } catch (e) {
      debugPrint('Paie de l\'employé indisponible : $e');
      return null;
    }
  }

  /// Tableau de bord sur [du, au] (AAAA-MM-JJ). Sans connexion : le dernier chargé pour ces dates,
  /// avec `horsLigne` et `chargeLe` ; null s'il n'y en a pas.
  Future<Map<String, dynamic>?> tableauDeBord(String structureId, String du, String au) async {
    final prefs = await SharedPreferences.getInstance();
    final cle = 'tableau_${structureId}_${du}_$au';
    try {
      final r = await http.get(Uri.parse('$baseUrl/tableau-de-bord/$structureId?du=$du&au=$au')).timeout(_delai);
      final t = _lire(r) as Map<String, dynamic>;
      await prefs.setString(cle, jsonEncode({...t, 'chargeLe': DateTime.now().toIso8601String()}));
      return t;
    } catch (e) {
      final brut = prefs.getString(cle);
      if (brut == null) rethrow;
      return {...jsonDecode(brut) as Map<String, dynamic>, 'horsLigne': true};
    }
  }

  static dynamic _lire(dynamic r) {
    final corps = utf8.decode(r.bodyBytes);
    if (r.statusCode >= 200 && r.statusCode < 300) return corps.isEmpty ? null : jsonDecode(corps);
    String message = 'Erreur du serveur (${r.statusCode})';
    try {
      message = (jsonDecode(corps)['message'] ?? message).toString();
    } catch (_) {}
    throw Exception(message);
  }

  /// Reçu de paie au format ticket 80 mm (même contenu que le web).
  static Future<void> imprimerRecu(Map<String, dynamic> p, String nomBoutique, {double? resteApres}) async {
    double n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0;
    pw.Widget texte(String t, {bool gras = false, double taille = 9}) =>
        pw.Text(t, style: pw.TextStyle(fontSize: taille, fontWeight: gras ? pw.FontWeight.bold : pw.FontWeight.normal));
    pw.Widget ligne(String g, String d, {bool gras = false}) =>
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [texte(g, gras: gras), texte(d, gras: gras)]);
    DateTime date;
    try {
      date = DateTime.parse(p['datePaiement'].toString()).toLocal();
    } catch (_) {
      date = DateTime.now();
    }
    final mois = toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'fr_FR').format(DateTime.parse('${p['mois']}-01')));
    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(12),
      build: (_) => pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.stretch, children: [
        pw.Center(child: texte(nomBoutique, gras: true, taille: 12)),
        pw.Center(child: texte('REÇU DE PAIE', gras: true)),
        pw.SizedBox(height: 8),
        texte('Employé : ${p['userName'] ?? ''}'),
        texte('Mois : $mois'),
        texte('Date : ${DateFormat('dd/MM/yyyy HH:mm').format(date)}'),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        ligne('Salaire de base', fcfa(p['salaireBase'])),
        ligne('Ristourne', fcfa(p['ristourne'])),
        if (n(p['retenue']) > 0) ligne('Retenue', '- ${fcfa(p['retenue'])}'),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
        ligne('Montant versé', fcfa(p['montant']), gras: true),
        texte('Paiement : ${p['modePaiement'] ?? ''}'),
        if ((p['note'] ?? '').toString().isNotEmpty) texte('Note : ${p['note']}'),
        texte('Payé par : ${p['payeParNom'] ?? ''}'),
        if (resteApres != null && resteApres > 0) texte('Reste à payer après ce versement : ${fcfa(resteApres)}'),
        pw.SizedBox(height: 16),
        texte("Signature de l'employé :"),
        pw.SizedBox(height: 24),
        pw.Divider(borderStyle: pw.BorderStyle.dashed),
      ]),
    ));
    await Printing.layoutPdf(name: 'Reçu de paie ${p['userName'] ?? ''}', onLayout: (_) async => pdf.save());
  }
}
