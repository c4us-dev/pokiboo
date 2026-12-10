import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import '../utils/constants.dart';

/// Mode de paiement proposé par Pokiboo ; [disponible] : accepté par le business.
class PaymentMode {
  final String id;
  final String nom;
  final String? logoUrl;
  final int ordre;
  final bool disponible;

  const PaymentMode({required this.id, required this.nom, this.logoUrl, this.ordre = 0, this.disponible = true});

  factory PaymentMode.fromJson(Map<String, dynamic> j) => PaymentMode(
        id: (j['id'] ?? j['nom']).toString(),
        nom: (j['nom'] ?? '').toString(),
        logoUrl: j['logoUrl'] as String?,
        ordre: (j['ordre'] as num?)?.toInt() ?? 0,
        disponible: j['disponible'] != false,
      );

  Map<String, dynamic> toJson() => {'id': id, 'nom': nom, 'logoUrl': logoUrl, 'ordre': ordre, 'disponible': disponible};

  /// Lien complet du logo (le serveur renvoie un chemin).
  String? get logoComplet {
    final l = logoUrl;
    if (l == null || l.isEmpty) return null;
    return l.startsWith('http') ? l : '$baseUrl$l';
  }

  bool get estEspeces => RegExp(r'esp[eè]ce|cash', caseSensitive: false).hasMatch(nom);

  PaymentMode avec({bool? disponible}) =>
      PaymentMode(id: id, nom: nom, logoUrl: logoUrl, ordre: ordre, disponible: disponible ?? this.disponible);
}

/// Modes de paiement d'un business, gardés en mémoire locale pour la caisse hors connexion.
class PaymentModeService {
  static const _defaut = ['Espèces', 'Orange Money', 'Moov Money', 'Wave', 'SANK'];

  static String _cle(String structureId) => 'payment_modes_$structureId';

  /// Liste par défaut, utilisée tant que le serveur n'a jamais répondu.
  static List<PaymentMode> get parDefaut =>
      [for (var i = 0; i < _defaut.length; i++) PaymentMode(id: _defaut[i], nom: _defaut[i], ordre: i + 1)];

  /// Dernière liste connue (sans appel réseau).
  Future<List<PaymentMode>> enCache(String structureId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final brut = prefs.getString(_cle(structureId));
      if (brut == null) return parDefaut;
      final l = (jsonDecode(brut) as List).map((e) => PaymentMode.fromJson(Map<String, dynamic>.from(e))).toList();
      return l.isEmpty ? parDefaut : l;
    } catch (_) {
      return parDefaut;
    }
  }

  /// Liste à jour depuis le serveur, ou null si le serveur est injoignable.
  Future<List<PaymentMode>?> depuisServeur(String structureId) async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/modepaiement/structure/$structureId'));
      if (r.statusCode == 200) return _garder(structureId, r.bodyBytes);
      debugPrint('⚠️ Modes de paiement : HTTP ${r.statusCode}');
    } catch (e) {
      debugPrint('⚠️ Modes de paiement hors connexion : $e');
    }
    return null;
  }

  /// Liste à jour depuis le serveur ; en cas d'échec, la dernière liste connue.
  Future<List<PaymentMode>> charger(String structureId) async =>
      await depuisServeur(structureId) ?? await enCache(structureId);

  /// Enregistre les modes acceptés par le business. Lève une exception avec un message lisible.
  Future<List<PaymentMode>> choisir(String structureId, List<String> ids) async {
    final r = await http.put(
      Uri.parse('$baseUrl/modepaiement/structure/$structureId'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'ids': ids}),
    );
    if (r.statusCode == 200) return _garder(structureId, r.bodyBytes);
    String message = "Enregistrement impossible (erreur ${r.statusCode}).";
    try {
      final m = jsonDecode(utf8.decode(r.bodyBytes))['message'];
      if (m is String && m.isNotEmpty) message = m;
    } catch (_) {}
    throw Exception(message);
  }

  /// Modes acceptés par le business (tous si aucun n'est marqué).
  static List<PaymentMode> acceptes(List<PaymentMode> modes) {
    final l = modes.where((m) => m.disponible).toList();
    return l.isEmpty ? modes : l;
  }

  Future<List<PaymentMode>> _garder(String structureId, List<int> corps) async {
    final l = (jsonDecode(utf8.decode(corps)) as List)
        .map((e) => PaymentMode.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    if (l.isEmpty) return enCache(structureId);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle(structureId), jsonEncode(l.map((m) => m.toJson()).toList()));
    return l;
  }
}
