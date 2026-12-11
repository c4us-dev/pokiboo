import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// En-tête coloré du menu et de « Mon profil » : initiales, nom et profil de l'utilisateur.
class EnteteProfil extends StatelessWidget {
  final String nom;
  final String profil;
  final String? sousTitre;
  final double hautHaut;

  const EnteteProfil({super.key, required this.nom, required this.profil, this.sousTitre, this.hautHaut = 24});

  String get _initiales {
    final mots = nom.trim().split(RegExp(r'\s+')).where((m) => m.isNotEmpty).toList();
    if (mots.isEmpty) return '?';
    return (mots.first[0] + (mots.length > 1 ? mots.last[0] : '')).toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      clipBehavior: Clip.hardEdge,
      decoration: const BoxDecoration(color: AppColors.primary),
      child: Stack(children: [
        Positioned(right: -50, top: -70, child: _cercle(200)),
        Positioned(right: -110, top: 10, child: _cercle(200)),
        Padding(
          padding: EdgeInsets.fromLTRB(20, hautHaut, 20, 24),
          child: Row(children: [
            Container(
              width: 72,
              height: 72,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: Colors.white,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.9), width: 4),
              ),
              child: Text(_initiales, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800, color: AppColors.primaryDark)),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(nom, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 19, fontWeight: FontWeight.bold)),
                const SizedBox(height: 4),
                Text(profil, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: Colors.white.withValues(alpha: 0.88), fontSize: 14)),
                if (sousTitre != null && sousTitre!.isNotEmpty)
                  Text(sousTitre!, style: TextStyle(color: Colors.white.withValues(alpha: 0.75), fontSize: 13)),
              ]),
            ),
          ]),
        ),
      ]),
    );
  }

  Widget _cercle(double d) => Container(
        width: d,
        height: d,
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.1), shape: BoxShape.circle),
      );
}

/// Ligne du menu : icône, libellé et valeur (texte gris ou pastille colorée).
class LigneProfil extends StatelessWidget {
  final IconData icone;
  final String libelle;
  final String? valeur;
  final Color? pastille;
  final Color? couleurPastille;
  final VoidCallback? onTap;
  final Color? couleur;

  const LigneProfil({super.key, required this.icone, required this.libelle, this.valeur, this.pastille,
      this.couleurPastille, this.onTap, this.couleur});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(children: [
          Icon(icone, color: couleur ?? AppColors.muted, size: 24),
          const SizedBox(width: 20),
          Expanded(child: Text(libelle, style: TextStyle(fontSize: 16, color: couleur ?? AppColors.ink))),
          if (valeur != null)
            pastille != null
                ? Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(color: pastille, borderRadius: BorderRadius.circular(20)),
                    child: Text(valeur!, style: TextStyle(color: couleurPastille ?? AppColors.ink, fontWeight: FontWeight.w600)),
                  )
                : Text(valeur!, style: const TextStyle(color: AppColors.muted, fontSize: 15)),
        ]),
      ),
    );
  }
}
