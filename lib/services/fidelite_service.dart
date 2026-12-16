import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';

/// Programme de fidélité d'un business : points des clients et ristourne des vendeurs.
/// Les réglages sont gardés sur le téléphone pour estimer les points d'une vente hors ligne.
class FideliteService {
  static String _cle(String structureId) => 'fidelite_$structureId';

  /// Réglages à jour depuis le serveur (gardés en cache), sinon les derniers connus, sinon null.
  Future<Map<String, dynamic>?> lire(String structureId) async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/fidelite/$structureId'));
      if (r.statusCode == 200) {
        final m = Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)));
        await _garder(structureId, m);
        return m;
      }
      debugPrint('⚠️ Fidélité : HTTP ${r.statusCode}');
    } catch (e) {
      debugPrint('⚠️ Fidélité hors connexion : $e');
    }
    return enCache(structureId);
  }

  Future<Map<String, dynamic>?> enCache(String structureId) async {
    final prefs = await SharedPreferences.getInstance();
    final brut = prefs.getString(_cle(structureId));
    return brut == null ? null : Map<String, dynamic>.from(jsonDecode(brut));
  }

  /// Enregistre les réglages. Lève une exception avec un message lisible.
  Future<Map<String, dynamic>> enregistrer(String structureId, Map<String, dynamic> reglages) async {
    final r = await http.put(
      Uri.parse('$baseUrl/fidelite/$structureId'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode(reglages),
    );
    if (r.statusCode == 200) {
      final m = Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)));
      await _garder(structureId, m);
      return m;
    }
    throw Exception(_message(r.bodyBytes, "Enregistrement impossible (erreur ${r.statusCode})."));
  }

  Future<List<Map<String, dynamic>>> clients(String structureId) =>
      _liste('$baseUrl/fidelite/$structureId/clients');

  Future<List<Map<String, dynamic>>> ristournes(String structureId, DateTime du, DateTime au) =>
      _liste('$baseUrl/fidelite/$structureId/ristournes?du=${_jour(du)}&au=${_jour(au)}');

  /// Mois de l'utilisateur, toutes boutiques (mois "AAAA-MM", en cours par défaut) : ventes, ristourne,
  /// salaire de base et total à recevoir. Hors connexion : le dernier résumé connu de ce mois, sinon null.
  /// [business] : profil et salaire dans le business ouvert (par défaut : celui des préférences).
  Future<Map<String, dynamic>?> monMois(String userId, {String? mois, String? business}) async {
    final prefs = await SharedPreferences.getInstance();
    final biz = business ?? prefs.getString('selected_structure_id');
    final cle = 'mon_mois_${userId}_${biz ?? ''}_${mois ?? 'courant'}';
    try {
      final q = {if (mois != null) 'mois': mois, if (biz != null && biz.isNotEmpty) 'business': biz};
      final r = await http.get(Uri.parse('$baseUrl/fidelite/vendeur/$userId').replace(queryParameters: q.isEmpty ? null : q));
      if (r.statusCode == 200) {
        final m = Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)));
        await prefs.setString(cle, jsonEncode(m));
        return m;
      }
      debugPrint('⚠️ Mon mois : HTTP ${r.statusCode}');
    } catch (e) {
      debugPrint('⚠️ Mon mois hors connexion : $e');
    }
    final brut = prefs.getString(cle);
    return brut == null ? null : Map<String, dynamic>.from(jsonDecode(brut));
  }

  /// Points gagnés pour un montant payé, calculés comme sur le serveur.
  static double pointsPour(Map<String, dynamic>? r, double montant) {
    if (r == null || r['pointsActifs'] != true || montant <= 0) return 0;
    if (montant < _n(r['montantMinimum'])) return 0;
    if (r['modePoints'] == 'MONTANT') {
      final tranche = _n(r['montantTranche']);
      return tranche <= 0 ? 0 : (montant / tranche).floorToDouble() * _n(r['pointsParTranche']);
    }
    return (montant * _n(r['pourcentagePoints']) / 100).floorToDouble();
  }

  static double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? ''}') ?? 0;

  static String _jour(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  Future<List<Map<String, dynamic>>> _liste(String url) async {
    final r = await http.get(Uri.parse(url));
    if (r.statusCode != 200) throw Exception(_message(r.bodyBytes, 'Chargement impossible (erreur ${r.statusCode}).'));
    return (jsonDecode(utf8.decode(r.bodyBytes)) as List).map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> _garder(String structureId, Map<String, dynamic> m) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle(structureId), jsonEncode(m));
  }

  static String _message(List<int> corps, String defaut) {
    try {
      final m = jsonDecode(utf8.decode(corps))['message'];
      if (m is String && m.isNotEmpty) return m;
    } catch (_) {}
    return defaut;
  }
}
