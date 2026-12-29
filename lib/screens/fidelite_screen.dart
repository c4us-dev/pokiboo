import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';

import '../services/fidelite_service.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';

/// Programme de fidélité du business (espace administration) : réglage de la ristourne des vendeurs, et ce qui
/// revient à chacun en fin de mois (salaire de base + ristourne). Les points des clients ne sont pas encore affichés.
class FideliteScreen extends StatelessWidget {
  final String structureId;
  final String structureName;

  const FideliteScreen({super.key, required this.structureId, required this.structureName});

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          title: const Text('Fidélité & Récompenses'),
          bottom: const TabBar(
            labelColor: AppColors.primary,
            indicatorColor: AppColors.primary,
            unselectedLabelColor: AppColors.muted,
            tabs: [Tab(text: 'Réglages'), Tab(text: 'À verser')],
          ),
        ),
        body: TabBarView(children: [
          _Reglages(structureId: structureId),
          _Ristournes(structureId: structureId),
        ]),
      ),
    );
  }
}

const double _exemple = 10000;
String _texte(dynamic v) => v == null ? '' : (v is num && v == v.roundToDouble() ? '${v.round()}' : '$v');
double? _lire(String t) => double.tryParse(t.replaceAll(' ', '').replaceAll(' ', '').replaceAll(',', '.'));

// ---------------------------------------------------------------- Réglages

class _Reglages extends StatefulWidget {
  final String structureId;
  const _Reglages({required this.structureId});

  @override
  State<_Reglages> createState() => _ReglagesState();
}

class _ReglagesState extends State<_Reglages> with AutomaticKeepAliveClientMixin {
  final _service = FideliteService();
  final _pourcentage = TextEditingController();
  final _pointsTranche = TextEditingController();
  final _tranche = TextEditingController();
  final _minimum = TextEditingController();
  final _taux = TextEditingController();
  bool _chargement = true;
  bool _enregistrement = false;
  bool _inclus = true;
  bool _horsLigne = false;
  bool _points = false;
  bool _ristourne = false;
  String _mode = 'POURCENTAGE';

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    for (final c in [_pourcentage, _pointsTranche, _tranche, _minimum, _taux]) {
      c.addListener(() => setState(() {}));
    }
    _charger();
  }

  @override
  void dispose() {
    for (final c in [_pourcentage, _pointsTranche, _tranche, _minimum, _taux]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _charger() async {
    final r = await _service.lire(widget.structureId);
    if (!mounted) return;
    setState(() {
      _chargement = false;
      _horsLigne = r == null;
      if (r == null) return;
      _inclus = r['inclusDansLAbonnement'] != false;
      _points = r['pointsActifs'] == true;
      _ristourne = r['ristourneActive'] == true;
      _mode = r['modePoints'] == 'MONTANT' ? 'MONTANT' : 'POURCENTAGE';
      _pourcentage.text = _texte(r['pourcentagePoints']);
      _pointsTranche.text = _texte(r['pointsParTranche']);
      _tranche.text = _texte(r['montantTranche']);
      _minimum.text = _texte(r['montantMinimum']);
      _taux.text = _texte(r['tauxRistourne']);
    });
  }

  Map<String, dynamic> get _reglages => {
        'pointsActifs': _points,
        'modePoints': _mode,
        'pourcentagePoints': _lire(_pourcentage.text),
        'pointsParTranche': _lire(_pointsTranche.text),
        'montantTranche': _lire(_tranche.text),
        'montantMinimum': _lire(_minimum.text) ?? 0,
        'ristourneActive': _ristourne,
        'tauxRistourne': _lire(_taux.text) ?? 0,
      };

  Future<void> _enregistrer() async {
    FocusScope.of(context).unfocus();
    setState(() => _enregistrement = true);
    try {
      await _service.enregistrer(widget.structureId, _reglages);
      _message('Programme de fidélité enregistré ✅');
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''), erreur: true);
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  void _message(String texte, {bool erreur = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(texte), backgroundColor: erreur ? AppColors.danger : AppColors.success),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_chargement) return const Center(child: CircularProgressIndicator());
    if (_horsLigne) {
      return _Etat(icone: Icons.wifi_off_rounded, titre: 'Hors connexion', texte: 'Connectez-vous pour régler le programme de fidélité.', onReessayer: () {
        setState(() => _chargement = true);
        _charger();
      });
    }
    if (!_inclus) {
      return const _Etat(
        icone: Icons.card_giftcard_rounded,
        titre: 'Non inclus dans votre abonnement',
        texte: "Le programme de fidélité fait partie des abonnements supérieurs. Changez d'abonnement depuis Mon espace.",
      );
    }
    final ristourne = _exemple * (_lire(_taux.text) ?? 0) / 100;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
      children: [
        _Bloc(
          icone: Icons.payments_rounded,
          couleur: AppColors.success,
          titre: 'Ristourne des vendeurs',
          texte: 'Le vendeur qui enregistre une vente reçoit ce pourcentage de ce qui est encaissé (à crédit : au fur et à mesure des règlements), ajouté à son salaire de base en fin de mois.',
          actif: _ristourne,
          onChange: (v) => setState(() => _ristourne = v),
          contenu: [
            _Saisie(controller: _taux, label: 'Pourcentage de chaque vente (%)'),
            const SizedBox(height: 12),
            _Exemple(
              texte: 'pour une vente de ${fcfa(_exemple)}, le vendeur reçoit ${fcfa(ristourne)} une fois la vente payée.',
              aide: "Le taux s'applique aux nouvelles ventes ; les ventes passées gardent celui du jour de la vente.",
            ),
          ],
        ),
        const SizedBox(height: 20),
        SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: _enregistrement ? null : _enregistrer,
            child: _enregistrement
                ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Text('ENREGISTRER LE PROGRAMME'),
          ),
        ),
      ],
    );
  }
}

