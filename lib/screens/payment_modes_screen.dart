import 'package:flutter/material.dart';
import '../services/payment_mode_service.dart';
import '../theme/app_theme.dart';
import '../widgets/payment_logo.dart';

/// Choix des modes de paiement acceptés par le business (espace administration).
class PaymentModesScreen extends StatefulWidget {
  final String structureId;
  final String structureName;

  const PaymentModesScreen({super.key, required this.structureId, required this.structureName});

  @override
  State<PaymentModesScreen> createState() => _PaymentModesScreenState();
}

class _PaymentModesScreenState extends State<PaymentModesScreen> {
  final _service = PaymentModeService();
  List<PaymentMode> _modes = [];
  Set<String> _choix = {};
  bool _chargement = true;
  bool _enregistrement = false;
  bool _horsLigne = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    setState(() => _chargement = true);
    final serveur = await _service.depuisServeur(widget.structureId);
    final l = serveur ?? await _service.enCache(widget.structureId);
    if (!mounted) return;
    setState(() {
      _modes = l;
      _choix = PaymentModeService.acceptes(l).map((m) => m.id).toSet();
      _horsLigne = serveur == null;
      _chargement = false;
    });
  }

  bool get _modifie => _modes.any((m) => m.disponible != _choix.contains(m.id));

  Future<void> _enregistrer() async {
    if (_choix.isEmpty) {
      _message('Gardez au moins un mode de paiement.', erreur: true);
      return;
    }
    setState(() => _enregistrement = true);
    try {
      final l = await _service.choisir(widget.structureId, _choix.toList());
      if (!mounted) return;
      setState(() {
        _modes = l;
        _choix = PaymentModeService.acceptes(l).map((m) => m.id).toSet();
      });
      _message('Modes de paiement enregistrés ✅');
    } catch (e) {
      _message(e.toString().replaceFirst('Exception: ', ''), erreur: true);
    } finally {
      if (mounted) setState(() => _enregistrement = false);
    }
  }

  void _message(String texte, {bool erreur = false}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(texte), backgroundColor: erreur ? AppColors.danger : AppColors.success),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(title: const Text('Modes de paiement')),
      body: _chargement
          ? const Center(child: CircularProgressIndicator())
          : RefreshIndicator(
              onRefresh: _charger,
              child: ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  Text(
                    'Cochez les modes que vos clients peuvent utiliser chez ${widget.structureName}. '
                    'Seuls ceux-ci seront proposés à la caisse.',
                    style: const TextStyle(color: AppColors.muted, height: 1.4),
                  ),
                  if (_horsLigne) ...[
                    const SizedBox(height: 12),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: AppColors.warningSoft, borderRadius: BorderRadius.circular(12)),
                      child: const Text('Connexion nécessaire pour modifier les modes de paiement. Tirez vers le bas pour réessayer.',
                          style: TextStyle(color: AppColors.warning, fontWeight: FontWeight.w600)),
                    ),
                  ],
                  const SizedBox(height: 16),
                  ..._modes.map((m) {
                    final coche = _choix.contains(m.id);
                    return Container(
                      margin: const EdgeInsets.only(bottom: 10),
                      decoration: BoxDecoration(
                        color: coche ? AppColors.primarySoft : Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: coche ? AppColors.primary : AppColors.border),
                      ),
                      child: CheckboxListTile(
                        value: coche,
                        onChanged: _horsLigne
                            ? null
                            : (v) => setState(() => v == true ? _choix.add(m.id) : _choix.remove(m.id)),
                        activeColor: AppColors.primary,
                        controlAffinity: ListTileControlAffinity.trailing,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        secondary: PaymentLogo(mode: m),
                        title: Text(m.nom, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                    );
                  }),
                ],
              ),
            ),
      bottomNavigationBar: _horsLigne || _chargement
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  ),
                  onPressed: _modifie && !_enregistrement ? _enregistrer : null,
                  child: _enregistrement
                      ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Text('ENREGISTRER', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ),
            ),
    );
  }
}
