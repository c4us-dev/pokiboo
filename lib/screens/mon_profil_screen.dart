import 'package:barcode_widget/barcode_widget.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../services/code_validation.dart';
import '../services/droits.dart';
import '../services/fidelite_service.dart';
import '../services/paie_service.dart';
import '../services/photo_profil.dart';
import '../services/user_service.dart';
import '../widgets/form_kit.dart';
import '../theme/app_theme.dart';
import '../utils/format.dart';
import '../widgets/entete_profil.dart';

/// Profil de l'utilisateur connecté : identité et ce qui lui revient pour un mois (salaire de base + ristourne).
class MonProfilScreen extends StatefulWidget {
  const MonProfilScreen({super.key});

  @override
  State<MonProfilScreen> createState() => _MonProfilScreenState();
}

class _MonProfilScreenState extends State<MonProfilScreen> {
  final _service = FideliteService();
  DateTime _mois = DateTime(DateTime.now().year, DateTime.now().month);
  String _nom = '';
  String _profil = '';
  String _telephone = '';
  String _email = '';
  String? _userId;
  Map<String, dynamic>? _donnees;
  /// Paiements reçus pour le mois (paie) ; null sans connexion.
  Map<String, dynamic>? _recu;
  bool _chargement = true;
  String? _photo;
  bool _envoiPhoto = false;
  /// Code QR de validation (droit Encaisser) ; null : pas de code.
  String? _codeQr;

  @override
  void initState() {
    super.initState();
    _demarrer();
  }

  Future<void> _demarrer() async {
    final prefs = await SharedPreferences.getInstance();
    _userId = prefs.getString('userId');
    _photo = await PhotoProfil.actuelle();
    setState(() {
      _nom = prefs.getString('userName') ?? '';
      _profil = prefs.getString('userProfile') ?? '';
      _telephone = prefs.getString('userPhone') ?? '';
      _email = prefs.getString('userEmail') ?? '';
    });
    await Droits.charger();
    if (Droits.peut(Droits.caisse) && _userId != null) {
      final code = await CodeValidation.monCode(_userId!);
      if (mounted) setState(() => _codeQr = code);
    }
    await _charger();
  }

