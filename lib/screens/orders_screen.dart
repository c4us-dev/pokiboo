import 'package:pokiboo/services/droits.dart';
import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';
import 'package:pokiboo/screens/home_screen.dart';
import 'package:pokiboo/services/network_checker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../services/command_service.dart';
import '../services/code_validation.dart';
import 'scanner_screen.dart';
import '../services/payment_mode_service.dart';
import '../services/receipt_service.dart';
import '../services/database/database_helper.dart';

class OrdersScreen extends StatefulWidget {
  final String? structureName; // Nom de la boutique optionnel reçu en paramètre

  const OrdersScreen({super.key, this.structureName});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> {
  final CommandService _commandService = CommandService();
  final DatabaseHelper _dbHelper = DatabaseHelper();
  final TextEditingController _searchController = TextEditingController();

  List<dynamic> allOrders = [];
  List<dynamic> filteredOrders = [];
  bool isLoading = true;
  String activeFilter = "TOUS";
  String? _monId;

  // Initialisation par défaut à la date du jour (sans l'heure pour comparer proprement les dates)
  DateTime? selectedDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  @override
  void initState() {
    super.initState();
    _fetchOrders();
    _searchController.addListener(_applyFilters);
  }

  /// 🔢 Calcul dynamique du nombre de commandes avec le statut PENDING
  int get _pendingOrdersCount {
    return allOrders.where((order) {
      String status = (order['status'] ?? 'PENDING').toString().toUpperCase();
      return status == 'PENDING' && (Droits.peut(Droits.ventesHistorique) || order['userId'] == _monId);
    }).length;
  }

  Future<void> _fetchOrders() async {
    final prefs = await SharedPreferences.getInstance();
    final structureId = prefs.getString('selected_structure_id') ?? "";
    _monId = prefs.getString('userId');

    if (structureId.isEmpty) {
      if (mounted) setState(() => isLoading = false);
      return;
    }

    // 1. CHARGEMENT LOCAL IMMÉDIAT (Source de vérité)
    final localData = await _dbHelper.getLocalCommands(structureId);
    if (mounted) {
      setState(() {
        allOrders = localData;
        _applyFilters(); // Applique les filtres (y compris la date du jour) immédiatement
        isLoading = false;
      });
    }

    // 2. SYNCHRONISATION EN ARRIÈRE-PLAN
    if (await NetworkChecker.isBackendAccessible()) {
      try {
        // Caissiers de la boutique : pour vérifier leur code QR même sans connexion plus tard
        CodeValidation.actualiser(structureId);
        final remoteData = await _commandService.getCommandsByStructure(structureId);
        await _dbHelper.syncCommandsLocal(remoteData);

        // Rafraîchir avec les données fraîches si nécessaire
        final updatedLocalData = await _dbHelper.getLocalCommands(structureId);
        if (mounted) {
          setState(() {
            allOrders = updatedLocalData;
            _applyFilters();
          });
        }
      } catch (e) {
        debugPrint("⚠️ Synchro API échouée, maintien du cache : $e");
      }
    }
  }

  // --- FONCTIONNALITÉS ---
  /// Reçu commun web / mobile (voir ReceiptService).
  Future<void> _printReceipt(dynamic order, {double? reglement, String? modeReglement}) =>
      ReceiptService().imprimer(Map<String, dynamic>.from(order), reglement: reglement, modeReglement: modeReglement);

  /// Le droit « Annuler une vente » annule tout ; sinon le vendeur annule sa propre commande
  /// tant qu'elle n'est pas validée (non réglée, rien encaissé, pas validée par QR).
  bool _peutAnnuler(dynamic order) {
    final status = (order['status'] ?? 'PENDING').toString().toUpperCase();
    if (status == 'CANCELLED') return false;
    if (Droits.peut(Droits.venteAnnuler)) return true;
    final paye = order['totalAmount'] is num ? (order['totalAmount'] as num).toDouble() : 0.0;
    return status == 'PENDING' && paye <= 0 && _monId != null && order['userId'] == _monId;
  }

  Future<void> _cancelOrder(dynamic order) async {
    if (!_peutAnnuler(order)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Accès refusé."), backgroundColor: AppColors.danger));
      return;
    }

    final client = (order['customerName'] ?? '').toString().trim();
    bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(client.isEmpty ? "Annuler cette commande ?" : "Annuler la commande de $client ?"),
        content: const Text("Les articles retournent en stock."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Non")),
          FilledButton(onPressed: () => Navigator.pop(context, true), style: FilledButton.styleFrom(backgroundColor: AppColors.danger), child: const Text("Oui, annuler")),
        ],
      ),
    );

