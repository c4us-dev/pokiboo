import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import '../utils/constants.dart';

/// Fonctionnalités ouvertes par le profil de l'utilisateur, définies par le super-admin de Pokiboo
/// (codes identiques au web : CAISSE, VENTE_ANNULER, CATALOGUE…).
///
/// Gardées par nom de profil sur le téléphone : elles restent valables hors connexion,
/// et sont relues sur le serveur à l'ouverture de l'app.
class Droits {
  static const caisse = 'CAISSE';
  static const venteCredit = 'VENTE_CREDIT';
  static const ventesHistorique = 'VENTES_HISTORIQUE';
  static const venteAnnuler = 'VENTE_ANNULER';
  static const stockVoir = 'STOCK_VOIR';
  static const stock = 'STOCK';
  static const catalogue = 'CATALOGUE';
  static const depenses = 'DEPENSES';
  static const tableauBord = 'TABLEAU_BORD';
  static const miniTableauBord = 'MINI_TABLEAU_BORD';
  static const fidelite = 'FIDELITE';
  static const assistantIa = 'ASSISTANT_IA';
  static const paie = 'PAIE';
  static const equipe = 'EQUIPE';
  static const reglages = 'REGLAGES';
  static const modesPaiement = 'MODES_PAIEMENT';
  static const infosClients = 'INFOS_CLIENTS';
  static const business = 'BUSINESS';

  /// Fonctionnalités de l'espace d'administration (bouton « Admin »).
  static const administration = [stock, catalogue, depenses, tableauBord, miniTableauBord, assistantIa, paie,
    fidelite, equipe, reglages, modesPaiement, infosClients, business];

  static Set<String> _actuels = {};
  static String? _profil;

  static String _cle(String profil) => 'droits_profil_${profil.trim().toLowerCase()}';

  /// L'utilisateur connecté a-t-il cette fonctionnalité ? (appeler [charger] avant)
  static bool peut(String code) => _actuels.contains(code);

  static bool peutUn(Iterable<String> codes) => codes.any(_actuels.contains);

  /// Option de l'offre qui inclut chaque fonctionnalité vendue selon l'offre (mêmes règles que le serveur
  /// et le web) ; les autres fonctionnalités sont dans toutes les offres.
  static bool offreInclut(String code, {bool dashboard = false, bool dashboardWeb = false, bool miniDashboard = false,
      bool userManagement = false, bool loyaltyAccess = false, bool iaActive = false}) {
    switch (code) {
      case tableauBord: return dashboard || dashboardWeb;
      case miniTableauBord: return miniDashboard;
      case equipe: return userManagement;
      case fidelite: return loyaltyAccess;
      case assistantIa: return iaActive;
      default: return true;
    }
  }

  /// Règle d'affichage d'une fonctionnalité dans un business : l'offre du business doit l'inclure
  /// (sinon jamais, même cochée dans le profil), puis le profil doit l'avoir. [business] : la structure
  /// telle que renvoyée par le serveur (dashboard, miniDashboard, userManagement…).
  static bool peutDans(Map<String, dynamic>? business, String code) {
    final b = business ?? const {};
    // Fonctionnalités de la personne dans CE business (son profil peut y être différent), sinon celles du profil ouvert
    final miens = b['mesFonctionnalites'];
    return offreInclut(code,
            dashboard: b['dashboard'] == true, dashboardWeb: b['dashboardWeb'] == true,
            miniDashboard: b['miniDashboard'] == true, userManagement: b['userManagement'] == true,
            loyaltyAccess: b['loyaltyAccess'] == true, iaActive: b['iaActive'] == true) &&
        (miens is List ? miens.map((e) => e.toString()).contains(code) : peut(code));
  }

  /// Business ouvert : une même personne peut être Gérant dans un business et Vente dans un autre.
  /// On prend le profil et les fonctionnalités de ce business (donnés par le serveur avec la liste
  /// des business et à la connexion). La liste lue sur le téléphone ne les a pas : on les reprend alors
  /// de la dernière liste du serveur ; sans ces informations (ancien serveur), rien ne change.
  static Future<void> pourBusiness(Map? business) async {
    var b = business;
    if ((b?['monProfil'] ?? '').toString().isEmpty) {
      b = await _enCache((business?['idStructure'] ?? business?['id'] ?? business?['codeStructure'])?.toString());
    }
    final profil = b?['monProfil']?.toString();
    if (profil == null || profil.isEmpty) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('userProfile', profil);
    await enregistrer(profil, b?['mesFonctionnalites']);
  }

  /// Idem à partir de l'identifiant ou du code du business, dans la liste gardée à la connexion.
  static Future<void> pourBusinessId(String? idOuCode) async {
    final b = await _enCache(idOuCode);
    if (b != null) await pourBusiness(b);
  }

