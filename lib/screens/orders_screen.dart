import 'modifier_commande_screen.dart';
import 'package:pokiboo/services/droits.dart';
import 'dart:async';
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
import '../services/sync_service.dart';

class OrdersScreen extends StatefulWidget {
  final String? structureName; // Nom de la boutique optionnel reçu en paramètre

  const OrdersScreen({super.key, this.structureName});

  @override
  State<OrdersScreen> createState() => _OrdersScreenState();
}

class _OrdersScreenState extends State<OrdersScreen> with WidgetsBindingObserver {
  final CommandService _commandService = CommandService();
  final DatabaseHelper _dbHelper = DatabaseHelper();
  final TextEditingController _searchController = TextEditingController();

  List<dynamic> allOrders = [];
  List<dynamic> filteredOrders = [];
  bool isLoading = true;
  String activeFilter = "TOUS";
  String? _monId;
  /// Dernière relecture des droits (l'ouverture de l'écran compte : relus à l'accueil).
  DateTime _droitsLe = DateTime.now();
  String _structureId = "";

  /// Mise à jour automatique : toutes les 10 s tant que l'écran est ouvert, et au retour dans l'app.
  static const _intervalle = Duration(seconds: 10);
  Timer? _minuteur;
  bool _rafraichit = false;
  bool _enLigne = true;
  DateTime? _majLe;
  Set<String> _idsConnus = {};
  bool _listeLue = false;
  /// Commandes à encaisser arrivées pendant que l'écran est ouvert : pastille « Nouvelle » jusqu'à leur ouverture.
  final Set<String> _nouvelles = {};
  final ScrollController _defilement = ScrollController();

