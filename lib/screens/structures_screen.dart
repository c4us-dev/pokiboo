import 'package:pokiboo/services/droits.dart';
import 'package:pokiboo/providers/cart_provider.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/services/sync_service.dart';
import 'package:pokiboo/widgets/product_image_widget.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/database/database_helper.dart';
import '../services/network_checker.dart';
import '../utils/constants.dart';
import '../utils/abonnement.dart';
import 'categories_screen.dart';
import 'mon_espace_screen.dart';
import 'subscription_screen.dart';
import 'home_screen.dart';

class StructuresScreen extends StatefulWidget {
  const StructuresScreen({super.key});

  @override
  State<StructuresScreen> createState() => _StructuresScreenState();
}

class _StructuresScreenState extends State<StructuresScreen> {
  final SyncService _syncService = SyncService();
  final DatabaseHelper _dbHelper = DatabaseHelper();

  List<dynamic> allStructures = [];
  bool isLoading = true;
  bool isRefreshing = false;
  String? userProfile;

  @override
  void initState() {
    super.initState();
    _initData();
  }

  Future<void> _initData() async {
    final prefs = await SharedPreferences.getInstance();
    if (mounted) {
      setState(() => userProfile = prefs.getString('userProfile'));
    }
    await fetchStructures();
  }


  bool _admin = Droits.peutUn(Droits.administration);

  Future<void> fetchStructures() async {
    if (!mounted) return;
    setState(() => isRefreshing = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final String? userId = prefs.getString('userId');
      debugPrint("🔑 SharedPreferences userId : '$userId'");

      if (userId == null) {
        debugPrint("❌ ABANDON : userId est NULL dans SharedPreferences");
        if (mounted) setState(() { isLoading = false; isRefreshing = false; });
        return;
      }
/*
      if (await NetworkChecker.isBackendAccessible()) {
        try {
          await _syncService.fullSynchronization(userId);
        } catch (e) {
          debugPrint("⚠️ Erreur synchro : $e");
        }
      } */

      final rawData = List<Map<String, dynamic>>.from(await _dbHelper.getLocalStructuresByUser(userId))
        // ordre stable (alphabétique) : la liste ne « saute » plus entre deux ouvertures
        ..sort((x, y) => '${x['nomStructure'] ?? ''}'.toLowerCase().compareTo('${y['nomStructure'] ?? ''}'.toLowerCase()));

      final admin = await Droits.administreUnBusiness();
      if (mounted) {
        setState(() {
          _admin = admin;
          allStructures = rawData; // Désactivation temporaire du filter isActive
          isLoading = false;
          isRefreshing = false;
        });
      }
    } catch (e) {
      debugPrint("❌ Erreur critique fetchStructures : $e");
      if (mounted) setState(() { isLoading = false; isRefreshing = false; });
    }
  }

