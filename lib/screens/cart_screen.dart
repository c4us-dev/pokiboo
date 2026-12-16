import 'package:pokiboo/services/droits.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/cart_provider.dart';
import '../widgets/product_image_widget.dart';
import '../services/payment_mode_service.dart';
import '../services/collecte_client.dart';
import '../services/database/database_helper.dart';
import '../widgets/payment_logo.dart';
import '../services/command_service.dart';
import '../models/command_request.dart';
import '../models/command_item_request.dart';

class CartScreen extends StatefulWidget {
  final String? userId;
  final String? userName;
  final String? structureId;

  const CartScreen({
    super.key,
    this.userId,
    this.userName,
    this.structureId,
  });

  @override
  State<CartScreen> createState() => _CartScreenState();
}

class _CartScreenState extends State<CartScreen> {
  String _currentStructureId = "1";
  String _currentUserId = "agent_inconnu";
  String _currentUserName = "Agent";
  bool _isLoading = true;
  List<PaymentMode> _modesPaiement = PaymentModeService.parDefaut;
  /// Réglage de l'admin : nom et numéro du client demandés à chaque vente ; sinon rien n'est demandé.
  bool _collecte = false;

  @override
  void initState() {
    super.initState();
    _loadContextData();
  }

  /// Modes acceptés par le business : la dernière liste connue tout de suite, puis celle du serveur.
  Future<void> _chargerModesPaiement(String structureId) async {
    final service = PaymentModeService();
    final enCache = await service.enCache(structureId);
    if (mounted) setState(() => _modesPaiement = enCache);
    final aJour = await service.depuisServeur(structureId);
    if (aJour != null && mounted) setState(() => _modesPaiement = aJour);
  }

  Future<void> _loadContextData() async {
    final prefs = await SharedPreferences.getInstance();

    final structureId = widget.structureId ?? prefs.getString('selected_structure_id') ?? "1";
    final userId = widget.userId ?? prefs.getString('userId') ?? "agent_inconnu";
    final userName = widget.userName ?? prefs.getString('userName') ?? "Agent";

    if (mounted) {
      Provider.of<CartProvider>(context, listen: false).setStructure(structureId);
    }

    _chargerModesPaiement(structureId);
    CollecteClient.enCache(structureId).then((v) {
      if (mounted) setState(() => _collecte = v);
      CollecteClient.depuisServeur(structureId).then((aJour) {
        if (aJour != null && mounted) setState(() => _collecte = aJour);
      });
    });

    setState(() {
      _currentStructureId = structureId;
      _currentUserId = userId;
      _currentUserName = userName;
      _isLoading = false;
    });
  }

