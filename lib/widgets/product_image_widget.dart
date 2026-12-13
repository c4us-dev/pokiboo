import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:pokiboo/services/images_adaptees.dart';

class ProductImageWidget extends StatelessWidget {
  final String? localPath;
  final String networkUrl;
  final double? width;
  final double? height;
  final BorderRadius? borderRadius;

  const ProductImageWidget({
    super.key,
    this.localPath,
    required this.networkUrl,
    this.width,
    this.height,
    this.borderRadius,
  });

  @override
  Widget build(BuildContext context) {
    // Sans largeur donnée (cases de grille), on mesure la place réelle pour ne pas
    // télécharger ni décoder une photo de la largeur de l'écran.
    if (width == null || !width!.isFinite) {
      return LayoutBuilder(builder: (context, c) => _construire(context, c.hasBoundedWidth ? c.maxWidth : null));
    }
    return _construire(context, width);
  }

  Widget _construire(BuildContext context, double? largeurAffichee) {
    // 1. Assainissement du chemin local
    final String? cleanPath = (localPath != null &&
        localPath != "null" &&
        localPath!.trim().isNotEmpty)
        ? localPath!.trim()
        : null;

    final bool hasNetworkUrl = networkUrl.isNotEmpty &&
        networkUrl != "null" &&
        networkUrl.startsWith("http");

    // Pas d'accès disque synchrone ici (existsSync/lengthSync à chaque affichage faisaient
    // saccader les grilles) : si le fichier manque, errorBuilder bascule sur le réseau.
    // Le nom du fichier change quand l'image change (cache par empreinte d'URL), donc le
    // chemin suffit comme clé.
    final int largeurDecodage = _largeurDecodage(context, largeurAffichee);
    Widget content;
    if (cleanPath != null) {
      content = Image.file(
        File(cleanPath),
        key: ValueKey("file_$cleanPath"),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        cacheWidth: largeurDecodage,
        errorBuilder: (_, __, ___) => _buildNetworkOrPlaceholder(hasNetworkUrl, largeurDecodage),
      );
    } else if (hasNetworkUrl) {
      content = _buildCachedNetworkImage(largeurDecodage);
    } else {
      content = _buildErrorPlaceholder();
    }

    Widget container = SizedBox(
      width: width ?? double.infinity,
      height: height ?? double.infinity,
      child: content,
    );

    if (borderRadius != null) {
      container = ClipRRect(
        borderRadius: borderRadius!,
        child: container,
      );
    }

    return container;
  }

  /// Décoder l'image à la taille affichée (et non en 4000 px) : moins de mémoire, défilement fluide.
  int _largeurDecodage(BuildContext context, double? largeurAffichee) {
    final mq = MediaQuery.of(context);
    final logique = largeurAffichee ?? mq.size.width;
    return (logique * mq.devicePixelRatio).clamp(64, 1080).round();
  }

  Widget _buildNetworkOrPlaceholder(bool hasNetworkUrl, int largeur) {
    if (hasNetworkUrl) {
      return _buildCachedNetworkImage(largeur);
    }
    return _buildErrorPlaceholder();
  }

  Widget _buildCachedNetworkImage(int largeur) {
    // Taille préparée par le serveur (160/480/1080) : une vignette ne télécharge plus la photo entière.
    final adresse = ImagesAdaptees.url(networkUrl, largeur);
    return CachedNetworkImage(
      key: ValueKey("net_$adresse"),
      imageUrl: adresse,
      memCacheWidth: largeur,
      fit: BoxFit.cover,
      fadeInDuration: Duration.zero,
      fadeOutDuration: Duration.zero,
      placeholder: (context, url) => Container(
        color: AppColors.background,
        child: const Center(
          child: SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppColors.primary),
          ),
        ),
      ),
      errorWidget: (context, url, error) => _buildErrorPlaceholder(),
    );
  }

  Widget _buildErrorPlaceholder() {
    return Container(
      color: AppColors.background,
      child: const Center(
        child: Icon(Icons.inventory_2_outlined, color: AppColors.subtle, size: 30),
      ),
    );
  }
}