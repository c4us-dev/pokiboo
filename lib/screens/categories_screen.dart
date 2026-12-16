import 'package:pokiboo/services/droits.dart';
import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';
import 'package:pokiboo/screens/home_screen.dart';
import 'package:pokiboo/screens/notifications_screen.dart';
import 'package:pokiboo/screens/scanner_screen.dart';
import 'package:pokiboo/services/network_checker.dart';
import 'package:flutter/material.dart';
import '../services/sync_service.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/category_service.dart';
import '../services/product_service.dart';
import '../services/command_service.dart';
import '../services/database/database_helper.dart';
import '../providers/cart_provider.dart';
import '../utils/constants.dart';
import 'cart_screen.dart';
import 'orders_screen.dart';
import 'package:collection/collection.dart';
import '../widgets/product_image_widget.dart';

class CategoriesScreen extends StatefulWidget {
  final String structureId;
  final String structureName;

  const CategoriesScreen({
    super.key,
    required this.structureId,
    required this.structureName,
  });

  @override
  State<CategoriesScreen> createState() => _CategoriesScreenState();
}

class _CategoriesScreenState extends State<CategoriesScreen> with WidgetsBindingObserver {
  int _alertCount = 0;

  final CategoryService _categoryService = CategoryService();
  final ProductService _productService = ProductService();
  final CommandService _commandService = CommandService();
  final DatabaseHelper _dbHelper = DatabaseHelper();
  final TextEditingController _searchController = TextEditingController();

  List<dynamic> categories = [];
  List<dynamic> allProducts = [];
  List<dynamic> filteredProducts = [];
  List<dynamic> allOrders = [];