class _Bloc extends StatelessWidget {
  final IconData icone;
  final Color couleur;
  final String titre;
  final String texte;
  final bool actif;
  final ValueChanged<bool> onChange;
  final List<Widget> contenu;

  const _Bloc({required this.icone, required this.couleur, required this.titre, required this.texte,
      required this.actif, required this.onChange, required this.contenu});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.border)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: couleur.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(12)),
            child: Icon(icone, color: couleur),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(titre, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink)),
              const SizedBox(height: 2),
              Text(texte, style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
            ]),
          ),
          Switch(value: actif, onChanged: onChange, activeThumbColor: Colors.white, activeTrackColor: AppColors.primary),
        ]),
        if (actif) ...[const SizedBox(height: 16), ...contenu],
      ]),
    );
  }
}

class _Saisie extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  const _Saisie({required this.controller, required this.label});

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,\s]'))],
      decoration: InputDecoration(labelText: label),
    );
  }
}

class _Exemple extends StatelessWidget {
  final String texte;
  final String aide;
  const _Exemple({required this.texte, required this.aide});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Exemple : $texte', style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
        const SizedBox(height: 4),
        Text(aide, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
      ]),
    );
  }
}

class _Etat extends StatelessWidget {
  final IconData icone;
  final String titre;
  final String texte;
  final VoidCallback? onReessayer;
  const _Etat({required this.icone, required this.titre, required this.texte, this.onReessayer});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(icone, size: 48, color: AppColors.primary),
          const SizedBox(height: 12),
          Text(titre, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink)),
          const SizedBox(height: 6),
          Text(texte, textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
          if (onReessayer != null) ...[
            const SizedBox(height: 16),
            OutlinedButton(onPressed: onReessayer, child: const Text('Réessayer')),
          ],
        ]),
      ),
    );
  }
}

// ---------------------------------------------------------------- Ristournes

class _Ristournes extends StatefulWidget {
  final String structureId;
  const _Ristournes({required this.structureId});

