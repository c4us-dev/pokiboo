import 'package:pokiboo/services/droits.dart';
import 'package:flutter/material.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/product_service.dart';
import '../utils/format.dart';
import 'scanner_screen.dart'; // 🔹 Importation de votre écran de scan

class StockAlertScreen extends StatefulWidget {
  const StockAlertScreen({super.key});

  @override
  State<StockAlertScreen> createState() => _StockAlertScreenState();
}

class _StockAlertScreenState extends State<StockAlertScreen> {
  // Contrôleur de recherche
  final TextEditingController _searchController = TextEditingController();

  // Listes pour gérer le filtrage
  List<Map<String, dynamic>> _allProducts = [];
  List<Map<String, dynamic>> _alertProducts = [];
  List<Map<String, dynamic>> _filteredAll = [];
  List<Map<String, dynamic>> _filteredAlerts = [];

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadData();
    // Écoute les changements de texte pour filtrer
    _searchController.addListener(_onSearchChanged);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    setState(() => _isLoading = true);
    final prefs = await SharedPreferences.getInstance();
    final String? profile = prefs.getString('selected_structure_id');
    if (profile == null) return;

    // Récupération des données
    final alerts = await ProductService().fetchStockAlerts(profile);
    final all = await ProductService().getProductsByStructure(profile);