  String selectedCategoryId = "TOUS";
  bool isLoading = true;
  bool isOfflineMode = false;
  String? userProfile;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _loadData();
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _searchController.dispose();
    super.dispose();
  }

  /// 🔄 Rafraîchit les commandes dès que l'application repasse au premier plan
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _refreshOrdersOnly();
    }
  }

  /// 🔢 Calcul dynamique du nombre de commandes avec le statut PENDING
  int get _pendingOrdersCount {
    return allOrders.where((order) {
      String status = (order['status'] ?? 'PENDING').toString().toUpperCase();
      return status == 'PENDING';
    }).length;
  }

  Future<void> _loadData() async {
    final prefs = await SharedPreferences.getInstance();
    userProfile = prefs.getString('userProfile');

    // 1. CHARGEMENT IMMÉDIAT DE LA BASE LOCALE (SQLite)
    await _loadFromLocalDatabase();

    // 2. SYNCHRONISATION ARRIÈRE-PLAN
    await _syncWithBackendIfOnline();
  }

  /// Chargement des données locales
  Future<void> _loadFromLocalDatabase() async {
    try {
      // Les quatre lectures en parallèle plutôt qu'à la suite
      final r = await Future.wait<List<dynamic>>([
        _dbHelper.getCategoriesByStructureLocal(widget.structureId),
        _dbHelper.getProductsByStructureLocal(widget.structureId),
        _dbHelper.getProductsInAlert(widget.structureId),
        _dbHelper.getLocalCommands(widget.structureId),
      ]);
      final localCats = r[0], localProds = r[1], localAlerts = r[2], localOrders = r[3];

      if (mounted) {
        setState(() {
          categories = localCats;
          allProducts = localProds;
          _applyFilters();
          _alertCount = localAlerts.length;
          allOrders = localOrders;
          isLoading = false;
        });
      }
    } catch (e) {
      debugPrint("⚠️ Erreur lors de la lecture SQLite locale : $e");
      if (mounted) {
        setState(() {
          isLoading = false;
        });
      }
    }
  }

  /// Synchronisation silencieuse avec le backend si le réseau est dispo
  Future<void> _syncWithBackendIfOnline() async {
    bool hasConnection = await NetworkChecker.isBackendAccessible();

    if (!mounted) return;

    setState(() {
      isOfflineMode = !hasConnection;
    });

    if (hasConnection) {
      try {
        // Téléchargement parallèle et partiel (seulement ce qui a changé), voir SyncService
        await SyncService().refreshLocalDataForStructure(widget.structureId);

        // Rechargement des données fraîches depuis SQLite après synchro
        await _loadFromLocalDatabase();
      } catch (e) {
        debugPrint("⚠️ Synchronisation échouée, passage en mode hors-ligne : $e");
        if (mounted) {
          setState(() {
            isOfflineMode = true;
          });
        }
      }
    }
  }

  Future<void> _refreshOrdersOnly() async {
    final localOrders = await _dbHelper.getLocalCommands(widget.structureId);
    if (mounted) {
      setState(() {
        allOrders = localOrders;
      });
    }
  }

  void _onSearchChanged() {
    setState(() {
      _applyFilters();
    });
  }

  void _applyFilters() {
    final query = _searchController.text.toLowerCase().trim();
    filteredProducts = allProducts.where((p) {
      final matchesQuery = p['productName'].toString().toLowerCase().contains(query);
      final matchesCategory = (selectedCategoryId == "TOUS") ||
          (p['categoryId']?.toString() == selectedCategoryId);
      return matchesQuery && matchesCategory;
    }).toList();
  }

  Future<void> _scanAndFindProduct() async {
    final String? codeScanne = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const ScannerScreen()),
    );

    if (codeScanne != null && codeScanne.isNotEmpty) {
      final String cleanCode = codeScanne.toLowerCase().trim();
      final product = allProducts.firstWhereOrNull(
              (p) => p['productQrCode']?.toString().toLowerCase().trim() == cleanCode);

      if (product != null) {
        final String imageUrl = product['photo'] ?? product['productPhotoUrl'] ?? '';
        Provider.of<CartProvider>(context, listen: false).addItem(
          product['id'].toString(),
          product['productName'],
          (product['productPrice'] as num).toDouble(),
          imageUrl,
          1,
          photoPath: product['photoPath']?.toString(),
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Ajouté : ${product['productName']}"),
              backgroundColor: AppColors.success,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Aucun produit trouvé."),
              backgroundColor: AppColors.danger,
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    }
  }

  Widget _buildActionButton(IconData icon, String tooltip, VoidCallback onPressed) {
    return IconButton(
      tooltip: tooltip,
      icon: Icon(icon, size: 24),
      color: AppColors.ink,
      onPressed: onPressed,
    );
  }

  void _allerAccueil() {
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const HomeScreen()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    bool isTrulyEmpty = !isLoading && categories.isEmpty && allProducts.isEmpty;

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_rounded),
          tooltip: "Retour",
          onPressed: () => Navigator.of(context).pop(),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.structureName.isNotEmpty ? widget.structureName : "Catalogue",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            const Text("Caisse",
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500, color: AppColors.muted)),
          ],
        ),
        actions: isTrulyEmpty
            ? [
                IconButton(
                  tooltip: "Accueil",
                  icon: const Icon(Icons.home_outlined),
                  onPressed: _allerAccueil,
                ),
              ]
            : [
                if (Droits.vendre)
                  _buildActionButton(Icons.qr_code_scanner_rounded, "Scanner un produit", _scanAndFindProduct),
                if (Droits.peut(Droits.stockVoir))
                Badge(
                  isLabelVisible: _alertCount > 0,
                  offset: const Offset(-4, 4),
                  label: Text("$_alertCount",
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                  backgroundColor: AppColors.danger,
                  child: _buildActionButton(Icons.notifications_none_rounded, "Alertes de stock", () {
                    Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => NotificationsScreen(structureId: widget.structureId)),
                    );
                  }),
                ),
                // Ventes : tout l'historique, ou ses propres commandes pour un vendeur à crédit
                if (Droits.peutUn(const [Droits.ventesHistorique, Droits.venteCredit]))
                Badge(
                  isLabelVisible: _pendingOrdersCount > 0,
                  offset: const Offset(-4, 4),
                  label: Text("$_pendingOrdersCount",
                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
                  backgroundColor: AppColors.primary,
                  child: _buildActionButton(Icons.receipt_long_outlined, "Ventes", () async {
                    await Navigator.push(
                      context,
                      MaterialPageRoute(builder: (_) => OrdersScreen(structureName: widget.structureName)),
                    );
                    await _refreshOrdersOnly();
                  }),
                ),
                PopupMenuButton<String>(
                  tooltip: "Plus",
                  icon: const Icon(Icons.more_vert_rounded),
                  onSelected: (v) {
                    if (v == 'accueil') _allerAccueil();
                  },
                  itemBuilder: (_) => const [
                    PopupMenuItem(
                      value: 'accueil',
                      child: ListTile(
                        contentPadding: EdgeInsets.zero,
                        leading: Icon(Icons.home_outlined),
                        title: Text("Accueil"),
                      ),
                    ),
                  ],
                ),
                const SizedBox(width: 4),
              ],
      ),
      floatingActionButton: isTrulyEmpty || !Droits.vendre ? null : _buildCartBadge(),
      body: SafeArea(
        child: isLoading
            ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
            : isTrulyEmpty
            ? Center(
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
                const Text(
                  "Aucune donnée disponible",
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink),
                ),
                const SizedBox(height: 8),
                const Text(
                  "Connectez-vous à Internet au moins une fois pour télécharger le catalogue de cette structure.",
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.muted, fontSize: 14, height: 1.4),
                ),
                const SizedBox(height: 24),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                        side: BorderSide(color: AppColors.subtle),
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(Icons.arrow_back, size: 18, color: Colors.black87),
                      label: const Text("Retour", style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      ),
                      onPressed: () {
                        setState(() {
                          isLoading = true;
                        });
                        _loadData();
                      },
                      icon: const Icon(Icons.refresh_rounded, color: Colors.white, size: 18),
                      label: const Text("Réessayer", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                    ),
                  ],
                ),
              ],
            ),
          ),
        )
            : Column(
          children: [
            if (isOfflineMode) _buildOfflineBanner(),
            const SizedBox(height: 12),
            _buildSearchBar(),
            _buildCategoryList(),
            Expanded(
              child: _buildProductGrid(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOfflineBanner() {
    return Container(
      width: double.infinity,
      color: Colors.amber.shade800,
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 8),
      child: const Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(Icons.wifi_off_rounded, color: Colors.white, size: 14),
          SizedBox(width: 6),
          Text(
            "Mode Hors-Ligne (Données locales)",
            style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w500),
          ),
        ],
      ),
    );
  }

  Widget _buildSearchBar() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: TextField(
        controller: _searchController,
        decoration: InputDecoration(
          hintText: "Rechercher un produit...",
          prefixIcon: const Icon(Icons.search, color: AppColors.muted),
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(15),
            borderSide: BorderSide.none,
          ),
        ),
      ),
    );
  }

  Widget _buildCategoryList() {
    return SizedBox(
      height: 110,
      child: ListView.builder(
        key: const ValueKey("category_list_view"),
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        itemCount: categories.length + 1,
        itemBuilder: (context, index) {
          final isAll = index == 0;
          final cat = isAll ? null : categories[index - 1];
          final catId = isAll ? "TOUS" : cat['id'].toString();
          final isSelected = selectedCategoryId == catId;

          String networkUrl = "";
          if (!isAll && cat != null) {
            final photoCat = cat['photoCat'];
            if (photoCat != null && photoCat.toString() != "null" && photoCat.toString().isNotEmpty) {
              networkUrl = "$baseUrl/category/image/$photoCat";
            }
          }

          return GestureDetector(
            onTap: () {
              setState(() {
                selectedCategoryId = catId;
                _applyFilters();
              });
            },
            child: Container(
              width: 75,
              margin: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Column(
                children: [
                  Container(
                    height: 60,
                    width: 60,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: isSelected ? AppColors.primary : Colors.white,
                      border: Border.all(
                        color: isSelected ? AppColors.primary : AppColors.border,
                        width: 2,
                      ),
                    ),
                    child: Center(
                      child: isAll
                          ? Icon(Icons.apps, color: isSelected ? Colors.white : AppColors.muted)
                          : ClipOval(
                        child: ProductImageWidget(
                          key: ValueKey("cat_${cat['id']}"),
                          localPath: cat['photoPath'] ?? '',
                          networkUrl: networkUrl,
                          borderRadius: BorderRadius.circular(30),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    isAll ? "Tout" : (cat['nameCat'] ?? ''),
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
                    ),
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildProductGrid() {
    if (filteredProducts.isEmpty) {
      return const Center(
        child: Text(
          "Aucun produit trouvé",
          style: TextStyle(color: AppColors.muted, fontSize: 14),
        ),
      );
    }

    return GridView.builder(
      // marge basse : le bouton panier flottant ne cache pas la dernière ligne
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        childAspectRatio: 0.78,
        crossAxisSpacing: 12,
        mainAxisSpacing: 12,
      ),
      itemCount: filteredProducts.length,
      itemBuilder: (context, index) {
        final p = filteredProducts[index];
        final String imageUrl = p['photo'] ?? p['productPhotoUrl'] ?? '';
        return Material(
          color: AppColors.surface,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppSpace.radius),
            side: const BorderSide(color: AppColors.border),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: () => _showFullDetails(p, imageUrl),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: Container(
                    color: AppColors.surfaceAlt,
                    child: ProductImageWidget(
                      key: ValueKey("prod_${p['id']}"),
                      localPath: p['photoPath'],
                      networkUrl: imageUrl,
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              p['productName'] ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              fcfa(p['productPrice']),
                              style: const TextStyle(
                                  color: AppColors.primary, fontWeight: FontWeight.w800, fontSize: 14),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: AppColors.primarySoft,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: const Icon(Icons.add_rounded, color: AppColors.primary, size: 20),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showFullDetails(dynamic p, String imageUrl) {
    int quantity = 1;
    final String rawDescription = p['productDescription'] ?? '';

    final List<String> detailsList = rawDescription
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => SafeArea(
        child: StatefulBuilder(
          builder: (context, setModalState) {
            return Container(
              height: MediaQuery.of(context).size.height * 0.88,
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
              ),
              child: Column(
                children: [
                  ProductImageWidget(
                    key: ValueKey("detail_${p['id']}"),
                    localPath: p['photoPath'],
                    networkUrl: imageUrl,
                    height: 260,
                    width: double.infinity,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(30)),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(25),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  p['productName'] ?? '',
                                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                                ),
                              ),
                              Text(
                                fcfa(p['productPrice']),
                                style: const TextStyle(
                                  fontSize: 18,
                                  color: AppColors.primary,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.remove_circle_outline, size: 28),
                                onPressed: () =>
                                quantity > 1 ? setModalState(() => quantity--) : null,
                              ),
                              Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 20),
                                child: Text(
                                  "$quantity",
                                  style: const TextStyle(fontSize: 22, fontWeight: FontWeight.bold),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.add_circle_outline, color: AppColors.primary, size: 28),
                                onPressed: () => setModalState(() => quantity++),
                              ),
                            ],
                          ),
                          const SizedBox(height: 20),
                          ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              minimumSize: const Size(double.infinity, 55),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                              elevation: 0,
                            ),
                            // Sans le droit de vendre, la fiche reste consultable
                            onPressed: !Droits.vendre ? null : () {
                              Provider.of<CartProvider>(context, listen: false).addItem(
                                p['id'].toString(),
                                p['productName'],
                                (p['productPrice'] as num).toDouble(),
                                imageUrl,
                                quantity,
                                photoPath: p['photoPath']?.toString(),
                              );
                              Navigator.pop(context);
                            },
                            child: const Text(
                              "AJOUTER AU PANIER",
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          if (detailsList.isNotEmpty) ...[
                            const SizedBox(height: 25),
                            const Divider(height: 1, color: AppColors.background),
                            const SizedBox(height: 20),
                            const Text(
                              "Caractéristiques",
                              style: TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                                color: AppColors.ink,
                              ),
                            ),
                            const SizedBox(height: 12),
                            Column(
                              children: detailsList.map((detail) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 10.0),
                                  child: Row(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.all(2),
                                        decoration: const BoxDecoration(
                                          color: Color(0xFFDCFCE7),
                                          shape: BoxShape.circle,
                                        ),
                                        child: const Icon(
                                          Icons.check_rounded,
                                          size: 16,
                                          color: Color(0xFF16A34A),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: Text(
                                          detail,
                                          style: const TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w500,
                                            color: Color(0xFF334155),
                                            height: 1.3,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// Bouton panier flottant : visible dès qu'un article est ajouté, avec nombre et total.
  Widget _buildCartBadge() {
    return Consumer<CartProvider>(
      builder: (context, cart, _) {
        if (cart.items.isEmpty) return const SizedBox.shrink();
        final nb = cart.items.length;
        return FloatingActionButton.extended(
          heroTag: 'panier',
          onPressed: () => Navigator.push(
            context,
            MaterialPageRoute(builder: (_) => const CartScreen()),
          ),
          icon: Badge(
            label: Text("$nb", style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700)),
            backgroundColor: AppColors.ink,
            child: const Icon(Icons.shopping_bag_outlined),
          ),
          label: Text("Panier · ${fcfa(cart.totalAmount)}",
              style: const TextStyle(fontWeight: FontWeight.w700)),
        );
      },
    );
  }

}