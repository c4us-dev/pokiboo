import 'dart:convert';
import 'dart:io';

import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/constants.dart';

/// Photo de profil choisie par l'utilisateur connecté (nom du fichier gardé dans les préférences).
class PhotoProfil {
  static const _cle = 'userPhoto';

  /// Adresse de la photo, ou null s'il n'y en a pas.
  static String? url(String? nom) => nom == null || nom.isEmpty ? null : '$baseUrl/user/image/$nom';

  static Future<String?> actuelle() async => url((await SharedPreferences.getInstance()).getString(_cle));

  /// Garde le nom reçu à la connexion (null : pas de photo).
  static Future<void> enregistrer(String? nom) async {
    final prefs = await SharedPreferences.getInstance();
    if (nom == null || nom.isEmpty) {
      await prefs.remove(_cle);
    } else {
      await prefs.setString(_cle, nom);
    }
  }

  /// Envoie la nouvelle photo ; renvoie son adresse. Lève une exception lisible en cas d'échec.
  static Future<String?> envoyer(String userId, File fichier) async {
    // Le serveur reconnaît le format (JPEG, PNG, WebP) d'après le contenu du fichier
    final requete = http.MultipartRequest('PUT', Uri.parse('$baseUrl/user/$userId/photo'))
      ..files.add(await http.MultipartFile.fromPath('file', fichier.path));
    final r = await http.client.send(requete);
    final corps = await r.stream.bytesToString();
    if (r.statusCode != 200) throw Exception(_message(corps, "La photo n'a pas pu être envoyée (erreur ${r.statusCode})."));
    final nom = jsonDecode(corps)['userPhoto']?.toString();
    await enregistrer(nom);
    return url(nom);
  }

  static Future<void> retirer(String userId) async {
    final r = await http.delete(Uri.parse('$baseUrl/user/$userId/photo'));
    if (r.statusCode != 204 && r.statusCode != 200) {
      throw Exception(_message(utf8.decode(r.bodyBytes), 'La photo n\'a pas pu être retirée (erreur ${r.statusCode}).'));
    }
    await enregistrer(null);
  }

  static String _message(String corps, String defaut) {
    try {
      final m = jsonDecode(corps)['message'];
      if (m is String && m.isNotEmpty) return m;
    } catch (_) {}
    return defaut;
  }
}