  /// Grand code QR à présenter au vendeur ; « Nouveau code » si le badge est perdu.
  void _montrerCodeQr() {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: const Text('Mon code QR de validation', textAlign: TextAlign.center),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              color: Colors.white,
              padding: const EdgeInsets.all(12),
              child: BarcodeWidget(barcode: Barcode.qrCode(), data: _codeQr!, width: 230, height: 230),
            ),
            const SizedBox(height: 12),
            Text(_nom, style: const TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 8),
            const Text(
              "Le vendeur le scanne pour faire passer sa commande à « réglée », même sans connexion. Ne le partagez qu'avec les vendeurs de la boutique.",
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: AppColors.muted),
            ),
          ]),
          actions: [
            TextButton(
              onPressed: () async {
                final ok = await showDialog<bool>(
                  context: ctx,
                  builder: (c) => AlertDialog(
                    title: const Text('Nouveau code ?'),
                    content: const Text("L'ancien code (badge imprimé, photo) ne validera plus aucune commande."),
                    actions: [
                      TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Annuler')),
                      FilledButton(onPressed: () => Navigator.pop(c, true), child: const Text('Changer')),
                    ],
                  ),
                );
                if (ok != true) return;
                try {
                  final code = await CodeValidation.monCode(_userId!, nouveau: true);
                  setDialog(() {});
                  if (mounted) setState(() => _codeQr = code);
                } catch (e) {
                  if (!ctx.mounted) return;
                  ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(
                      content: Text('Connexion nécessaire pour changer le code. ${e is Exception ? '' : e}'),
                      backgroundColor: AppColors.danger));
                }
              },
              child: const Text('Nouveau code'),
            ),
            FilledButton(onPressed: () => Navigator.pop(ctx), child: const Text('Fermer')),
          ],
        ),
      ),
    );
  }

  Future<void> _charger() async {
    if (_userId == null) return setState(() => _chargement = false);
    setState(() => _chargement = true);
    final cle = DateFormat('yyyy-MM').format(_mois);
    final resultats = await Future.wait([_service.monMois(_userId!, mois: cle), PaieService().employe(_userId!, cle)]);
    final m = resultats[0];
    _recu = resultats[1];
    if (m != null && m.containsKey('userPhoto')) {
      await PhotoProfil.enregistrer(m['userPhoto']?.toString());
      _photo = await PhotoProfil.actuelle();
    }
    if (!mounted) return;
    setState(() {
      _donnees = m;
      _chargement = false;
    });
  }

  /// Prendre ou choisir une photo, ou retirer l'actuelle.
  Future<void> _changerPhoto() async {
    if (_userId == null || _envoiPhoto) return;
    if (_photo != null) {
      final choix = await showModalBottomSheet<String>(
        context: context,
        builder: (ctx) => SafeArea(
          child: Wrap(children: [
            ListTile(
              leading: const Icon(Icons.photo_camera_outlined, color: AppColors.primary),
              title: const Text('Changer ma photo'),
              onTap: () => Navigator.pop(ctx, 'changer'),
            ),
            ListTile(
              leading: const Icon(Icons.delete_outline, color: AppColors.danger),
              title: const Text('Retirer ma photo', style: TextStyle(color: AppColors.danger)),
              onTap: () => Navigator.pop(ctx, 'retirer'),
            ),
          ]),
        ),
      );
      if (choix == null || !mounted) return;
      if (choix == 'retirer') return _envoyer(() async {
        await PhotoProfil.retirer(_userId!);
        return null;
      }, 'Photo retirée');
    }
    if (!mounted) return;
    final fichier = await choisirPhoto(context);
    if (fichier == null) return;
    await _envoyer(() => PhotoProfil.envoyer(_userId!, fichier), 'Photo de profil enregistrée ✅');
  }

  Future<void> _envoyer(Future<String?> Function() action, String succes) async {
    setState(() => _envoiPhoto = true);
    try {
      final url = await action();
      if (!mounted) return;
      setState(() => _photo = url);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(succes), backgroundColor: AppColors.success));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.danger),
      );
    } finally {
      if (mounted) setState(() => _envoiPhoto = false);
    }
  }

  Future<void> _modifierInformations() async {
    final u = await showModalBottomSheet<Map<String, dynamic>>(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      builder: (_) => _MesInformations(nom: _nom, telephone: _telephone, email: _email),
    );
    if (u == null || !mounted) return;
    setState(() {
      _nom = '${u['userName'] ?? _nom}';
      _telephone = '${u['userPhone'] ?? _telephone}';
      _email = '${u['userEmail'] ?? ''}';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('Vos informations sont enregistrées.'), backgroundColor: AppColors.success),
    );
  }

  void _changerMois(int delta) {
    final m = DateTime(_mois.year, _mois.month + delta);
    if (m.isAfter(DateTime.now())) return;
    _mois = m;
    _charger();
  }

  @override
  Widget build(BuildContext context) {
    final maintenant = DateTime.now();
    final dernier = _mois.year == maintenant.year && _mois.month == maintenant.month;
    final m = _donnees;
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Mon profil')),
      body: RefreshIndicator(
        onRefresh: _charger,
        child: ListView(
          padding: EdgeInsets.zero,
          children: [
            EnteteProfil(
              nom: _nom,
              profil: _profil,
              sousTitre: _telephone,
              photoUrl: _photo,
              onPhoto: _changerPhoto,
              envoiEnCours: _envoiPhoto,
            ),
            Material(
              color: AppColors.surface,
              child: ListTile(
                leading: const Icon(Icons.edit_outlined, color: AppColors.primary),
                title: const Text('Modifier mes informations', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(_email.isEmpty ? 'Nom, numéro et e-mail' : _email),
                trailing: const Icon(Icons.chevron_right),
                onTap: _modifierInformations,
              ),
            ),
            if (_codeQr != null)
              Material(
                color: AppColors.surface,
                child: ListTile(
                  leading: const Icon(Icons.qr_code_2_rounded, color: AppColors.primary),
                  title: const Text('Mon code QR de validation', style: TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: const Text('Pour valider les commandes des vendeurs'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: _montrerCodeQr,
                ),
              ),
            Container(
              color: AppColors.surface,
              child: Row(children: [
                IconButton(tooltip: 'Mois précédent', icon: const Icon(Icons.chevron_left), onPressed: () => _changerMois(-1)),
                Expanded(
                  child: Text(toBeginningOfSentenceCase(DateFormat('MMMM yyyy', 'fr_FR').format(_mois)),
                      textAlign: TextAlign.center, style: const TextStyle(fontWeight: FontWeight.bold)),
                ),
                IconButton(tooltip: 'Mois suivant', icon: const Icon(Icons.chevron_right), onPressed: dernier ? null : () => _changerMois(1)),
              ]),
            ),
            if (_chargement)
              const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator()))
            else if (m == null)
              const Padding(
                padding: EdgeInsets.all(32),
                child: Text('Connectez-vous à Internet pour voir votre mois.', textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted)),
              )
            else ...[
              LigneProfil(
                icone: Icons.account_balance_wallet_outlined,
                libelle: 'Salaire de base',
                valeur: m['salaireBase'] is num ? fcfa(m['salaireBase']) : 'Non renseigné',
              ),
              LigneProfil(
                icone: Icons.savings_outlined,
                libelle: 'Ma ristourne',
                valeur: fcfa(m['ristourne']),
                pastille: AppColors.successSoft,
                couleurPastille: AppColors.success,
              ),
              const Divider(indent: 20, endIndent: 20, height: 24),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 20),
                child: Row(children: [
                  const Icon(Icons.payments_rounded, color: AppColors.primary),
                  const SizedBox(width: 16),
                  const Expanded(child: Text('À recevoir pour le mois', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 16))),
                  Text(fcfa(m['totalAVerser']), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 18)),
                ]),
              ),
              if (_recu != null && ((_recu!['verse'] as num?) ?? 0) > 0) ...[
                ...((_recu!['paiements'] as List?) ?? []).map((x) {
                  final d = DateTime.tryParse('${x['datePaiement']}');
                  return LigneProfil(
                    icone: Icons.check_circle_outline,
                    libelle: 'Reçu le ${d == null ? '' : DateFormat('dd/MM').format(d)} · ${x['modePaiement'] ?? ''}',
                    valeur: fcfa(x['montant']),
                    pastille: AppColors.successSoft,
                    couleurPastille: AppColors.success,
                  );
                }),
                LigneProfil(
                  icone: Icons.hourglass_bottom_rounded,
                  libelle: 'Reste à recevoir',
                  valeur: fcfa(((m['totalAVerser'] as num? ?? 0) - (_recu!['verse'] as num)).clamp(0, double.infinity)),
                ),
              ],
              const Padding(
                padding: EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: Text(
                  "La ristourne est un pourcentage de ce que vous encaissez : une vente payée compte tout de suite, une vente à crédit au fur et à mesure de ses règlements. Le taux est fixé par l'administrateur de chaque boutique.",
                  style: TextStyle(fontSize: 12, color: AppColors.muted),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// La personne change elle-même son nom, son numéro et son e-mail : valables dans tous ses business.
/// Le numéro et l'e-mail servent à se connecter : les changer demande le code PIN.
class _MesInformations extends StatefulWidget {
  final String nom;
  final String telephone;
  final String email;

  const _MesInformations({required this.nom, required this.telephone, required this.email});

  @override
  State<_MesInformations> createState() => _MesInformationsState();
}

class _MesInformationsState extends State<_MesInformations> {
  late final _nom = TextEditingController(text: widget.nom);
  late final _tel = TextEditingController(text: widget.telephone);
  late final _email = TextEditingController(text: widget.email);
  final _pin = TextEditingController();
  bool _envoi = false;
  String? _erreur;

  static String _sansEspaces(String t) => t.replaceAll(RegExp(r'\s'), '');
  bool get _telChange => _sansEspaces(_tel.text) != _sansEspaces(widget.telephone);
  bool get _identifiant => _telChange || _email.text.trim() != widget.email.trim();

  @override
  void dispose() {
    for (final c in [_nom, _tel, _email, _pin]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _enregistrer() async {
    if (_nom.text.trim().isEmpty) return setState(() => _erreur = "Indiquez votre nom.");
    if (_sansEspaces(_tel.text).isEmpty) return setState(() => _erreur = "Indiquez votre numéro de téléphone.");
    if (_identifiant && _pin.text.length != 4) {
      return setState(() => _erreur = "Saisissez votre code PIN pour changer le numéro ou l'e-mail.");
    }
    setState(() { _envoi = true; _erreur = null; });
    try {
      final u = await UserService().mesInformations(
        nom: _nom.text.trim(),
        telephone: _sansEspaces(_tel.text),
        email: _email.text,
        pin: _identifiant ? _pin.text : null,
      );
      if (mounted) Navigator.pop(context, u);
    } catch (e) {
      if (!mounted) return;
      setState(() { _envoi = false; _erreur = e.toString().replaceFirst('Exception: ', ''); _pin.clear(); });
    }
  }

  @override
  Widget build(BuildContext context) {
    InputDecoration deco(String label, {String? aide, IconData? icone}) => InputDecoration(
          labelText: label,
          helperText: aide,
          prefixIcon: icone == null ? null : Icon(icone),
          filled: true,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
        );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom, left: 20, right: 20, top: 20),
        child: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            const Text("Modifier mes informations", style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
            const SizedBox(height: 4),
            const Text("Elles s'appliquent à tous vos business.", style: TextStyle(color: AppColors.muted)),
            const SizedBox(height: 16),
            TextField(controller: _nom, maxLength: 80, textCapitalization: TextCapitalization.words,
                decoration: deco("Nom", icone: Icons.person_outline), onChanged: (_) => setState(() {})),
            const SizedBox(height: 4),
            TextField(controller: _tel, keyboardType: TextInputType.phone,
                decoration: deco("Numéro de téléphone", aide: "C'est votre identifiant de connexion.", icone: Icons.phone_outlined),
                onChanged: (_) => setState(() {})),
            const SizedBox(height: 12),
            TextField(controller: _email, keyboardType: TextInputType.emailAddress,
                decoration: deco("E-mail (facultatif)", icone: Icons.mail_outline), onChanged: (_) => setState(() {})),
            if (_identifiant) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: AppColors.warning.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Text(
                    "Vous changez un identifiant de connexion. Confirmez avec votre code PIN."
                    "${_telChange ? " Vous vous connecterez ensuite avec ${_sansEspaces(_tel.text)}." : ""}",
                    style: const TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: _pin, keyboardType: TextInputType.number, obscureText: true, maxLength: 4,
                      decoration: deco("Code PIN", icone: Icons.lock_outline)),
                ]),
              ),
            ],
            if (_erreur != null) ...[
              const SizedBox(height: 10),
              Text(_erreur!, style: const TextStyle(color: AppColors.danger, fontWeight: FontWeight.w600)),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _envoi ? null : _enregistrer,
              style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
              child: _envoi
                  ? const SizedBox(width: 22, height: 22, child: CircularProgressIndicator(strokeWidth: 2.5, color: Colors.white))
                  : const Text("Enregistrer", style: TextStyle(fontWeight: FontWeight.w800, fontSize: 16)),
            ),
            const SizedBox(height: 20),
          ]),
        ),
      ),
    );
  }
}
