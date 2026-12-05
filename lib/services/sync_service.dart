import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/constants.dart';
import 'database/database_helper.dart';
import 'network_checker.dart';

/// Service gérant la synchronisation bidirectionnelle (File d'attente locale vers serveur,
/// et récupération des données distantes par structure vers SQLite).
class SyncService {
  final DatabaseHelper _dbHelper = DatabaseHelper();
  // Partagé par toutes les instances : chaque écran crée son propre SyncService.
  static bool _isSyncing = false;

  // Endpoints de l'API
  final String _commandUrl = "$baseUrl/command";
  final String _stockUrl = "$baseUrl/product/update-stock";
  final String _stockEntryUrl = "$baseUrl/product/stock-entry";
  final String _productUrl = "$baseUrl/product";
  final String _categoryUrl = "$baseUrl/category";
  final String _structureUrl = "$baseUrl/structure";
  final String _userUrl = "$baseUrl/user";
  final String _customerUrl = "$baseUrl/customer";

  Future<void> fullSynchronization(String userId) async {
    debugPrint("🚀 [SyncService] Début de la synchronisation globale... [User: $userId]");

    // 1. Pousser d'abord les actions en attente vers le serveur
    await processQueue();

    // 2. Vérifier la connectivité réseau
    bool serverIsUp = await NetworkChecker.isBackendAccessible();
    if (!serverIsUp) {
      debugPrint("⚠️ [SyncService] Micro-services indisponibles. Synchronisation distante annulée.");
      return;
    }

    // 3. Synchroniser en priorité le profil utilisateur et ses structures associées (Tables mères)
    if (userId.isNotEmpty) {
      await _syncUserProfile(userId);
    }

    // 4. Récupérer les structures et boucler directement dessus pour synchroniser leurs tables connexes
    await syncAllStructuresData(userId);

    // 5. Notifier la fin de la synchronisation au serveur
    if (userId.isNotEmpty) {
      await _notifySyncCompletion(userId);
    }

    // Enregistrer la date de dernière synchronisation réussie
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_sync_date', DateTime.now().toIso8601String());

    debugPrint("✅ [SyncService] Synchronisation globale terminée avec succès.");
  }

  /// C'est ici qu'on récupère les structures et qu'on boucle sur chacune
  /// pour synchroniser l'ensemble de ses données métiers connexes.
  Future<void> syncAllStructuresData(String userId) async {
    if (_isSyncing) {
      debugPrint("⏳ [SyncService] Une synchronisation des structures est déjà en cours. Ignorée.");
      return;
    }
    _isSyncing = true;

    try {
      List<Map<String, dynamic>> userStructures = [];
      if (userId.isNotEmpty) {
        userStructures = await _dbHelper.getLocalStructuresByUser(userId);
      }

      debugPrint("🔄 [SyncService] Lancement de la synchronisation en boucle pour ${userStructures.length} structure(s).");

      for (var structure in userStructures) {
        // C'est dans cette boucle qu'on extrait le code/id de chaque structure connue
        final String structIdentifier = structure['id']?.toString() ?? structure['codeStructure']?.toString() ?? '';

        if (structIdentifier.isEmpty) continue;

        debugPrint("📥 [SyncService] Synchronisation des tables connexes pour la structure : $structIdentifier");
        await refreshLocalDataForStructure(structIdentifier);
      }
    } catch (e) {
      debugPrint("❌ [SyncService] Erreur lors de la synchronisation des structures en boucle : $e");
    } finally {
      _isSyncing = false;
    }
  }

  /// Traite la file d'attente locale (`sync_queue`) dans l'ordre de création.
  ///
  /// - Un seul traitement à la fois pour toute l'application (sinon une vente peut partir deux fois).
  /// - Panne réseau ou serveur : on s'arrête pour garder l'ordre (une annulation ne doit pas
  ///   passer avant la vente qu'elle annule) ; on réessaiera à la prochaine synchronisation.
  /// - Refus définitif du serveur (erreur 4xx, ou 5 échecs serveur de suite) : la tâche passe
  ///   en FAILED avec le message d'erreur, visible par l'utilisateur, et ne bloque plus la file.
  Future<void> processQueue() {
    return _fileEnCours ??= _traiterFile().whenComplete(() => _fileEnCours = null);
  }

  static Future<void>? _fileEnCours;
  static const int _maxEchecsServeur = 5;

