import 'package:flutter/material.dart';
import '../services/collecte_client.dart';
import '../theme/app_theme.dart';

/// Interrupteur de l'espace administration : demander (ou non) le nom et le numéro du client à chaque vente.
class CollecteClientTile extends StatefulWidget {
  final String structureId;
  const CollecteClientTile({super.key, required this.structureId});

  @override
  State<CollecteClientTile> createState() => _CollecteClientTileState();
}

class _CollecteClientTileState extends State<CollecteClientTile> {
  bool? _actif;
  bool _envoi = false;

  @override
  void initState() {
    super.initState();
    _charger();
  }

  Future<void> _charger() async {
    final enCache = await CollecteClient.enCache(widget.structureId);
    if (mounted) setState(() => _actif = enCache);
    final aJour = await CollecteClient.depuisServeur(widget.structureId);
    if (aJour != null && mounted) setState(() => _actif = aJour);
  }

  Future<void> _basculer(bool valeur) async {
    setState(() => _envoi = true);
    try {
      final actif = await CollecteClient.definir(widget.structureId, valeur);
      if (!mounted) return;
      setState(() => _actif = actif);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(actif ? "Le nom et le numéro du client seront demandés à chaque vente." : "Plus rien ne sera demandé au client."),
        backgroundColor: AppColors.success,
      ));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text("Connexion nécessaire pour changer ce réglage."),
        backgroundColor: AppColors.danger,
      ));
    } finally {
      if (mounted) setState(() => _envoi = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    const color = Color(0xFF14B8A6);
    return Container(
      margin: const EdgeInsets.only(bottom: 15),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: AppColors.muted.withValues(alpha: 0.1)),
      ),
      child: SwitchListTile(
        value: _actif ?? false,
        onChanged: _actif == null || _envoi ? null : _basculer,
        activeThumbColor: AppColors.primary,
        secondary: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: color.withValues(alpha: 0.1), borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.badge_rounded, color: color, size: 28),
        ),
        title: const Text("Infos des clients", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
        subtitle: Text(
          (_actif ?? false) ? "Nom et numéro demandés à chaque vente" : "Rien n'est demandé au client",
          style: TextStyle(color: AppColors.muted, fontSize: 13),
        ),
      ),
    );
  }
}
