import 'dart:convert';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/constants.dart';
import 'database/database_helper.dart';
import 'network_checker.dart';
import 'session_jeton.dart';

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

      final ids = userStructures
          .map((s) => s['id']?.toString() ?? s['codeStructure']?.toString() ?? '')
          .where((id) => id.isNotEmpty)
          .toList();
      // Plusieurs structures en parallèle, par groupes de 3 pour ne pas saturer le réseau
      for (var i = 0; i < ids.length; i += 3) {
        await Future.wait(ids.skip(i).take(3).map(refreshLocalDataForStructure));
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
      // Annulation faite hors ligne puis refusée (vente validée entre-temps, pas le droit) : le
      // téléphone l'affichait déjà « annulée » ; on reprend l'état réel de la vente sur le serveur.
      if (abandon && r.definitif && tableName == 'commands' && task['action'] == 'UPDATE'
          && (task['data'] ?? '').toString().contains('CANCELLED')) {
        await _retablirCommande(entityId);
      }
      if (!abandon) break; // panne : on garde l'ordre, on réessaiera plus tard
    }
  }

  /// Remplace la copie locale d'une vente par celle du serveur.
  Future<void> _retablirCommande(String id) async {
    try {
      final res = await http.get(Uri.parse("$_commandUrl/$id")).timeout(const Duration(seconds: 15));
      if (res.statusCode == 200) {
        await _dbHelper.syncCommandsLocal([jsonDecode(utf8.decode(res.bodyBytes))]);
      }
    } catch (e) {
      debugPrint("⚠️ [SyncService] Vente $id non rétablie : $e");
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
      return _appel('PUT', "$_commandUrl/$entityId/cancel", {if (data['userId'] != null) 'userId': data['userId']});
    }
    if (tableName == 'commands' && action == 'UPDATE' && data['status'] == 'SETTLED') {
      return _appel('PUT', "$_commandUrl/settle/$entityId",
          {'amountPaid': data['amountPaid'], 'paymentMethod': data['paymentMethod'],
           if (data['userId'] != null) 'userId': data['userId'],
           if (data['codeValidation'] != null) 'codeValidation': data['codeValidation']});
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
          await http.client.send(req).timeout(const Duration(seconds: 15)));
      final code = res.statusCode;
      if (code >= 200 && code < 300) return const _Resultat.ok();
      final detail = res.body.length > 200 ? res.body.substring(0, 200) : res.body;
      // 401 : session refusée (reconnexion demandée) ; l'action reste en attente et repartira ensuite
      final transitoire = code >= 500 || code == 408 || code == 429 || code == 401;
      return transitoire
          ? _Resultat.transitoire("Erreur serveur $code")
          : _Resultat.definitif("Refusé par le serveur ($code) $detail".trim());
    } catch (e) {
      return _Resultat.transitoire("Serveur injoignable");
    }
  }

  /// Rafraîchit les catégories, produits, commandes et clients d'une structure.
  ///
  /// - Les 4 téléchargements partent en parallèle (avant : l'un après l'autre).
  /// - Catégories, produits et commandes : seulement ce qui a changé depuis la dernière
  ///   synchronisation (routes /sync/{structure}?lastSync=…), suppressions comprises.
  ///   La date de référence vient du serveur (champ lastUpdated) pour ne pas dépendre de
  ///   l'heure du téléphone, avec 2 minutes de marge.
  Future<void> refreshLocalDataForStructure(String codeStructure) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String? depuis(String table) => prefs.getString('sync_depuis_${table}_$codeStructure');
      Uri delta(String base, String table) {
        final d = depuis(table);
        return Uri.parse("$base/sync/$codeStructure").replace(queryParameters: d == null ? null : {'lastSync': d});
      }

      Future<List<dynamic>?> lire(Uri url) async {
        final r = await http.get(url, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) {
          debugPrint("⚠️ [SyncService] ${url.path} : HTTP ${r.statusCode}");
          return null;
        }
        final data = jsonDecode(utf8.decode(r.bodyBytes));
        return data is List ? data : null;
      }

      final resultats = await Future.wait([
        lire(delta(_categoryUrl, 'categories')),
        lire(delta(_productUrl, 'products')),
        lire(delta(_commandUrl, 'commands')),
        lire(Uri.parse("$_customerUrl/structure/$codeStructure")),
      ]);

      // Écriture dans l'ordre logique (catégories avant produits)
      final tables = ['categories', 'products', 'commands'];
      if (resultats[0] != null) await _dbHelper.syncCategoriesLocal(resultats[0]!);
      if (resultats[1] != null) await _dbHelper.syncProductsLocal(resultats[1]!);
      if (resultats[2] != null) await _dbHelper.syncCommandsLocal(resultats[2]!);
      if (resultats[3] != null) await _dbHelper.syncCustomersLocal(resultats[3]!);

      for (var i = 0; i < tables.length; i++) {
        final prochaine = _prochaineReference(resultats[i], depuis(tables[i]));
        if (prochaine != null) await prefs.setString('sync_depuis_${tables[i]}_$codeStructure', prochaine);
      }
      debugPrint("✅ [SyncService] Structure $codeStructure : "
          "${resultats.map((r) => r?.length ?? '-').join(' / ')} (catégories / produits / commandes / clients)");
    } catch (e) {
      NetworkChecker.signalerHorsLigne();
      debugPrint("❌ [SyncService] Erreur refreshLocalDataForStructure pour $codeStructure : $e");
    }
  }

  /// Rafraîchissement léger de l'écran des ventes : envoie d'abord ce qui attend sur le téléphone,
  /// puis ne télécharge que les commandes modifiées depuis la dernière fois.
  /// Renvoie false si le serveur n'a pas répondu (hors connexion).
  /// Résultat : null = échec (pas de réseau…), true = des ventes ont changé, false = rien de nouveau
  /// (l'écran n'a alors rien à relire ni à redessiner : moins de travail pour le téléphone).
  Future<bool?> rafraichirCommandes(String codeStructure) async {
    try {
      final db = await _dbHelper.database;
      final file = await db.rawQuery("SELECT COUNT(*) AS n FROM sync_queue WHERE status = 'PENDING' OR status IS NULL");
      final envoisEnAttente = ((file.first['n'] as int?) ?? 0) > 0;
      await processQueue();
      final prefs = await SharedPreferences.getInstance();
      final cle = 'sync_depuis_commands_$codeStructure';
      final depuis = prefs.getString(cle);
      final url = Uri.parse("$_commandUrl/sync/$codeStructure")
          .replace(queryParameters: depuis == null ? null : {'lastSync': depuis});
      final r = await http.get(url, headers: {'Accept': 'application/json'}).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200) return null;
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      if (data is! List) return null;
      // Le serveur renvoie aussi les 2 dernières minutes déjà reçues (marge) : on ne compte que le vrai nouveau
      final nouveau = data.isNotEmpty && await _ventesDifferentes(data);
      if (nouveau) await _dbHelper.syncCommandsLocal(data);
      final prochaine = _prochaineReference(data, depuis);
      if (prochaine != null) await prefs.setString(cle, prochaine);
      return envoisEnAttente || nouveau;
    } catch (e) {
      debugPrint("⚠️ [SyncService] Rafraîchissement des ventes impossible : $e");
      return null;
    }
  }

  /// Une des ventes reçues est-elle absente du téléphone ou différente (statut, date de mise à jour) ?
  Future<bool> _ventesDifferentes(List<dynamic> recues) async {
    final ids = recues.whereType<Map>().map((c) => '${c['id']}').toList();
    if (ids.length != recues.length) return true;
    final db = await _dbHelper.database;
    final locales = await db.query('commands', columns: ['id', 'status', 'lastUpdated'],
        where: 'id IN (${List.filled(ids.length, '?').join(',')})', whereArgs: ids);
    final parId = {for (final l in locales) '${l['id']}': l};
    for (final c in recues.cast<Map>()) {
      final l = parId['${c['id']}'];
      if (l == null || l['status'] != c['status'] || '${l['lastUpdated']}' != '${c['lastUpdated']}') return true;
    }
    return false;
  }

  /// Plus grande date lastUpdated reçue, moins 2 minutes ; sinon la référence précédente.
  static String? _prochaineReference(List<dynamic>? lignes, String? precedente) {
    if (lignes == null) return precedente;
    DateTime? max;
    for (final l in lignes) {
      final d = l is Map ? DateTime.tryParse('${l['lastUpdated'] ?? ''}') : null;
      if (d != null && (max == null || d.isAfter(max))) max = d;
    }
    if (max == null) return precedente;
    final ref = max.subtract(const Duration(minutes: 2));
    final texte = ref.toIso8601String().split('.').first; // 2026-12-05T07:10:00
    if (precedente != null && precedente.compareTo(texte) > 0) return precedente;
    return texte;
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

          // 3. Les structures elles-mêmes, enregistrées AVANT les liens : un lien vers un business
          // encore absent du téléphone est refusé (clé étrangère) et faisait échouer toute la synchro.
          // userData['structures'] ne contient que les liens (id du lien, structureId, rôle) :
          // les enregistrer comme structures créait des lignes vides.
          final structResp = await http.get(Uri.parse("$_structureUrl/user/$userId"))
              .timeout(const Duration(seconds: 15));
          if (structResp.statusCode == 200) {
            await _dbHelper.syncStructuresLocal(jsonDecode(utf8.decode(structResp.bodyBytes)));
          }

          await _dbHelper.syncUserStructuresLocal(relations);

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
        // Nouveau PIN : jeton neuf pour ce téléphone (les autres appareils sont déconnectés)
        try {
          final corps = jsonDecode(utf8.decode(response.bodyBytes));
          if (corps is Map) await SessionJeton.enregistrer(userId, corps['token']?.toString());
        } catch (_) {}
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