  Future<void> _saveAndNavigate(dynamic structure) async {
    if (structure is Map && Abonnement.expire(structure)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text(Abonnement.messageExpire),
        backgroundColor: AppColors.danger,
        duration: Duration(seconds: 5),
      ));
      return;
    }
    final prefs = await SharedPreferences.getInstance();
    final idStr = (structure['idStructure'] ?? structure['id']).toString();

    await prefs.setString('selected_structure_id', idStr);
    await prefs.setString('selected_structure_name', structure['nomStructure'] ?? 'Inconnu');
    await prefs.setString('codeStructure', structure['codeStructure'] ?? '');
    await Droits.pourBusiness(structure);

    if (mounted) {
      Provider.of<CartProvider>(context, listen: false).setStructure(idStr);

      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (context) => CategoriesScreen(
            structureId: idStr,
            structureName: structure['nomStructure'] ?? 'Inconnu',
          ),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    // Admin : elle gère au moins un de ses business (le profil peut changer d'un business à l'autre)
    final bool canAccessAdmin = _admin;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text("Mes business"),
        actions: [
          IconButton(
            tooltip: "Accueil",
            icon: const Icon(Icons.home_outlined),
            onPressed: () => Navigator.pushAndRemoveUntil(context, MaterialPageRoute(builder: (_) => const HomeScreen()), (r) => false),
          ),
        ],
      ),
      body: SafeArea(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 350),
          switchInCurve: Curves.easeOut,
          switchOutCurve: Curves.easeIn,
          child: _buildCurrentState(),
        ),
      ),
      floatingActionButton: !canAccessAdmin
          // Tout compte peut créer son business (une vendeuse d'un autre business aussi)
          ? FloatingActionButton.extended(
              onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const SubscriptionScreen()))
                  .then((_) => fetchStructures()),
              label: const Text("Créer mon business", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              icon: const Icon(Icons.add, color: Colors.white),
              backgroundColor: AppColors.primary,
            )
          : FloatingActionButton.extended(
        // Au retour : un business désactivé, réactivé ou créé dans l'espace admin est pris en compte
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const MonEspaceScreen()))
            .then((_) => fetchStructures()),
        label: const Text("Admin", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, letterSpacing: 0.5)),
        icon: const Icon(Icons.admin_panel_settings_rounded, color: Colors.white),
        backgroundColor: AppColors.primary,
        elevation: 4,
      ),
    );
  }

  Widget _buildCurrentState() {
    if (isLoading) {
      return const Center(
        key: ValueKey('loading_structures'),
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (allStructures.isEmpty) {
      return _buildEmptyState();
    }

    return Column(
      key: const ValueKey('content_structures'),
      children: [
        _buildHeader(),
        Expanded(
          child: RefreshIndicator(
            onRefresh: fetchStructures,
            color: AppColors.primary,
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 24),
              itemCount: allStructures.length,
              separatorBuilder: (_, __) => const SizedBox(height: 16),
              itemBuilder: (context, index) => _buildStructureCard(allStructures[index]),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.all(20.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          const Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text("Choisissez un business", style: TextStyle(color: AppColors.muted, fontSize: 14)),
              SizedBox(height: 4),
              Text("Où vendez-vous aujourd'hui ?", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: AppColors.ink, letterSpacing: -0.4)),
            ],
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.1),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.business_center_rounded, color: AppColors.primary, size: 26),
          )
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      key: const ValueKey('empty_structures'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AppColors.background, shape: BoxShape.circle),
              child: Icon(Icons.cloud_off_rounded, size: 64, color: AppColors.subtle),
            ),
            const SizedBox(height: 24),
            const Text("Aucun espace trouvé", style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink)),
            const SizedBox(height: 8),
            const Text("Vérifiez que vous avez déjà effectué une synchronisation en ligne au moins une fois.", textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 14, height: 1.4)),
            const SizedBox(height: 24),
            TextButton.icon(
              onPressed: isRefreshing ? null : fetchStructures,
              icon: isRefreshing
                  ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(color: AppColors.primary, strokeWidth: 2))
                  : const Icon(Icons.refresh_rounded, color: AppColors.primary),
              label: Text(isRefreshing ? "Chargement..." : "Réessayer", style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStructureCard(dynamic s) {
    final String localPath = s['photoPath'] ?? '';
    String photoUrl = s['structPhotoUrl'] ?? '';
    if (photoUrl.contains('localhost')) photoUrl = photoUrl.replaceAll('http://localhost:8080', baseUrl);

    return Container(
      decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: AppColors.border),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: () => _saveAndNavigate(s),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Photo seulement si le business en a une : sinon la carte reste compacte
                if (localPath.isNotEmpty || photoUrl.isNotEmpty)
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: ProductImageWidget(
                      localPath: localPath,
                      networkUrl: photoUrl,
                      borderRadius: null,
                    ),
                  ),
                Padding(
                  padding: const EdgeInsets.all(18),
                  child: Row(
                    children: [
                      if (localPath.isEmpty && photoUrl.isEmpty) ...[
                        _initialesBusiness(s['nomStructure']?.toString() ?? '?'),
                        const SizedBox(width: 14),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(s['nomStructure'] ?? 'Structure', style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 17, color: AppColors.ink, letterSpacing: 0.2)),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Icon(Icons.location_on_rounded, size: 14, color: AppColors.subtle),
                                const SizedBox(width: 4),
                                Text(s['villeStructure'] ?? 'Ville non précisée', style: const TextStyle(color: AppColors.muted, fontSize: 13)),
                              ],
                            ),
                          ],
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(color: AppColors.primary.withOpacity(0.08), shape: BoxShape.circle),
                        child: const Icon(Icons.arrow_forward_ios_rounded, size: 14, color: AppColors.primary),
                      )
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _initialesBusiness(String nom) {
    final mots = nom.trim().split(RegExp(r'\s+')).where((m) => m.isNotEmpty).toList();
    final texte = mots.isEmpty ? '?' : (mots.first[0] + (mots.length > 1 ? mots[1][0] : '')).toUpperCase();
    return Container(
      width: 48,
      height: 48,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: AppColors.primarySoft, borderRadius: BorderRadius.circular(14)),
      child: Text(texte, style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.w800, fontSize: 17)),
    );
  }
}
