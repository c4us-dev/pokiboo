import 'dart:convert';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/constants.dart';
import '../models/command_request.dart';
import 'database/database_helper.dart';
import 'network_checker.dart'; // 👈 IMPORT DU CHECKER UNIQUE

class CommandService {
  final String apiUrl = "$baseUrl/command";
  final DatabaseHelper _dbHelper = DatabaseHelper();

  /// Logique Automatique : Tente le serveur, sinon sauvegarde en local.
  /// Cette méthode est le point d'entrée principal pour valider une vente.
  Future<bool> createCommand(CommandRequest commandData) async {
    // 1. VRAIE vérification de la disponibilité du micro-service
    bool serverIsUp = await NetworkChecker.isBackendAccessible();

    if (serverIsUp) {
      try {
        if (kDebugMode) print("➡️ Mode Online : Envoi de la commande au serveur...");

        // Tentative d'envoi au serveur avec un timeout maîtrisé (5s suffisent puisque le serveur répond)
        final response = await http.post(
          Uri.parse(apiUrl),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
          body: jsonEncode(commandData.toJson()),
        ).timeout(const Duration(seconds: 5));

        if (response.statusCode == 201 || response.statusCode == 200) {
          if (kDebugMode) print("✅ Succès Serveur");

          // On prépare la donnée pour le cache local en la marquant comme synchronisée
          Map<String, dynamic> data = commandData.toJson();
          data['isSynced'] = 1;

          // Mise à jour du cache local pour la cohérence des données
          await _dbHelper.syncCommandsLocal([data]);
          return true;
        }
      } catch (e) {
        if (kDebugMode) print("⚠️ Erreur ou micro-coupure lors de l'envoi : $e");
        // On glisse vers la sauvegarde locale en cas d'imprévu
      }
    }

    // 2. Bascule automatique et silencieuse en local (Mode Offline)
    if (kDebugMode) print("🔄 Serveur inaccessible. Bascule : Sauvegarde locale...");
    return await saveOffline(commandData);
  }

  /// Sauvegarde forcée en local (SQLite + File d'attente de synchronisation)
  Future<bool> saveOffline(CommandRequest commandData) async {
    try {
      Map<String, dynamic> data = commandData.toJson();

      // Génération d'un ID temporaire pour le mode hors-ligne si nécessaire
      String syncId = data['id'] ?? "OFF_C4US_${DateTime.now().millisecondsSinceEpoch}";
      data['id'] = syncId;
      data['orderDate'] = data['orderDate'] ?? DateTime.now().toIso8601String();
      data['isSynced'] = 0; // Marqueur indispensable pour la future synchronisation

      // Sécurité : S'assurer que les colonnes 'deleted' et 'version' existent (par défaut 0)
      data['deleted'] = data['deleted'] ?? 0;
      data['version'] = data['version'] ?? 0;

      // 1. Enregistrement dans le cache local (SQFlite), avec les montants comme le serveur les
      // calculera : une vente à crédit a 0 payé et tout le montant en reste dû.
      final local = Map<String, dynamic>.from(data);
      if (data['status'] == 'PENDING') {
        local['totalCredit'] = data['totalAmount'];
        local['totalAmount'] = 0.0;
      } else {
        local['totalCredit'] = 0.0;
      }
      await _dbHelper.syncCommandsLocal([local]);

      // 2. Ajout à la file d'attente pour synchronisation ultérieure
      await _dbHelper.addToSyncQueue(
          'INSERT',
          'commands',
          syncId,
          data
      );

      if (kDebugMode) print("💾 Sauvegarde locale réussie (Offline)");
      return true;
    } catch (e) {
      if (kDebugMode) print("❌ Erreur critique SQLite : $e");
      return false;
    }
  }

  /// Récupérer les commandes avec synchronisation automatique
  Future<List<dynamic>> getCommandsByStructure(String structureId) async {
    // 1. Vérification de l'état réel des micro-services
    bool serverIsUp = await NetworkChecker.isBackendAccessible();

    if (serverIsUp) {
      try {
        final response = await http.get(
            Uri.parse("$apiUrl/structure/$structureId")
        ).timeout(const Duration(seconds: 5));

        if (response.statusCode == 200) {
          final List<dynamic> data = jsonDecode(utf8.decode(response.bodyBytes));
          // On met à jour le local avec les données fraîches du serveur
          await _dbHelper.syncCommandsLocal(data);
          return data;
        }
      } catch (e) {
        if (kDebugMode) print("⚠️ Erreur fetch : $e");
      }
    }

    // 2. En cas d'échec ou serveur DOWN, on retourne immédiatement les données locales
    if (kDebugMode) print("📥 Mode Offline : Récupération depuis la base locale SQLite");
    return await _dbHelper.getLocalCommands(structureId);
  }

