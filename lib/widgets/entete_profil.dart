import 'package:pokiboo/services/images_adaptees.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';

import '../theme/app_theme.dart';

/// Initiales d'un nom (« Awa Ouédraogo » -> « AO »).
String initialesDe(String nom) {
  final mots = nom.trim().split(RegExp(r'\s+')).where((m) => m.isNotEmpty).toList();
  if (mots.isEmpty) return '?';
  return (mots.first[0] + (mots.length > 1 ? mots.last[0] : '')).toUpperCase();
}

/// Photo de profil ronde, ou les initiales s'il n'y a pas de photo (ou hors connexion sans cache).
class AvatarUtilisateur extends StatelessWidget {
  final String nom;
  final String? photoUrl;
  final double taille;
  final Color fond;
  final Color texte;

  const AvatarUtilisateur({super.key, required this.nom, this.photoUrl, this.taille = 48,
      this.fond = AppColors.primary, this.texte = Colors.white});

  @override
  Widget build(BuildContext context) {
    final initiales = Container(
      width: taille,
      height: taille,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: fond, shape: BoxShape.circle),
      child: Text(initialesDe(nom), style: TextStyle(color: texte, fontWeight: FontWeight.w800, fontSize: taille * 0.34)),
    );
    if (photoUrl == null) return initiales;
    return ClipOval(
      child: CachedNetworkImage(
        imageUrl: ImagesAdaptees.url(photoUrl!, taille * MediaQuery.of(context).devicePixelRatio),
        width: taille,
        height: taille,
        fit: BoxFit.cover,
        placeholder: (_, __) => initiales,
        errorWidget: (_, __, ___) => initiales,
      ),
    );
  }
}

/// En-tête coloré du menu et de « Mon profil » : initiales, nom et profil de l'utilisateur.
class EnteteProfil extends StatelessWidget {
  final String nom;
  final String profil;
  final String? sousTitre;
  final double hautHaut;
  final String? photoUrl;
  /// Si présent : la photo est touchable, avec un badge appareil photo (changer la photo).
  final VoidCallback? onPhoto;
  final bool envoiEnCours;

  const EnteteProfil({super.key, required this.nom, required this.profil, this.sousTitre, this.hautHaut = 24,
      this.photoUrl, this.onPhoto, this.envoiEnCours = false});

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
            GestureDetector(
              onTap: onPhoto,
              child: Semantics(
                button: onPhoto != null,
                label: onPhoto != null ? 'Changer ma photo' : null,
                child: Stack(clipBehavior: Clip.none, children: [
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: AvatarUtilisateur(nom: nom, photoUrl: photoUrl, taille: 70, fond: Colors.white, texte: AppColors.primaryDark),
                  ),
                  if (envoiEnCours)
                    const Positioned.fill(
                      child: Center(child: SizedBox(width: 28, height: 28, child: CircularProgressIndicator(strokeWidth: 3))),
                    ),
                  if (onPhoto != null)
                    Positioned(
                      right: -2,
                      bottom: -2,
                      child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                          color: AppColors.ink,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 2),
                        ),
                        child: const Icon(Icons.photo_camera_rounded, size: 16, color: Colors.white),
                      ),
                    ),
                ]),
              ),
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