  Future<void> _traiterFile() async {
    if (!(await NetworkChecker.isBackendAccessible())) {
      debugPrint("ℹ️ [SyncService] Pas de réseau, traitement de la file d'attente reporté.");
      return;
    }

    final db = await _dbHelper.database;
    final List<Map<String, dynamic>> queue = await db.query(
      'sync_queue',
      where: "status = 'PENDING' OR status IS NULL",
      orderBy: 'id ASC',
    );
    if (queue.isEmpty) return;

    debugPrint("📤 [SyncService] Traitement de ${queue.length} action(s) en attente.");

    for (var task in queue) {
      final int taskId = task['id'];
      final String tableName = task['tableName'] ?? '';
      final String entityId = task['entityId'] ?? '';
      final int tentatives = ((task['attempts'] as int?) ?? 0) + 1;

      final _Resultat r = await _envoyer(task);

      if (r.ok) {
        await db.delete('sync_queue', where: 'id = ?', whereArgs: [taskId]);
        if (tableName == 'commands' || tableName == 'customers') {
          await db.update(tableName, {'isSynced': 1}, where: 'id = ?', whereArgs: [entityId]);
        }
        continue;
      }

      final bool abandon = r.definitif || tentatives >= _maxEchecsServeur;
      await db.update(
        'sync_queue',
        {'attempts': tentatives, 'lastError': r.message, if (abandon) 'status': 'FAILED'},
        where: 'id = ?',
        whereArgs: [taskId],
      );
      debugPrint("⚠️ [SyncService] Tâche $taskId : ${r.message}${abandon ? ' (abandonnée)' : ''}");
      if (!abandon) break; // panne : on garde l'ordre, on réessaiera plus tard
    }
  }

  /// Envoie une tâche au serveur.
  Future<_Resultat> _envoyer(Map<String, dynamic> task) async {
    final String tableName = task['tableName'] ?? '';
    final String action = task['action'] ?? '';
    final String entityId = task['entityId'] ?? '';
    final Map<String, dynamic> data;
    try {
      data = jsonDecode(task['data'] ?? '{}');
    } catch (_) {
      return const _Resultat.definitif("Données illisibles");
    }

    // Anciennes versions : changement de PIN mis en file avec le PIN en clair. Le changement de PIN
    // se fait désormais uniquement en ligne : on supprime ces tâches sans les envoyer.
    if (action == 'UPDATE_PASSWORD') return const _Resultat.ok();

    if (tableName == 'commands' && action == 'INSERT') {
      return _appel('POST', _commandUrl, data);
    }
    if (tableName == 'commands' && action == 'UPDATE' && data['status'] == 'CANCELLED') {
      return _appel('PUT', "$_commandUrl/$entityId/cancel", null);
    }
    if (tableName == 'commands' && action == 'UPDATE' && data['status'] == 'SETTLED') {
      return _appel('PUT', "$_commandUrl/settle/$entityId",
          {'amountPaid': data['amountPaid'], 'paymentMethod': data['paymentMethod']});
    }
    if (tableName == 'customers' && (action == 'INSERT' || action == 'UPDATE')) {
      return _appel('POST', action == 'UPDATE' ? "$_customerUrl/update" : _customerUrl, data);
    }
    if (action == 'UPDATE_STOCK') return _appel('POST', _stockUrl, data);
    if (action == 'STOCK_ENTRY') return _appel('POST', _stockEntryUrl, data);
    if (tableName == 'structures' && action == 'UPDATE') {
      return _appel('PUT', "$_structureUrl/$entityId", data);
    }
    return _Resultat.definitif("Action inconnue : $action sur $tableName");
  }

  Future<_Resultat> _appel(String methode, String url, Map<String, dynamic>? corps) async {
    try {
      final req = http.Request(methode, Uri.parse(url))
        ..headers['Content-Type'] = 'application/json';
      if (corps != null) req.body = jsonEncode(corps);
      final res = await http.Response.fromStream(
          await req.send().timeout(const Duration(seconds: 15)));
      final code = res.statusCode;
      if (code >= 200 && code < 300) return const _Resultat.ok();
      final detail = res.body.length > 200 ? res.body.substring(0, 200) : res.body;
      final transitoire = code >= 500 || code == 408 || code == 429;
      return transitoire
          ? _Resultat.transitoire("Erreur serveur $code")
          : _Resultat.definitif("Refusé par le serveur ($code) $detail".trim());
    } catch (e) {
      return _Resultat.transitoire("Serveur injoignable");
    }
  }

