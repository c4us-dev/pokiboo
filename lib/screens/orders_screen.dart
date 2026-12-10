import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';
import 'package:pokiboo/screens/home_screen.dart';
import 'package:pokiboo/services/network_checker.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:printing/printing.dart';
import '../services/command_service.dart';
import '../services/payment_mode_service.dart';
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
      return status == 'PENDING';
    }).length;
  }

  Future<void> _fetchOrders() async {
    final prefs = await SharedPreferences.getInstance();
    final structureId = prefs.getString('selected_structure_id') ?? "";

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
  Future<void> _printReceipt(dynamic order, double amount, String method) async {
    final pdf = pw.Document();
    final orderId = order['id']?.toString() ?? "N/A";
    final List<dynamic> items = order['items'] ?? [];

    final String shopName = widget.structureName ?? "POKIBOO";

    pdf.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a6,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Center(
                child: pw.Text(
                  shopName.toUpperCase(),
                  style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold),
                ),
              ),
              pw.SizedBox(height: 4), // 👈 Retrait de "const" ici
              pw.Center(child: pw.Text("REÇU DE PAIEMENT", style: pw.TextStyle(fontSize: 14, fontWeight: pw.FontWeight.normal))),
              pw.Divider(),
              pw.Text("Client : ${order['customerName'] ?? 'Inconnu'}"),
              pw.Text("Date : ${DateFormat('dd/MM/yyyy HH:mm').format(DateTime.now())}"),
              pw.Text("Mode : $method"),
              pw.Divider(),
              ...items.map((item) {
                final double unitPrice = (item['unitPrice'] is num) ? item['unitPrice'].toDouble() : double.tryParse(item['unitPrice']?.toString() ?? '0') ?? 0.0;
                final int quantity = (item['quantity'] is num) ? item['quantity'].toInt() : int.tryParse(item['quantity']?.toString() ?? '1') ?? 1;
                final double lineTotal = unitPrice * quantity;

                return pw.Row(
                  mainAxisAlignment: pw.MainAxisAlignment.spaceBetween,
                  children: [
                    pw.Text("${item['productName'] ?? 'Produit'} (x$quantity)"),
                    pw.Text(fcfa(lineTotal)),
                  ],
                );
              }),
              pw.Divider(),
              pw.Text("Total réglé : ${fcfa(amount)}", style: pw.TextStyle(fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 10), // 👈 S'assurer qu'il n'y a pas de "const" non plus ici
              pw.Center(child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: orderId, width: 60, height: 60)),
              pw.Center(child: pw.Text("Merci pour votre confiance", style: pw.TextStyle(fontWeight: pw.FontWeight.bold))),
            ],
          );
        },
      ),
    );
    await Printing.layoutPdf(onLayout: (PdfPageFormat format) async => pdf.save());
  }

  Future<void> _cancelOrder(dynamic order) async {
    final prefs = await SharedPreferences.getInstance();
    final String? profile = prefs.getString('userProfile');

    if (profile != 'Super admin' && profile != 'Administrateur') {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Accès refusé."), backgroundColor: AppColors.danger));
      return;
    }

    bool? confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text("Confirmation"),
        content: Text("Annuler la commande de ${order['customerName'] ?? 'ce client'} ?"),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text("Non")),
          TextButton(onPressed: () => Navigator.pop(context, true), child: const Text("Oui")),
        ],
      ),
    );

    if (confirm == true) {
      await _commandService.cancelOrder(order['id']);
      await _fetchOrders();
    }
  }

  Future<void> _showSettleDialog(dynamic order) async {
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
          title: const Text("Régler le crédit"),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text("Total dû : ${fcfa(maxAmount)}"),
            const SizedBox(height: 15),
            TextField(controller: amountController, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: "Montant", border: OutlineInputBorder())),
            const SizedBox(height: 15),
            DropdownButtonFormField<String>(
              value: selectedPaymentMethod,
              items: methods.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
              onChanged: (v) => setDialogState(() => selectedPaymentMethod = v!),
            ),
          ]),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text("Annuler")),
            ElevatedButton(onPressed: () async {
              double? amount = double.tryParse(amountController.text);
              if (amount != null && amount > 0) {
                Navigator.pop(context);
                bool success = await _commandService.settleCredit(order['id'], amount, selectedPaymentMethod);
                if (success) {
                  await _printReceipt(order, amount, selectedPaymentMethod);
                  await _fetchOrders();
                }
              }
            }, child: const Text("Valider")),
          ],
        ),
      ),
    );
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

        return matchesSearch && matchesDate && matchesStatus;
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
            _pendingOrdersCount > 0 ? "$_pendingOrdersCount à crédit en attente" : (widget.structureName ?? ""),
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
        'PENDING' => 'À crédit',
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
                    Text(order['orderDate'] != null ? DateFormat('dd MMM yyyy HH:mm').format(DateTime.parse(order['orderDate'])) : "", style: TextStyle(color: AppColors.muted))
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
              OutlinedButton.icon(onPressed: () => _printReceipt(order, displayAmount, order['paymentMethod'] ?? "Espèces"), icon: const Icon(Icons.print, size: 16), label: const Text("Reçu")),
              if (status == 'PENDING') FilledButton.icon(onPressed: () => _showSettleDialog(order), style: FilledButton.styleFrom(backgroundColor: AppColors.info), icon: const Icon(Icons.attach_money, size: 16), label: const Text("Régler")),
              if (status != 'CANCELLED') OutlinedButton(onPressed: () => _cancelOrdersHandler(order), style: OutlinedButton.styleFrom(foregroundColor: AppColors.danger, side: const BorderSide(color: AppColors.dangerSoft)), child: const Text("Annuler")),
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