  @override
  State<_Ristournes> createState() => _RistournesState();
}

class _RistournesState extends State<_Ristournes> with AutomaticKeepAliveClientMixin {
  final _service = FideliteService();
  DateTime _mois = DateTime(DateTime.now().year, DateTime.now().month);
  Future<List<Map<String, dynamic>>>? _lignes;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  void _charger() {
    final fin = DateTime(_mois.year, _mois.month + 1, 0);
    final aujourdhui = DateTime.now();
    final lignes = _service.ristournes(widget.structureId, _mois, fin.isAfter(aujourdhui) ? aujourdhui : fin);
    setState(() {
      _lignes = lignes;
    });
  }

  void _changerMois(int delta) {
    final m = DateTime(_mois.year, _mois.month + delta);
    if (m.isAfter(DateTime.now())) return;
    _mois = m;
    _charger();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final libelle = toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'fr_FR').format(_mois));
    final dernier = _mois.year == DateTime.now().year && _mois.month == DateTime.now().month;
    return Column(children: [
      Container(
        color: AppColors.surface,
        child: Row(children: [
          IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => _changerMois(-1)),
          Expanded(child: Text(libelle, textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))),
          IconButton(tooltip: 'Mois suivant', icon: const Icon(Icons.chevron_right), onPressed: dernier ? null : () => _changerMois(1)),
        ]),
      ),
      Expanded(
        child: FutureBuilder<List<Map<String, dynamic>>>(
          future: _lignes,
          builder: (context, snap) {
            if (snap.connectionState != ConnectionState.done) return const Center(child: CircularProgressIndicator());
            if (snap.hasError) {
              return _Etat(icone: Icons.wifi_off_rounded, titre: 'Chargement impossible',
                  texte: snap.error.toString().replaceFirst('Exception: ', ''), onReessayer: _charger);
            }
            final l = snap.data ?? [];
            if (l.isEmpty) {
              return const _Etat(icone: Icons.payments_outlined, titre: 'Personne à payer ce mois-ci',
                  texte: 'Ajoutez le salaire de base de vos employés depuis Utilisateurs.');
            }
            final total = l.fold<double>(0, (s, v) => s + ((v['totalAVerser'] as num?)?.toDouble() ?? 0));
            return RefreshIndicator(
              onRefresh: () async => _charger(),
              child: ListView(padding: const EdgeInsets.all(16), children: [
                for (final v in l)
                  Card(
                    margin: const EdgeInsets.only(bottom: 8),
                    child: ListTile(
                      leading: CircleAvatar(
                        backgroundColor: AppColors.primarySoft,
                        child: Text(('${v['userName'] ?? '?'}').characters.first.toUpperCase(),
                            style: const TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.bold)),
                      ),
                      title: Text('${v['userName'] ?? 'Vendeur'}', style: const TextStyle(fontWeight: FontWeight.w600)),
                      subtitle: Text('${v['nombreVentes']} vente${(v['nombreVentes'] ?? 0) > 1 ? 's' : ''} · ${fcfa(v['montantVentes'])}\n'
                          'Salaire ${v['salaireBase'] is num ? fcfa(v['salaireBase']) : 'non renseigné'} + ristourne ${fcfa(v['ristourne'])}'),
                      isThreeLine: true,
                      trailing: Text(fcfa(v['totalAVerser']), style: const TextStyle(fontWeight: FontWeight.bold, color: AppColors.ink)),
                    ),
                  ),
                const SizedBox(height: 8),
                Row(children: [
                  const Expanded(child: Text('Total à verser', style: TextStyle(color: AppColors.muted))),
                  Text(fcfa(total), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ]),
                const SizedBox(height: 4),
                const Text("Salaire de base + ristourne sur l'encaissé du mois.", style: TextStyle(fontSize: 12, color: AppColors.muted)),
              ]),
            );
          },
        ),
      ),
    ]);
  }
}
