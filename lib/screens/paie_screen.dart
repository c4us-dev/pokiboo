import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/paie_service.dart';
import '../services/payment_mode_service.dart';
import '../services/photo_profil.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';
import '../widgets/entete_profil.dart';

/// Paie du mois : salaire de base + ristourne de chaque employé, moins le trop-perçu du mois précédent.
/// Paiement en une ou plusieurs fois ; chaque paiement est aussi une dépense « Salaires » (même logique que le web).
class PaieScreen extends StatefulWidget {
  final String structureId;
  final String structureName;
  const PaieScreen({super.key, required this.structureId, required this.structureName});

  @override
  State<PaieScreen> createState() => _PaieScreenState();
}

class _PaieScreenState extends State<PaieScreen> {
  final _service = PaieService();
  DateTime _mois = DateTime(DateTime.now().year, DateTime.now().month);
  Map<String, dynamic>? _p;
  String? _erreur;
  bool _chargement = true;

  String get _cleMois => DateFormat('yyyy-MM').format(_mois);
  static double _n(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0;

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
    try {
      final p = await _service.mois(widget.structureId, _cleMois);
      if (mounted) setState(() => _p = p);
    } catch (e) {
      if (mounted) setState(() => _erreur = '$e'.replaceFirst('Exception: ', ''));
    } finally {
      if (mounted) setState(() => _chargement = false);
    }
  }

  void _changerMois(int d) {
    setState(() => _mois = DateTime(_mois.year, _mois.month + d));
    _charger();
  }