  /// Rafraîchit les données métiers connexes (Catégories, Produits, Commandes, Clients)
  /// pour une structure spécifique en respectant l'ordre logique d'intégrité.
  Future<void> refreshLocalDataForStructure(String codeStructure) async {
    try {
      final headers = {'Content-Type': 'application/json'};
      debugPrint("📥 [SyncService] Récupération des données distantes pour la structure: $codeStructure");

      // A. Catégories (Table dépendante de la structure)
      final catResp = await http.get(Uri.parse("$_categoryUrl/structure/$codeStructure"), headers: headers);
      if (catResp.statusCode == 200) {
        await _dbHelper.syncCategoriesLocal(jsonDecode(utf8.decode(catResp.bodyBytes)));
        debugPrint("✔️ [SyncService] Catégories synchronisées pour $codeStructure");
      }

      // B. Produits (Dépend des catégories et de la structure)
      final prodResp = await http.get(Uri.parse("$_productUrl/structure/$codeStructure"), headers: headers);
      if (prodResp.statusCode == 200) {
        await _dbHelper.syncProductsLocal(jsonDecode(utf8.decode(prodResp.bodyBytes)));
        debugPrint("✔️ [SyncService] Produits synchronisés pour $codeStructure");
      }

      // C. Commandes (Dépend des produits, clients et de la structure)
      final cmdResp = await http.get(Uri.parse("$_commandUrl/structure/$codeStructure"), headers: headers);
      if (cmdResp.statusCode == 200) {
        await _dbHelper.syncCommandsLocal(jsonDecode(utf8.decode(cmdResp.bodyBytes)));
        debugPrint("✔️ [SyncService] Commandes synchronisées pour $codeStructure");
      }

      // D. Clients par structure
      final custResp = await http.get(Uri.parse("$_customerUrl/structure/$codeStructure"), headers: headers);
      if (custResp.statusCode == 200) {
        final List<dynamic> customersData = jsonDecode(utf8.decode(custResp.bodyBytes));
        await _dbHelper.syncCustomersLocal(customersData);
        debugPrint("✔️ [SyncService] Clients synchronisés pour $codeStructure");
      } else {
        debugPrint("⚠️ [SyncService] Échec synchro clients pour $codeStructure - Code HTTP : ${custResp.statusCode}");
      }

      debugPrint("✅ [SyncService] Cache local de la structure $codeStructure rafraîchi avec succès.");
    } catch (e) {
      debugPrint("❌ [SyncService] Erreur critique refreshLocalDataForStructure pour $codeStructure : $e");
    }
  }

  /// Synchronise le profil utilisateur et ses structures associées (Tables mères / références)
  Future<void> _syncUserProfile(String userId) async {
    try {
      debugPrint("👤 [SyncService] Synchronisation du profil utilisateur : $userId");
      final response = await http.get(Uri.parse("$_userUrl/$userId"));

      if (response.statusCode == 200) {
        final Map<String, dynamic> userData = jsonDecode(utf8.decode(response.bodyBytes));

        // 1. Sauvegarde des informations utilisateur
        await _dbHelper.saveOrUpdateUserLocal(userData);

        // 2. Synchronisation des relations structures de l'utilisateur
        if (userData.containsKey('structures') && userData['structures'] is List) {
          List<Map<String, dynamic>> relations = (userData['structures'] as List)
              .where((s) => s['deleted'] != true)
              .map((s) => {
            // Un lien par couple utilisateur/structure (l'id de la structure seul entrait en collision
            // quand plusieurs utilisateurs se connectent sur le même téléphone)
            'id': "${userId}_${s['structureId'] ?? s['idStructure'] ?? s['id']}",
            'user_id': userId,
            'structure_id': (s['structureId'] ?? s['idStructure'] ?? s['id'])?.toString(),
            'role_in_structure': s['roleInStructure'] ?? 'COLLABORATEUR',
            'updated_at': DateTime.now().toIso8601String(),
          })
              .toList();

          await _dbHelper.syncUserStructuresLocal(relations);

          // 3. Les structures elles-mêmes. userData['structures'] ne contient que les liens
          // (id du lien, structureId, rôle) : les enregistrer comme structures créait des lignes vides.
          final structResp = await http.get(Uri.parse("$_structureUrl/user/$userId"))
              .timeout(const Duration(seconds: 15));
          if (structResp.statusCode == 200) {
            await _dbHelper.syncStructuresLocal(jsonDecode(utf8.decode(structResp.bodyBytes)));
          }

          debugPrint("✅ [SyncService] Structures utilisateur et liens associés synchronisés : ${relations.length}");
        }
      }
    } catch (e) {
      debugPrint("❌ [SyncService] Échec récupération profil serveur : $e");
    }
  }

  // --- Méthodes d'appels API (Helpers) ---

  Future<void> _notifySyncCompletion(String userId) async {
    try {
      await http.post(Uri.parse("$_userUrl/$userId/update-sync-date"));
      debugPrint("🔔 [SyncService] Notification de fin de synchronisation envoyée au serveur pour l'utilisateur $userId.");
    } catch (e) {
      debugPrint("⚠️ [SyncService] Notification sync échouée : $e");
    }
  }

  Future<bool> updatePasswordOnline({
    required String userId,
    required String oldPassword,
    required String newPassword,
  }) async {
    try {
      final response = await http.patch(
        Uri.parse('$baseUrl/user/reset-password/$userId'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'oldPassword': oldPassword,
          'newPassword': newPassword,
        }),
      );

      if (response.statusCode == 200) {
        return true;
      }

      throw Exception("HTTP_${response.statusCode}|Échec de la réinitialisation du mot de passe.");
    } catch (e) {
      debugPrint("Erreur réinitialisation mot de passe : $e");
      rethrow;
    }
  }
}

/// Résultat d'un envoi de la file de synchronisation.
class _Resultat {
  final bool ok;
  final bool definitif;
  final String message;
  const _Resultat.ok() : ok = true, definitif = false, message = '';
  const _Resultat.definitif(this.message) : ok = false, definitif = true;
  const _Resultat.transitoire(this.message) : ok = false, definitif = false;
}
