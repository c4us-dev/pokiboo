import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:connectivity_plus/connectivity_plus.dart';
import '../utils/constants.dart';

/// Indique si le serveur est joignable.
///
/// Appelé avant presque chaque action (plus de 80 endroits) : sans cache, chaque écran attendait
/// une requête réseau supplémentaire (jusqu'à 3 s) avant de faire son vrai travail.
/// - Résultat gardé 30 s s'il est positif, 5 s s'il est négatif.
/// - Les appels simultanés partagent la même vérification.
/// - Tout changement de réseau (Wi-Fi, données, mode avion) invalide le cache.
class NetworkChecker {
  static bool _dernierEtat = false;
  static DateTime? _verifieLe;
  static Future<bool>? _enCours;
  static StreamSubscription? _abonnement;

  static Future<bool> isBackendAccessible({bool forcer = false}) {
    _abonnement ??= Connectivity().onConnectivityChanged.listen((_) => _verifieLe = null);

    final verifieLe = _verifieLe;
    if (!forcer && verifieLe != null) {
      final age = DateTime.now().difference(verifieLe);
      final validite = _dernierEtat ? const Duration(seconds: 30) : const Duration(seconds: 5);
      if (age < validite) return Future.value(_dernierEtat);
    }
    return _enCours ??= _verifier().then((ok) {
      _dernierEtat = ok;
      _verifieLe = DateTime.now();
      return ok;
    }).whenComplete(() => _enCours = null);
  }

  /// À appeler quand une requête échoue faute de réseau : les écrans suivants passent
  /// directement en mode hors ligne au lieu d'attendre un nouveau délai d'expiration.
  static void signalerHorsLigne() {
    _dernierEtat = false;
    _verifieLe = DateTime.now();
  }

  static Future<bool> _verifier() async {
    try {
      final resultats = await Connectivity().checkConnectivity();
      if (resultats.contains(ConnectivityResult.none)) return false;

      final response = await http
          .get(Uri.parse('$baseUrl/actuator/health'))
          .timeout(const Duration(seconds: 4));
      // 200-499 : le serveur répond (un 401/403 ne veut pas dire hors ligne)
      return response.statusCode >= 200 && response.statusCode < 500;
    } catch (e) {
      debugPrint("📡 [NetworkChecker] Serveur injoignable : $e");
      return false;
    }
  }
}
