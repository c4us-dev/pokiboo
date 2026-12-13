import 'package:pokiboo/services/droits.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/cart_provider.dart';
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

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text("Panier", style: TextStyle(fontWeight: FontWeight.w800)),
        backgroundColor: Colors.white,
        elevation: 0,
      ),
      body: cart.items.isEmpty
          ? const Center(child: Text("Votre panier est vide", style: TextStyle(fontSize: 16, color: AppColors.muted)))
          : Column(
        children: [
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.all(16),
              itemCount: cart.items.length,
              itemBuilder: (ctx, i) {
                final item = cart.items.values.toList()[i];
                return Container(
                  margin: const EdgeInsets.only(bottom: 12),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
                  child: ListTile(
                    title: Text(item.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                    subtitle: Text(fcfa(item.price)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.remove_circle_outline, color: AppColors.primary),
                          onPressed: () => cart.removeSingleItem(item.id),
                        ),
                        Text("${item.quantity.toInt()}", style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold)),
                        IconButton(
                          icon: const Icon(Icons.add_circle_outline, color: AppColors.primary),
                          onPressed: () => cart.addItem(item.id, item.name, item.price, item.imageUrl, 1),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          _buildSummary(context, cart),
        ],
      ),
    );
  }

  Widget _buildSummary(BuildContext context, CartProvider cart) {
    return Container(
      padding: const EdgeInsets.all(24),
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(30)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              const Text("Total à payer", style: TextStyle(fontSize: 16)),
              Text(fcfa(cart.totalAmount), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900)),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            children: [
              if (Droits.peut(Droits.venteCredit)) Expanded(
                child: OutlinedButton(
                  onPressed: () => _client(context, (p, n) => _processOrder(context, cart, "PENDING", p, n, false)),
                  child: const Text("COMMANDER"),
                ),
              ),
              if (Droits.peut(Droits.venteCredit) && Droits.peut(Droits.caisse)) const SizedBox(width: 12),
              // PAYER : droit « Encaisser » ; COMMANDER : droit « Vente à crédit » (commande non réglée)
              if (Droits.peut(Droits.caisse)) Expanded(
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary),
                  onPressed: () => _afficherChoixPaiement(context, cart),
                  child: const Text("PAYER", style: TextStyle(color: Colors.white)),
                ),
              ),
            ],
          ),
        ],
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
