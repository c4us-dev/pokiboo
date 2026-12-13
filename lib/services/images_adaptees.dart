import 'dart:ui' as ui;

/// Photos adaptées à l'écran. Le serveur prépare chaque photo en 3 largeurs (160, 480 et 1080 px) ;
/// on demande la plus petite qui suffit avec `?w=`. Un ancien serveur ignore simplement ce paramètre.
class ImagesAdaptees {
  static const largeurs = [160, 480, 1080];
  static final _photoApi = RegExp(r'/image/[^/?#]+$');

  /// Largeur préparée juste au-dessus de [pixels] (pixels physiques).
  static int largeurPour(num pixels) =>
      largeurs.firstWhere((l) => l >= pixels, orElse: () => largeurs.last);

  /// Adresse de la photo à la largeur adaptée à [pixels]. Les autres adresses ne changent pas.
  static String url(String url, num pixels) =>
      _photoApi.hasMatch(url) ? '$url?w=${largeurPour(pixels)}' : url;

  /// Taille de la copie gardée pour le hors-ligne. Produits et catégories (grilles, 2 colonnes et
  /// plus) : 480 px sur téléphone (jusqu'à 1200 px de large), 1080 px sur tablette.
  /// Photo de business (bandeau pleine largeur, [pleineLargeur]) : la largeur de l'écran.
  static String urlHorsLigne(String adresse, {bool pleineLargeur = false}) {
    final vues = ui.PlatformDispatcher.instance.views;
    final ecran = vues.isEmpty ? 0.0 : vues.first.physicalSize.shortestSide;
    if (pleineLargeur) return url(adresse, ecran);
    return url(adresse, ecran <= 1200 ? 480 : 1080);
  }
}