    if (confirm == true) {
      final refus = await _commandService.cancelOrder(order['id']);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(refus ?? "Commande annulée"),
        backgroundColor: refus == null ? AppColors.success : AppColors.danger,
      ));
      await _fetchOrders();
    }
  }

  /// [parQr] : vendeur sans le droit Encaisser ; le règlement n'est enregistré qu'après le scan
  /// du code QR d'un caissier, vérifié sur le téléphone (fonctionne sans connexion).
  Future<void> _showSettleDialog(dynamic order, {bool parQr = false}) async {
    final rawAmount = order['totalCredit'] ?? 0;
    final double maxAmount = (rawAmount is num) ? rawAmount.toDouble() : 0.0;
    final TextEditingController amountController = TextEditingController(text: maxAmount.toString());
    // Modes acceptés par le business (dernière liste connue : fonctionne hors connexion)
    final prefs = await SharedPreferences.getInstance();
    final modes = PaymentModeService.acceptes(
        await PaymentModeService().enCache(prefs.getString('selected_structure_id') ?? ''));
    final List<String> methods = modes.map((m) => m.nom).toList();
    String selectedPaymentMethod = methods.first;
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: Text(parQr ? "Faire valider par le caissier" : "Régler la commande"),
          content: SingleChildScrollView(child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Contenu de la commande, à vérifier avant de valider
            _detailArticles(order),
            if (parQr) ...[
              const SizedBox(height: 8),
              Text("Après « Scanner », visez le code QR du caissier qui a reçu le paiement.",
                  style: TextStyle(color: AppColors.muted, fontSize: 13)),
            ],
            const SizedBox(height: 15),
            TextField(controller: amountController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Montant", border: OutlineInputBorder())),
            const SizedBox(height: 15),
            DropdownButtonFormField<String>(
              value: selectedPaymentMethod,
              items: methods.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (v) => setDialogState(() => selectedPaymentMethod = v!),
            ),
          ])),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text("Annuler")),
            ElevatedButton(onPressed: () async {
              double? amount = double.tryParse(amountController.text);
              if (amount != null && amount > 0) {
                Navigator.pop(context);
                Validateur? caissier;
                String? code;
                if (parQr) {
                  code = await _scannerCaissier(prefs.getString('selected_structure_id') ?? '');
                  if (code == null) return;
                  caissier = await CodeValidation.verifier(code, prefs.getString('selected_structure_id') ?? '');
                  if (caissier == null) {
                    _message(await CodeValidation.connus(prefs.getString('selected_structure_id') ?? '')
                        ? "Code QR non reconnu : il faut le code d'un caissier de cette boutique."
                        : "Liste des caissiers inconnue : ouvrez cet écran une fois avec la connexion.");
                    return;
                  }
                }
                bool success = await _commandService.settleCredit(order['id'], amount, selectedPaymentMethod,
                    codeValidation: code, regleParNom: caissier?.nom);
                if (success) {
                  if (caissier != null) _message("Commande validée par ${caissier.nom}.", ok: true);
                  await _printReceipt(order, reglement: amount, modeReglement: selectedPaymentMethod);
                  await _fetchOrders();
                }
              }
            }, child: Text(parQr ? "Scanner" : "Valider")),
          ],
        ),
      ),
    );
  }

  static double _nombre(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0.0;

  /// Articles, quantités, prix et montants de la commande.
  Widget _detailArticles(dynamic order) {
    final items = (order['items'] as List?) ?? const [];
    final paye = _nombre(order['totalAmount']);
    final reste = _nombre(order['totalCredit']);
    Widget ligne(String a, String b, {Color? couleur, bool gras = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: couleur, fontWeight: gras ? FontWeight.w800 : FontWeight.w500))),
            Text(b, style: TextStyle(color: couleur, fontWeight: gras ? FontWeight.w800 : FontWeight.w600)),
          ]),
        );
    return Container(
      width: double.maxFinite,
      decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
          child: Text("Vendu par ${order['userName'] ?? '—'}", style: TextStyle(color: AppColors.muted, fontSize: 12)),
        ),
        for (final it in items)
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 36, child: Text("${_nombre(it['quantity']).toInt()}×", style: const TextStyle(fontWeight: FontWeight.w800))),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text("${it['productName'] ?? 'Article'}", style: const TextStyle(fontWeight: FontWeight.w600)),
                Text(fcfa(_nombre(it['unitPrice'])), style: TextStyle(color: AppColors.muted, fontSize: 12)),
              ])),
              Text(fcfa(_nombre(it['quantity']) * _nombre(it['unitPrice'])), style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
          ),
        if (items.isEmpty)
          Padding(padding: const EdgeInsets.all(12), child: Text("Aucun article", style: TextStyle(color: AppColors.muted))),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
          child: Column(children: [
            ligne("Total", fcfa(paye + reste), gras: true),
            if (paye > 0) ligne("Déjà payé", fcfa(paye), couleur: AppColors.muted),
            if (reste > 0) ligne("Reste à payer", fcfa(reste), couleur: AppColors.warning, gras: true),
          ]),
        ),
      ]),
    );
  }

  /// Contenu de la commande en plein écran (bas de l'écran), avec le client s'il est connu.
  void _afficherDetail(dynamic order) {
    final client = [order['customerName'], order['customerNum']]
        .where((v) => v != null && v.toString().trim().isNotEmpty).join(' · ');
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => SafeArea(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * 0.85),
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const Expanded(child: Text("Détail de la commande", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
                _pastilleStatut((order['status'] ?? 'PENDING').toString().toUpperCase()),
              ]),
              const SizedBox(height: 4),
              Text(client.isEmpty ? "Client de passage" : client, style: TextStyle(color: AppColors.muted)),
              const SizedBox(height: 14),
              _detailArticles(order),
              const SizedBox(height: 16),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text("Fermer")),
              ),
            ]),
          ),
        ),
      ),
    );
  }

  /// Ouvre la caméra ; renvoie le texte du code lu (null si abandon).
  Future<String?> _scannerCaissier(String structureId) async {
    if (await NetworkChecker.isBackendAccessible()) await CodeValidation.actualiser(structureId);
    if (!mounted) return null;
    return Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (_) => const ScannerScreen(
            titre: "Code QR du caissier",
            consigne: "Visez le code QR du caissier (Mon profil > Mon code QR)",
          )),
    );
  }

  void _message(String texte, {bool ok = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(texte), backgroundColor: ok ? AppColors.success : AppColors.danger));
  }

  void _applyFilters() {
    setState(() {
      filteredOrders = allOrders.where((order) {
        final query = _searchController.text.toLowerCase();
        final name = (order['customerName'] ?? '').toString().toLowerCase();
        bool matchesSearch = name.contains(query);

        // Comparaison stricte de la date (ignorant l'heure)
        bool matchesDate = true;
        if (selectedDate != null && order['orderDate'] != null) {
          DateTime orderDateParsed = DateTime.parse(order['orderDate']);
          matchesDate = orderDateParsed.year == selectedDate!.year &&
              orderDateParsed.month == selectedDate!.month &&
              orderDateParsed.day == selectedDate!.day;
        } else if (selectedDate != null && order['orderDate'] == null) {
          matchesDate = false;
        }

        String status = (order['status'] ?? 'PENDING').toString().toUpperCase();
        bool matchesStatus = activeFilter == "TOUS" || status == activeFilter;

        // Sans le droit « Consulter les ventes » : seulement ses propres commandes
        final bool visible = Droits.peut(Droits.ventesHistorique) || order['userId'] == _monId;

        return visible && matchesSearch && matchesDate && matchesStatus;
      }).toList();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        // 🛠️ Forçage explicite du bouton de retour à gauche pour éviter qu'il ne disparaisse
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: AppColors.ink),
          onPressed: () {
            if (Navigator.canPop(context)) {
              Navigator.pop(context);
            } else {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (context) => const HomeScreen()),
                    (route) => false,
              );
            }
          },
        ),
        titleSpacing: 0,
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Text("Ventes"),
          Text(
            _pendingOrdersCount > 0 ? "$_pendingOrdersCount non réglée(s) en attente" : (widget.structureName ?? ""),
            style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w500,
                color: _pendingOrdersCount > 0 ? AppColors.warning : AppColors.muted),
          ),
        ]),
        backgroundColor: Colors.white,
        elevation: 0,
        actions: [
          // Bouton d'accès direct au HomeScreen
          IconButton(
            icon: const Icon(Icons.home_outlined),
            tooltip: "Accueil",
            onPressed: () {
              Navigator.pushAndRemoveUntil(
                context,
                MaterialPageRoute(builder: (context) => const HomeScreen()),
                    (route) => false,
              );
            },
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          _buildTopBar(),
          Expanded(
            child: isLoading ? const Center(child: CircularProgressIndicator()) :
            filteredOrders.isEmpty ? const Center(child: Text("Aucune commande trouvée pour cette date")) :
            ListView.separated(
              padding: const EdgeInsets.all(16),
              separatorBuilder: (_, __) => const SizedBox(height: 12),
              itemCount: filteredOrders.length,
              itemBuilder: (context, index) => _buildOrderTile(filteredOrders[index]),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    String dateButtonText = selectedDate == null
        ? "Toutes les dates"
        : DateFormat('dd/MM/yyyy').format(selectedDate!);

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: "Rechercher...",
                    prefixIcon: const Icon(Icons.search),
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    filled: true,
                    fillColor: AppColors.background,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Bouton Calendrier / Filtre de date
              IconButton.filled(
                onPressed: () async {
                  DateTime? picked = await showDatePicker(
                    context: context,
                    initialDate: selectedDate ?? DateTime.now(),
                    firstDate: DateTime(2022),
                    lastDate: DateTime(2030),
                  );
                  if (picked != null) {
                    setState(() => selectedDate = picked);
                    _applyFilters();
                  }
                },
                icon: const Icon(Icons.calendar_month),
                style: IconButton.styleFrom(backgroundColor: AppColors.primary),
              ),
              // Bouton optionnel pour effacer le filtre de date et voir toutes les dates
              if (selectedDate != null) ...[
                const SizedBox(width: 4),
                IconButton(
                  onPressed: () {
                    setState(() => selectedDate = null);
                    _applyFilters();
                  },
                  icon: const Icon(Icons.clear, color: AppColors.muted),
                  tooltip: "Voir toutes les dates",
                ),
              ],
            ],
          ),
          const SizedBox(height: 8),
          // Indicateur visuel de la date sélectionnée
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(left: 4.0),
              child: Text(
                selectedDate == null ? "Toutes les dates" : "Ventes du $dateButtonText",
                style: const TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w500),
              ),
            ),
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ["TOUS", "COMPLETED", "PENDING", "CANCELLED"].map((f) => Padding(
                padding: const EdgeInsets.only(right: 8),
                child: ChoiceChip(
                  label: Text(f == "TOUS" ? "Toutes" : _libelleStatut(f)),
                  selected: activeFilter == f,
                  showCheckmark: false,
                  selectedColor: AppColors.primary,
                  labelStyle: TextStyle(
                      color: activeFilter == f ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                  side: BorderSide(color: activeFilter == f ? AppColors.primary : AppColors.border),
                  onSelected: (_) { setState(() => activeFilter = f); _applyFilters(); },
                ),
              )).toList(),
            ),
          ),
        ],
      ),
    );
  }

  static String _libelleStatut(String s) => switch (s) {
        'COMPLETED' => 'Payée',
        'PENDING' => 'Non réglée',
        'CANCELLED' => 'Annulée',
        _ => s,
      };

  Widget _pastilleStatut(String s) {
    final (Color fond, Color texte) = switch (s) {
      'COMPLETED' => (AppColors.successSoft, AppColors.success),
      'PENDING' => (AppColors.warningSoft, AppColors.warning),
      'CANCELLED' => (AppColors.dangerSoft, AppColors.danger),
      _ => (AppColors.surfaceAlt, AppColors.muted),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(20)),
      child: Text(_libelleStatut(s), style: TextStyle(color: texte, fontSize: 11, fontWeight: FontWeight.w700)),
    );
  }

  Widget _buildOrderTile(dynamic order) {
    String status = (order['status'] ?? 'PENDING').toString().toUpperCase();

    // Correction de l'affichage du montant
    // Montant total de la vente = déjà payé (totalAmount) + reste dû (totalCredit).
    // Avant : `totalCredit ?? totalAmount` affichait 0 FCFA pour une vente payée (crédit à 0, pas null).
    double nombre(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0.0;
    final double displayAmount = nombre(order['totalAmount']) + nombre(order['totalCredit']);

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
      child: Column(
        children: [
          Row(
            children: [
              Container(padding: const EdgeInsets.all(10), decoration: BoxDecoration(color: AppColors.primarySoft, borderRadius: BorderRadius.circular(12)), child: const Icon(Icons.receipt_long, color: AppColors.primary)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(order['customerName'] ?? "Inconnu", style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
                    Text(order['orderDate'] != null ? DateFormat('dd MMM yyyy HH:mm').format(DateTime.parse(order['orderDate'])) : "", style: TextStyle(color: AppColors.muted)),
                    if (order['regleParNom'] != null)
                      Text("Encaissée par ${order['regleParNom']}${order['valideParQr'] == true ? ' (QR)' : ''}",
                          style: TextStyle(color: AppColors.muted, fontSize: 12)),
                    if (status == 'CANCELLED' && order['annuleeParNom'] != null)
                      Text("Annulée par ${order['annuleeParNom']}", style: const TextStyle(color: AppColors.danger, fontSize: 12)),
                    if (order['validationSignalee'] == true)
                      const Text("Code QR refusé à la synchronisation : à vérifier",
                          style: TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w600)),
                  ],
                ),
              ),
              Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Text(fcfa(displayAmount), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                const SizedBox(height: 4),
                _pastilleStatut(status),
              ])
            ],
          ),
          const Divider(height: 24),
          Wrap(
            alignment: WrapAlignment.end,
            spacing: 8,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(onPressed: () => _afficherDetail(order), icon: const Icon(Icons.list_alt, size: 16), label: const Text("Détail")),
              OutlinedButton.icon(onPressed: () => _printReceipt(order), icon: const Icon(Icons.print, size: 16), label: const Text("Reçu")),
              if (status == 'PENDING' && Droits.peut(Droits.caisse)) FilledButton.icon(onPressed: () => _showSettleDialog(order), style: FilledButton.styleFrom(backgroundColor: AppColors.info), icon: const Icon(Icons.attach_money, size: 16), label: const Text("Régler")),
              // Vendeur sans droit Encaisser : sa commande passe à « réglée » avec le QR du caissier
              if (status == 'PENDING' && !Droits.peut(Droits.caisse) && Droits.peut(Droits.venteCredit) && order['userId'] == _monId)
                FilledButton.icon(onPressed: () => _showSettleDialog(order, parQr: true), style: FilledButton.styleFrom(backgroundColor: AppColors.info), icon: const Icon(Icons.qr_code_scanner, size: 16), label: const Text("Faire valider")),
              if (_peutAnnuler(order)) OutlinedButton(onPressed: () => _cancelOrdersHandler(order), style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger, side: const BorderSide(color: AppColors.dangerSoft)), child: const Text("Annuler")),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _cancelOrdersHandler(dynamic order) async {
    await _cancelOrder(order);
  }
}