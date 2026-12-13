import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/constants.dart';

/// Réglage du business choisi par l'admin : demander le nom et le numéro du client à chaque vente.
/// Gardé en mémoire locale pour que la caisse le respecte aussi hors connexion.
class CollecteClient {
  static String _cle(String structureId) => 'collecte_client_$structureId';
  static Uri _url(String structureId) => Uri.parse('$baseUrl/structure/$structureId/collecte-client');

  /// Dernière valeur connue (désactivé tant que le serveur n'a jamais répondu).
  static Future<bool> enCache(String structureId) async =>
      (await SharedPreferences.getInstance()).getBool(_cle(structureId)) ?? false;

  /// Valeur à jour depuis le serveur, ou null s'il est injoignable.
  static Future<bool?> depuisServeur(String structureId) async {
    try {
      final r = await http.get(_url(structureId)).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) return _garder(structureId, r.bodyBytes);
      debugPrint('⚠️ Collecte client : HTTP ${r.statusCode}');
    } catch (e) {
      debugPrint('⚠️ Collecte client hors connexion : $e');
    }
    return null;
  }

  /// Active ou désactive (connexion nécessaire). Lève une exception avec un message lisible.
  static Future<bool> definir(String structureId, bool actif) async {
    final r = await http.put(_url(structureId),
        headers: {'Content-Type': 'application/json'}, body: jsonEncode({'actif': actif}));
    if (r.statusCode == 200) return _garder(structureId, r.bodyBytes);
    throw Exception("Enregistrement impossible (erreur ${r.statusCode}).");
  }

  static Future<bool> _garder(String structureId, List<int> corps) async {
    final actif = jsonDecode(utf8.decode(corps))['actif'] == true;
    await (await SharedPreferences.getInstance()).setBool(_cle(structureId), actif);
    return actif;
  }
}
