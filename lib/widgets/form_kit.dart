import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:pokiboo/theme/app_theme.dart';

/// Briques communes des formulaires d'ajout (business, catégorie, produit) :
/// même allure partout, et un seul endroit à modifier.

/// Carte blanche avec un titre de section, et un sous-titre facultatif.
class FormSection extends StatelessWidget {
  final String titre;
  final String? sousTitre;
  final IconData? icone;
  final List<Widget> children;

  const FormSection({super.key, required this.titre, this.sousTitre, this.icone, required this.children});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: AppSpace.lg),
      padding: const EdgeInsets.all(AppSpace.lg),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(AppSpace.radius),
        border: Border.all(color: AppColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            if (icone != null) ...[
              Icon(icone, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
            ],
            Text(titre, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: AppColors.ink)),
          ]),
          if (sousTitre != null) ...[
            const SizedBox(height: 2),
            Text(sousTitre!, style: const TextStyle(fontSize: 12.5, color: AppColors.muted)),
          ],
          const SizedBox(height: AppSpace.lg),
          ..._espaces(children),
        ],
      ),
    );
  }

  static List<Widget> _espaces(List<Widget> w) => [
        for (var i = 0; i < w.length; i++) ...[if (i > 0) const SizedBox(height: AppSpace.md), w[i]],
      ];
}

/// Zone photo : invite à ajouter une image, ou aperçu avec un bouton « Changer ».
class PhotoPicker extends StatelessWidget {
  final File? fichier;
  final VoidCallback? onTap;
  final String libelle;
  final String aide;
  final double hauteur;

  const PhotoPicker({
    super.key,
    required this.fichier,
    required this.onTap,
    this.libelle = "Ajouter une photo",
    this.aide = "Appareil photo ou galerie · facultatif",
    this.hauteur = 170,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: AppColors.primarySoft.withValues(alpha: 0.5),
      borderRadius: BorderRadius.circular(AppSpace.radius),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Container(
          height: hauteur,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(AppSpace.radius),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.25), width: 1.2),
          ),
          child: fichier == null
              ? Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: const BoxDecoration(color: AppColors.surface, shape: BoxShape.circle),
                      child: const Icon(Icons.add_a_photo_outlined, color: AppColors.primary),
                    ),
                    const SizedBox(height: 10),
                    Text(libelle, style: const TextStyle(fontWeight: FontWeight.w600, color: AppColors.ink)),
                    const SizedBox(height: 2),
                    Text(aide, style: const TextStyle(fontSize: 12, color: AppColors.muted)),
                  ],
                )
              : Stack(fit: StackFit.expand, children: [
                  Image.file(fichier!, fit: BoxFit.cover, cacheWidth: 1080),
                  Positioned(
                    right: 10,
                    bottom: 10,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: AppColors.ink.withValues(alpha: 0.75),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: const Row(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.edit_outlined, size: 14, color: Colors.white),
                        SizedBox(width: 6),
                        Text("Changer", style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.w600)),
                      ]),
                    ),
                  ),
                ]),
        ),
      ),
    );
  }
}

/// Demande la source (appareil photo ou galerie) puis renvoie l'image choisie, ou null.
Future<File?> choisirPhoto(BuildContext context) async {
  final source = await showModalBottomSheet<ImageSource>(
    context: context,
    builder: (ctx) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 16, 8, 8),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Text("Ajouter une photo", style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: AppColors.primary),
            title: const Text("Prendre une photo"),
            onTap: () => Navigator.pop(ctx, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: AppColors.primary),
            title: const Text("Choisir dans la galerie"),
            onTap: () => Navigator.pop(ctx, ImageSource.gallery),
          ),
        ]),
      ),
    ),
  );
  if (source == null) return null;
  // Photo réduite à l'envoi : téléversement plus rapide sur réseau mobile
  final img = await ImagePicker().pickImage(source: source, imageQuality: 80, maxWidth: 1600, maxHeight: 1600);
  return img == null ? null : File(img.path);
}

/// Bandeau discret affiché quand il n'y a pas de connexion.
class OfflineBanner extends StatelessWidget {
  final String message;
  const OfflineBanner({super.key, required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: AppSpace.lg),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: AppColors.warningSoft,
        borderRadius: BorderRadius.circular(AppSpace.radius),
        border: Border.all(color: AppColors.warning.withValues(alpha: 0.3)),
      ),
      child: Row(children: [
        const Icon(Icons.wifi_off_rounded, color: AppColors.warning, size: 20),
        const SizedBox(width: 10),
        Expanded(
          child: Text(message,
              style: const TextStyle(color: AppColors.inkSoft, fontSize: 13, fontWeight: FontWeight.w500)),
        ),
      ]),
    );
  }
}

/// Bouton d'enregistrement fixé en bas de l'écran, toujours visible.
class SaveBar extends StatelessWidget {
  final String libelle;
  final bool chargement;
  final VoidCallback? onPressed;
  final IconData icone;

  const SaveBar({
    super.key,
    required this.libelle,
    required this.chargement,
    required this.onPressed,
    this.icone = Icons.check_rounded,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(
        color: AppColors.surface,
        border: Border(top: BorderSide(color: AppColors.border)),
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(AppSpace.lg, AppSpace.md, AppSpace.lg, AppSpace.md),
          child: SizedBox(
            height: 52,
            child: ElevatedButton.icon(
              onPressed: chargement ? null : onPressed,
              style: ElevatedButton.styleFrom(
                disabledBackgroundColor: chargement ? AppColors.primary : AppColors.border,
                disabledForegroundColor: chargement ? Colors.white : AppColors.muted,
              ),
              icon: chargement
                  ? const SizedBox(
                      width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(icone),
              label: Text(chargement ? "Enregistrement…" : libelle),
            ),
          ),
        ),
      ),
    );
  }
}

/// Décoration de champ : s'appuie sur le thème global (bordures, couleurs, arrondis).
InputDecoration champ(
  String label,
  IconData icone, {
  String? indice,
  String? aide,
  String? erreur,
  Widget? suffixe,
  String? suffixeTexte,
}) {
  return InputDecoration(
    labelText: label,
    hintText: indice,
    helperText: aide,
    helperMaxLines: 2,
    errorText: erreur,
    errorMaxLines: 2,
    prefixIcon: Icon(icone, size: 20),
    suffixIcon: suffixe,
    suffixText: suffixeTexte,
    suffixStyle: const TextStyle(color: AppColors.muted, fontWeight: FontWeight.w600),
  );
}

/// Indicateur à droite d'un champ « nom » vérifié auprès du serveur.
Widget? etatVerification({required bool enCours, required bool valide}) {
  if (enCours) {
    return const Padding(
      padding: EdgeInsets.all(14),
      child: SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2)),
    );
  }
  return valide ? const Icon(Icons.check_circle_rounded, color: AppColors.success) : null;
}
