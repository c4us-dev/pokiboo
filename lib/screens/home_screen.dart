import 'package:pokiboo/services/session_jeton.dart';
import 'package:pokiboo/services/droits.dart';
import 'package:pokiboo/services/database/database_helper.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:pokiboo/widgets/signature_c4us.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../services/network_checker.dart';
import 'structures_screen.dart';
import 'mon_profil_screen.dart';
import '../services/fidelite_service.dart';
import '../utils/format.dart';
import '../widgets/entete_profil.dart';
import '../services/photo_profil.dart';
import 'login_screen.dart';
import '../services/sync_service.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  String? _userName;
  String? _userProfile;
  String? _codeStructure;
  String? _idStructure;
  String? _userId;

  String _lastSyncDateLabel = "Jamais";

  int _pendingSyncCount = 0;
  int _failedSyncCount = 0;
  bool _isInitialSyncing = true;
  bool _syncEnCours = false; // synchro manuelle en arrière-plan (non bloquante)

  final DatabaseHelper _dbHelper = DatabaseHelper();
  final SyncService _syncService = SyncService();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _handleStartup();
    _chargerMonMois();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshPendingCount();
      _rafraichirDroits();
      _chargerMonMois();
    }
  }

  /// Affichage de la modale bloquante de synchronisation
  void _showSyncProgressDialog({required String title, required String message}) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => PopScope(
        canPop: false, // Bloque le retour arrière physique sur Android
        child: Dialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 28, horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(color: AppColors.primary),
                const SizedBox(height: 20),
                Text(
                  title,
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                ),
                const SizedBox(height: 8),
                Text(
                  message,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.muted, fontSize: 13),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Le super-admin a pu changer les droits du profil : relus à l'ouverture et au retour dans l'app.
  Future<void> _rafraichirDroits() async {
    if (await Droits.rafraichir() && mounted) setState(() {});
  }

  Future<void> _handleStartup() async {
    _rafraichirDroits();
    SessionJeton.renouvelerSiNecessaire();
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? savedUserId = prefs.getString('userId');

      if (savedUserId != null && savedUserId.isNotEmpty) {
        // 1. Charger d'abord les données locales
        await _loadUserProfile();

        if (mounted) setState(() => _isInitialSyncing = false);

        // 2. Vérification première connexion & réseau
        if (await NetworkChecker.isBackendAccessible()) {
          // Marqueur propre à chaque utilisateur : un autre compte connecté
          // sur le même téléphone doit aussi avoir sa synchronisation initiale.
          final String cleInitialisation = 'first_login_completed_$savedUserId';
          final bool isFirstLoginDone = await _dbHelper.getSettingBool(
              cleInitialisation, defaultValue: false);

          if (!isFirstLoginDone) {
            debugPrint("🚀 Première connexion détectée, ouverture du popup de synchro...");

            // Attendre la fin du premier frame pour afficher le dialog en toute sécurité
            WidgetsBinding.instance.addPostFrameCallback((_) async {
              if (!mounted) return;

              _showSyncProgressDialog(
                title: "Initialisation en cours...",
                message: "Téléchargement initial des données de votre compte. Veuillez patienter.",
              );

              try {
                await _syncService.fullSynchronization(savedUserId);
                await _dbHelper.setSettingBool(cleInitialisation, true);
                await _loadUserProfile();
                await _loadLastSyncDate();
                await _refreshPendingCount();

                if (mounted) {
                  Navigator.pop(context); // Fermeture du dialog
                  _showSnackBar("Initialisation réussie ✅", AppColors.success);
                }
              } catch (e) {
                if (mounted) {
                  Navigator.pop(context); // Fermeture du dialog en cas d'erreur
                  _showSnackBar("Erreur lors de l'initialisation : $e", AppColors.danger);
                }
              }
            });
          } else {
            debugPrint("Initialisation déjà effectuée précédemment.");
            await _loadLastSyncDate();
            await _refreshPendingCount();
          }
        }
      } else {
        if (mounted) setState(() => _isInitialSyncing = false);
      }
    } catch (e) {
      debugPrint("❌ Erreur démarrage : $e");
      if (mounted) setState(() => _isInitialSyncing = false);
    }
  }

  Future<void> _loadLastSyncDate() async {
    final prefs = await SharedPreferences.getInstance();
    final String? lastSync = prefs.getString('last_sync_date');
    if (lastSync != null) {
      DateTime dt = DateTime.parse(lastSync);
      setState(() {
        _lastSyncDateLabel =
        "${dt.day}/${dt.month} à ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}";
      });
    }
  }

  Future<void> _loadUserProfile() async {
    final prefs = await SharedPreferences.getInstance();
    final String? userId = prefs.getString('userId');

    if (userId != null) {
      final userMap = await _dbHelper.getActiveUserLocal(userId);

      if (userMap != null) {
        setState(() {
          _userId = userId;
          _userName = userMap['userName'];
          _userProfile = userMap['userProfile'];
          _codeStructure = userMap['codeStructure'];
          _idStructure = userMap['idStructure']?.toString() ??
              userMap['structureId']?.toString();

          final String? lastSync = userMap['updatedAt'];
          if (lastSync != null) {
            DateTime dt = DateTime.parse(lastSync);
            _lastSyncDateLabel =
            "${dt.day}/${dt.month} à ${dt.hour}:${dt.minute.toString().padLeft(2, '0')}";
          }
        });
      }
    }
  }

  Future<void> _refreshPendingCount() async {
    try {
      final counts = await _dbHelper.syncQueueCounts();
      if (mounted) {
        setState(() {
          _pendingSyncCount = counts['PENDING'] ?? 0;
          _failedSyncCount = counts['FAILED'] ?? 0;
        });
      }
    } catch (e) {
      debugPrint("Erreur sync_queue : $e");
    }
  }

  /// Synchronisation manuelle via le bouton Dashboard
  Future<void> _handleManualSync() async {
    if (_syncEnCours) return;
    setState(() => _syncEnCours = true);
    try {
      final online = await NetworkChecker.isBackendAccessible(forcer: true);
      if (!online) {
        _showSnackBar("Aucune connexion au serveur ❌", AppColors.danger);
        return;
      }
      // Pas de fenêtre bloquante : l'utilisateur peut continuer à travailler pendant la synchro
      await _syncService.fullSynchronization(_userId ?? "");
      await Future.wait([_refreshPendingCount(), _loadUserProfile(), _loadLastSyncDate()]);

      if (!mounted) return;
      if (_pendingSyncCount > 0) {
        _showSnackBar("$_pendingSyncCount action(s) toujours en attente : réessayez plus tard ⏳", AppColors.primary);
      } else if (_failedSyncCount > 0) {
        _showSnackBar("$_failedSyncCount action(s) refusée(s) par le serveur ⚠️", AppColors.danger);
      } else {
        _showSnackBar("Synchronisation réussie ✅", AppColors.success);
      }
    } catch (e) {
      _showSnackBar("Échec de la synchronisation : $e", AppColors.danger);
    } finally {
      if (mounted) setState(() => _syncEnCours = false);
    }
  }

  /// Modification du mot de passe / Code PIN avec vérification ancien PIN, maj en ligne, sync et déconnexion
  /// Modification du mot de passe / Code PIN avec validation API, sync et déconnexion
  void _showChangePasswordDialog() {
    final formKey = GlobalKey<FormState>();
    final oldPassController = TextEditingController();
    final newPassController = TextEditingController();
    final confirmPassController = TextEditingController();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) {
        bool isLoading = false;

        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              title: const Text("Sécurité PIN"),
              content: Form(
                key: formKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: oldPassController,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: const InputDecoration(labelText: "Ancien code PIN"),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return "Veuillez entrer l'ancien code";
                          }
                          if (value.length < 4) {
                            return "Le code doit contenir 4 chiffres";
                          }
                          return null;
                        },
                      ),
                      TextFormField(
                        controller: newPassController,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: const InputDecoration(labelText: "Nouveau code PIN"),
                        validator: (value) {
                          if (value == null || value.isEmpty) {
                            return "Veuillez entrer le nouveau code";
                          }
                          if (value.length < 4) {
                            return "Le code doit contenir 4 chiffres";
                          }
                          if (value == oldPassController.text) {
                            return "Le nouveau code doit être différent";
                          }
                          return null;
                        },
                      ),
                      TextFormField(
                        controller: confirmPassController,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        decoration: const InputDecoration(labelText: "Confirmer le code"),
                        validator: (value) {
                          if (value != newPassController.text) {
                            return "Les codes ne correspondent pas";
                          }
                          return null;
                        },
                      ),
                      if (isLoading)
                        const Padding(
                          padding: EdgeInsets.only(top: 15),
                          child: CircularProgressIndicator(color: AppColors.primary),
                        ),
                    ],
                  ),
                ),
              ),
              actions: isLoading
                  ? []
                  : [
                TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: const Text("Annuler"),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (!formKey.currentState!.validate()) return;

                    setDialogState(() => isLoading = true);

                    try {
                      // 1. Vérification de la connectivité réseau
                      bool isOnline = await NetworkChecker.isBackendAccessible();
                      if (!isOnline) {
                        setDialogState(() => isLoading = false);
                        _showSnackBar(
                          "Connexion Internet requise pour changer le PIN",
                          AppColors.danger,
                        );
                        return;
                      }

                      // 2. Mise à jour distante via l'API
                      // Le serveur vérifie l'ancien mot de passe avec BCryptPasswordEncoder
                      bool onlineUpdated = await _syncService.updatePasswordOnline(
                        userId: _userId!,
                        oldPassword: oldPassController.text,
                        newPassword: newPassController.text,
                      );

                      if (!onlineUpdated) {
                        setDialogState(() => isLoading = false);
                        _showSnackBar(
                          "Échec de la mise à jour sur le serveur ❌",
                          AppColors.danger,
                        );
                        return;
                      }

                      // 3. Mise à jour de la base de données locale SQLite
                      await _dbHelper.updateCustomerCodePinOffline(
                        _userId!,
                        newPassController.text,
                      );

                      // 4. Synchronisation complète des données (Full Sync)
                      await _syncService.fullSynchronization(_userId!);

                      if (mounted) {
                        Navigator.pop(context); // Fermer la modale
                        _showSnackBar(
                          "PIN mis à jour avec succès. Veuillez vous re-connecter ✅",
                          AppColors.success,
                        );

                        // 5. Déconnexion automatique et retour à l'écran de login
                        await _logout();
                      }
                    } catch (e) {
                      setDialogState(() => isLoading = false);

                      // Gestion propre de l'erreur d'ancien mot de passe incorrect retournée par l'API
                      String errorMessage = "L'ancien code PIN est incorrect ❌";
                      if (!e.toString().contains("HTTP_")) {
                        errorMessage = "Erreur : $e";
                      }

                      _showSnackBar(errorMessage, AppColors.danger);
                    }
                  },
                  child: const Text("ENREGISTRER"),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showSnackBar(String message, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  Future<void> _logout() async {
    // Ferme la session (sinon l'application rouvrirait directement l'accueil).
    // La base locale est gardée : ventes non envoyées et connexion hors ligne.
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('userId');
    await SessionJeton.oublier();
    if (mounted) {
      Navigator.pushAndRemoveUntil(
          context,
          MaterialPageRoute(builder: (_) => const LoginScreen()),
              (route) => false);
    }
  }

  /// Bandeau affiché quand des actions faites hors ligne ont été refusées par le serveur.
  Widget _buildBandeauEchecs() {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.dangerSoft,
        borderRadius: BorderRadius.circular(AppSpace.radius),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.sync_problem_rounded, color: AppColors.danger),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            "$_failedSyncCount action(s) n'ont pas pu être envoyées au serveur.",
            style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600),
          ),
        ),
        TextButton(onPressed: _afficherEchecs, child: const Text("Détails")),
        TextButton(
          onPressed: () async {
            await _dbHelper.retryFailedSyncTasks();
            await _handleManualSync();
          },
          child: const Text("Réessayer"),
        ),
      ]),
    );
  }

  Future<void> _afficherEchecs() async {
    final db = await _dbHelper.database;
    final taches = await db.query('sync_queue', where: "status = 'FAILED'", orderBy: 'id ASC');
    if (!mounted) return;
    const libelles = {
      'commands': 'Vente', 'customers': 'Client', 'products': 'Stock', 'structures': 'Business',
    };
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text("Actions non envoyées"),
        content: SizedBox(
          width: double.maxFinite,
          child: ListView(
            shrinkWrap: true,
            children: taches.map((t) => ListTile(
              dense: true,
              title: Text("${libelles[t['tableName']] ?? t['tableName']} · ${t['action']}"),
              subtitle: Text("${t['lastError'] ?? 'Erreur inconnue'}"),
            )).toList(),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text("Fermer"))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isInitialSyncing) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }

    return Scaffold(
      drawer: _buildMenu(),
      onDrawerChanged: (ouvert) {
        if (ouvert) _chargerMonMois();
      },
      appBar: AppBar(
        leading: Builder(
          builder: (ctx) => IconButton(
            tooltip: 'Menu',
            icon: const Icon(Icons.menu_rounded),
            onPressed: () => Scaffold.of(ctx).openDrawer(),
          ),
        ),
        titleSpacing: 4,
        title: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 20),
          ),
          const SizedBox(width: 10),
          const Text("Pokiboo"),
        ]),
        actions: [
          IconButton(
            tooltip: "Se déconnecter",
            icon: const Icon(Icons.logout_rounded),
            onPressed: _logout,
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: SafeArea(
        child: RefreshIndicator(
          onRefresh: _handleManualSync,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              _buildHeader(),
              if (_failedSyncCount > 0) ...[const SizedBox(height: 16), _buildBandeauEchecs()],
              const SizedBox(height: 28),
              const Text("Raccourcis",
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.muted, letterSpacing: 0.4)),
              const SizedBox(height: 12),
              _buildMenuGrid(),
              const SizedBox(height: 32),
              const SignatureC4us(hauteurLogo: 18),
              const SizedBox(height: 16),
            ],
          ),
        ),
      ),
    );
  }

  Map<String, dynamic>? _monMois;
  String? _photo;

  /// « Mon profil » : la photo a pu y changer, on la relit au retour.
  Future<void> _ouvrirProfil() async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => const MonProfilScreen()));
    final p = await PhotoProfil.actuelle();
    if (mounted) setState(() => _photo = p);
    _chargerMonMois();
  }

  /// Résumé du mois de l'utilisateur (ventes, ristourne, salaire), relu à chaque ouverture du menu.
  Future<void> _chargerMonMois() async {
    final prefs = await SharedPreferences.getInstance();
    final id = prefs.getString('userId');
    if (id == null) return;
    final photo = await PhotoProfil.actuelle();
    if (mounted) setState(() => _photo = photo);
    final m = await FideliteService().monMois(id);
    if (m == null) return;
    // Photo changée depuis un autre appareil (ou le web) : reprise ici
    if (m.containsKey('userPhoto')) await PhotoProfil.enregistrer(m['userPhoto']?.toString());
    final p = await PhotoProfil.actuelle();
    if (mounted) setState(() {
      _monMois = m;
      _photo = p;
    });
  }

  /// Menu latéral : profil de l'utilisateur, son mois, et les raccourcis de l'app.
  Widget _buildMenu() {
    final m = _monMois;
    void fermerPuis(VoidCallback action) {
      Navigator.pop(context);
      action();
    }

    return Drawer(
      backgroundColor: AppColors.surface,
      child: ListView(padding: EdgeInsets.zero, children: [
        EnteteProfil(
          nom: _userName ?? '',
          profil: _userProfile ?? '',
          photoUrl: _photo,
          hautHaut: MediaQuery.of(context).padding.top + 24,
          onPhoto: () => fermerPuis(_ouvrirProfil),
        ),
        const SizedBox(height: 8),
        LigneProfil(
          icone: Icons.person_outline_rounded,
          libelle: 'Mon profil',
          onTap: () => fermerPuis(_ouvrirProfil),
        ),
        const Divider(indent: 20, endIndent: 20),
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 12, 20, 4),
          child: Text('Mon mois', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink)),
        ),
        LigneProfil(
          icone: Icons.savings_outlined,
          libelle: 'Ma ristourne',
          valeur: m == null ? '—' : fcfa(m['ristourne']),
          pastille: m == null ? null : AppColors.successSoft,
          couleurPastille: AppColors.success,
          onTap: () => fermerPuis(_ouvrirProfil),
        ),
        LigneProfil(
          icone: Icons.account_balance_wallet_outlined,
          libelle: 'Salaire de base',
          valeur: m == null ? '—' : (m['salaireBase'] is num ? fcfa(m['salaireBase']) : 'Non renseigné'),
        ),
        LigneProfil(
          icone: Icons.payments_rounded,
          libelle: 'À recevoir',
          valeur: m == null ? '—' : fcfa(m['totalAVerser']),
          pastille: m == null ? null : AppColors.primarySoft,
          couleurPastille: AppColors.primaryDark,
        ),
        const Divider(indent: 20, endIndent: 20),
        LigneProfil(icone: Icons.logout_rounded, libelle: 'Se déconnecter', couleur: AppColors.danger, onTap: () => fermerPuis(_logout)),
        const SizedBox(height: 24),
      ]),
    );
  }


  /// Carte d'accueil : identité de l'utilisateur et état de la synchronisation.
  Widget _buildHeader() {
    final enAttente = _pendingSyncCount > 0;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [AppColors.ink, Color(0xFF1E293B)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(AppSpace.radiusLg),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          GestureDetector(
            onTap: _ouvrirProfil,
            child: AvatarUtilisateur(nom: _userName ?? '', photoUrl: _photo, taille: 48),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Text("Bonjour 👋", style: TextStyle(color: Color(0xFF94A3B8), fontSize: 13)),
              const SizedBox(height: 2),
              Text(_userName ?? 'Utilisateur',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 18)),
            ]),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Text((_userProfile ?? 'Profil').toUpperCase(),
                style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.5)),
          ),
        ]),
        const SizedBox(height: 18),
        Container(
          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.06),
            borderRadius: BorderRadius.circular(AppSpace.radius),
          ),
          child: Row(children: [
            Icon(enAttente ? Icons.cloud_upload_outlined : Icons.cloud_done_outlined,
                color: enAttente ? const Color(0xFFFBBF24) : const Color(0xFF4ADE80), size: 22),
            const SizedBox(width: 10),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(_syncEnCours
                        ? "Synchronisation…"
                        : enAttente ? "$_pendingSyncCount action(s) à envoyer" : "Données à jour",
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600, fontSize: 14)),
                Text("Dernière synchro : $_lastSyncDateLabel",
                    style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12)),
              ]),
            ),
            TextButton.icon(
              onPressed: _syncEnCours ? null : _handleManualSync,
              style: TextButton.styleFrom(
                  foregroundColor: Colors.white, disabledForegroundColor: const Color(0xFF94A3B8)),
              icon: _syncEnCours
                  ? const SizedBox(
                      width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.sync_rounded, size: 18),
              label: Text(_syncEnCours ? "En cours" : "Synchroniser"),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _buildMenuGrid() {
    final tuiles = [
      _buildCarteBusiness(),
      _buildMenuCard(
        "Synchroniser",
        _syncEnCours
            ? "En cours…"
            : _pendingSyncCount > 0 ? "$_pendingSyncCount en attente" : "Tout est à jour",
        Icons.sync_rounded,
        AppColors.info,
        AppColors.infoSoft,
        _handleManualSync,
      ),
      _buildMenuCard(
        "Code PIN",
        "Changer mon code",
        Icons.lock_outline_rounded,
        AppColors.violet,
        AppColors.violetSoft,
        _showChangePasswordDialog,
      ),
    ];
    return Column(children: [
      tuiles.first,
      const SizedBox(height: 12),
      Row(children: [
        Expanded(child: tuiles[1]),
        const SizedBox(width: 12),
        Expanded(child: tuiles[2]),
      ]),
    ]);
  }

  /// « Mes business » : l'entrée la plus utilisée, en grand, sur un orange clair.
  Widget _buildCarteBusiness() {
    return Material(
      color: const Color(0xFFFFE3CF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpace.radiusLg),
        side: const BorderSide(color: Color(0xFFFBC9A5)),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const StructuresScreen()))
            .then((_) => _refreshPendingCount()),
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: 132),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
            child: Row(children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(16)),
                child: const Icon(Icons.storefront_rounded, color: Colors.white, size: 36),
              ),
              const SizedBox(width: 16),
              const Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text("Mes business",
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 22, color: AppColors.ink)),
                  SizedBox(height: 4),
                  Text("Ventes, stock et commandes",
                      style: TextStyle(color: Color(0xFF9A3F08), fontSize: 14, fontWeight: FontWeight.w500)),
                ]),
              ),
              Container(
                width: 40,
                height: 40,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: const Icon(Icons.arrow_forward_rounded, color: AppColors.primary, size: 22),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  Widget _buildMenuCard(String title, String subtitle, IconData icon, Color color, Color fond, VoidCallback onTap) {
    final icone = Container(
      width: 44,
      height: 44,
      decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(12)),
      child: Icon(icon, color: color, size: 24),
    );
    final textes = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16, color: AppColors.ink)),
      const SizedBox(height: 2),
      Text(subtitle,
          maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: AppColors.muted, fontSize: 13)),
    ]);
    return Material(
      color: AppColors.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppSpace.radiusLg),
        side: const BorderSide(color: AppColors.border),
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            icone,
            const SizedBox(height: 14),
            textes,
          ]),
        ),
      ),
    );
  }
}
