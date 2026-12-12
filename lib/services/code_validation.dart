import 'dart:convert';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/foundation.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';

/// Caissier reconnu dans un code QR scanné.
class Validateur {
  final String userId;
  final String nom;
  const Validateur(this.userId, this.nom);
}

/// Code QR de validation des utilisateurs qui ont le droit « Encaisser ».
///
/// Le vendeur fait passer sa commande à « réglée » en scannant le QR du caissier. Le téléphone
/// vérifie le code sans connexion : il garde l'empreinte (bcrypt) du code de chaque caissier de
/// la boutique, jamais le code lui-même. Le serveur revérifie à la synchronisation.
///
/// Contenu du QR : `PKB1:<userId>:<secret>`.
class CodeValidation {
  static const _prefixe = 'PKB1';
  static String _cleMonCode(String userId) => 'code_validation_$userId';
  static String _cleValidateurs(String structureId) => 'validateurs_$structureId';

  /// Mon code QR : demandé au serveur, gardé pour l'afficher hors connexion.
  static Future<String?> monCode(String userId, {bool nouveau = false}) async {
    final prefs = await SharedPreferences.getInstance();
    try {
      final uri = Uri.parse('$baseUrl/user/$userId/code-validation');
      final r = await (nouveau ? http.post(uri) : http.get(uri)).timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final code = jsonDecode(utf8.decode(r.bodyBytes))['code'] as String;
        await prefs.setString(_cleMonCode(userId), code);
        return code;
      }
      if (nouveau) throw Exception(_message(r.bodyBytes) ?? 'Code non changé (${r.statusCode})');
      if (r.statusCode == 400) {
        await prefs.remove(_cleMonCode(userId));
        return null;
      }
    } catch (e) {
      if (nouveau) rethrow;
      debugPrint('Code QR hors connexion : $e');
    }
    return prefs.getString(_cleMonCode(userId));
  }

  /// Relit les caissiers de la boutique (à faire dès qu'il y a du réseau). Sans réseau : liste gardée.
  static Future<void> actualiser(String structureId) async {
    if (structureId.isEmpty) return;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/user/structure/$structureId/validateurs'))
          .timeout(const Duration(seconds: 8));
      if (r.statusCode == 200) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cleValidateurs(structureId), utf8.decode(r.bodyBytes));
      }
    } catch (e) {
      debugPrint('Caissiers non actualisés : $e');
    }
  }

  /// Vérifie un code scanné, sans connexion. Renvoie le caissier, ou null si le code n'est pas valable.
  static Future<Validateur?> verifier(String scanne, String structureId) async {
    final parts = scanne.trim().split(':');
    if (parts.length != 3 || parts[0] != _prefixe) return null;
    final prefs = await SharedPreferences.getInstance();
    final brut = prefs.getString(_cleValidateurs(structureId));
    if (brut == null) return null;
    for (final v in jsonDecode(brut) as List) {
      if (v['userId'] != parts[1]) continue;
      final empreinte = v['empreinte']?.toString() ?? '';
      try {
        if (empreinte.isNotEmpty && BCrypt.checkpw(parts[2], empreinte)) {
          return Validateur(parts[1], v['userName']?.toString() ?? 'Caissier');
        }
      } catch (_) {}
      return null;
    }
    return null;
  }

  /// Une liste de caissiers est-elle connue pour cette boutique ?
  static Future<bool> connus(String structureId) async =>
      (await SharedPreferences.getInstance()).getString(_cleValidateurs(structureId)) != null;

  static String? _message(List<int> corps) {
    try {
      return jsonDecode(utf8.decode(corps))['message']?.toString();
    } catch (_) {
      return null;
    }
  }
}
