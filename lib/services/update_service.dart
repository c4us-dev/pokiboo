import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:in_app_update/in_app_update.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/constants.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

/// Clé du ScaffoldMessenger global : permet d'afficher un message depuis n'importe où.
final GlobalKey<ScaffoldMessengerState> messagerGlobal = GlobalKey<ScaffoldMessengerState>();

/// Versions annoncées par le serveur (GET /app/version).
class InfosVersion {
  final int minBuild;
  final int latestBuild;
  final String latestVersion;
  final String message;
  final String storeUrl;

  const InfosVersion(this.minBuild, this.latestBuild, this.latestVersion, this.message, this.storeUrl);

  factory InfosVersion.depuisJson(Map<String, dynamic> j) => InfosVersion(
        (j['minBuild'] as num?)?.toInt() ?? 0,
        (j['latestBuild'] as num?)?.toInt() ?? 0,
        '${j['latestVersion'] ?? ''}',
        '${j['message'] ?? ''}',
        '${j['storeUrl'] ?? _ficheParDefaut}',
      );

  Map<String, dynamic> versJson() => {
        'minBuild': minBuild,
        'latestBuild': latestBuild,
        'latestVersion': latestVersion,
        'message': message,
        'storeUrl': storeUrl,
      };
}

const String _ficheParDefaut = 'https://play.google.com/store/apps/details?id=com.c4uslabs.pokiboo';
const String _cleCache = 'infos_version_serveur';

/// Mises à jour de l'application, en deux niveaux :
/// 1. Version minimale fixée par le serveur : en dessous, l'app est bloquée (voir [PorteMiseAJour]).
///    La dernière réponse est gardée en mémoire, donc le blocage s'applique aussi hors ligne.
/// 2. Mise à jour disponible sur Google Play : téléchargée en arrière-plan (mise à jour
///    « flexible »), puis l'utilisateur redémarre l'app en un geste.
class UpdateService {
  UpdateService._();

  static int? _buildCourant;

  static Future<int> buildCourant() async {
    if (_buildCourant != null) return _buildCourant!;
    final info = await PackageInfo.fromPlatform();
    return _buildCourant = int.tryParse(info.buildNumber) ?? 0;
  }

  /// Dernières infos connues (cache local), sans réseau.
  static Future<InfosVersion?> infosEnCache() async {
    final prefs = await SharedPreferences.getInstance();
    final brut = prefs.getString(_cleCache);
    if (brut == null) return null;
    try {
      return InfosVersion.depuisJson(jsonDecode(brut) as Map<String, dynamic>);
    } catch (_) {
      return null;
    }
  }

  /// Interroge le serveur (5 s maximum). En cas d'échec, renvoie le cache.
  static Future<InfosVersion?> infosServeur() async {
    try {
      final r = await http.get(Uri.parse('$baseUrl/app/version')).timeout(const Duration(seconds: 5));
      if (r.statusCode == 200) {
        final infos = InfosVersion.depuisJson(jsonDecode(r.body) as Map<String, dynamic>);
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(_cleCache, jsonEncode(infos.versJson()));
        return infos;
      }
    } catch (e) {
      debugPrint("Vérification de version impossible : $e");
    }
    return infosEnCache();
  }

  /// Mise à jour obligatoire : Google Play en plein écran si possible, sinon la fiche du Store.
  static Future<void> lancerMiseAJourObligatoire(String storeUrl) async {
    try {
      final etat = await InAppUpdate.checkForUpdate();
      if (etat.updateAvailability == UpdateAvailability.updateAvailable && etat.immediateUpdateAllowed) {
        await InAppUpdate.performImmediateUpdate();
        return;
      }
    } catch (e) {
      // App installée hors Play Store (APK) ou Play indisponible : on ouvre la fiche
      debugPrint("Mise à jour Play indisponible : $e");
    }
    await ouvrirFiche(storeUrl);
  }

  static Future<void> ouvrirFiche(String storeUrl) async {
    final market = Uri.parse('market://details?id=com.c4uslabs.pokiboo');
    if (!await launchUrl(market, mode: LaunchMode.externalApplication)) {
      await launchUrl(Uri.parse(storeUrl), mode: LaunchMode.externalApplication);
    }
  }

  static bool _flexibleEnCours = false;

