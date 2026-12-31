import 'package:pokiboo/services/session_jeton.dart';
import 'package:pokiboo/services/droits.dart';
import 'dart:convert';
import 'package:flutter/cupertino.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../utils/constants.dart';
import 'database/database_helper.dart';
import 'network_checker.dart';

class UserService {
  final DatabaseHelper _dbHelper = DatabaseHelper();

  /// Route de gestion d'un membre, limitée au business ouvert (profil, salaire et état y sont propres).
  Future<Uri> _dansLeBusiness(String url) async {
    final prefs = await SharedPreferences.getInstance();
    final biz = prefs.getString('selected_structure_id') ?? prefs.getString('codeStructure');
    final u = Uri.parse(url);
    return biz == null || biz.isEmpty ? u : u.replace(queryParameters: {...u.queryParameters, 'business': biz});
  }

  /// Message du serveur quand le numéro avait déjà un compte Pokiboo et l'a rattaché au business
  /// (pas de nouveau compte ni de PIN) ; null pour un compte créé. Lu après [registerUser].
  String? dernierRattachement;

  Future<bool> registerUser(
      String name,
      String phone,
      String? email,
      String password,
      String profile,
      String? codeStructure, {
      double? salaireBase,
      }) async {
    bool isOnline = await NetworkChecker.isBackendAccessible();
    if (!isOnline) {
      throw Exception(
        "OFFLINE_ERROR|Connexion Internet requise. L'enregistrement ne peut pas se faire hors-ligne.",
      );
    }

    try {
      final String urlString =
      (codeStructure != null && codeStructure.trim().isNotEmpty)
          ? '$baseUrl/user?codeStructure=${Uri.encodeComponent(codeStructure.trim())}'
          : '$baseUrl/user';

      // 💡 Nettoyage du payload : ne pas envoyer une chaîne vide "" pour l'email
      final Map<String, dynamic> bodyPayload = {
        'userName': name.trim(),
        'userPhone': phone.trim(),
        'userPassword': password,
        'userProfile': profile,
        if (salaireBase != null) 'salaireBase': salaireBase,
      };

      if (email != null && email.trim().isNotEmpty) {
        bodyPayload['userEmail'] = email.trim().toLowerCase();
      }

      final response = await http
          .post(
        Uri.parse(urlString),
        headers: {'Content-Type': 'application/json; charset=UTF-8'},
        body: jsonEncode(bodyPayload),
      )
          .timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          throw Exception(
            "TIMEOUT_ERROR|Le serveur met trop de temps à répondre.",
          );
        },
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        dernierRattachement = null;
        try {
          final d = jsonDecode(utf8.decode(response.bodyBytes));
          if (d is Map && d['rattache'] == true) {
            dernierRattachement = (d['message'] ?? "${d['userName'] ?? name} rejoint votre équipe avec son code PIN habituel.").toString();
          }
        } catch (_) {}
        return true;
      } else {
        String errorMessage = "Erreur lors de l'enregistrement";
        String errorCode = "HTTP_${response.statusCode}";

        if (response.body.isNotEmpty) {
          try {
            final decoded = jsonDecode(utf8.decode(response.bodyBytes));

            if (decoded is Map<String, dynamic>) {
              // 1. Extraction du code d'erreur personnalisé
              errorCode = decoded['code'] ??
                  decoded['errorCode'] ??
                  decoded['status']?.toString() ??
                  errorCode;

              // 2. Extraction du message d'erreur
              errorMessage = decoded['message'] ??
                  decoded['detail'] ??
                  decoded['error'] ??
                  decoded['description'] ??
                  response.body;

              // 3. Gestion des erreurs de validation Spring (@Valid / BindingResult)
              if (decoded.containsKey('errors') && decoded['errors'] is List) {
                final List errors = decoded['errors'];
                if (errors.isNotEmpty) {
                  errorMessage = errors
                      .map((e) => e['defaultMessage'] ?? e.toString())
                      .join(', ');
                }
              }
            } else if (decoded is String) {
              errorMessage = decoded;
            }
          } catch (_) {
            // Fallback si le corps de réponse est du texte brut
            errorMessage = response.body.isNotEmpty ? response.body : errorMessage;
          }
        }

        throw Exception("$errorCode|$errorMessage");
      }
    } catch (e) {
      debugPrint("Erreur enregistrement utilisateur online : $e");
      rethrow;
    }
  }



  Future<bool> checkEmailAvailable(String email) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/user/check-email?email=${Uri.encodeComponent(email.trim())}'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        final dynamic data = jsonDecode(response.body);
        if (data is Map) return data['available'] ?? false;
        if (data is bool) return data;
      }
      return false;
    } catch (e) {
      debugPrint("Erreur lors de la vérification de l'email : $e");
      throw Exception("CHECK_EMAIL_ERROR|Impossible de vérifier la disponibilité de l'email.");
    }
  }

  Future<bool> checkPhoneAvailable(String phone) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/user/check-phone?phone=${Uri.encodeComponent(phone.trim())}'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        final dynamic data = jsonDecode(response.body);
        if (data is Map) return data['available'] ?? false;
        if (data is bool) return data;
      }
      return false;
    } catch (e) {
      debugPrint("Erreur lors de la vérification du téléphone : $e");
      throw Exception("CHECK_PHONE_ERROR|Impossible de vérifier la disponibilité du numéro.");
    }
  }

  /// Nouveau PIN : le serveur déconnecte les autres appareils et renvoie un jeton neuf pour celui-ci.
  static Future<void> _garderJetonNeuf(String userId, http.Response response) async {
    try {
      final corps = jsonDecode(utf8.decode(response.bodyBytes));
      if (corps is Map) await SessionJeton.enregistrer(userId, corps['token']?.toString());
    } catch (_) {}
  }

  Future<Map<String, dynamic>> login(String identifier, String password) async {
    bool serverIsUp = await NetworkChecker.isBackendAccessible();

    if (serverIsUp) {
      try {
        debugPrint(' Mode Online : Envoi des identifiants au backend');
        final response = await http.post(
          Uri.parse('$baseUrl/user/login'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({'identifier': identifier, 'password': password}),
        ).timeout(
          const Duration(seconds: 5),
          onTimeout: () {
            throw Exception("TIMEOUT_ERROR|Délai d'attente dépassé lors de la connexion.");
          },
        );

        if (response.statusCode == 200) {
          final data = jsonDecode(utf8.decode(response.bodyBytes));
          String? userId = _extractUserId(data);

          if (userId != null) {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setString('userId', userId);
            // Jeton de connexion : envoyé ensuite avec chaque requête (absent avec un ancien serveur)
            await SessionJeton.enregistrer(userId, data['token']?.toString());

            final String? profile = data['userProfile'];
            if (profile != null) {
              await prefs.setString('userProfile', profile);
            }

            List<dynamic> userStructures = data['structures'] ?? [];
            String? defaultCodeStructure;
            String? defaultRole;

            if (userStructures.isNotEmpty) {
              final firstStruct = userStructures.first;
              defaultCodeStructure = firstStruct['codeStructure'];
              defaultRole = firstStruct['roleInStructure'];

              await prefs.setString('codeStructure', defaultCodeStructure ?? "");
              await prefs.setString('userRoleInStructure', defaultRole ?? "");
              await prefs.setString('cached_user_structures', jsonEncode(userStructures));
            }

            await _dbHelper.saveOrUpdateUserLocal({
              'id': userId,
              'userName': data['userName'] ?? identifier,
              'userEmail': data['userEmail'],
              'userPhone': data['userPhone'],
              'userProfile': profile,
              'codeStructure': defaultCodeStructure,
              'codeUser': data['codeUser'],
              'isActive': 1,
              'updatedAt': DateTime.now().toIso8601String(),
            });

            // Empreinte du PIN pour pouvoir se reconnecter hors ligne
            await _dbHelper.updateCustomerCodePinOffline(userId, password);

            if (data['codeUser'] != null) {
              await prefs.setString('codeUser', data['codeUser'].toString());
            }

            return data;
          }
        } else if (response.statusCode == 429) {
          // 5 codes faux : connexion bloquée quelques minutes (pas de repli hors ligne)
          throw Exception('INVALID_CREDENTIALS|${utf8.decode(response.bodyBytes)}');
        } else if (response.statusCode == 401 || response.statusCode == 403) {
          final texte = utf8.decode(response.bodyBytes);
          throw Exception('INVALID_CREDENTIALS|${texte.contains('Encore') ? texte : 'Identifiants invalides.'}');
        } else {
          throw Exception('HTTP_${response.statusCode}|Erreur de connexion au serveur (${response.statusCode}).');
        }
      } catch (e) {
        debugPrint(' Micro-coupure ou problème lors de la requête en ligne : $e');
        if (e.toString().contains("INVALID_CREDENTIALS")) rethrow;
      }
    }

    // MODE FALLBACK AUTOMATIQUE OFFLINE : le PIN est vérifié contre l'empreinte gardée sur le téléphone
    debugPrint(' Basculement : Tentative de connexion via SQLite (Mode Offline)...');
    final localUser = await _dbHelper.checkLoginOffline(identifier, password);

    if (localUser != null) {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('userId', localUser['id'].toString());
      // Hors ligne : pas de jeton neuf ; celui de la dernière connexion en ligne s'il est à cette personne
      await SessionJeton.garderSiMemePersonne(localUser['id'].toString());

      if (localUser['userProfile'] != null) {
        await prefs.setString('userProfile', localUser['userProfile'].toString());
      }
      await Droits.charger();
      if (localUser['codeUser'] != null) {
        await prefs.setString('codeUser', localUser['codeUser'].toString());
      }
      if (localUser['codeStructure'] != null) {
        await prefs.setString('codeStructure', localUser['codeStructure'].toString());
      }

      return Map<String, dynamic>.from(localUser);
    }

    throw Exception('OFFLINE_LOGIN_FAILED|Connexion impossible. Serveur injoignable et aucun identifiant local correspondant.');
  }

  Future<List<dynamic>> getAllUsersByStructure(String codeStructure) async {
    try {
      final response = await http.get(
        Uri.parse('$baseUrl/user/users/$codeStructure'),
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return jsonDecode(utf8.decode(response.bodyBytes));
      } else {
        throw Exception("HTTP_${response.statusCode}|Échec de la récupération des utilisateurs.");
      }
    } catch (e) {
      debugPrint("Erreur récupération : $e");
      rethrow;
    }
  }

  Future<bool> updateUser(String id, Map<String, dynamic> userData) async {
    try {
      final response = await http.put(
        await _dansLeBusiness('$baseUrl/user/update/$id'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(userData),
      );
      if (response.statusCode == 200) return true;
      throw Exception("HTTP_${response.statusCode}|Échec de la modification de l'utilisateur.");
    } catch (e) {
      debugPrint("Erreur modification utilisateur : $e");
      rethrow;
    }
  }

  /// Active ou désactive la personne dans le business ouvert seulement (ses autres business ne changent pas).
  Future<bool> toggleUserStatus(String id, bool shouldEnable) async {
    final String action = shouldEnable ? "enable" : "disable";

    try {
      final response = await http.patch(
        await _dansLeBusiness('$baseUrl/user/$action/$id'),
        headers: {'Content-Type': 'application/json'},
      );
      if (response.statusCode == 200 || response.statusCode == 204) return true;
      throw Exception("HTTP_${response.statusCode}|Échec du changement de statut utilisateur.");
    } catch (e) {
      debugPrint("Erreur changement de statut : $action - $e");
      rethrow;
    }
  }

  Future<bool> resetPassword(String userId, String newPassword) async {
    try {
      final response = await http.patch(
        Uri.parse('$baseUrl/user/reset-password/$userId'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'newPassword': newPassword}),
      );
      if (response.statusCode == 200) {
        await _garderJetonNeuf(userId, response);
        return true;
      }
      throw Exception("HTTP_${response.statusCode}|Échec de la réinitialisation du mot de passe.");
    } catch (e) {
      debugPrint("Erreur réinitialisation mot de passe : $e");
      rethrow;
    }
  }

  /// Premier changement de PIN (ou après « PIN oublié »). [oldPassword] est le PIN temporaire
  /// utilisé pour se connecter : le serveur le vérifie.
  Future<bool> changeFirstPassword(String userId, String newPassword, {String? oldPassword}) async {
    try {
      final response = await http.patch(
        Uri.parse('$baseUrl/user/change-password/$userId'),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'newPassword': newPassword, if (oldPassword != null) 'oldPassword': oldPassword}),
      );
      if (response.statusCode == 200) {
        await _garderJetonNeuf(userId, response);
        return true;
      }
      throw Exception("HTTP_${response.statusCode}|Erreur lors de la modification du premier mot de passe.");
    } catch (e) {
      debugPrint("Erreur changement premier mot de passe : $e");
      rethrow;
    }
  }

  Future<void> disableUser(String userId) async {
    final url = await _dansLeBusiness('$baseUrl/user/disable/$userId');
    try {
      final response = await http.patch(url);
      if (response.statusCode != 204) {
        throw Exception("HTTP_${response.statusCode}|Erreur lors de la désactivation (${response.statusCode}).");
      }
    } catch (e) {
      debugPrint(" Exception : $e");
      rethrow;
    }
  }

  String? _extractUserId(Map<String, dynamic> data) {
    if (data['id'] != null) return data['id'].toString();
    if (data['user'] != null && data['user']['id'] != null) return data['user']['id'].toString();
    if (data['data'] != null && data['data']['id'] != null) return data['data']['id'].toString();
    return null;
  }

  Future<bool> forgotPassword(String identifier) async {
    bool isOnline = await NetworkChecker.isBackendAccessible();
    if (!isOnline) {
      throw Exception("OFFLINE_ERROR|Connexion Internet requise pour réinitialiser le code PIN.");
    }

    try {
      final response = await http.post(
        Uri.parse('$baseUrl/user/forgot-password'),
        headers: {'Content-Type': 'application/json; charset=UTF-8'},
        body: jsonEncode({'identifier': identifier.trim()}),
      ).timeout(
        const Duration(seconds: 10),
        onTimeout: () {
          throw Exception("TIMEOUT_ERROR|Le serveur met trop de temps à répondre.");
        },
      );

      if (response.statusCode == 200 || response.statusCode == 204) {
        return true;
      } else {
        String errorMessage = "Erreur lors de la réinitialisation";
        if (response.body.isNotEmpty) {
          try {
            final decoded = jsonDecode(utf8.decode(response.bodyBytes));
            if (decoded is Map<String, dynamic>) {
              errorMessage = decoded['message'] ?? decoded['error'] ?? response.body;
            }
          } catch (_) {
            errorMessage = response.body;
          }
        }
        throw Exception("HTTP_${response.statusCode}|$errorMessage");
      }
    } catch (e) {
      debugPrint("Erreur forgotPassword : $e");
      rethrow;
    }
  }


  /// Modifie le nom, le téléphone et le salaire de base d'un employé. Lève une exception lisible en cas d'échec.
  /// Le salaire ne change que dans le business ouvert.
  Future<void> modifierEmploye(String id, String nom, String telephone, double? salaireBase) async {
    final r = await http.put(
      await _dansLeBusiness('$baseUrl/user/update/$id'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({'userName': nom, 'userPhone': telephone, if (salaireBase != null) 'salaireBase': salaireBase}),
    );
    if (r.statusCode != 200) {
      String message = 'Modification impossible (erreur ${r.statusCode}).';
      try {
        final m = jsonDecode(utf8.decode(r.bodyBytes))['message'];
        if (m is String && m.isNotEmpty) message = m;
      } catch (_) {}
      throw Exception(message);
    }
  }

  /// La personne change elle-même son nom, son e-mail et son numéro (valables dans tous ses business).
  /// [pin] est demandé si le numéro ou l'e-mail change. Renvoie le compte à jour ; lève une Exception avec le message du serveur.
  Future<Map<String, dynamic>> mesInformations({
    required String nom,
    required String telephone,
    String? email,
    String? pin,
  }) async {
    if (!await NetworkChecker.isBackendAccessible()) {
      throw Exception("Pas de connexion : vos informations se modifient avec Internet.");
    }
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('userId');
    if (id == null) throw Exception("Session expirée : reconnectez-vous.");
    final r = await http
        .put(Uri.parse('$baseUrl/user/$id/mes-informations'),
            headers: {'Content-Type': 'application/json'},
            body: jsonEncode({
              'userName': nom,
              'userPhone': telephone,
              'userEmail': (email == null || email.trim().isEmpty) ? null : email.trim(),
              if (pin != null && pin.isNotEmpty) 'pin': pin,
            }))
        .timeout(const Duration(seconds: 10));
    if (r.statusCode == 200) {
      final u = Map<String, dynamic>.from(jsonDecode(utf8.decode(r.bodyBytes)));
      await prefs.setString('userName', '${u['userName'] ?? nom}');
      await prefs.setString('userPhone', '${u['userPhone'] ?? telephone}');
      await prefs.setString('userEmail', '${u['userEmail'] ?? ''}');
      // Connexion hors ligne : le compte local suit le nouveau nom et le nouveau numéro
      final db = await DatabaseHelper().database;
      await db.update('users', {'userName': u['userName'], 'userPhone': u['userPhone'], 'userEmail': u['userEmail']},
          where: 'id = ?', whereArgs: [id]);
      return u;
    }
    String message = "Modification refusée";
    try {
      final d = jsonDecode(utf8.decode(r.bodyBytes));
      message = (d is Map ? (d['message'] ?? message) : d).toString();
    } catch (_) {
      if (r.body.isNotEmpty) message = utf8.decode(r.bodyBytes);
    }
    throw Exception(message);
  }
}