  // Initialisation par défaut à la date du jour (sans l'heure pour comparer proprement les dates)
  DateTime? selectedDate = DateTime(DateTime.now().year, DateTime.now().month, DateTime.now().day);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _fetchOrders();
    _searchController.addListener(_applyFilters);
    _minuteur = Timer.periodic(_intervalle, (_) => _rafraichir());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _minuteur?.cancel();
    _searchController.dispose();
    _defilement.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _rafraichir();
  }

  bool _visible(dynamic order) => Droits.peut(Droits.ventesHistorique) || order['userId'] == _monId;
  static String _statut(dynamic order) => (order['status'] ?? 'PENDING').toString().toUpperCase();

  /// Ouverture : la liste du téléphone tout de suite, puis la liste complète du serveur.
  Future<void> _fetchOrders() async {
    final prefs = await SharedPreferences.getInstance();
    _structureId = prefs.getString('selected_structure_id') ?? "";
    _monId = prefs.getString('userId');

    if (_structureId.isEmpty) {
      if (mounted) setState(() => isLoading = false);
      return;
    }

    await _rechargerLocal(signalerNouvelles: false);
    if (mounted) setState(() => isLoading = false);

    if (await NetworkChecker.isBackendAccessible()) {
      try {
        // Caissiers de la boutique : pour vérifier leur code QR même sans connexion plus tard
        CodeValidation.actualiser(_structureId);
        final remoteData = await _commandService.getCommandsByStructure(_structureId);
        await _dbHelper.syncCommandsLocal(remoteData);
        _enLigne = true;
        _majLe = DateTime.now();
        await _rechargerLocal(signalerNouvelles: false);
      } catch (e) {
        debugPrint("⚠️ Synchro API échouée, maintien du cache : $e");
        if (mounted) setState(() => _enLigne = false);
      }
    } else if (mounted) {
      setState(() => _enLigne = false);
    }
  }

  /// Mise à jour (automatique, tirer vers le bas, ou bouton) : envoie ce qui attend, récupère les changements.
  Future<void> _rafraichir() async {
    if (_rafraichit || _structureId.isEmpty || !mounted) return;
    setState(() => _rafraichit = true);
    final change = await SyncService().rafraichirCommandes(_structureId);
    if (!mounted) return;
    final ok = change != null;
    _enLigne = ok;
    if (ok) _majLe = DateTime.now();
    // Droits relus toutes les 2 minutes (pas à chaque tour de 10 s) : un droit retiré s'applique
    // sans relancer l'application, sans réveiller la radio du téléphone trop souvent.
    var droitsChanges = false;
    if (ok && DateTime.now().difference(_droitsLe) >= const Duration(minutes: 2)) {
      _droitsLe = DateTime.now();
      droitsChanges = await Droits.rafraichir();
      if (!mounted) return;
    }
    if (change == true) {
      await _rechargerLocal(signalerNouvelles: true); // relit et refiltre
    } else if (droitsChanges) {
      _applyFilters(); // mêmes ventes, autre filtre
    }
    if (mounted) setState(() => _rafraichit = false);
  }

  Future<void> _rechargerLocal({required bool signalerNouvelles}) async {
    final data = await _dbHelper.getLocalCommands(_structureId);
    if (!mounted) return;
    final ids = data.map((o) => o['id'].toString()).toSet();
    // Nouvelles commandes à encaisser arrivées depuis la dernière mise à jour (pas les siennes)
    // Après une première lecture (même vide : la première commande du jour doit aussi être signalée)
    final arrivees = signalerNouvelles && _listeLue
        ? data.where((o) => !_idsConnus.contains(o['id'].toString()) && _statut(o) == 'PENDING'
            && o['userId'] != _monId && _visible(o)).toList()
        : <dynamic>[];
    final nouvelles = arrivees.length;
    _nouvelles.addAll(arrivees.map((o) => o['id'].toString()));
    _idsConnus = ids;
    _listeLue = true;
    setState(() {
      allOrders = data;
      _applyFilters();
    });
    if (nouvelles > 0) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(nouvelles == 1 ? "Nouvelle commande à encaisser" : "$nouvelles nouvelles commandes à encaisser"),
        backgroundColor: AppColors.warning,
        action: SnackBarAction(label: "VOIR", textColor: Colors.white, onPressed: () => _voirNouvelles(arrivees)),
      ));
    }
  }

  /// « VOIR » : montre les commandes arrivées, quels que soient la recherche, la date choisie (l'écran
  /// ouvert la veille reste sur « Aujourd'hui » d'hier) et l'endroit de la liste ; une seule : on l'ouvre.
  void _voirNouvelles(List<dynamic> arrivees) {
    if (!mounted) return;
    final jours = arrivees.map((o) => DateTime.tryParse('${o['orderDate'] ?? ''}'))
        .map((d) => d == null ? null : DateTime(d.year, d.month, d.day)).toSet();
    _searchController.removeListener(_applyFilters);
    _searchController.clear();
    _searchController.addListener(_applyFilters);
    setState(() {
      activeFilter = 'PENDING';
      selectedDate = jours.length == 1 && jours.first != null ? jours.first : null;
    });
    _applyFilters();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_defilement.hasClients) {
        _defilement.animateTo(0, duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
      }
    });
    if (arrivees.length == 1) {
      final id = arrivees.first['id'].toString();
      // Boucle simple : firstWhere(orElse:) échoue sur une List<Map> vue comme List<dynamic>
      dynamic actuelle = arrivees.first;
      for (final o in allOrders) {
        if (o['id'].toString() == id) { actuelle = o; break; }
      }
      _afficherDetail(actuelle);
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

  /// Modifier : la vendeuse sa commande tant qu'elle n'est pas validée (rien encaissé) ;
  /// le caissier (droit Encaisser) toujours, sauf commande annulée. Le serveur vérifie aussi.
  bool _peutModifier(dynamic order) {
    final status = (order['status'] ?? 'PENDING').toString().toUpperCase();
    if (status == 'CANCELLED' || order['isSynced'] == 0) return false;
    final validee = status == 'COMPLETED' || _nombre(order['totalAmount']) > 0;
    // Validée : le caissier seulement, et le jour même de la vente
    if (validee && !_duJour(order)) return false;
    if (Droits.peut(Droits.caisse)) return true;
    return status == 'PENDING' && _nombre(order['totalAmount']) <= 0 && _monId != null && order['userId'] == _monId;
  }

  static bool _duJour(dynamic order) {
    final d = DateTime.tryParse('${order['orderDate'] ?? ''}');
    if (d == null) return false;
    final n = DateTime.now();
    return d.year == n.year && d.month == n.month && d.day == n.day;
  }

  /// Le caissier a rendu au client la somme due après la modification.
  Future<void> _confirmerRestitution(dynamic order) async {
    final montant = _nombre(order['montantARestituer']);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Argent rendu au client ?"),
        content: Text("Confirmez que ${fcfa(montant)} ont été rendus au client."),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Pas encore")),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: Text("Oui, ${fcfa(montant)} rendus")),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await _commandService.confirmerRestitution('${order['id']}');
      _message("Restitution enregistrée.", ok: true);
      await _rechargerLocal(signalerNouvelles: false);
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''));
    }
  }

  Future<void> _modifier(dynamic order) async {
    final message = await Navigator.push<String>(context,
        MaterialPageRoute(builder: (_) => ModifierCommandeScreen(commande: Map<String, dynamic>.from(order))));
    if (message == null || !mounted) return;
    _message(message, ok: true);
    await _rechargerLocal(signalerNouvelles: false);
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
            if (reste > 0)
              ligne(paye > 0 ? "À récupérer chez le client" : "Reste à payer", fcfa(reste),
                  couleur: AppColors.warning, gras: true),
            if (_nombre(order['montantARestituer']) > 0)
              ligne("À restituer au client", fcfa(_nombre(order['montantARestituer'])),
                  couleur: AppColors.danger, gras: true),
          ]),
        ),
      ]),
    );
  }

  /// Contenu de la commande en plein écran (bas de l'écran), avec le client s'il est connu.
  void _afficherDetail(dynamic order) {
    if (_nouvelles.remove(order['id'].toString())) setState(() {});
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
              if (order['modifieeParNom'] != null) ...[
                const SizedBox(height: 8),
                Text("Modifiée par ${order['modifieeParNom']}", style: TextStyle(color: AppColors.muted, fontSize: 12)),
              ],
              const SizedBox(height: 16),
              Row(children: [
                Expanded(child: OutlinedButton(onPressed: () => Navigator.pop(ctx), child: const Text("Fermer"))),
                if (_peutModifier(order)) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _modifier(order);
                      },
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: const Text("Modifier"),
                    ),
                  ),
                ],
              ]),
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

  bool _correspondRecherche(dynamic order) {
    final q = _searchController.text.trim().toLowerCase();
    if (q.isEmpty) return true;
    return [order['customerName'], order['customerNum'], order['userName']]
        .any((v) => (v ?? '').toString().toLowerCase().contains(q));
  }

  bool _correspondDate(dynamic order) {
    if (selectedDate == null) return true;
    final d = DateTime.tryParse('${order['orderDate'] ?? ''}');
    return d != null && d.year == selectedDate!.year && d.month == selectedDate!.month && d.day == selectedDate!.day;
  }

  void _applyFilters() {
    setState(() {
      filteredOrders = allOrders.where((order) =>
          // Sans le droit « Voir les ventes de toute l'équipe » : seulement ses propres commandes
          _visible(order) && _correspondRecherche(order) && _correspondDate(order)
          && (activeFilter == "TOUS" || _statut(order) == activeFilter)).toList();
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
          Text(widget.structureName ?? "",
              style: const TextStyle(fontSize: 12, color: AppColors.muted, fontWeight: FontWeight.w500)),
        ]),
        actions: [
          IconButton(
            tooltip: "Mettre à jour",
            onPressed: _rafraichit ? null : _rafraichir,
            icon: _rafraichit
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2.4))
                : const Icon(Icons.refresh, color: AppColors.ink),
          ),
          IconButton(
            tooltip: "Accueil",
            icon: const Icon(Icons.home_outlined, color: AppColors.ink),
            onPressed: () => Navigator.pushAndRemoveUntil(
              context,
              MaterialPageRoute(builder: (context) => const HomeScreen()),
              (route) => false,
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: Column(
        children: [
          _buildTopBar(),
          _etatSynchro(),
          Expanded(
            child: isLoading
                ? const Center(child: CircularProgressIndicator())
                : RefreshIndicator(
                    onRefresh: _rafraichir,
                    child: filteredOrders.isEmpty
                        ? ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            children: [_listeVide()],
                          )
                        : ListView.separated(
                            controller: _defilement,
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                            separatorBuilder: (_, __) => const SizedBox(height: 12),
                            itemCount: filteredOrders.length,
                            itemBuilder: (context, index) => _buildOrderTile(filteredOrders[index]),
                          ),
                  ),
          ),
        ],
      ),
    );
  }

  /// « À jour · 08:41 », « Mise à jour… » ou « Hors connexion » : on sait si la liste est fraîche.
  Widget _etatSynchro() {
    final heure = _majLe == null ? null : DateFormat('HH:mm').format(_majLe!);
    final (IconData icone, Color couleur, String texte) = _rafraichit
        ? (Icons.sync, AppColors.info, "Mise à jour…")
        : _enLigne
            ? (Icons.cloud_done_outlined, AppColors.success, heure == null ? "À jour" : "À jour · $heure")
            : (Icons.cloud_off_outlined, AppColors.warning,
                heure == null ? "Hors connexion · données du téléphone" : "Hors connexion · dernière mise à jour $heure");
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
      child: Row(children: [
        Icon(icone, size: 16, color: couleur),
        const SizedBox(width: 6),
        Expanded(child: Text(texte, style: TextStyle(fontSize: 12, color: couleur, fontWeight: FontWeight.w600))),
        if (!_rafraichit) const Text("Tirez pour actualiser", style: TextStyle(fontSize: 11, color: AppColors.subtle)),
      ]),
    );
  }

  Widget _listeVide() => Padding(
        padding: const EdgeInsets.fromLTRB(32, 64, 32, 32),
        child: Column(children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(color: AppColors.primarySoft, shape: BoxShape.circle),
            child: const Icon(Icons.receipt_long_outlined, size: 40, color: AppColors.primary),
          ),
          const SizedBox(height: 14),
          Text(
            activeFilter == 'TOUS' ? "Aucune vente" : "Aucune vente « ${_libelleStatut(activeFilter)} »",
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
          ),
          const SizedBox(height: 4),
          Text(selectedDate == null ? "Sur toutes les dates" : "Le ${DateFormat('dd/MM/yyyy').format(selectedDate!)}",
              style: const TextStyle(color: AppColors.muted)),
        ]),
      );

  Widget _buildTopBar() {
    final aujourdhui = DateTime.now();
    final estAujourdhui = selectedDate != null && selectedDate!.year == aujourdhui.year
        && selectedDate!.month == aujourdhui.month && selectedDate!.day == aujourdhui.day;
    final libelleDate = selectedDate == null
        ? "Toutes les dates"
        : estAujourdhui ? "Aujourd'hui" : DateFormat('dd/MM/yyyy').format(selectedDate!);

    // Compteurs par statut, sur la date et la recherche en cours
    int compte(String f) => allOrders.where((o) => _visible(o) && _correspondDate(o) && _correspondRecherche(o)
        && (f == 'TOUS' || _statut(o) == f)).length;

    return Container(
      color: Colors.white,
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Column(
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  decoration: InputDecoration(
                    hintText: "Nom du client…",
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                    filled: true,
                    fillColor: AppColors.background,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              // Date : touchez pour en choisir une autre, la croix revient à toutes les dates
              InputChip(
                avatar: const Icon(Icons.calendar_month, size: 18, color: AppColors.primary),
                label: Text(libelleDate, style: const TextStyle(fontWeight: FontWeight.w700)),
                onPressed: () async {
                  final picked = await showDatePicker(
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
                onDeleted: selectedDate == null ? null : () {
                  setState(() => selectedDate = null);
                  _applyFilters();
                },
                deleteButtonTooltipMessage: "Voir toutes les dates",
                backgroundColor: AppColors.primarySoft,
                side: BorderSide.none,
              ),
            ],
          ),
          const SizedBox(height: 10),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: ["TOUS", "PENDING", "COMPLETED", "CANCELLED"].map((f) {
                final choisi = activeFilter == f;
                final n = compte(f);
                final alerte = f == 'PENDING' && n > 0;
                return Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Row(mainAxisSize: MainAxisSize.min, children: [
                      Text(f == "TOUS" ? "Toutes" : _libelleStatut(f)),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
                        decoration: BoxDecoration(
                          color: choisi ? Colors.white.withValues(alpha: 0.25) : (alerte ? AppColors.warning : AppColors.surfaceAlt),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text("$n", style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w800,
                            color: choisi || alerte ? Colors.white : AppColors.inkSoft)),
                      ),
                    ]),
                    selected: choisi,
                    showCheckmark: false,
                    selectedColor: AppColors.primary,
                    labelStyle: TextStyle(color: choisi ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                    side: BorderSide(color: choisi ? AppColors.primary : AppColors.border),
                    onSelected: (_) { setState(() => activeFilter = f); _applyFilters(); },
                  ),
                );
              }).toList(),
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
    final status = _statut(order);
    final double paye = _nombre(order['totalAmount']);
    final double reste = _nombre(order['totalCredit']);
    final items = (order['items'] as List?) ?? const [];
    final nbArticles = items.fold<int>(0, (n, it) => n + _nombre(it['quantity']).toInt());
    final apercu = items.map((it) => it['productName'] ?? 'Article').take(3).join(', ');
    final client = (order['customerName'] ?? '').toString().trim();
    final date = DateTime.tryParse('${order['orderDate'] ?? ''}');
    final couleur = switch (status) {
      'COMPLETED' => AppColors.success,
      'PENDING' => AppColors.warning,
      'CANCELLED' => AppColors.danger,
      _ => AppColors.subtle,
    };
    final peutRegler = status == 'PENDING' && Droits.peut(Droits.caisse);
    // Vendeur sans droit Encaisser : sa commande passe à « réglée » avec le QR du caissier
    final faireValider = status == 'PENDING' && !Droits.peut(Droits.caisse)
        && Droits.peut(Droits.venteCredit) && order['userId'] == _monId;

    Widget info(String texte, {Color couleur = AppColors.muted, FontWeight poids = FontWeight.w500}) =>
        Text(texte, style: TextStyle(color: couleur, fontSize: 12, fontWeight: poids));

    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(AppSpace.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => _afficherDetail(order),
        child: Container(
          decoration: BoxDecoration(
            border: Border(left: BorderSide(color: couleur, width: 5)),
          ),
          padding: const EdgeInsets.fromLTRB(14, 14, 14, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(client.isEmpty ? "Client de passage" : client,
                        maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16,
                            color: client.isEmpty ? AppColors.inkSoft : AppColors.ink)),
                    const SizedBox(height: 2),
                    info([
                      if (date != null) DateFormat('HH:mm').format(date),
                      if ((order['userName'] ?? '').toString().isNotEmpty) "par ${order['userName']}",
                    ].join(' · ')),
                  ]),
                ),
                const SizedBox(width: 8),
                Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Text(fcfa(paye + reste), style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 17)),
                  const SizedBox(height: 4),
                  _pastilleStatut(status),
                  if (_nouvelles.contains(order['id'].toString())) ...[
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(color: AppColors.primary, borderRadius: BorderRadius.circular(20)),
                      child: const Text("Nouvelle", style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                  ],
                ]),
              ]),
              const SizedBox(height: 10),
              Row(children: [
                const Icon(Icons.shopping_bag_outlined, size: 16, color: AppColors.subtle),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    "$nbArticles article${nbArticles > 1 ? 's' : ''}${apercu.isEmpty ? '' : ' · $apercu'}${items.length > 3 ? '…' : ''}",
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: AppColors.inkSoft, fontSize: 13),
                  ),
                ),
              ]),
              // Commande déjà payée en partie (ou modifiée après paiement) : ce qu'il faut encore demander
              if (status == 'PENDING' && paye > 0) ...[
                const SizedBox(height: 8),
                _bandeau(Icons.call_received_rounded, "À récupérer chez le client", fcfa(reste),
                    "Déjà payé ${fcfa(paye)}", AppColors.warning, AppColors.warningSoft),
              ],
              // Modifiée à la baisse après paiement : argent à rendre, jusqu'à confirmation du caissier
              if (_nombre(order['montantARestituer']) > 0 && status != 'CANCELLED') ...[
                const SizedBox(height: 8),
                _bandeau(Icons.call_made_rounded, "À restituer au client", fcfa(_nombre(order['montantARestituer'])),
                    "Le total a baissé après le paiement", AppColors.danger, AppColors.dangerSoft,
                    action: Droits.peut(Droits.caisse)
                        ? TextButton(onPressed: () => _confirmerRestitution(order), child: const Text("Rendu"))
                        : null),
              ],
              if (order['regleParNom'] != null) ...[
                const SizedBox(height: 4),
                info("Encaissée par ${order['regleParNom']}${order['valideParQr'] == true ? ' (QR)' : ''}"),
              ],
              if (order['modifieeParNom'] != null && status != 'CANCELLED') ...[
                const SizedBox(height: 4),
                info("Modifiée par ${order['modifieeParNom']}"),
              ],
              if (status == 'CANCELLED' && order['annuleeParNom'] != null) ...[
                const SizedBox(height: 4),
                info("Annulée par ${order['annuleeParNom']}", couleur: AppColors.danger),
              ],
              if (order['validationSignalee'] == true) ...[
                const SizedBox(height: 4),
                info("Code QR refusé à la synchronisation : à vérifier", couleur: AppColors.danger, poids: FontWeight.w700),
              ],
              if (order['isSynced'] == 0) ...[
                const SizedBox(height: 4),
                info("En attente d'envoi (hors connexion)", couleur: AppColors.info),
              ],
              const SizedBox(height: 12),
              // Bouton principal sur toute la largeur, puis les petites actions : rien ne se coupe
              if (peutRegler || faireValider) ...[
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: () => _showSettleDialog(order, parQr: faireValider),
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      minimumSize: const Size(0, 46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    icon: Icon(faireValider ? Icons.qr_code_scanner : Icons.payments_outlined, size: 20),
                    label: Text(faireValider ? "Faire valider" : "Encaisser ${fcfa(reste)}",
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                _actionRonde(Icons.list_alt, "Détail", () => _afficherDetail(order)),
                if (_peutModifier(order)) _actionRonde(Icons.edit_outlined, "Modifier", () => _modifier(order)),
                _actionRonde(Icons.print_outlined, "Reçu", () => _printReceipt(order)),
                if (_peutAnnuler(order))
                  _actionRonde(Icons.close, "Annuler", () => _cancelOrdersHandler(order), couleur: AppColors.danger),
              ]),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bandeau(IconData icone, String titre, String montant, String detail, Color couleur, Color fond,
          {Widget? action}) =>
      Container(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(12)),
        child: Row(children: [
          Icon(icone, color: couleur, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text("$titre : $montant", style: TextStyle(color: couleur, fontWeight: FontWeight.w800, fontSize: 14)),
              Text(detail, style: TextStyle(color: couleur, fontSize: 12)),
            ]),
          ),
          if (action != null) action,
        ]),
      );

  Widget _actionRonde(IconData icone, String libelle, VoidCallback onTap, {Color couleur = AppColors.inkSoft}) =>
      Padding(
        padding: const EdgeInsets.only(left: 4),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(12),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Icon(icone, size: 22, color: couleur),
              const SizedBox(height: 2),
              Text(libelle, style: TextStyle(fontSize: 11, color: couleur, fontWeight: FontWeight.w600)),
            ]),
          ),
        ),
      );

  Future<void> _cancelOrdersHandler(dynamic order) async {
    await _cancelOrder(order);
  }
}