  /// Modifie les articles d'une commande (connexion nécessaire : le serveur vérifie qui peut modifier,
  /// garde les prix déjà pratiqués et ajuste le stock). Renvoie la commande à jour, ou lève une
  /// exception avec le message à afficher.
  Future<Map<String, dynamic>> modifierCommande(String orderId, List<Map<String, dynamic>> lignes) async {
    if (!await NetworkChecker.isBackendAccessible()) {
      throw Exception("Pas de connexion : la modification d'une commande demande Internet.");
    }
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final response = await http
        .put(Uri.parse("$apiUrl/$orderId/modifier"),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({if (userId != null) 'userId': userId, 'items': lignes}))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 200) {
      final data = Map<String, dynamic>.from(jsonDecode(utf8.decode(response.bodyBytes)));
      await _dbHelper.syncCommandsLocal([data]);
      return data;
    }
    String message = "Modification refusée";
    try {
      message = (jsonDecode(utf8.decode(response.bodyBytes))['message'] ?? message).toString();
    } catch (_) {}
    throw Exception(message);
  }

  /// Le caissier confirme avoir rendu au client la somme due après une modification (connexion nécessaire).
  Future<void> confirmerRestitution(String orderId) async {
    if (!await NetworkChecker.isBackendAccessible()) {
      throw Exception("Pas de connexion : réessayez quand Internet revient.");
    }
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final response = await http
        .put(Uri.parse("$apiUrl/$orderId/restitue"),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode({if (userId != null) 'userId': userId}))
        .timeout(const Duration(seconds: 10));
    if (response.statusCode == 200) {
      await _dbHelper.syncCommandsLocal([Map<String, dynamic>.from(jsonDecode(utf8.decode(response.bodyBytes)))]);
      return;
    }
    String message = "Action refusée";
    try {
      message = (jsonDecode(utf8.decode(response.bodyBytes))['message'] ?? message).toString();
    } catch (_) {}
    throw Exception(message);
  }

  /// Annulation d'une commande avec gestion hybride online/offline
  /// Annule une commande. Renvoie null si c'est fait (ou mis en file sans connexion),
  /// sinon le message du serveur (par exemple : commande déjà payée).
  Future<String?> cancelOrder(String orderId) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final userName = prefs.getString('userName');
    final corps = {if (userId != null) 'userId': userId};

    bool onlineSuccess = false;
    if (await NetworkChecker.isBackendAccessible()) {
      try {
        final response = await http.put(Uri.parse("$apiUrl/$orderId/cancel"),
            headers: {'Content-Type': 'application/json'}, body: jsonEncode(corps)).timeout(const Duration(seconds: 5));
        if (response.statusCode == 200) {
          onlineSuccess = true;
        } else if (response.statusCode == 400) {
          // Refus du serveur (commande payée entre-temps, pas la sienne…) : rien n'est annulé
          try {
            return (jsonDecode(utf8.decode(response.bodyBytes))['message'] ?? "Annulation refusée").toString();
          } catch (_) {
            return "Annulation refusée";
          }
        }
      } catch (_) {}
    }

    if (!onlineSuccess) {
      // Hors ligne ou serveur en panne : l'annulation part à la prochaine synchronisation
      if (kDebugMode) print("💾 Annulation mise dans la file d'attente de synchronisation.");
      await _dbHelper.addToSyncQueue('UPDATE', 'commands', orderId, {'status': 'CANCELLED', ...corps});
    }
    // La liste locale doit refléter l'annulation tout de suite, en ligne comme hors ligne
    await _dbHelper.markCommandCancelledLocal(orderId, annuleeParNom: userName);
    return null;
  }

  /// Règlement d'un crédit client


  /// Règlement d'un crédit client (Mode Hybride : Serveur + File d'attente locale)
  ///
  ///
  /// Règlement d'une commande non réglée. [codeValidation] : QR du caissier scanné par le vendeur
  /// (déjà vérifié sur le téléphone) ; [regleParNom] : nom du caissier, affiché tout de suite hors connexion.
  Future<bool> settleCredit(String commandId, double amountPaid, String paymentMethod,
      {String? codeValidation, String? regleParNom}) async {
    final prefs = await SharedPreferences.getInstance();
    final userId = prefs.getString('userId');
    final corps = {
      "amountPaid": amountPaid,
      "paymentMethod": paymentMethod,
      if (userId != null) "userId": userId,
      if (codeValidation != null) "codeValidation": codeValidation,
    };
    final nom = regleParNom ?? (codeValidation == null ? prefs.getString('userName') : null);
    bool serverIsUp = await NetworkChecker.isBackendAccessible();
    bool onlineSuccess = false;

    // 1. Tenter l'appel serveur
    if (serverIsUp) {
      try {
        final response = await http.put(
          Uri.parse('$baseUrl/command/settle/$commandId'),
          headers: {"Content-Type": "application/json"},
          body: jsonEncode(corps),
        ).timeout(const Duration(seconds: 5));

        onlineSuccess = (response.statusCode == 200);
        if (onlineSuccess) {
          await _dbHelper.applySettlementLocal(commandId, amountPaid, paymentMethod,
              regleParNom: nom, valideParQr: codeValidation != null);
          return true;
        }
      } catch (e) {
        if (kDebugMode) print("❌ Erreur de connexion au serveur : $e");
      }
    }

    // 2. Si échec ou serveur DOWN, on enregistre en local pour synchroniser plus tard
    if (!onlineSuccess) {
      if (kDebugMode) print("💾 Serveur injoignable, sauvegarde locale...");
      await _dbHelper.addToSyncQueue(
          'UPDATE',
          'commands',
          commandId,
          {...corps, 'status': 'SETTLED'}
      );
      await _dbHelper.applySettlementLocal(commandId, amountPaid, paymentMethod,
          regleParNom: nom, valideParQr: codeValidation != null);
      return true; // On retourne true pour que l'interface confirme l'action
    }

    return false;
  }
}