  Future<void> _processOrder(BuildContext context, CartProvider cart, String modePaiement, String phone, String name, bool isPaye) async {
    final CommandService commandService = CommandService();
    final String commandId = "CMD-${DateTime.now().millisecondsSinceEpoch}-$_currentStructureId";

    final commandRequest = CommandRequest(
      id: commandId,
      customerName: name,
      customerNum: phone.isEmpty ? null : phone,
      totalAmount: cart.totalAmount,
      paymentMethod: modePaiement,
      codeStructure: _currentStructureId,
      status: isPaye ? 'COMPLETED' : 'PENDING',
      userId: _currentUserId,
      userName: _currentUserName,
      items: cart.items.values.map((item) => CommandItemRequest(
          productId: item.id,
          productName: item.name,
          quantity: item.quantity.toInt(),
          unitPrice: item.price
      )).toList(),
    );

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator(color: AppColors.primary)),
    );

    try {
      bool success = await commandService.createCommand(commandRequest);
      if (context.mounted) {
        Navigator.pop(context); // Fermer le loader
        if (success) {

          cart.clearCart();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(isPaye ? "Paiement réussi !" : "Commande enregistrée"),
              backgroundColor: AppColors.success,
            ),
          );
          Navigator.pop(context); // Quitter le panier
        }
      }
    } catch (e) {
      if (context.mounted) Navigator.pop(context);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    final cart = Provider.of<CartProvider>(context);
    cart.setStructure(_currentStructureId);

    final lignes = cart.items.values.toList();
    final nbArticles = lignes.fold<int>(0, (n, it) => n + it.quantity);

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text("Panier", style: TextStyle(fontWeight: FontWeight.w800)),
          if (lignes.isNotEmpty)
            Text("$nbArticles article${nbArticles > 1 ? 's' : ''}",
                style: const TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w500)),
        ]),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          if (lignes.isNotEmpty)
            TextButton.icon(
              onPressed: () => _viderPanier(context, cart),
              icon: const Icon(Icons.delete_sweep_outlined, size: 20),
              label: const Text("Vider"),
              style: TextButton.styleFrom(foregroundColor: AppColors.danger),
            ),
          const SizedBox(width: 8),
        ],
      ),
      body: lignes.isEmpty
          ? _panierVide(context)
          : Column(
              children: [
                Expanded(
                  child: ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                    itemCount: lignes.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (ctx, i) => _ligne(cart, lignes[i]),
                  ),
                ),
                _buildSummary(context, cart),
              ],
            ),
    );
  }

  Widget _panierVide(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
              child: const Icon(Icons.shopping_basket_outlined, size: 44, color: AppColors.primary),
            ),
            const SizedBox(height: 16),
            const Text("Le panier est vide", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 6),
            const Text("Touchez un produit pour l'ajouter.", style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: () => Navigator.pop(context),
              icon: const Icon(Icons.storefront_outlined),
              label: const Text("Voir les produits"),
            ),
          ]),
        ),
      );

  Future<void> _viderPanier(BuildContext context, CartProvider cart) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Vider le panier ?"),
        content: const Text("Tous les articles seront retirés."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Non")),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            child: const Text("Oui, vider"),
          ),
        ],
      ),
    );
    if (ok == true) cart.clearCart();
  }

  /// Une ligne : photo, nom, prix unitaire, quantité (− / +) et total de la ligne.
  Widget _ligne(CartProvider cart, CartItem item) {
    Widget rond(IconData icone, VoidCallback onTap, {bool plein = false}) => Material(
          color: plein ? AppColors.primary : AppColors.primarySoft,
          shape: const CircleBorder(),
          child: InkWell(
            customBorder: const CircleBorder(),
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Icon(icone, size: 20, color: plein ? Colors.white : AppColors.primary),
            ),
          ),
        );

    return Dismissible(
      key: ValueKey('ligne_${item.id}'),
      direction: DismissDirection.endToStart,
      onDismissed: (_) => cart.removeItem(item.id),
      background: Container(
        alignment: Alignment.centerRight,
        padding: const EdgeInsets.only(right: 24),
        decoration: BoxDecoration(color: AppColors.dangerSoft, borderRadius: BorderRadius.circular(AppSpace.radius)),
        child: const Icon(Icons.delete_outline, color: AppColors.danger),
      ),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(AppSpace.radius),
          border: Border.all(color: AppColors.border),
        ),
        child: Row(children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 60,
              height: 60,
              color: AppColors.surfaceAlt,
              // Photo du téléphone d'abord (catalogue local), sinon l'adresse web, comme dans le catalogue
              child: item.imageUrl.startsWith('http') || (item.photoPath ?? '').trim().isNotEmpty
                  ? ProductImageWidget(localPath: item.photoPath, networkUrl: item.imageUrl, width: 60, height: 60)
                  : const Icon(Icons.inventory_2_outlined, color: AppColors.subtle),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(item.name, maxLines: 2, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
              const SizedBox(height: 2),
              Text("${fcfa(item.price)} l'unité", style: const TextStyle(color: AppColors.muted, fontSize: 12)),
              const SizedBox(height: 6),
              Text(fcfa(item.price * item.quantity),
                  style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, color: AppColors.ink)),
            ]),
          ),
          Row(mainAxisSize: MainAxisSize.min, children: [
            rond(item.quantity > 1 ? Icons.remove : Icons.delete_outline, () => cart.removeSingleItem(item.id)),
            SizedBox(
              width: 36,
              child: Text("${item.quantity}", textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
            ),
            rond(Icons.add, () => cart.addItem(item.id, item.name, item.price, item.imageUrl, 1, photoPath: item.photoPath), plein: true),
          ]),
        ]),
      ),
    );
  }

  Widget _buildSummary(BuildContext context, CartProvider cart) {
    final credit = Droits.peut(Droits.venteCredit);
    final caisse = Droits.peut(Droits.caisse);
    Widget bouton({required String titre, required String aide, required IconData icone, required bool plein, required VoidCallback onTap}) {
      final contenu = Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icone, size: 22),
        const SizedBox(width: 10),
        Flexible(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titre, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16, letterSpacing: 0.3)),
            Text(aide, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w500)),
          ]),
        ),
      ]);
      final forme = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
      return SizedBox(
        height: 62,
        child: plein
            ? FilledButton(onPressed: onTap, style: FilledButton.styleFrom(backgroundColor: AppColors.primary, shape: forme), child: contenu)
            : OutlinedButton(
                onPressed: onTap,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary, width: 1.5),
                  shape: forme,
                ),
                child: contenu,
              ),
      );
    }

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(26)),
        boxShadow: [BoxShadow(color: Colors.black.withValues(alpha: 0.06), blurRadius: 16, offset: const Offset(0, -4))],
      ),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text("Total", style: TextStyle(fontSize: 16, color: AppColors.muted, fontWeight: FontWeight.w600)),
              Text(fcfa(cart.totalAmount), style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900)),
            ],
          ),
          const SizedBox(height: 14),
          Row(children: [
            // COMMANDER : droit « Vente à crédit » (commande non réglée) ; PAYER : droit « Encaisser »
            if (credit)
              Expanded(
                child: bouton(
                  titre: "COMMANDER",
                  aide: "Payer plus tard",
                  icone: Icons.schedule,
                  plein: !caisse,
                  onTap: () => _client(context, (p, n) => _processOrder(context, cart, "PENDING", p, n, false)),
                ),
              ),
            if (credit && caisse) const SizedBox(width: 12),
            if (caisse)
              Expanded(
                child: bouton(
                  titre: "PAYER",
                  aide: "Payé maintenant",
                  icone: Icons.payments_outlined,
                  plein: true,
                  onTap: () => _afficherChoixPaiement(context, cart),
                ),
              ),
          ]),
        ]),
      ),
    );
  }

  /// Collecte activée : fenêtre nom + numéro avant d'enregistrer ; sinon la vente part directement.
  void _client(BuildContext context, void Function(String phone, String name) suite) {
    if (!_collecte) {
      suite('', '');
      return;
    }
    showDialog(context: context, builder: (_) => CustomerDialog(onValidated: suite));
  }

  void _afficherChoixPaiement(BuildContext context, CartProvider cart) {
    final modes = PaymentModeService.acceptes(_modesPaiement);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(30))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.8),
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text("Mode de paiement", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
                const SizedBox(height: 16),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: modes.map((m) => ListTile(
                      leading: PaymentLogo(mode: m, largeur: 44, hauteur: 32),
                      title: Text(m.nom, style: const TextStyle(fontWeight: FontWeight.w600)),
                      onTap: () {
                        Navigator.pop(ctx);
                        _client(context, (p, n) => _processOrder(context, cart, m.nom, p, n, true));
                      },
                    )).toList(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Nom et numéro du client, obligatoires (collecte activée par l'admin).
/// Un numéro déjà connu sur ce téléphone remplit le nom tout seul.
class CustomerDialog extends StatefulWidget {
  final void Function(String phone, String name) onValidated;
  const CustomerDialog({super.key, required this.onValidated});

  @override
  State<CustomerDialog> createState() => _CustomerDialogState();
}

class _CustomerDialogState extends State<CustomerDialog> {
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  String? _erreurTel;
  String? _erreurNom;

  @override
  void dispose() {
    _phoneController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _chercher(String phone) async {
    final tel = phone.trim();
    if (tel.length < 8 || _nameController.text.trim().isNotEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final structure = prefs.getString('selected_structure_id');
      final client = await DatabaseHelper().getCustomerByNumCustLocal(tel, structure);
      final nom = (client?['customerName'] ?? '').toString();
      if (nom.isNotEmpty && mounted && _nameController.text.trim().isEmpty) {
        setState(() => _nameController.text = nom);
      }
    } catch (e) {
      debugPrint("⚠️ Recherche locale du client : $e");
    }
  }

  void _valider() {
    final phone = _phoneController.text.trim();
    final name = _nameController.text.trim();
    setState(() {
      _erreurTel = phone.replaceAll(RegExp(r'\D'), '').length < 8 ? "Numéro à 8 chiffres au moins" : null;
      _erreurNom = name.isEmpty ? "Indiquez le nom du client" : null;
    });
    if (_erreurTel != null || _erreurNom != null) return;
    Navigator.pop(context);
    widget.onValidated(phone, name);
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(
              radius: 30,
              backgroundColor: Color(0xFFFFF3E0),
              child: Icon(Icons.person, size: 40, color: AppColors.primary),
            ),
            const SizedBox(height: 15),
            const Text("Client", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),
            TextField(
              controller: _phoneController,
              autofocus: true,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              onChanged: (v) {
                if (_erreurTel != null) setState(() => _erreurTel = null);
                _chercher(v);
              },
              decoration: InputDecoration(
                labelText: "Numéro du client",
                hintText: "Ex : 70000000",
                errorText: _erreurTel,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.phone),
              ),
            ),
            const SizedBox(height: 15),
            TextField(
              controller: _nameController,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.done,
              onSubmitted: (_) => _valider(),
              onChanged: (_) { if (_erreurNom != null) setState(() => _erreurNom = null); },
              decoration: InputDecoration(
                labelText: "Nom du client",
                hintText: "Nom du client",
                errorText: _erreurNom,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.person),
              ),
            ),
            const SizedBox(height: 25),
            SizedBox(
              width: double.infinity,
              height: 50,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: _valider,
                child: const Text("VALIDER", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            )
          ],
        ),
      ),
    );
  }
}