  /// Mise à jour proposée : téléchargement en arrière-plan via Google Play, sans bloquer.
  static Future<void> proposerMiseAJour(InfosVersion infos) async {
    if (_flexibleEnCours) return;
    _flexibleEnCours = true;
    try {
      final etat = await InAppUpdate.checkForUpdate();
      if (etat.installStatus == InstallStatus.downloaded) {
        _proposerRedemarrage();
        return;
      }
      if (etat.updateAvailability != UpdateAvailability.updateAvailable || !etat.flexibleUpdateAllowed) {
        return;
      }
      final resultat = await InAppUpdate.startFlexibleUpdate();
      if (resultat == AppUpdateResult.success) _proposerRedemarrage();
    } catch (e) {
      // Hors Play Store : simple message avec lien vers la fiche
      debugPrint("Mise à jour flexible impossible : $e");
      messagerGlobal.currentState?.showSnackBar(SnackBar(
        duration: const Duration(seconds: 8),
        content: Text(infos.latestVersion.isNotEmpty
            ? "Pokiboo ${infos.latestVersion} est disponible."
            : "Une nouvelle version de Pokiboo est disponible."),
        action: SnackBarAction(label: "Mettre à jour", onPressed: () => ouvrirFiche(infos.storeUrl)),
      ));
    } finally {
      _flexibleEnCours = false;
    }
  }

  static void _proposerRedemarrage() {
    messagerGlobal.currentState?.showSnackBar(SnackBar(
      duration: const Duration(days: 1),
      content: const Text("Mise à jour téléchargée. Redémarrez pour l'installer."),
      action: SnackBarAction(label: "Redémarrer", onPressed: () => InAppUpdate.completeFlexibleUpdate()),
    ));
  }
}

/// Enveloppe toute l'application : bloque l'accès si la version est trop ancienne,
/// propose la mise à jour sinon. Vérifie au démarrage et au retour dans l'app (1 fois/heure).
class PorteMiseAJour extends StatefulWidget {
  final Widget child;
  const PorteMiseAJour({super.key, required this.child});

  @override
  State<PorteMiseAJour> createState() => _PorteMiseAJourState();
}

class _PorteMiseAJourState extends State<PorteMiseAJour> with WidgetsBindingObserver {
  InfosVersion? _bloquante;
  DateTime? _derniereVerif;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _verifier(depuisCache: true);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final d = _derniereVerif;
      if (_bloquante != null || d == null || DateTime.now().difference(d) > const Duration(hours: 1)) {
        _verifier();
      }
    }
  }

  Future<void> _verifier({bool depuisCache = false}) async {
    if (kDebugMode) return; // pas de contrôle pendant le développement
    final build = await UpdateService.buildCourant();

    // 1. Cache immédiat : bloque tout de suite (même hors ligne) si on sait déjà la version périmée
    if (depuisCache) {
      final cache = await UpdateService.infosEnCache();
      if (cache != null && build < cache.minBuild && mounted) setState(() => _bloquante = cache);
    }

    // 2. Réponse fraîche du serveur
    final infos = await UpdateService.infosServeur();
    _derniereVerif = DateTime.now();
    if (!mounted || infos == null) return;
    setState(() => _bloquante = build < infos.minBuild ? infos : null);
    if (_bloquante == null && build < infos.latestBuild) {
      UpdateService.proposerMiseAJour(infos);
    }
  }

  @override
  Widget build(BuildContext context) {
    final b = _bloquante;
    if (b == null) return widget.child;
    return _EcranMiseAJourObligatoire(infos: b);
  }
}

class _EcranMiseAJourObligatoire extends StatelessWidget {
  final InfosVersion infos;
  const _EcranMiseAJourObligatoire({required this.infos});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(AppSpace.xl),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(18),
                decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
                child: Image.asset('assets/icon/icon.png', width: 56, height: 56),
              ),
              const SizedBox(height: AppSpace.xl),
              const Text("Mise à jour nécessaire",
                  textAlign: TextAlign.center, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
              const SizedBox(height: AppSpace.md),
              Text(
                infos.message.isNotEmpty
                    ? infos.message
                    : "Cette version de Pokiboo n'est plus prise en charge. "
                        "Installez la dernière version pour continuer. Vos données sont conservées.",
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.inkSoft, height: 1.5),
              ),
              const SizedBox(height: AppSpace.xxl),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => UpdateService.lancerMiseAJourObligatoire(infos.storeUrl),
                  icon: const Icon(Icons.system_update_rounded),
                  label: Text(infos.latestVersion.isNotEmpty
                      ? "Installer la version ${infos.latestVersion}"
                      : "Mettre à jour"),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
