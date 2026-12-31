import 'package:flutter/material.dart';

import '../services/command_service.dart';
import '../services/database/database_helper.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';

/// Modification des articles d'une commande : quantités, articles retirés ou ajoutés.
/// Les articles déjà vendus gardent leur prix ; les nouveaux prennent le prix du catalogue.
/// En bas, l'effet sur le paiement : reste à encaisser ou somme à rendre au client.
class ModifierCommandeScreen extends StatefulWidget {
  final Map<String, dynamic> commande;

  const ModifierCommandeScreen({super.key, required this.commande});

  @override
  State<ModifierCommandeScreen> createState() => _ModifierCommandeScreenState();
}

class _Ligne {
  final String? productId;
  final String nom;
  final double prix;
  int quantite;
  final int quantiteAvant;

  _Ligne(this.productId, this.nom, this.prix, this.quantite, {this.quantiteAvant = 0});
}

class _ModifierCommandeScreenState extends State<ModifierCommandeScreen> {
  final _lignes = <_Ligne>[];
  bool _envoi = false;

  static double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0.0;

  Map<String, dynamic> get _c => widget.commande;
  double get _paye => _n(_c['totalAmount']);
  double get _totalAvant => _paye + _n(_c['totalCredit']);
  double get _total => _lignes.fold(0.0, (t, l) => t + l.prix * l.quantite);
  double get _dejaARendre => _n(_c['montantARestituer']);

  /// Après modification : ce qu'il faudra récupérer chez le client et ce qu'il faudra lui rendre
  /// (une somme pas encore rendue couvre d'abord une hausse, comme sur le serveur).
  (double, double) get _ecarts {
    final ecart = _total - _paye;
    if (ecart >= 0) {
      final compense = ecart < _dejaARendre ? ecart : _dejaARendre;
      return (ecart - compense, _dejaARendre - compense);
    }
    return (0, _dejaARendre - ecart);
  }

  bool get _validee => (_c['status'] ?? '').toString().toUpperCase() == 'COMPLETED' || _paye > 0;

  bool get _change {
    final avant = <String, int>{};
    for (final it in (_c['items'] as List? ?? const [])) {
      final k = '${it['productId'] ?? it['productName']}';
      avant[k] = (avant[k] ?? 0) + _n(it['quantity']).toInt();
    }
    final apres = <String, int>{};
    for (final l in _lignes) {
      if (l.quantite <= 0) continue;
      final k = l.productId ?? l.nom;
      apres[k] = (apres[k] ?? 0) + l.quantite;
    }
    if (avant.length != apres.length) return true;
    return avant.entries.any((e) => apres[e.key] != e.value);
  }

  @override
  void initState() {
    super.initState();
    for (final it in (_c['items'] as List? ?? const [])) {
      final q = _n(it['quantity']).toInt();
      _lignes.add(_Ligne(it['productId']?.toString(), '${it['productName'] ?? 'Article'}', _n(it['unitPrice']), q,
          quantiteAvant: q));
    }
  }

