import 'package:pokiboo/services/droits.dart';
import 'dart:convert';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';
import 'dart:io';

import 'package:pokiboo/services/customer_service.dart';
import 'package:pokiboo/services/database/database_helper.dart';
import 'package:pokiboo/services/network_checker.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';
import '../providers/cart_provider.dart';
import '../services/payment_mode_service.dart';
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
      customerNum: phone, // Numéro transmis pour le backend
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

          // 💥 REMPLACEMENT : Utilisation du module centralisé dans DatabaseHelper
          // On ne crédite les points immédiatement que si la commande est payée (isPaye == true)
          if (isPaye) {
            await DatabaseHelper().addLoyaltyPointsOffline(phone, cart.totalAmount, _currentStructureId);
          }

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
                  onPressed: () => showDialog(
                    context: context,
                    builder: (_) => CustomerDialog(
                      onValidated: (p, n) => _processOrder(context, cart, "PENDING", p, n, false),
                    ),
                  ),
                  child: const Text("COMMANDER"),
                ),
              ),
              if (Droits.peut(Droits.venteCredit)) const SizedBox(width: 12),
              Expanded(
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
                        showDialog(
                          context: context,
                          builder: (_) => CustomerDialog(
                            onValidated: (p, n) => _processOrder(context, cart, m.nom, p, n, true),
                          ),
                        );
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

class CustomerDialog extends StatefulWidget {
  final Function(String phone, String name) onValidated;
  const CustomerDialog({super.key, required this.onValidated});

  @override
  State<CustomerDialog> createState() => _CustomerDialogState();
}

class _CustomerDialogState extends State<CustomerDialog> {
  final _phoneController = TextEditingController();
  final _nameController = TextEditingController();
  final DatabaseHelper _dbHelper = DatabaseHelper();
  final FocusNode _phoneFocusNode = FocusNode();

  bool _isSearching = false;
  /// Points du client dans cette boutique (affichés s'il en a).
  num _points = 0;

  @override
  void initState() {
    super.initState();
    _phoneFocusNode.addListener(_onPhoneFocusChange);
  }

  @override
  void dispose() {
    _phoneFocusNode.removeListener(_onPhoneFocusChange);
    _phoneFocusNode.dispose();
    _phoneController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  void _onPhoneFocusChange() {
    if (!_phoneFocusNode.hasFocus) {
      _searchCustomerOffline(_phoneController.text);
    }
  }

  Future<void> _searchCustomerOffline(String phone) async {
    final cleanPhone = phone.trim();
    if (cleanPhone.length < 8) return;

    setState(() => _isSearching = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final structure = prefs.getString('selected_structure_id') ?? prefs.getString('codeStructure');
      final client = await _dbHelper.getCustomerByNumCustLocal(cleanPhone, structure);

      if (client != null) {
        final customerName = client['customerName'] ?? '';
        setState(() {
          _nameController.text = customerName;
          _points = (client['nombreDePoints'] as num?) ?? 0;
        });
        debugPrint("👤 [OFFLINE] Client trouvé : $customerName");
      }
    } catch (e) {
      debugPrint("⚠️ Erreur recherche locale du client : $e");
    } finally {
      if (mounted) setState(() => _isSearching = false);
    }
  }

  Future<void> _saveOrUpdateCustomer(String phone, String name) async {
    final CustomerService customerService = CustomerService();
    final db = await _dbHelper.database;

    final prefs = await SharedPreferences.getInstance();
    final String codeStructure = prefs.getString('selected_structure_id') ??
        prefs.getString('codeStructure') ?? '';

    // Fiche du client dans cette boutique uniquement (ses points ailleurs ne comptent pas ici)
    final existing = await db.query(
      'customers',
      where: 'numCust = ? AND codeStructure = ?',
      whereArgs: [phone, codeStructure],
      limit: 1,
    );

    String customerId;
    int currentVersion = 1;
    String currentSegment = 'STANDARD';
    num currentPoints = 0;

    if (existing.isNotEmpty) {
      customerId = existing.first['id'] as String;
      currentVersion = ((existing.first['version'] as int?) ?? 0) + 1;
      currentSegment = (existing.first['segment'] as String?) ?? 'STANDARD';
      currentPoints = (existing.first['nombreDePoints'] as num?) ?? 0;
    } else {
      customerId = "CUST-${DateTime.now().millisecondsSinceEpoch}";
    }

    final customerPayload = {
      'id': customerId,
      'numCust': phone,
      'codePin': null,
      'customerName': name,
      'codeStructure': codeStructure,
      'segment': currentSegment,
      'nombreDePoints': currentPoints,
      'createdDate': existing.isNotEmpty
          ? (existing.first['createdDate'] ?? DateTime.now().toIso8601String())
          : DateTime.now().toIso8601String(),
      'version': currentVersion,
      'isSynced': 0,
    };

    // 1. Sauvegarde locale immédiate
    await _dbHelper.saveCustomerLocal(customerPayload);

    // 2. Traitement d'envoi API / File de synchro
    try {
      bool isOnline = await NetworkChecker.isBackendAccessible();
      if (isOnline) {
        if (existing.isNotEmpty) {
          await customerService.updateCustomer(customerPayload);
        } else {
          await customerService.createCustomer(customerPayload);
        }
        await db.update('customers', {'isSynced': 1}, where: 'id = ?', whereArgs: [customerId]);
        debugPrint("✅ Client $name ($phone) mis à jour/créé et synchronisé.");
      } else {
        await _addToSyncQueue(db, customerId, customerPayload, existing.isNotEmpty);
      }
    } catch (e) {
      debugPrint("⚠️ API indisponible. Mise en file d'attente locale : $e");
      await _addToSyncQueue(db, customerId, customerPayload, existing.isNotEmpty);
    }
  }

  Future<void> _addToSyncQueue(Database db, String customerId, Map<String, dynamic> payload, bool isUpdate) async {
    final String actionType = isUpdate ? 'UPDATE' : 'INSERT';

    final existingQueue = await db.query(
      'sync_queue',
      where: "entityId = ? AND tableName = 'customers' AND status = ?",
      whereArgs: [customerId, 'PENDING'],
    );

    if (existingQueue.isNotEmpty) {
      // Un client créé hors ligne et pas encore envoyé reste une création (INSERT),
      // sinon le serveur recevrait une mise à jour d'un client qu'il ne connaît pas.
      final bool dejaCreation = existingQueue.first['action'] == 'INSERT';
      await db.update(
        'sync_queue',
        {
          'action': dejaCreation ? 'INSERT' : actionType,
          'data': jsonEncode(payload),
          'timestamp': DateTime.now().millisecondsSinceEpoch,
        },
        where: 'id = ?',
        whereArgs: [existingQueue.first['id']],
      );
    } else {
      await db.insert('sync_queue', {
        'tableName': 'customers',
        'action': actionType,
        'entityId': customerId,
        'data': jsonEncode(payload),
        'status': 'PENDING',
        'timestamp': DateTime.now().millisecondsSinceEpoch,
      });
    }

    debugPrint("📥 [SYNC QUEUE] Client $customerId ajouté/mis à jour en file d'attente ($actionType).");
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(25)),
      child: Padding(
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
            const Text("Informations Client", style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold)),
            const SizedBox(height: 20),

            TextField(
              controller: _phoneController,
              focusNode: _phoneFocusNode,
              keyboardType: TextInputType.phone,
              textInputAction: TextInputAction.next,
              decoration: InputDecoration(
                labelText: "Téléphone",
                hintText: "Ex: 70000000",
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                prefixIcon: const Icon(Icons.phone),
                suffixIcon: _isSearching
                    ? const Padding(
                  padding: EdgeInsets.all(12.0),
                  child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary)),
                )
                    : null,
              ),
            ),
            if (_points > 0)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(children: [
                  const Icon(Icons.stars_rounded, size: 18, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Text("Client fidèle : ${_points % 1 == 0 ? _points.toInt() : _points} points dans ce business",
                      style: const TextStyle(fontSize: 13, color: AppColors.primaryDark, fontWeight: FontWeight.w600)),
                ]),
              ),
            const SizedBox(height: 15),

            TextField(
              controller: _nameController,
              textInputAction: TextInputAction.done,
              decoration: InputDecoration(
                labelText: "Nom complet",
                hintText: "Nom du client",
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
                onPressed: () async {
                  FocusScope.of(context).unfocus();

                  final phone = _phoneController.text.trim();
                  final name = _nameController.text.trim();

                  if (phone.isNotEmpty && name.isNotEmpty) {
                    // 1. Afficher un mini-loader ou bloquer la double validation
                    setState(() => _isSearching = true);

                    // 2. Await impératif pour écrire en base avant de dépiler l'écran
                    await _saveOrUpdateCustomer(phone, name);

                    if (mounted) {
                      setState(() => _isSearching = false);
                      Navigator.pop(context); // Fermer le modal
                      widget.onValidated(phone, name); // Déclencher la commande avec le bon nom
                    }
                  }
                },
                child: const Text("VALIDER", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            )
          ],
        ),
      ),
    );
  }
}