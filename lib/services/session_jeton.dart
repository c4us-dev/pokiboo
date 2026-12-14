import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';
import 'api_http.dart' as http;
import 'update_service.dart' show messagerGlobal;

/// Navigation hors de l'arbre des écrans (retour à la connexion quand la session est refusée).
final GlobalKey<NavigatorState> navigateurGlobal = GlobalKey<NavigatorState>();

/// Jeton de connexion remis par le serveur. Envoyé avec chaque requête par le client HTTP partagé
/// (api_http.dart). Gardé sur le téléphone pour travailler hors connexion ; renouvelé une fois par jour
/// quand le réseau est là.
class SessionJeton {
  static const _cle = 'jeton';
  static const _cleProprietaire = 'jeton_user';
  static const _cleDate = 'jeton_le';

  static String? _jeton;
  static bool _refusEnCours = false;

  static String? get jeton => _jeton;

  static Future<void> charger() async {
    final prefs = await SharedPreferences.getInstance();
    _jeton = prefs.getString(_cle);
  }

  static Future<void> enregistrer(String userId, String? jeton) async {
    if (jeton == null || jeton.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle, jeton);
    await prefs.setString(_cleProprietaire, userId);
    await prefs.setInt(_cleDate, DateTime.now().millisecondsSinceEpoch);
    _jeton = jeton;
    _refusEnCours = false;
  }

  static Future<void> oublier() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_cle);
    await prefs.remove(_cleProprietaire);
    await prefs.remove(_cleDate);
    _jeton = null;
  }

  /// Connexion hors ligne (pas de jeton neuf) : on garde celui de la dernière connexion en ligne
  /// seulement si c'est la même personne.
  static Future<void> garderSiMemePersonne(String userId) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_cleProprietaire) != userId) await oublier();
  }

  /// Jeton neuf si le dernier a plus d'un jour (silencieux sans réseau).
  static Future<void> renouvelerSiNecessaire() async {
    final prefs = await SharedPreferences.getInstance();
    final le = prefs.getInt(_cleDate) ?? 0;
    final userId = prefs.getString(_cleProprietaire);
    if (_jeton == null || userId == null) return;
    if (DateTime.now().millisecondsSinceEpoch - le < const Duration(days: 1).inMilliseconds) return;
    try {
      final r = await http.post(Uri.parse('$baseUrl/user/jeton')).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        await enregistrer(userId, (jsonDecode(utf8.decode(r.bodyBytes)) as Map)['token']?.toString());
      }
    } catch (_) {}
  }

  /// Le serveur refuse la session (jeton expiré, PIN changé sur un autre appareil, compte désactivé) :
  /// retour à l'écran de connexion. Les ventes en attente restent sur le téléphone et partiront après.
  static Future<void> sessionRefusee(String message) async {
    if (_refusEnCours) return;
    _refusEnCours = true;
    await oublier();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('userId');
    navigateurGlobal.currentState?.pushNamedAndRemoveUntil('/login', (_) => false);
    messagerGlobal.currentState?.showSnackBar(SnackBar(content: Text(message), duration: const Duration(seconds: 6)));
  }
}