  Future<void> _ajouter() async {
    final produits = await DatabaseHelper().getProductsByStructureLocal('${_c['codeStructure'] ?? ''}');
    if (!mounted) return;
    final choisi = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _ChoixProduit(produits: produits),
    );
    if (choisi == null) return;
    setState(() {
      final id = choisi['id']?.toString();
      final deja = _lignes.where((l) => l.productId != null && l.productId == id).firstOrNull;
      if (deja != null) {
        deja.quantite++;
      } else {
        _lignes.add(_Ligne(id, '${choisi['productName'] ?? 'Article'}', _n(choisi['productPrice']), 1));
      }
    });
  }

  Future<void> _enregistrer() async {
    final (aRecuperer, aRendre) = _ecarts;
    if (aRendre > _dejaARendre) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text("Argent à rendre au client"),
          content: Text("Le client a déjà payé ${fcfa(_paye)}. Avec le nouveau total de ${fcfa(_total)}, "
              "il faudra lui rendre ${fcfa(aRendre)}. La somme restera indiquée sur la commande "
              "jusqu'à ce que le caissier confirme l'avoir rendue."),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Retour")),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text("Enregistrer")),
          ],
        ),
      );
      if (ok != true) return;
    }
    setState(() => _envoi = true);
    try {
      await CommandService().modifierCommande('${_c['id']}', [
        for (final l in _lignes)
          if (l.quantite > 0)
            {'productId': l.productId, 'productName': l.nom, 'quantity': l.quantite, 'unitPrice': l.prix},
      ]);
      if (!mounted) return;
      Navigator.pop(
          context,
          aRendre > 0
              ? "Commande modifiée · ${fcfa(aRendre)} à restituer au client"
              : aRecuperer > 0 && _paye > 0
                  ? "Commande modifiée · ${fcfa(aRecuperer)} à récupérer chez le client"
                  : "Commande modifiée");
    } catch (e) {
      if (!mounted) return;
      setState(() => _envoi = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.danger));
    }
  }

  @override
  Widget build(BuildContext context) {
    final client = (_c['customerName'] ?? '').toString().trim();
    final visibles = _lignes.where((l) => l.quantite > 0 || l.quantiteAvant > 0).toList();
    final vide = _lignes.every((l) => l.quantite <= 0);
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text("Modifier la commande")),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 24), children: [
        Text(client.isEmpty ? "Client de passage" : client,
            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
        Text("Vendue par ${_c['userName'] ?? '—'}", style: const TextStyle(color: AppColors.muted)),
        if (_validee) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: AppColors.infoSoft, borderRadius: BorderRadius.circular(12)),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Icon(Icons.info_outline, color: AppColors.info, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                    "Déjà encaissé : ${fcfa(_paye)}. Si le total change, la différence sera à récupérer "
                    "chez le client ou à lui restituer. Modifiable aujourd'hui seulement.",
                    style: const TextStyle(color: AppColors.info, fontSize: 13)),
              ),
            ]),
          ),
        ],
        const SizedBox(height: 14),
        Container(
          decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(AppSpace.radius),
              border: Border.all(color: AppColors.border)),
          child: Column(children: [
            for (final l in visibles) ...[
              _ligne(l),
              if (l != visibles.last) const Divider(height: 1),
            ],
            if (visibles.isEmpty)
              const Padding(padding: EdgeInsets.all(16), child: Text("Aucun article", style: TextStyle(color: AppColors.muted))),
          ]),
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: _envoi ? null : _ajouter,
          style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          icon: const Icon(Icons.add),
          label: const Text("Ajouter un article", style: TextStyle(fontWeight: FontWeight.w700)),
        ),
        if (vide) ...[
          const SizedBox(height: 10),
          const Text("Une commande garde au moins un article. Pour tout retirer, annulez la commande.",
              style: TextStyle(color: AppColors.danger, fontSize: 13)),
        ],
      ]),
      bottomNavigationBar: _resume(vide),
    );
  }

  Widget _ligne(_Ligne l) {
    final retiree = l.quantite <= 0;
    Widget bouton(IconData icone, VoidCallback? onTap) => InkWell(
          onTap: _envoi ? null : onTap,
          borderRadius: BorderRadius.circular(10),
          child: Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(border: Border.all(color: AppColors.border), borderRadius: BorderRadius.circular(10)),
            child: Icon(icone, size: 20, color: onTap == null ? AppColors.subtle : AppColors.ink),
          ),
        );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(children: [
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(l.nom,
                style: TextStyle(
                    fontWeight: FontWeight.w700,
                    decoration: retiree ? TextDecoration.lineThrough : null,
                    color: retiree ? AppColors.muted : AppColors.ink)),
            Text(
                retiree
                    ? "Retiré · ${fcfa(l.prix)} l'unité"
                    : "${fcfa(l.prix)} × ${l.quantite} = ${fcfa(l.prix * l.quantite)}",
                style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            if (l.quantiteAvant == 0)
              const Text("Nouvel article", style: TextStyle(color: AppColors.success, fontSize: 12, fontWeight: FontWeight.w700))
            else if (!retiree && l.quantite != l.quantiteAvant)
              Text("Avant : ${l.quantiteAvant}", style: const TextStyle(color: AppColors.warning, fontSize: 12, fontWeight: FontWeight.w700)),
          ]),
        ),
        if (retiree)
          TextButton(
              onPressed: _envoi ? null : () => setState(() => l.quantite = l.quantiteAvant > 0 ? l.quantiteAvant : 1),
              child: const Text("Remettre"))
        else ...[
          bouton(l.quantite == 1 ? Icons.delete_outline : Icons.remove, () => setState(() => l.quantite--)),
          SizedBox(
              width: 40,
              child: Text('${l.quantite}',
                  textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          bouton(Icons.add, () => setState(() => l.quantite++)),
        ],
      ]),
    );
  }

  Widget _resume(bool vide) {
    final total = _total;
    final (aRecuperer, aRendre) = _ecarts;
    Widget ligne(String a, String b, {Color couleur = AppColors.ink, bool gras = false}) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 2),
          child: Row(children: [
            Expanded(child: Text(a, style: TextStyle(color: couleur, fontWeight: gras ? FontWeight.w800 : FontWeight.w500))),
            Text(b, style: TextStyle(color: couleur, fontWeight: gras ? FontWeight.w900 : FontWeight.w600, fontSize: gras ? 17 : 14)),
          ]),
        );
    return SafeArea(
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        decoration: const BoxDecoration(color: AppColors.surface, border: Border(top: BorderSide(color: AppColors.border))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          if (total != _totalAvant) ligne("Avant", fcfa(_totalAvant), couleur: AppColors.muted),
          ligne("Nouveau total", fcfa(total), gras: true),
          if (_paye > 0) ligne("Déjà payé", fcfa(_paye), couleur: AppColors.muted),
          if (_paye > 0 && aRecuperer > 0)
            ligne("À récupérer chez le client", fcfa(aRecuperer), couleur: AppColors.warning, gras: true),
          if (aRendre > 0) ligne("À restituer au client", fcfa(aRendre), couleur: AppColors.danger, gras: true),
          const SizedBox(height: 10),
          FilledButton(
            onPressed: _envoi || vide || !_change ? null : _enregistrer,
            style: FilledButton.styleFrom(
                backgroundColor: AppColors.primary,
                minimumSize: const Size.fromHeight(50),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
            child: _envoi
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                : const Text("Enregistrer les modifications", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          ),
        ]),
      ),
    );
  }
}