    setState(() {
      _alertProducts = alerts;
      _allProducts = all;
      _filteredAlerts = alerts;
      _filteredAll = all;
      _isLoading = false;
    });
  }

  // 🔹 Filtrage multi-critères : Nom du produit OU Code QR
  void _onSearchChanged() {
    final query = _searchController.text.trim().toLowerCase();
    setState(() {
      _filteredAll = _allProducts.where((p) {
        final name = (p['productName'] ?? "").toString().toLowerCase();
        final qr = (p['productQrCode'] ?? "").toString().toLowerCase();
        return name.contains(query) || qr.contains(query);
      }).toList();

      _filteredAlerts = _alertProducts.where((p) {
        final name = (p['productName'] ?? "").toString().toLowerCase();
        final qr = (p['productQrCode'] ?? "").toString().toLowerCase();
        return name.contains(query) || qr.contains(query);
      }).toList();
    });
  }

  // 📸 Scanner un code QR / Barres pour chercher et réapprovisionner
  Future<void> _scanQrCode() async {
    final String? codeScanne = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const ScannerScreen()),
    );

    if (codeScanne != null && codeScanne.isNotEmpty) {
      final String cleanCode = codeScanne.trim();
      _searchController.text = cleanCode;

      // Chercher si le produit scanné existe dans la liste globale
      final matchingProduct = _allProducts.firstWhere(
            (p) => (p['productQrCode'] ?? "").toString().trim().toLowerCase() == cleanCode.toLowerCase(),
        orElse: () => {},
      );

      if (matchingProduct.isNotEmpty) {
        // Ouvrir directement le dialogue de mise à jour si trouvé
        if (mounted) {
          _showUpdateDialog(matchingProduct);
        }
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Aucun produit trouvé avec le code : $cleanCode"),
              backgroundColor: AppColors.primary,
            ),
          );
        }
      }
    }
  }

  // --- Dialogue de mise à jour ---
  void _showUpdateDialog(Map<String, dynamic> product) {
    final TextEditingController qteController = TextEditingController();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(25)),
      ),
      builder: (context) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
          top: 20,
          left: 20,
          right: 20,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              "Réapprovisionnement",
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 5),
            Text(
              "${product['productName'] ?? 'Produit'} (Stock actuel : ${product['productQte'] ?? 0})",
              style: TextStyle(color: AppColors.muted, fontSize: 14),
            ),
            const SizedBox(height: 20),
            TextField(
              controller: qteController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              autofocus: true,
              decoration: InputDecoration(
                labelText: "Quantité à ajouter",
                prefixIcon: const Icon(Icons.add_box, color: AppColors.primary),
                filled: true,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
              ),
            ),
            const SizedBox(height: 20),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () async {
                  if (qteController.text.isNotEmpty) {
                    final double qtyToAdd = double.tryParse(qteController.text) ?? 0;
                    if (qtyToAdd > 0) {
                      // Appel du service pour mettre à jour le stock
                      bool success = await ProductService().updateProductStock(product['id'], -qtyToAdd.toInt());
                      if (success && mounted) {
                        Navigator.pop(context);
                        _loadData(); // Rafraîchir les données
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text("Stock réapprovisionné avec succès ! ✅"),
                            backgroundColor: AppColors.success,
                          ),
                        );
                      }
                    }
                  }
                },
                child: const Text("VALIDER", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ),
            const SizedBox(height: 20),
          ],
        ),
      ),
    );
  }

  static const _motifs = ['Casse', 'Périmé', 'Vol / manquant', 'Abîmé', 'Autre'];

  static double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0.0;

  /// Perte de stock : la quantité sort du stock et sa valeur (prix d'achat, sinon de vente) devient une dépense.
  void _showPerteDialog(Map<String, dynamic> product) {
    final qteController = TextEditingController();
    final noteController = TextEditingController();
    String motif = _motifs.first;
    bool envoi = false;
    String? erreur;
    final stock = _n(product['productQte']);
    final achat = _n(product['prixAchat']);
    final prix = achat > 0 ? achat : _n(product['productPrice']);
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(25))),
      builder: (ctx) => StatefulBuilder(builder: (ctx, setSheet) {
        final q = double.tryParse(qteController.text.replaceAll(',', '.')) ?? 0;
        final montant = (q * prix).round();
        Future<void> valider() async {
          if (q <= 0) return setSheet(() => erreur = "Indiquez la quantité perdue.");
          if (q > stock) return setSheet(() => erreur = "La perte dépasse le stock actuel (${stock.toStringAsFixed(stock % 1 == 0 ? 0 : 1)}).");
          setSheet(() { envoi = true; erreur = null; });
          try {
            final d = await ProductService().enregistrerPerte('${product['id']}', q, motif, noteController.text);
            if (!mounted || !ctx.mounted) return;
            Navigator.pop(ctx);
            _loadData();
            ScaffoldMessenger.of(context).showSnackBar(SnackBar(
              content: Text("Perte enregistrée : ${fcfa(_n(d['amount']))} ajoutés aux dépenses."),
              backgroundColor: AppColors.success,
            ));
          } catch (e) {
            setSheet(() { envoi = false; erreur = e.toString().replaceFirst('Exception: ', ''); });
          }
        }

        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom, top: 20, left: 20, right: 20),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("Enregistrer une perte",
                  style: Theme.of(ctx).textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.bold)),
              const SizedBox(height: 5),
              Text("${product['productName'] ?? 'Produit'} (Stock actuel : ${product['productQte'] ?? 0})",
                  style: const TextStyle(color: AppColors.muted, fontSize: 14)),
              const SizedBox(height: 16),
              const Text("Motif", style: TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Wrap(spacing: 8, runSpacing: 8, children: [
                for (final m in _motifs)
                  ChoiceChip(
                    label: Text(m),
                    selected: motif == m,
                    onSelected: envoi ? null : (_) => setSheet(() => motif = m),
                    selectedColor: AppColors.ink,
                    labelStyle: TextStyle(color: motif == m ? Colors.white : AppColors.ink, fontWeight: FontWeight.w600),
                    showCheckmark: false,
                  ),
              ]),
              const SizedBox(height: 16),
              TextField(
                controller: qteController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                autofocus: true,
                onChanged: (_) => setSheet(() => erreur = null),
                decoration: InputDecoration(
                  labelText: "Quantité perdue",
                  helperText: q > 0 ? "Stock après la perte : ${(stock - q).clamp(0, double.infinity).toStringAsFixed((stock - q) % 1 == 0 ? 0 : 1)}" : null,
                  prefixIcon: const Icon(Icons.remove_circle_outline, color: AppColors.danger),
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: noteController,
                maxLength: 120,
                decoration: InputDecoration(
                  labelText: "Précision (facultatif)",
                  hintText: "Ex. caisse tombée à la livraison",
                  filled: true,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.danger.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Expanded(child: Text("Ajouté aux dépenses", style: TextStyle(color: AppColors.danger, fontWeight: FontWeight.w700))),
                    Text(fcfa(montant.toDouble()), style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w900, fontSize: 16)),
                  ]),
                  Text("${qteController.text.isEmpty ? 0 : qteController.text} × ${fcfa(prix)} ${achat > 0 ? "(prix d'achat)" : "(prix de vente : pas de prix d'achat)"}",
                      style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                ]),
              ),
              if (erreur != null) ...[
                const SizedBox(height: 10),
                Text(erreur!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
              ],
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                height: 50,
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.danger,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  onPressed: envoi ? null : valider,
                  child: envoi
                      ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                      : const Text("ENREGISTRER LA PERTE", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(height: 20),
            ]),
          ),
        );
      }),
    );
  }

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text("Gestion des Stocks", style: TextStyle(fontWeight: FontWeight.bold)),
          backgroundColor: Colors.white,
          foregroundColor: AppColors.ink,
          elevation: 0,
          bottom: const TabBar(
            indicatorColor: AppColors.primary,
            labelColor: AppColors.primary,
            unselectedLabelColor: AppColors.muted,
            tabs: [Tab(text: "Alertes"), Tab(text: "Tous les produits")],
          ),
          actions: [
            IconButton(icon: const Icon(Icons.refresh), onPressed: _loadData),
          ],
        ),
        body: Column(
          children: [
            // Zone de recherche avec bouton Scanner QR
            Padding(
              padding: const EdgeInsets.all(16),
              child: TextField(
                controller: _searchController,
                decoration: InputDecoration(
                  hintText: "Rechercher par nom ou code QR...",
                  prefixIcon: const Icon(Icons.search, color: AppColors.primary),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_searchController.text.isNotEmpty)
                        IconButton(
                          icon: const Icon(Icons.clear, color: AppColors.muted),
                          onPressed: () {
                            _searchController.clear();
                          },
                        ),
                      IconButton(
                        icon: const Icon(Icons.qr_code_scanner_rounded, color: AppColors.info),
                        tooltip: "Scanner pour rechercher",
                        onPressed: _scanQrCode,
                      ),
                    ],
                  ),
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(15), borderSide: BorderSide.none),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(15),
                    borderSide: BorderSide(color: AppColors.border),
                  ),
                ),
              ),
            ),
            Expanded(
              child: _isLoading
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : TabBarView(
                children: [
                  _buildList(_filteredAlerts, isAlert: true),
                  _buildList(_filteredAll, isAlert: false),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(List<Map<String, dynamic>> products, {required bool isAlert}) {
    if (products.isEmpty) {
      return Center(
        child: Text(
          isAlert ? "Tout est en règle" : "Aucun produit trouvé",
          style: TextStyle(color: AppColors.muted),
        ),
      );
    }
    return ListView.builder(
      padding: const EdgeInsets.all(12),
      itemCount: products.length,
      itemBuilder: (context, i) {
        final item = products[i];
        final String qrCode = item['productQrCode'] ?? "";

        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(15),
            border: Border.all(color: AppColors.muted.withOpacity(0.1)),
            boxShadow: [
              BoxShadow(color: AppColors.ink.withOpacity(0.03), blurRadius: 10, offset: const Offset(0, 4)),
            ],
          ),
          child: ListTile(
            onTap: Droits.peut(Droits.stock) ? () => _showUpdateDialog(item) : null,
            leading: Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: (isAlert ? AppColors.danger : AppColors.info).withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(
                isAlert ? Icons.warning_amber_rounded : Icons.inventory_2_rounded,
                color: isAlert ? AppColors.danger : AppColors.info,
              ),
            ),
            title: Text(item['productName'] ?? "Produit", style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text("Stock : ${item['productQte'] ?? 0}"),
                if (qrCode.isNotEmpty)
                  Text(
                    "QR : $qrCode",
                    style: TextStyle(fontSize: 11, color: AppColors.muted),
                  ),
              ],
            ),
            trailing: Droits.peut(Droits.stock)
                ? Row(mainAxisSize: MainAxisSize.min, children: [
                    IconButton(
                      tooltip: "Entrée de stock",
                      icon: const Icon(Icons.add_box_outlined, color: AppColors.primary),
                      onPressed: () => _showUpdateDialog(item),
                    ),
                    IconButton(
                      tooltip: "Perte (casse, périmé, vol…)",
                      icon: const Icon(Icons.indeterminate_check_box_outlined, color: AppColors.danger),
                      onPressed: _n(item['productQte']) > 0 ? () => _showPerteDialog(item) : null,
                    ),
                  ])
                : const Icon(Icons.chevron_right, color: AppColors.muted),
          ),
        );
      },
    );
  }
}