  void _message(String t, {bool ok = true}) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(t), backgroundColor: ok ? AppColors.success : AppColors.danger));

  Future<void> _payer(Map<String, dynamic> e) async {
    final modes = PaymentModeService.acceptes(await PaymentModeService().enCache(widget.structureId)).map((m) => m.nom).toList();
    if (modes.isEmpty) modes.add('Espèces');
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final reste = _n(e['reste']);
    final montant = TextEditingController(text: reste.round().toString());
    final note = TextEditingController();
    String mode = modes.first;
    bool envoi = false;
    String? erreur;

    final paiement = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, set) {
          final valeur = double.tryParse(montant.text.replaceAll(' ', '').replaceAll(',', '.')) ?? 0;
          return Padding(
            padding: EdgeInsets.fromLTRB(20, 20, 20, MediaQuery.of(ctx).viewInsets.bottom + 20),
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Payer ${e['userName']}', style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              Text('${_libelleMois()} · reste à payer ${fcfa(reste)}', style: const TextStyle(color: AppColors.muted)),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(12)),
                child: Column(children: [
                  _ligne('Salaire de base', e['salaireBase'] == null ? '—' : fcfa(e['salaireBase'])),
                  _ligne('Ristourne (${e['nombreVentes']} ventes)', fcfa(e['ristourne'])),
                  if (_n(e['retenue']) > 0) _ligne('Retenue (trop-perçu)', '− ${fcfa(e['retenue'])}'),
                  if (_n(e['verse']) > 0) _ligne('Déjà versé', '− ${fcfa(e['verse'])}'),
                  _ligne('Reste à payer', fcfa(reste), gras: true),
                ]),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: montant,
                keyboardType: TextInputType.number,
                onChanged: (_) => set(() {}),
                decoration: const InputDecoration(labelText: 'Montant versé (F)', helperText: "Moins que le reste : c'est une avance", border: OutlineInputBorder()),
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<String>(
                initialValue: mode,
                decoration: const InputDecoration(labelText: 'Mode de paiement', border: OutlineInputBorder()),
                items: modes.map((m) => DropdownMenuItem(value: m, child: Text(m))).toList(),
                onChanged: (v) => mode = v ?? mode,
              ),
              const SizedBox(height: 12),
              TextField(controller: note, decoration: const InputDecoration(labelText: 'Note (facultatif)', border: OutlineInputBorder())),
              if (erreur != null) Padding(padding: const EdgeInsets.only(top: 10), child: Text(erreur!, style: const TextStyle(color: AppColors.danger))),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(backgroundColor: AppColors.primary, minimumSize: const Size.fromHeight(50)),
                onPressed: envoi
                    ? null
                    : () async {
                        if (valeur <= 0) return set(() => erreur = 'Indiquez un montant.');
                        if (valeur > reste + 0.01) return set(() => erreur = 'Le montant dépasse le reste à payer (${fcfa(reste)}).');
                        set(() {
                          envoi = true;
                          erreur = null;
                        });
                        try {
                          final x = await _service.payer(widget.structureId, {
                            'userId': e['userId'], 'mois': _cleMois, 'montant': valeur, 'modePaiement': mode,
                            'note': note.text, 'payeParId': prefs.getString('userId'),
                          });
                          if (ctx.mounted) Navigator.pop(ctx, x);
                        } catch (err) {
                          set(() {
                            envoi = false;
                            erreur = '$err'.replaceFirst('Exception: ', '');
                          });
                        }
                      },
                child: Text(envoi ? 'Envoi…' : valeur > 0 && valeur < reste ? 'Verser une avance' : 'Payer'),
              ),
            ]),
          );
        },
      ),
    );
    if (paiement == null || !mounted) return;
    _message('${fcfa(paiement['montant'])} versés à ${paiement['userName']}.');
    await _charger();
    if (!mounted) return;
    final imprimer = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Paiement enregistré'),
        content: Text('${fcfa(paiement['montant'])} versés à ${paiement['userName']}. Imprimer le reçu de paie ?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Plus tard')),
          FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Imprimer')),
        ],
      ),
    );
    if (imprimer == true) {
      await PaieService.imprimerRecu(paiement, widget.structureName, resteApres: reste - _n(paiement['montant']));
    }
  }

  Future<void> _annuler(Map<String, dynamic> x) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Annuler ce paiement ?'),
        content: Text('${fcfa(x['montant'])} versés à ${x['userName']}. La dépense « Salaires » correspondante sera aussi retirée.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Retour')),
          FilledButton(style: FilledButton.styleFrom(backgroundColor: AppColors.danger), onPressed: () => Navigator.pop(c, true), child: const Text('Annuler le paiement')),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await _service.annuler(x['id'], prefs.getString('userId') ?? '');
      _message('Paiement annulé.');
      _charger();
    } catch (e) {
      _message('$e'.replaceFirst('Exception: ', ''), ok: false);
    }
  }

  String _libelleMois() => toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'fr_FR').format(_mois));

  static Widget _ligne(String g, String d, {bool gras = false}) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 2),
        child: Row(children: [
          Expanded(child: Text(g, style: TextStyle(color: gras ? AppColors.ink : AppColors.muted, fontWeight: gras ? FontWeight.w700 : FontWeight.normal))),
          Text(d, style: TextStyle(fontWeight: gras ? FontWeight.w800 : FontWeight.w600)),
        ]),
      );

  @override
  Widget build(BuildContext context) {
    final maintenant = DateTime.now();
    final dernier = _mois.year == maintenant.year && _mois.month == maintenant.month;
    final p = _p;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Paie des employés')),
      body: RefreshIndicator(
        onRefresh: _charger,
        child: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
          Container(
            color: AppColors.surface,
            child: Row(children: [
              IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => _changerMois(-1)),
              Expanded(child: Text(_libelleMois(), textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold))),
              IconButton(tooltip: 'Mois suivant', icon: const Icon(Icons.chevron_right), onPressed: dernier ? null : () => _changerMois(1)),
            ]),
          ),
          if (_chargement && p == null)
            const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
          else if (_erreur != null && p == null)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Column(children: [
                Text(_erreur!.contains('Failed host') || _erreur!.contains('Timeout') ? 'Connexion nécessaire pour la paie.' : _erreur!,
                    textAlign: TextAlign.center, style: const TextStyle(color: AppColors.muted)),
                TextButton(onPressed: _charger, child: const Text('Réessayer')),
              ]),
            )
          else if (p != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
              child: Row(children: [
                _carte('Total dû', fcfa(p['totalDu']), AppColors.ink),
                const SizedBox(width: 8),
                _carte('Versé', fcfa(p['totalVerse']), AppColors.success),
                const SizedBox(width: 8),
                _carte('Reste', fcfa(p['totalReste']), _n(p['totalReste']) > 0 ? AppColors.warning : AppColors.success),
              ]),
            ),
            if ((p['employes'] as List).isEmpty)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text("Personne à payer. Ajoutez le salaire de base de vos employés dans Utilisateurs.",
                    textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
              ),
            ...(p['employes'] as List).map((e) => _employe(Map<String, dynamic>.from(e))),
            const Padding(
              padding: EdgeInsets.fromLTRB(20, 8, 20, 0),
              child: Text('Chaque paiement est aussi enregistré dans les Dépenses (catégorie Salaires).',
                  style: TextStyle(fontSize: 12, color: AppColors.muted)),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _carte(String titre, String valeur, Color couleur) => Expanded(
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(titre, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
            const SizedBox(height: 4),
            FittedBox(child: Text(valeur, style: TextStyle(fontWeight: FontWeight.w800, color: couleur))),
          ]),
        ),
      );

  Widget _employe(Map<String, dynamic> e) {
    final statut = e['statut'];
    final (String libelle, Color fond, Color texte) = switch (statut) {
      'PAYE' => ('Payé', AppColors.successSoft, AppColors.success),
      'PARTIEL' => ('Payé en partie', AppColors.primarySoft, AppColors.primaryDark),
      'RIEN' => ('Rien à payer', AppColors.surfaceAlt, AppColors.muted),
      _ => ('À payer', AppColors.warningSoft, AppColors.warning),
    };
    final paiements = (e['paiements'] as List? ?? []).map((x) => Map<String, dynamic>.from(x)).toList();
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      decoration: BoxDecoration(color: AppColors.surface, borderRadius: BorderRadius.circular(AppSpace.radius), border: Border.all(color: AppColors.border)),
      child: Column(children: [
        ListTile(
          leading: AvatarUtilisateur(nom: e['userName'] ?? '', photoUrl: PhotoProfil.url(e['userPhoto']?.toString()), taille: 42),
          title: Text(e['userName'] ?? '', style: const TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text('${e['profil'] ?? ''} · ${e['nombreVentes']} vente(s)'),
          trailing: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(20)),
            child: Text(libelle, style: TextStyle(color: texte, fontSize: 11, fontWeight: FontWeight.w700)),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
          child: Column(children: [
            _ligne('Salaire de base', e['salaireBase'] == null ? '—' : fcfa(e['salaireBase'])),
            _ligne('Ristourne', fcfa(e['ristourne'])),
            if (_n(e['retenue']) > 0) _ligne('Retenue (trop-perçu)', '− ${fcfa(e['retenue'])}'),
            _ligne('Versé', fcfa(e['verse'])),
            _ligne('Reste à payer', fcfa(e['reste']), gras: true),
            if (_n(e['tropPercu']) > 0)
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Text('Trop-perçu de ${fcfa(e['tropPercu'])} : retiré de la paie du mois suivant.',
                    style: const TextStyle(fontSize: 12, color: AppColors.warning)),
              ),
          ]),
        ),
        if (paiements.isNotEmpty)
          ExpansionTile(
            title: Text('${paiements.length} paiement(s)', style: const TextStyle(fontSize: 14)),
            children: paiements.map((x) {
              final date = DateTime.tryParse('${x['datePaiement']}');
              return ListTile(
                dense: true,
                title: Text('${fcfa(x['montant'])} · ${x['modePaiement']}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${date == null ? '' : DateFormat('dd/MM HH:mm').format(date)} · par ${x['payeParNom'] ?? ''}'
                    '${(x['note'] ?? '').toString().isEmpty ? '' : ' · ${x['note']}'}'),
                trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(tooltip: 'Reçu', icon: const Icon(Icons.print_outlined), onPressed: () => PaieService.imprimerRecu(x, widget.structureName)),
                  IconButton(tooltip: 'Annuler', icon: const Icon(Icons.delete_outline, color: AppColors.danger), onPressed: () => _annuler(x)),
                ]),
              );
            }).toList(),
          ),
        if (_n(e['reste']) > 0)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: FilledButton.icon(
              style: FilledButton.styleFrom(backgroundColor: AppColors.primary, minimumSize: const Size.fromHeight(44)),
              onPressed: () => _payer(e),
              icon: const Icon(Icons.payments_outlined),
              label: const Text('Payer'),
            ),
          ),
      ]),
    );
  }
}
