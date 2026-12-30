import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import '../services/droits.dart';
import '../services/paie_service.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';
import 'paie_screen.dart';

/// Tableau de bord du business (mêmes chiffres que le web, calculés par le serveur) : ventes, encaissé,
/// dépenses, bénéfice, évolution, paie, encaissements par mode, équipe, commandes non réglées,
/// points à vérifier et produits les plus vendus. Sans connexion : le dernier tableau chargé.
class TableauDeBordScreen extends StatefulWidget {
  final String structureId;
  final String structureName;
  const TableauDeBordScreen({super.key, required this.structureId, required this.structureName});

  @override
  State<TableauDeBordScreen> createState() => _TableauDeBordScreenState();
}

class _TableauDeBordScreenState extends State<TableauDeBordScreen> {
  static const _retardJours = 7;
  final _service = PaieService();
  String _periode = 'mois';
  Map<String, dynamic>? _t;
  String? _erreur;
  bool _chargement = true;

  static double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0;
  static String _iso(DateTime d) => DateFormat('yyyy-MM-dd').format(d);

  (String, String) get _bornes {
    final a = DateTime.now();
    return switch (_periode) {
      'jour' => (_iso(a), _iso(a)),
      'semaine' => (_iso(a.subtract(const Duration(days: 6))), _iso(a)),
      'precedent' => (_iso(DateTime(a.year, a.month - 1, 1)), _iso(DateTime(a.year, a.month, 0))),
      _ => (_iso(DateTime(a.year, a.month, 1)), _iso(a)),
    };
  }

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() {
      _chargement = true;
      _erreur = null;
    });
    final (du, au) = _bornes;
    try {
      final t = await _service.tableauDeBord(widget.structureId, du, au);
      if (mounted) setState(() => _t = t);
    } catch (e) {
      if (mounted) {
        setState(() {
          _t = null;
          _erreur = 'Connexion nécessaire pour charger le tableau de bord.';
        });
      }
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = _t;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Text('Tableau de bord'),
        Text(widget.structureName, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
      ])),
      body: RefreshIndicator(
        onRefresh: _charger,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 12, 16, 32), children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(children: {
              'jour': "Aujourd'hui", 'semaine': '7 jours', 'mois': 'Ce mois', 'precedent': 'Mois dernier',
            }.entries.map((e) => Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: Text(e.value),
                    selected: _periode == e.key,
                    selectedColor: AppColors.primary,
                    labelStyle: TextStyle(color: _periode == e.key ? Colors.white : AppColors.inkSoft, fontWeight: FontWeight.w600),
                    onSelected: (_) {
                      setState(() => _periode = e.key);
                      _charger();
                    },
                  ),
                )).toList()),
          ),
          const SizedBox(height: 12),
          if (_chargement && t == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (t == null)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(children: [
                Text(_erreur ?? '', textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
                TextButton(onPressed: _charger, child: const Text('Réessayer')),
              ]),
            )
          else ...[
            if (t['horsLigne'] == true)
              Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(10)),
                child: Text('Hors connexion : chiffres du ${_date(t['chargeLe'], 'dd/MM à HH:mm')}.',
                    style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600)),
              ),
            ..._contenu(t),
          ],
        ]),
      ),
    );
  }

  List<Widget> _contenu(Map<String, dynamic> t) {
    final voitPaie = Droits.peut(Droits.paie);
    final av = Map<String, dynamic>.from(t['aVerifier'] ?? {});
    return [
      GridView.count(
        crossAxisCount: 2,
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        mainAxisSpacing: 10,
        crossAxisSpacing: 10,
        childAspectRatio: 1.45,
        children: [
          _kpi('Ventes', fcfa(t['ventes']), '${t['nombreVentes']} vente(s) · panier ${fcfa(t['panierMoyen'])}', AppColors.ink),
          _kpi('Encaissé', fcfa(t['encaisse']), _n(t['nonRegle']) > 0 ? '${fcfa(t['nonRegle'])} non réglés' : 'Tout est réglé', AppColors.success),
          _kpi('Dépenses', fcfa(_n(t['depenses']) + _n(t['salairesVerses'])),
              _n(t['salairesVerses']) > 0 ? 'dont ${fcfa(t['salairesVerses'])} de salaires' : 'Aucun salaire versé', AppColors.danger),
          _kpi('Bénéfice', fcfa(t['benefice']), 'Encaissé − dépenses − salaires', _n(t['benefice']) < 0 ? AppColors.danger : AppColors.success),
        ],
      ),
      _section('Évolution', 'Ventes et dépenses (salaires compris)', _evolution(t)),
      if (voitPaie) _paie(t),
      _section('Encaissements par mode', null, _modes(Map<String, dynamic>.from(t['modes'] ?? {}))),
      _repliable('equipe', 'Équipe', 'Ventes de la période · non réglées à ce jour', _nombreMembres(t, voitPaie), false,
          () => _equipe(t, voitPaie)),
      _repliable('nonReglees', 'Commandes non réglées', '${fcfa(t['totalNonRegle'])} à recouvrer, les plus anciennes d\'abord',
          (t['nonReglees'] as List? ?? []).length, false, () => _nonReglees(t)),
      _repliable('aVerifier', 'À vérifier', null, _nombreAVerifier(av), true, () => _aVerifier(av)),
      _repliable('produits', 'Produits les plus vendus', null, (t['topProduits'] as List? ?? []).length, false,
          () => _produits(t)),
    ];
  }

  Widget _kpi(String titre, String valeur, String detail, Color couleur) => Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
          Text(titre, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          FittedBox(child: Text(valeur, style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: couleur))),
          Text(detail, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );

  Widget _section(String titre, String? sousTitre, Widget contenu) => Container(
        margin: const EdgeInsets.only(top: 12),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(titre, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
          if (sousTitre != null) Text(sousTitre, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
          const SizedBox(height: 10),
          contenu,
        ]),
      );

  static const _vide = TextStyle(color: AppColors.muted);

  /// Sections dépliées : fermées par défaut, gardées tant que l'application reste ouverte.
  static final Set<String> _ouvertes = {};

  /// Section repliable : titre, compteur (rouge si [alerte] et non nul) et flèche ; le contenu
  /// n'est construit qu'une fois déplié.
  Widget _repliable(String cle, String titre, String? sousTitre, int nombre, bool alerte, Widget Function() contenu) {
    final ouverte = _ouvertes.contains(cle);
    final rouge = alerte && nombre > 0;
    return Container(
      margin: const EdgeInsets.only(top: 12),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: () => setState(() => ouverte ? _ouvertes.remove(cle) : _ouvertes.add(cle)),
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(titre, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
                  if (sousTitre != null) Text(sousTitre, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                ]),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: rouge ? AppColors.dangerSoft : AppColors.surfaceAlt,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text('$nombre',
                    style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: rouge ? AppColors.danger : AppColors.muted)),
              ),
              const SizedBox(width: 6),
              AnimatedRotation(
                turns: ouverte ? 0.5 : 0,
                duration: const Duration(milliseconds: 200),
                child: const Icon(Icons.expand_more_rounded, color: AppColors.muted),
              ),
            ]),
          ),
        ),
        AnimatedSize(
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
          alignment: Alignment.topCenter,
          child: ouverte
              ? Padding(padding: const EdgeInsets.fromLTRB(14, 0, 14, 14), child: contenu())
              : const SizedBox(width: double.infinity),
        ),
      ]),
    );
  }

  int _nombreMembres(Map<String, dynamic> t, bool voitPaie) => (t['equipe'] as List? ?? [])
      .map((e) => Map<String, dynamic>.from(e))
      .where((m) => _n(m['nombreVentes']) > 0 || _n(m['encaisse']) > 0 || _n(m['nonReglees']) > 0 || (voitPaie && _n(m['paieDue']) > 0))
      .length;

  int _nombreAVerifier(Map<String, dynamic> v) =>
      (_n(v['qrSignales']) > 0 ? 1 : 0) + (_n(v['annulees']) > 0 ? 1 : 0) + (v['stockBas'] as List? ?? []).length;

  Widget _evolution(Map<String, dynamic> t) {
    final jours = (t['evolution'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();
    if (jours.every((j) => _n(j['ventes']) == 0 && _n(j['depenses']) == 0)) return const Text("Pas d'activité sur la période.", style: _vide);
    final max = jours.map((j) => _n(j['ventes']) > _n(j['depenses']) ? _n(j['ventes']) : _n(j['depenses'])).reduce((a, b) => a > b ? a : b);
    String lib(String d) => d.length == 7 ? d : _date(d, 'dd/MM');
    return Column(children: [
      SizedBox(
        height: 140,
        child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: jours.map((j) {
          double h(double v) => max <= 0 ? 0 : (v / max) * 140;
          return Expanded(
            child: Tooltip(
              message: '${lib(j['date'])} · ventes ${fcfa(j['ventes'])} · dépenses ${fcfa(j['depenses'])}',
              child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(child: Container(height: h(_n(j['ventes'])), margin: const EdgeInsets.symmetric(horizontal: 0.5), color: AppColors.primary)),
                Expanded(child: Container(height: h(_n(j['depenses'])), margin: const EdgeInsets.symmetric(horizontal: 0.5), color: AppColors.subtle)),
              ]),
            ),
          );
        }).toList()),
      ),
      const SizedBox(height: 6),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Text(lib(jours.first['date']), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        const Row(children: [
          Icon(Icons.square, size: 10, color: AppColors.primary), Text(' Ventes  ', style: TextStyle(fontSize: 11)),
          Icon(Icons.square, size: 10, color: AppColors.subtle), Text(' Dépenses', style: TextStyle(fontSize: 11)),
        ]),
        Text(lib(jours.last['date']), style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      ]),
    ]);
  }

  Widget _paie(Map<String, dynamic> t) {
    final du = _n(t['paieDue']), reste = _n(t['paieReste']), verse = (du - reste).clamp(0, du).toDouble();
    final mois = toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'fr_FR').format(DateTime.parse('${t['moisPaie']}-01')));
    return _section('Paie · $mois', '${fcfa(verse)} versés sur ${fcfa(du)} dus (salaires + ristournes)', Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${fcfa(reste)} à payer', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900)),
      const SizedBox(height: 8),
      LinearProgressIndicator(value: du > 0 ? verse / du : 1, minHeight: 8, color: AppColors.success, backgroundColor: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(8)),
      const SizedBox(height: 8),
      TextButton.icon(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => PaieScreen(structureId: widget.structureId, structureName: widget.structureName)))
            .then((_) => _charger()),
        icon: const Icon(Icons.payments_outlined),
        label: const Text('Ouvrir la paie'),
      ),
    ]));
  }

  Widget _modes(Map<String, dynamic> modes) {
    if (modes.isEmpty) return const Text('Aucun encaissement sur la période.', style: _vide);
    final total = modes.values.fold<double>(0, (s, v) => s + _n(v));
    return Column(children: modes.entries.map((e) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(children: [
            Row(children: [Expanded(child: Text(e.key, style: const TextStyle(fontWeight: FontWeight.w600))), Text(fcfa(e.value), style: const TextStyle(fontWeight: FontWeight.w700))]),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: total > 0 ? _n(e.value) / total : 0, minHeight: 6, color: AppColors.primary, backgroundColor: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(6)),
          ]),
        )).toList());
  }

  Widget _equipe(Map<String, dynamic> t, bool voitPaie) {
    final membres = (t['equipe'] as List? ?? []).map((e) => Map<String, dynamic>.from(e))
        .where((m) => _n(m['nombreVentes']) > 0 || _n(m['encaisse']) > 0 || _n(m['nonReglees']) > 0 || (voitPaie && _n(m['paieDue']) > 0))
        .toList();
    if (membres.isEmpty) return const Text("Pas d'activité de l'équipe sur la période.", style: _vide);
    return Column(children: membres.map((m) {
      final infos = <String>[
        'Ristourne ${fcfa(m['ristourne'])}',
        'Encaissé ${fcfa(m['encaisse'])}',
        if (_n(m['validesParQr']) > 0) '${m['validesParQr']} validée(s) par QR',
        if (_n(m['nonReglees']) > 0) '${m['nonReglees']} non réglée(s) · ${fcfa(m['montantNonRegle'])}',
        if (voitPaie && _n(m['paieDue']) > 0) _n(m['paieReste']) > 0 ? 'Paie : reste ${fcfa(m['paieReste'])}' : 'Paie : payé',
      ];
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          CircleAvatar(radius: 16, backgroundColor: AppColors.primarySoft,
              child: Text((m['userName'] ?? '?').toString().characters.first.toUpperCase(), style: const TextStyle(color: AppColors.primaryDark, fontWeight: FontWeight.w800))),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(child: Text(m['userName'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700))),
              Text(fcfa(m['montantVentes']), style: const TextStyle(fontWeight: FontWeight.w800)),
            ]),
            Text('${m['profil'] ?? ''} · ${m['nombreVentes']} vente(s)', style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            Text(infos.join(' · '), style: const TextStyle(fontSize: 12, color: AppColors.inkSoft)),
          ])),
        ]),
      );
    }).toList());
  }

  Widget _nonReglees(Map<String, dynamic> t) {
    final liste = (t['nonReglees'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();
    if (liste.isEmpty) return const Text('Aucune commande en attente de paiement.', style: _vide);
    return Column(children: liste.map((c) {
      final retard = _n(c['jours']) > _retardJours;
      return ListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        leading: Icon(Icons.schedule, color: retard ? AppColors.danger : AppColors.muted),
        title: Text(c['client'] ?? 'Client', style: const TextStyle(fontWeight: FontWeight.w600)),
        subtitle: Text('${c['vendeur'] ?? ''} · ${_date(c['date'], 'dd/MM')} · ${c['jours']} j${retard ? ' (en retard)' : ''}',
            style: TextStyle(color: retard ? AppColors.danger : AppColors.muted)),
        trailing: Text(fcfa(c['reste']), style: const TextStyle(fontWeight: FontWeight.w800)),
      );
    }).toList());
  }

  Widget _aVerifier(Map<String, dynamic> v) {
    final lignes = <(IconData, Color, String)>[
      if (_n(v['qrSignales']) > 0) (Icons.qr_code_2, AppColors.danger, '${v['qrSignales']} commande(s) validée(s) avec un code QR refusé'),
      if (_n(v['annulees']) > 0) (Icons.undo, AppColors.warning, '${v['annulees']} vente(s) annulée(s) (${fcfa(v['montantAnnule'])})'),
      ...(v['stockBas'] as List? ?? []).map((p) => (Icons.inventory_2_outlined, AppColors.warning,
          '${p['nom']} : ${_n(p['quantite']).round()} en stock (seuil ${_n(p['seuil']).round()})')),
    ];
    if (lignes.isEmpty) return const Text('Rien à signaler.', style: _vide);
    return Column(children: lignes.map((l) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Row(children: [Icon(l.$1, size: 18, color: l.$2), const SizedBox(width: 8), Expanded(child: Text(l.$3))]),
        )).toList());
  }

  Widget _produits(Map<String, dynamic> t) {
    final liste = (t['topProduits'] as List? ?? []).map((e) => Map<String, dynamic>.from(e)).toList();
    if (liste.isEmpty) return const Text('Pas de vente sur la période.', style: _vide);
    final max = liste.map((p) => _n(p['montant'])).reduce((a, b) => a > b ? a : b);
    return Column(children: liste.map((p) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(children: [
            Row(children: [
              Expanded(child: Text(p['nom'] ?? '', overflow: TextOverflow.ellipsis, style: const TextStyle(fontWeight: FontWeight.w600))),
              Text('${_n(p['quantite']).round()} · ${fcfa(p['montant'])}', style: const TextStyle(fontWeight: FontWeight.w700)),
            ]),
            const SizedBox(height: 4),
            LinearProgressIndicator(value: max > 0 ? _n(p['montant']) / max : 0, minHeight: 5, color: AppColors.ink, backgroundColor: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(5)),
          ]),
        )).toList());
  }

  static String _date(dynamic v, String format) {
    final d = DateTime.tryParse('${v ?? ''}');
    return d == null ? '' : DateFormat(format).format(d.toLocal());
  }
}