  /// Business que la personne vient de créer (le serveur y donne son profil) : ajouté à la liste gardée.
  static Future<void> retenirBusiness(Map business) async {
    final prefs = await SharedPreferences.getInstance();
    final id = business['idStructure']?.toString();
    final liste = _liste(prefs.getString('cached_user_structures'))
      ..removeWhere((s) => s['idStructure']?.toString() == id);
    liste.add(business);
    await prefs.setString('cached_user_structures', jsonEncode(liste));
  }

  /// La personne gère au moins un de ses business (profil d'administration là-bas), ou le profil ouvert le permet.
  static Future<bool> administreUnBusiness() async {
    if (peutUn(administration)) return true;
    final prefs = await SharedPreferences.getInstance();
    return _liste(prefs.getString('cached_user_structures')).any((s) {
      final miens = s['mesFonctionnalites'];
      return miens is List && miens.any((c) => administration.contains(c.toString()));
    });
  }

  static List<Map> _liste(String? brut) {
    if (brut == null) return [];
    try {
      return (jsonDecode(brut) as List).whereType<Map>().toList();
    } catch (e) {
      debugPrint('Liste des business non lue : $e');
      return [];
    }
  }

  static Future<Map?> _enCache(String? idOuCode) async {
    if (idOuCode == null || idOuCode.isEmpty) return null;
    final prefs = await SharedPreferences.getInstance();
    for (final s in _liste(prefs.getString('cached_user_structures'))) {
      if (s['idStructure']?.toString() == idOuCode || s['codeStructure']?.toString() == idOuCode) return s;
    }
    return null;
  }

  /// Peut remplir un panier : bouton PAYER (Encaisser) ou COMMANDER (Vente à crédit).
  static bool get vendre => peutUn(const [caisse, venteCredit]);

  /// Lit les droits du profil connecté depuis le téléphone.
  static Future<void> charger() async {
    final prefs = await SharedPreferences.getInstance();
    _profil = prefs.getString('userProfile');
    final brut = _profil == null ? null : prefs.getString(_cle(_profil!));
    if (brut != null) {
      _actuels = Set<String>.from(jsonDecode(brut) as List);
    } else {
      _actuels = _historiques(_profil);
    }
  }

  /// Enregistre les droits reçus à la connexion (champ `fonctionnalites`).
  static Future<void> enregistrer(String? profil, dynamic fonctionnalites) async {
    if (profil == null || fonctionnalites is! List) return charger();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_cle(profil), jsonEncode(fonctionnalites.map((e) => e.toString()).toList()));
    await charger();
  }

  /// Relit les droits du profil sur le serveur (le super-admin a pu les changer). Sans réseau : inchangés.
  static Future<bool> rafraichir() async {
    await charger();
    final profil = _profil;
    if (profil == null || profil.isEmpty) return false;
    try {
      final r = await http
          .get(Uri.parse('$baseUrl/profil/droits').replace(queryParameters: {'profil': profil}))
          .timeout(const Duration(seconds: 6));
      if (r.statusCode != 200) return false;
      final data = jsonDecode(utf8.decode(r.bodyBytes));
      final avant = Set<String>.from(_actuels);
      await enregistrer(profil, data['fonctionnalites']);
      return !setEquals(avant, _actuels);
    } catch (e) {
      debugPrint('Droits non rafraîchis : $e');
      return false;
    }
  }

  /// Profils qu'on peut donner à un membre d'équipe : [{nom, description, fonctionnalites}].
  static Future<List<Map<String, dynamic>>> profilsProposes() async {
    final r = await http.get(Uri.parse('$baseUrl/profil')).timeout(const Duration(seconds: 8));
    if (r.statusCode != 200) throw Exception('Profils indisponibles (${r.statusCode})');
    return List<Map<String, dynamic>>.from(jsonDecode(utf8.decode(r.bodyBytes)) as List);
  }

  /// Avant la gestion des profils par le super-admin : mêmes accès qu'avant (comme le web).
  static Set<String> _historiques(String? profil) {
    final p = (profil ?? '').toLowerCase();
    // Vente : seulement ses propres ventes (pas d'historique de l'équipe)
    const vente = {caisse, venteCredit, stockVoir};
    const gestion = {...vente, ventesHistorique, stock, catalogue, depenses, tableauBord, miniTableauBord};
    const admin = {...gestion, venteAnnuler, equipe, reglages, modesPaiement, infosClients, fidelite, assistantIa, paie};
    // Propriétaire : « Administrateur » (anciennement « Super admin ») ; membre « Gérant »
    if (p.contains('super') || p.trim() == 'administrateur') return {...admin, business};
    if (p.contains('admin') || p.contains('gérant') || p.contains('gerant')) return admin;
    if (p.contains('gestion')) return gestion;
    return vente;
  }
}