/// Liste des produits du business, avec recherche.
class _ChoixProduit extends StatefulWidget {
  final List<Map<String, dynamic>> produits;

  const _ChoixProduit({required this.produits});

  @override
  State<_ChoixProduit> createState() => _ChoixProduitState();
}

class _ChoixProduitState extends State<_ChoixProduit> {
  String _q = '';

  @override
  Widget build(BuildContext context) {
    final liste = widget.produits
        .where((p) => '${p['productName'] ?? ''}'.toLowerCase().contains(_q.toLowerCase()))
        .toList()
      ..sort((a, b) => '${a['productName']}'.compareTo('${b['productName']}'));
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
        child: SizedBox(
          height: MediaQuery.of(context).size.height * 0.75,
          child: Column(children: [
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 18, 20, 8),
              child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text("Ajouter un article", style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800))),
            ),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: TextField(
                autofocus: false,
                onChanged: (v) => setState(() => _q = v.trim()),
                decoration: const InputDecoration(
                    prefixIcon: Icon(Icons.search), hintText: "Rechercher un produit", border: OutlineInputBorder()),
              ),
            ),
            const SizedBox(height: 8),
            Expanded(
              child: liste.isEmpty
                  ? const Center(child: Text("Aucun produit", style: TextStyle(color: AppColors.muted)))
                  : ListView.separated(
                      itemCount: liste.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (_, i) {
                        final p = liste[i];
                        final stock = (p['productQte'] is num) ? (p['productQte'] as num).round() : null;
                        return ListTile(
                          title: Text('${p['productName'] ?? 'Article'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: stock == null ? null : Text("$stock en stock"),
                          trailing: Text(fcfa((p['productPrice'] as num?)?.toDouble() ?? 0),
                              style: const TextStyle(fontWeight: FontWeight.w800)),
                          onTap: () => Navigator.pop(context, p),
                        );
                      },
                    ),
            ),
          ]),
        ),
      ),
    );
  }
}
