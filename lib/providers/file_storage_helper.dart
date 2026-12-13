import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as path;
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:pokiboo/services/images_adaptees.dart';

/// Copie locale des images (produits, catégories, structures) pour l'affichage hors ligne.
///
/// Avant : chaque synchronisation retéléchargeait TOUTES les images, toutes en même temps.
/// Maintenant : le nom du fichier contient une empreinte de l'URL ; si le fichier existe déjà,
/// rien n'est téléchargé. Au plus 3 téléchargements à la fois.
class FileStorageHelper {
  static Directory? _dossier;
  static int _actifs = 0;
  static final List<Completer<void>> _file = [];
  static const int _maxSimultanes = 3;

  static Future<Directory> _getImagesDir() async {
    if (_dossier != null) return _dossier!;
    final appDir = await getApplicationDocumentsDirectory();
    final imagesDir = Directory(path.join(appDir.path, 'product_images'));
    if (!await imagesDir.exists()) await imagesDir.create(recursive: true);
    return _dossier = imagesDir;
  }

  /// Renvoie le chemin local de l'image, en la téléchargeant seulement si nécessaire.
  /// La copie est téléchargée à la taille de l'écran (480 px sur téléphone) et non en taille d'origine.
  static Future<String?> saveImageLocally(String adresse, String entityId) async {
    final imageUrl = ImagesAdaptees.urlHorsLigne(adresse, pleineLargeur: entityId.startsWith('struct_'));
    try {
      final dir = await _getImagesDir();
      final file = File(path.join(dir.path, '${entityId}_${_empreinte(imageUrl)}.jpg'));
      if (await file.exists() && await file.length() > 0) return file.path;

      await _attendreTour();
      try {
        final response = await http.get(Uri.parse(imageUrl)).timeout(const Duration(seconds: 20));
        if (response.statusCode != 200 || response.bodyBytes.isEmpty) return null;
        await file.writeAsBytes(response.bodyBytes, flush: true);
        _supprimerAnciennes(dir, entityId, file.path);
        return file.path;
      } finally {
        _libererTour();
      }
    } catch (e) {
      debugPrint("Image non enregistrée ($entityId) : $e");
      return null;
    }
  }

  static Future<void> _attendreTour() async {
    if (_actifs < _maxSimultanes) {
      _actifs++;
      return;
    }
    final c = Completer<void>();
    _file.add(c);
    await c.future; // le tour est transmis par _libererTour
  }

  static void _libererTour() {
    if (_file.isNotEmpty) {
      _file.removeAt(0).complete();
    } else {
      _actifs--;
    }
  }

  /// Supprime les anciennes versions de l'image d'une même entité (photo remplacée).
  static void _supprimerAnciennes(Directory dir, String entityId, String garder) {
    dir.list().listen((f) {
      final nom = path.basename(f.path);
      if (f.path != garder && (nom == '$entityId.jpg' || nom.startsWith('${entityId}_'))) {
        f.delete().catchError((_) => f);
      }
    });
  }

  /// FNV-1a 32 bits : stable d'un lancement à l'autre (String.hashCode ne l'est pas garanti).
  static String _empreinte(String s) {
    var h = 0x811c9dc5;
    for (final c in s.codeUnits) {
      h ^= c;
      h = (h * 0x01000193) & 0xffffffff;
    }
    return h.toRadixString(16);
  }
}
