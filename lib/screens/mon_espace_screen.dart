import 'package:pokiboo/services/images_adaptees.dart';
import 'package:pokiboo/services/droits.dart';
import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:image_picker/image_picker.dart';
import '../services/structure_service.dart';
import '../services/network_checker.dart';
import '../services/sync_service.dart';
import '../models/subscription_plan.dart';
import 'structure_admin_screen.dart';
import '../services/paie_service.dart';
import '../utils/format.dart';
import '../utils/abonnement.dart';
import 'subscription_screen.dart';

/// Photo d'un business : cache disque (pas de re-téléchargement à chaque ouverture)
/// et décodage à la taille affichée.
Widget _photoBusiness(BuildContext context, String chemin, {double iconeTaille = 40}) {
  final largeur = (MediaQuery.of(context).size.width * MediaQuery.of(context).devicePixelRatio).round().clamp(200, 1080);
  final erreur = Center(child: Icon(Icons.image_not_supported_outlined, size: iconeTaille, color: AppColors.subtle));
  if (chemin.startsWith('http')) {
    return CachedNetworkImage(
      imageUrl: ImagesAdaptees.url(chemin, largeur),
      fit: BoxFit.cover,
      memCacheWidth: largeur,
      fadeInDuration: const Duration(milliseconds: 150),
      placeholder: (_, __) => Container(color: AppColors.surfaceAlt),
      errorWidget: (_, __, ___) => erreur,
    );
  }
  return Image.file(
    File(chemin),
    key: ValueKey(chemin),
    fit: BoxFit.cover,
    cacheWidth: largeur,
    gaplessPlayback: true,
    errorBuilder: (_, __, ___) => erreur,
  );
}

class MonEspaceScreen extends StatefulWidget {
  const MonEspaceScreen({super.key});

  @override
  State<MonEspaceScreen> createState() => _MonEspaceScreenState();
}

class _MonEspaceScreenState extends State<MonEspaceScreen> {
  final StructureService _structureService = StructureService();
  final SyncService _syncService = SyncService();
  final ImagePicker _picker = ImagePicker();
  bool isLoading = true;
  bool isCheckingNetwork = false;
  bool isBackendAccessible = true;
  List<dynamic> userStructures = [];
  String _prenom = '';

  @override
  void initState() {
    super.initState();
    // Affichage immédiat de la dernière liste connue, rafraîchie ensuite en arrière-plan
    if (_derniereListe.isNotEmpty) {
      userStructures = List.of(_derniereListe);
      isBackendAccessible = true;
    }
    _checkNetworkAndLoad();
    SharedPreferences.getInstance().then((p) {
      final nom = (p.getString('userName') ?? '').trim();
      if (mounted && nom.isNotEmpty) setState(() => _prenom = nom.split(RegExp(r'\s+')).first);
    });
    if (_derniereListe.isNotEmpty) _chargerDuJour();
  }

  /// Dernière liste reçue du serveur (gardée pendant la session de l'app).
  static List<dynamic> _derniereListe = [];

  /// Nom de chaque type de business, par identifiant : le business garde l'identifiant de son type.
  static Map<String, String> _nomsTypes = {};

  static Map<String, String> _indexerTypes(List<dynamic> types) => {
        for (final t in types)
          if (t is Map && t['id'] != null && (t['nomType'] ?? '').toString().trim().isNotEmpty)
            t['id'].toString(): t['nomType'].toString().trim(),
      };

  Future<void> _chargerTypes() async {
    final types = await _structureService.getAllTypeStructures();
    final index = _indexerTypes(types);
    if (index.isNotEmpty && mounted) setState(() => _nomsTypes = index);
  }

  /// Nom du type à afficher : jamais un identifiant brut.
  String _nomDuType(dynamic valeur) {
    final v = _parseLabel(valeur);
    if (v.isEmpty) return '';
    final nom = _nomsTypes[v];
    if (nom != null) return nom;
    final ressembleAUnId = RegExp(r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-').hasMatch(v);
    return ressembleAUnId ? '' : v;
  }

  /// Déclenche la synchronisation globale complète (Queue + Profil + Tables connexes)
  Future<void> _triggerFullSync() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? userId = prefs.getString('userId');

      if (userId != null && userId.isNotEmpty) {
        debugPrint("🚀 Déclenchement de la synchronisation globale depuis Mon Espace...");
        await _syncService.fullSynchronization(userId);
      } else {
        debugPrint("⚠️ Impossible de synchroniser : aucun userId trouvé.");
      }
    } catch (e) {
      debugPrint("❌ Erreur lors de la synchronisation : $e");
    }
  }

  Future<void> _checkNetworkAndLoad() async {
    if (!mounted) return;
    final dejaAffiche = userStructures.isNotEmpty;
    setState(() {
      // Pas d'écran de chargement si une liste est déjà affichée
      isLoading = !dejaAffiche;
      isCheckingNetwork = !dejaAffiche;
    });

    try {
      bool online = await NetworkChecker.isBackendAccessible();
      if (mounted) {
        setState(() => isBackendAccessible = online);
      }
      if (online) {
        await Future.wait([_loadStructures(), _chargerTypes()]);
      }
    } catch (e) {
      debugPrint(" Erreur lors de la vérification réseau : $e");
      if (mounted) {
        setState(() => isBackendAccessible = false);
      }
    } finally {
      if (mounted) {
        setState(() {
          isLoading = false;
          isCheckingNetwork = false;
        });
      }
    }
  }

  Future<void> _loadStructures() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final String? userId = prefs.getString('userId');
      if (userId != null) {
        List<dynamic> result = await _structureService.getStructuresByUser(userId);
        if (mounted) {
          setState(() {
            userStructures = result;
          });
          _derniereListe = List.of(result);
          _chargerDuJour();
        }
      }
    } catch (e) {
      debugPrint(" Erreur de chargement des structures : $e");
    }
  }

  Future<void> _navigateToAdmin(dynamic s) async {
    final prefs = await SharedPreferences.getInstance();
    final String id = (s['idStructure'] ?? s['id'] ?? s['structureId'] ?? '').toString();
    final String nom = s['nomStructure'] ?? s['nom'] ?? 'Structure';

    await prefs.setString('selected_structure_id', id);
    await prefs.setString('selected_structure_name', nom);
    await prefs.setString('codeStructure', s['codeStructure'] ?? s['code'] ?? '');
    await Droits.pourBusiness(s is Map ? s : null);
    await prefs.reload();

    if (!mounted) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StructureAdminScreen(
          structureId: id,
          structureName: nom,
        ),
      ),
    );
  }

  bool _isExpired(dynamic s) => s is Map && Abonnement.expire(s);

  String _parseLabel(dynamic item) {
    if (item == null) return '';
    if (item is Map) {
      return (item['nom_type'] ??
              item['nom_ville'] ??
              item['nomType'] ??
              item['nomVille'] ??
              item['libelle'] ??
              item['nom'] ??
              item['designation'] ??
              item['name'] ??
              item['label'] ??
              '')
          .toString()
          .trim();
    }
    return item.toString().trim();
  }

  String? _ancienneUrl;

  /// Renvoie null si tout s'est bien passé, sinon le message d'erreur à afficher.
  Future<String?> _submitStructureUpdate({
    required String id,
    required Map<String, dynamic> updatedStructure,
    File? imageFile,
  }) async {
    try {
      bool success = await _structureService.updateStructure(
        id,
        updatedStructure,
        imageFile: imageFile,
      );
      // Nouvelle photo : retirer l'ancienne du cache pour ne pas la réafficher
      final ancienne = _ancienneUrl;
      if (success && imageFile != null && ancienne != null && ancienne.startsWith('http')) {
        await CachedNetworkImage.evictFromCache(ancienne);
      }
      return success ? null : "Échec de la mise à jour";
    } catch (e) {
      final msg = e.toString().replaceFirst('Exception: ', '');
      return msg.isEmpty ? "Échec de la mise à jour" : msg;
    }
  }

  Future<void> _showEditDialog(dynamic s) async {
    final String id = (s['idStructure'] ?? s['id'] ?? s['structureId'] ?? '').toString();

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(
        child: CircularProgressIndicator(color: AppColors.primary),
      ),
    );

    List<dynamic> rawTypes = [];
    List<dynamic> rawVilles = [];

    try {
      final results = await Future.wait([
        _structureService.getAllTypeStructures(),
        _structureService.getAllVilleStructures(),
      ]);
      rawTypes = results[0] ?? [];
      rawVilles = results[1] ?? [];
    } catch (e) {
      debugPrint(" Erreur chargement listes types/villes : $e");
    } finally {
      if (mounted) Navigator.pop(context);
    }

    // Liste injoignable (hors ligne) : on garde celle déjà connue.
    var nomsTypes = _indexerTypes(rawTypes);
    if (nomsTypes.isEmpty) {
      nomsTypes = _nomsTypes;
    } else {
      _nomsTypes = nomsTypes;
    }

    List<String> villesList = rawVilles.map((e) => _parseLabel(e)).where((e) => e.isNotEmpty).toSet().toList();

    String extraireValeur(List<String> cles) {
      for (String cle in cles) {
        if (s[cle] != null) {
          return _parseLabel(s[cle]);
        }
      }
      return '';
    }

    final String nomParDefaut = extraireValeur(['nomStructure', 'nom', 'nom_structure']);
    final String typeParDefaut = extraireValeur(['typeStructure', 'nom_type', 'nomType', 'type', 'type_structure']);
    final String descParDefaut = extraireValeur(['descriptionStructure', 'descStructure', 'description', 'desc']);
    final String villeParDefaut =
        extraireValeur(['villeStructure', 'nom_ville', 'nomVille', 'ville', 'ville_structure']);
    final String cpParDefaut = extraireValeur(['codePoste', 'cp', 'codePostal', 'code_postal']);
    final String rueParDefaut = extraireValeur(['rueStructure', 'adresseStructure', 'adresse', 'rue']);
    final String gpsParDefaut = extraireValeur(['geoLocStructure', 'gps', 'coordonnees', 'gpsStructure']);

    String? currentPhotoPath =
        extraireValeur(['structPhotoUrl', 'photoStructure', 'photo', 'photo_structure', 'logo', 'image', 'photoPath']);
    if ((currentPhotoPath?.isEmpty ?? true) || currentPhotoPath == "null") {
      currentPhotoPath = null;
    }

    final TextEditingController nomController = TextEditingController(text: nomParDefaut);
    final TextEditingController descController = TextEditingController(text: descParDefaut);
    final TextEditingController cpController = TextEditingController(text: cpParDefaut);
    final TextEditingController rueController = TextEditingController(text: rueParDefaut);
    final TextEditingController gpsController = TextEditingController(text: gpsParDefaut);

    // Le business garde l'identifiant de son type ; un ancien business peut avoir gardé le nom.
    String? selectedType = typeParDefaut.isEmpty
        ? null
        : nomsTypes.containsKey(typeParDefaut)
            ? typeParDefaut
            : nomsTypes.entries
                .firstWhere((e) => e.value.toLowerCase() == typeParDefaut.toLowerCase(),
                    orElse: () => MapEntry(typeParDefaut, ''))
                .key;
    // Type introuvable dans la liste : il reste choisi, affiché sous un libellé neutre.
    final typesList = Map<String, String>.of(nomsTypes);
    if (selectedType != null && !typesList.containsKey(selectedType)) {
      typesList[selectedType] = _nomDuType(selectedType).isEmpty ? 'Type actuel' : _nomDuType(selectedType);
    }
    String? selectedVille = villeParDefaut.isNotEmpty ? villeParDefaut : null;

    if (selectedVille != null && selectedVille.isNotEmpty && !villesList.contains(selectedVille)) {
      villesList.add(selectedVille);
    }

    File? selectedNewImage;
    final formKey = GlobalKey<FormState>();

    if (!mounted) return;

    await showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setStateDialog) {
            Future<void> pickImage() async {
              try {
                final XFile? pickedFile = await _picker.pickImage(
                  source: ImageSource.gallery,
                  imageQuality: 80,
                  maxWidth: 1600,
                  maxHeight: 1600,
                );
                if (pickedFile != null) {
                  setStateDialog(() {
                    selectedNewImage = File(pickedFile.path);
                  });
                }
              } catch (e) {
                debugPrint("Erreur de sélection d'image : $e");
              }
            }

            Widget buildPhotoWidget() {
              return Center(
                child: Stack(
                  children: [
                    Container(
                      height: 140,
                      width: double.infinity,
                      decoration: BoxDecoration(
                        color: AppColors.background,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: AppColors.border, width: 1.5),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(15),
                        child: selectedNewImage != null
                            ? Image.file(
                                selectedNewImage!,
                                key: ValueKey(selectedNewImage!.path + DateTime.now().toString()),
                                fit: BoxFit.cover,
                              )
                            : (currentPhotoPath != null && currentPhotoPath!.isNotEmpty)
                                ? _photoBusiness(context, currentPhotoPath!)
                                : Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: const [
                                      Icon(Icons.add_a_photo_outlined, size: 36, color: AppColors.primary),
                                      SizedBox(height: 6),
                                      Text("Ajouter une photo",
                                          style: TextStyle(
                                              color: AppColors.muted, fontWeight: FontWeight.w600, fontSize: 13)),
                                    ],
                                  ),
                      ),
                    ),
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(color: AppColors.ink.withOpacity(0.2), blurRadius: 4, offset: const Offset(0, 2))
                          ],
                        ),
                        child: const Icon(Icons.camera_alt, color: Colors.white, size: 18),
                      ),
                    )
                  ],
                ),
              );
            }

            return Dialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              elevation: 0,
              backgroundColor: Colors.transparent,
              child: Container(
                padding: const EdgeInsets.all(24),
                constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [
                    BoxShadow(color: AppColors.ink.withOpacity(0.1), blurRadius: 20, offset: const Offset(0, 10))
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: AppColors.primary.withOpacity(0.1),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: const Icon(Icons.edit_rounded, color: AppColors.primary, size: 24),
                        ),
                        const SizedBox(width: 14),
                        const Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                "Modifier la structure",
                                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 18, color: Colors.black87),
                              ),
                              SizedBox(height: 2),
                              Text(
                                "Mettez à jour les informations de votre structure",
                                style: TextStyle(color: AppColors.muted, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close, color: AppColors.muted),
                          onPressed: () => Navigator.pop(ctx),
                        ),
                      ],
                    ),
                    const Divider(height: 28),
                    Expanded(
                      child: Form(
                        key: formKey,
                        child: SingleChildScrollView(
                          physics: const BouncingScrollPhysics(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              InkWell(
                                onTap: pickImage,
                                borderRadius: BorderRadius.circular(16),
                                child: buildPhotoWidget(),
                              ),
                              const SizedBox(height: 20),
                              TextFormField(
                                controller: nomController,
                                decoration: InputDecoration(
                                  labelText: "Nom de la structure *",
                                  prefixIcon: const Icon(Icons.storefront_rounded, color: AppColors.primary),
                                  filled: true,
                                  fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                ),
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return "Le nom est requis";
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 16),
                              DropdownButtonFormField<String>(
                                value: typesList.containsKey(selectedType) ? selectedType : null,
                                isExpanded: true,
                                hint: const Text("Sélectionnez le type"),
                                decoration: InputDecoration(
                                  labelText: "Type de structure",
                                  prefixIcon: const Icon(Icons.category_rounded, color: AppColors.primary),
                                  filled: true,
                                  fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                ),
                                items: typesList.entries.map((t) {
                                  return DropdownMenuItem<String>(
                                    value: t.key,
                                    child: Text(t.value, overflow: TextOverflow.ellipsis),
                                  );
                                }).toList(),
                                onChanged: (val) {
                                  setStateDialog(() {
                                    selectedType = val;
                                  });
                                },
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: descController,
                                maxLines: 3,
                                decoration: InputDecoration(
                                  labelText: "Description",
                                  alignLabelWithHint: true,
                                  prefixIcon: const Padding(
                                    padding: EdgeInsets.only(bottom: 40.0),
                                    child: Icon(Icons.description_rounded, color: AppColors.primary),
                                  ),
                                  filled: true,
                                  fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                ),
                              ),
                              const SizedBox(height: 16),
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: DropdownButtonFormField<String>(
                                      value: villesList.contains(selectedVille) ? selectedVille : null,
                                      isExpanded: true,
                                      hint: const Text("Ville"),
                                      decoration: InputDecoration(
                                        labelText: "Ville",
                                        prefixIcon: const Icon(Icons.location_city_rounded, color: AppColors.primary),
                                        filled: true,
                                        fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                        border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: BorderSide(color: AppColors.border)),
                                        enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: BorderSide(color: AppColors.border)),
                                        focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                      ),
                                      items: villesList.map((String ville) {
                                        return DropdownMenuItem<String>(
                                          value: ville,
                                          child: Text(ville, overflow: TextOverflow.ellipsis),
                                        );
                                      }).toList(),
                                      onChanged: (val) {
                                        setStateDialog(() {
                                          selectedVille = val;
                                        });
                                      },
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    flex: 2,
                                    child: TextFormField(
                                      controller: cpController,
                                      keyboardType: TextInputType.text,
                                      decoration: InputDecoration(
                                        labelText: "C. Postal",
                                        prefixIcon:
                                            const Icon(Icons.markunread_mailbox_rounded, color: AppColors.primary),
                                        filled: true,
                                        fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                        border: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: BorderSide(color: AppColors.border)),
                                        enabledBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: BorderSide(color: AppColors.border)),
                                        focusedBorder: OutlineInputBorder(
                                            borderRadius: BorderRadius.circular(12),
                                            borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: rueController,
                                decoration: InputDecoration(
                                  labelText: "Rue / Adresse",
                                  prefixIcon: const Icon(Icons.map_rounded, color: AppColors.primary),
                                  filled: true,
                                  fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                ),
                              ),
                              const SizedBox(height: 16),
                              TextFormField(
                                controller: gpsController,
                                decoration: InputDecoration(
                                  labelText: "GPS / Géolocalisation",
                                  prefixIcon: const Icon(Icons.gps_fixed_rounded, color: AppColors.primary),
                                  suffixIcon: const Icon(Icons.my_location_rounded, color: AppColors.muted),
                                  filled: true,
                                  fillColor: AppColors.surfaceAlt.withOpacity(0.5),
                                  border: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: BorderSide(color: AppColors.border)),
                                  focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(12),
                                      borderSide: const BorderSide(color: AppColors.primary, width: 2)),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 20),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              side: BorderSide(color: AppColors.border),
                            ),
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text("Annuler",
                                style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.bold)),
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: ElevatedButton(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              padding: const EdgeInsets.symmetric(vertical: 14),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                              elevation: 0,
                            ),
                            onPressed: () async {
                              if (!formKey.currentState!.validate()) return;

                              showDialog(
                                context: context,
                                barrierDismissible: false,
                                builder: (_) => const Center(
                                  child: CircularProgressIndicator(color: AppColors.primary),
                                ),
                              );

                              Map<String, dynamic> updatedStructure = Map<String, dynamic>.from(s);
                              updatedStructure['nomStructure'] = nomController.text.trim();
                              updatedStructure['typeStructure'] = selectedType ?? '';
                              updatedStructure['descriptionStructure'] = descController.text.trim();
                              updatedStructure['villeStructure'] = selectedVille ?? '';
                              updatedStructure['codePoste'] = cpController.text.trim();
                              updatedStructure['rueStructure'] = rueController.text.trim();
                              updatedStructure['geoLocStructure'] = gpsController.text.trim();

                              _ancienneUrl = s['structPhotoUrl']?.toString();
                              if (selectedNewImage != null) {
                                updatedStructure['structPhotoUrl'] = selectedNewImage!.path;
                              }

                              final String? erreur = await _submitStructureUpdate(
                                id: id,
                                updatedStructure: updatedStructure,
                                imageFile: selectedNewImage,
                              );

                              if (!mounted) return;
                              // Le contexte de la boîte de dialogue disparaît à sa fermeture :
                              // les messages passent par celui de l'écran.
                              final messenger = ScaffoldMessenger.of(this.context);
                              Navigator.pop(context); // Masquer le loader
                              if (erreur == null) {
                                Navigator.pop(ctx); // Fermer la boîte de dialogue
                                messenger.showSnackBar(
                                  const SnackBar(
                                    content: Text("Structure mise à jour"),
                                    backgroundColor: AppColors.success,
                                  ),
                                );
                                await _triggerFullSync();
                                await _checkNetworkAndLoad();
                              } else {
                                messenger.showSnackBar(
                                  SnackBar(content: Text(erreur), backgroundColor: AppColors.danger),
                                );
                              }
                            },
                            child: const Text("Enregistrer",
                                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Future<void> _handleMenuAction(String value, dynamic s) async {
    final String id = (s['idStructure'] ?? s['id'] ?? s['structureId'] ?? '').toString();

    if (value == 'edit') {
      await _showEditDialog(s);
      return;
    }

    if (value == 'deactivate' || value == 'activate') {
      bool targetStatus = (value == 'activate');

      bool? confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text("${targetStatus ? 'Activer' : 'Désactiver'} la structure"),
          content: Text("Êtes-vous sûr de vouloir ${targetStatus ? 'activer' : 'désactiver'} cette structure ?"),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text("Annuler")),
            TextButton(
                onPressed: () => Navigator.pop(ctx, true),
                child: Text("Confirmer", style: TextStyle(color: targetStatus ? AppColors.success : AppColors.danger))),
          ],
        ),
      );

      if (confirm == true) {
        try {
          setState(() => isLoading = true);
          await _structureService.updateStructureStatus(id, targetStatus);

          // 🚀 Lancement de la synchronisation globale après modification du statut
          await _triggerFullSync();

          await _loadStructures();

          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
              content: Text("Statut mis à jour et synchronisé avec succès"),
              backgroundColor: AppColors.success,
            ));
          }
        } catch (e) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(content: Text("Erreur lors de la mise à jour : $e"), backgroundColor: AppColors.danger));
          }
        } finally {
          if (mounted) setState(() => isLoading = false);
        }
      }
    }
  }

  // Vue bloquante affichée lorsqu'aucune connexion n'est disponible
  Widget _buildOfflineView() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.primarySoft,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.wifi_off_rounded,
                size: 64,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              "Connexion requise",
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.bold,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              "L'accès à « Mon Espace » et la gestion des structures nécessitent une connexion internet active.",
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.muted,
                fontSize: 14,
                height: 1.5,
              ),
            ),
            const SizedBox(height: 28),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                elevation: 0,
              ),
              onPressed: _checkNetworkAndLoad,
              icon: const Icon(Icons.refresh_rounded, color: Colors.white),
              label: const Text(
                "Vérifier la connexion",
                style: TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: AppColors.ink),
        title: const Text(
          "Mon Espace",
          style: TextStyle(
            color: AppColors.ink,
            fontWeight: FontWeight.bold,
            letterSpacing: 0.3,
          ),
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh_rounded, color: AppColors.ink, size: 24),
            onPressed: () async {
              await _triggerFullSync();
              _checkNetworkAndLoad();
            },
          ),
        ],
      ),
      // Tout compte peut créer son business (un employé ailleurs aussi) : il en sera l'Administrateur
      floatingActionButton: FloatingActionButton.extended(
        onPressed: !isBackendAccessible
            ? null
            : () async {
                await Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (context) => const SubscriptionScreen(
                        // 💡 CORRECTION : On ne passe plus structureId: ''
                        // Il sera 'null' par défaut, ce qui déclenchera correctement le choix d'un plan pour une nouvelle structure.
                        ),
                  ),
                );

                // Lancement de la synchronisation globale après retour
                await _triggerFullSync();
                _checkNetworkAndLoad();
              },
        backgroundColor: !isBackendAccessible ? AppColors.muted : AppColors.primary,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text("Nouveau business", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
          : (!isBackendAccessible)
              ? _buildOfflineView()
              : userStructures.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 40),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Container(
                              padding: const EdgeInsets.all(20),
                              decoration: BoxDecoration(color: AppColors.background, shape: BoxShape.circle),
                              child: Icon(Icons.storefront_outlined, size: 64, color: AppColors.subtle),
                            ),
                            const SizedBox(height: 24),
                            const Text("Aucune structure enregistrée",
                                style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: AppColors.ink)),
                          ],
                        ),
                      ),
                    )
                  : RefreshIndicator(
                      onRefresh: () async {
                        await _triggerFullSync();
                        await _checkNetworkAndLoad();
                      },
                      child: ListView.builder(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
                        itemCount: userStructures.length + 1,
                        itemBuilder: (context, index) =>
                            index == 0 ? _entete() : _buildProCard(Map<String, dynamic>.from(userStructures[index - 1])),
                      ),
                    ),
    );
  }

  Widget _pastille(String texte, Color fond, Color couleur) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(color: fond, borderRadius: BorderRadius.circular(20)),
        child: Text(texte, style: TextStyle(color: couleur, fontSize: 11, fontWeight: FontWeight.w700)),
      );

  /// Choisir ou renouveler l'abonnement du business, puis resynchroniser.
  Future<void> _changerAbonnement(Map<String, dynamic> s, String id) async {
    final dynamic rawPriority = s['priorite'] ?? s['priority'] ?? s['planPriorite'];
    final int? currentPriority =
        rawPriority != null ? int.tryParse(rawPriority.toString()) : null;

    // 1. Ouvrir l'écran de sélection de plan et récupérer le plan choisi
    final SubscriptionPlan? selectedPlan = await Navigator.push<SubscriptionPlan>(
      context,
      MaterialPageRoute(
        builder: (_) => SubscriptionScreen(
          structureId: id,
          filterPriorite: currentPriority,
        ),
      ),
    );

    // 2. Si un plan a été sélectionné, on déclenche la mise à jour sur le serveur
    if (selectedPlan != null && mounted) {
      showDialog(
        context: context,
        barrierDismissible: false,
        builder: (_) => const Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );

      try {
        // ✅ Appel de la méthode existante dans StructureService
        await _structureService.updateStructurePlan(id, selectedPlan);

        if (mounted) Navigator.pop(context); // Fermer le loader

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Abonnement renouvelé avec succès !"),
              backgroundColor: AppColors.success,
            ),
          );
        }
      } catch (e) {
        if (mounted) {
          Navigator.pop(context); // Fermer le loader en cas d'erreur
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Erreur lors du renouvellement : $e"),
              backgroundColor: AppColors.danger,
            ),
          );
        }
      }
    }

    // 3. Lancer la synchronisation globale et rafraîchir la liste
    await _triggerFullSync();
    _checkNetworkAndLoad();
  }

  /// Chiffres du jour de chaque business (tableau de bord), chargés après la liste ; absents sans connexion.
  final Map<String, Map<String, dynamic>> _duJour = {};

  Future<void> _chargerDuJour() async {
    if (!Droits.peut(Droits.tableauBord)) return;
    final jour = DateTime.now().toIso8601String().substring(0, 10);
    for (final s in List.of(userStructures)) {
      final id = (s['idStructure'] ?? s['id'] ?? '').toString();
      if (id.isEmpty) continue;
      // Tableau de bord hors de l'offre de ce business : pas de chiffres, même si le profil l'a
      if (s is Map && s.containsKey('dashboard') && !Droits.peutDans(Map<String, dynamic>.from(s), Droits.tableauBord)) continue;
      try {
        final t = await PaieService().tableauDeBord(id, jour, jour);
        if (t != null && mounted) setState(() => _duJour[id] = t);
      } catch (_) {}
    }
  }

  String _bonjour() {
    final h = DateTime.now().hour;
    return h < 12 ? 'Bonjour' : h < 18 ? 'Bon après-midi' : 'Bonsoir';
  }

  Widget _entete() => Padding(
        padding: const EdgeInsets.fromLTRB(4, 4, 4, 16),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('${_bonjour()}${_prenom.isEmpty ? '' : ', $_prenom'}',
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: AppColors.ink)),
          const SizedBox(height: 2),
          Text(
            userStructures.length > 1
                ? '${userStructures.length} business · choisissez celui à gérer'
                : 'Votre business en un coup d\'œil',
            style: const TextStyle(color: AppColors.muted),
          ),
        ]),
      );

  /// Logo carré du business ; sans photo (ou photo illisible) : icône de boutique.
  Widget _logo(String? photoPath) {
    final repli = Container(
      color: AppColors.primarySoft,
      child: const Center(child: Icon(Icons.storefront_rounded, color: AppColors.primary, size: 30)),
    );
    Widget image = repli;
    if (photoPath != null && photoPath.isNotEmpty) {
      image = photoPath.startsWith('http')
          ? CachedNetworkImage(imageUrl: ImagesAdaptees.url(photoPath, 160), fit: BoxFit.cover, memCacheWidth: 200,
              placeholder: (_, __) => repli, errorWidget: (_, __, ___) => repli)
          : Image.file(File(photoPath), fit: BoxFit.cover, cacheWidth: 200, errorBuilder: (_, __, ___) => repli);
    }
    return ClipRRect(borderRadius: BorderRadius.circular(14), child: SizedBox(width: 60, height: 60, child: image));
  }

  /// Fin d'abonnement lisible : « Plan PRO · 29 j restants » ; null si gratuit ou inconnu.
  (String, Color, Color)? _abonnement(Map<String, dynamic> s, bool expire) {
    final plan = (s['planStructure'] ?? '').toString();
    final gratuit = s['cout'] != null && (s['cout'] == 0 || s['cout'] == 0.0);
    final fin = DateTime.tryParse('${s['endSub'] ?? ''}');
    if (expire) return ('Abonnement expiré', AppColors.dangerSoft, AppColors.danger);
    if (gratuit) return ('Plan ${plan.isEmpty ? 'gratuit' : plan}', AppColors.surfaceAlt, AppColors.inkSoft);
    if (fin == null) return plan.isEmpty ? null : ('Plan $plan', AppColors.surfaceAlt, AppColors.inkSoft);
    final jours = fin.difference(DateTime.now()).inDays;
    final libelle = 'Plan $plan · ${jours <= 0 ? 'expire aujourd\'hui' : '$jours j restants'}';
    return jours <= 7
        ? (libelle, AppColors.warningSoft, AppColors.warning)
        : (libelle, AppColors.infoSoft, AppColors.info);
  }

  Widget _buildProCard(Map<String, dynamic> s) {
    final String id = (s['idStructure'] ?? s['id'] ?? s['structureId'] ?? '').toString();
    final String nom = s['nomStructure'] ?? s['nom'] ?? 'Business sans nom';
    final String type = _nomDuType(s['typeStructure'] ?? s['nomType'] ?? s['type']);
    final String ville = _parseLabel(s['villeStructure'] ?? s['nomVille'] ?? s['ville']);
    final String? photoPath =
        _parseLabel(s['structPhotoUrl'] ?? s['photoStructure'] ?? s['photo'] ?? s['logo'] ?? s['image']);
    final bool expired = _isExpired(s);
    final bool active = s['isActive'] == true || s['isActive'] == 1 || s['active'] == true;
    final abonnement = _abonnement(s, expired);
    final jour = _duJour[id];
    final sousTitre = [type, ville].where((e) => e.isNotEmpty).join(' · ');

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(AppSpace.radiusLg),
        border: Border.all(color: AppColors.border),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(AppSpace.radiusLg),
        // Expiré : l'administration s'ouvre encore, limitée aux catégories et produits
        onTap: () => _navigateToAdmin(s),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 8, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _logo(photoPath),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(nom, maxLines: 2, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: AppColors.ink)),
                  if (sousTitre.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Row(children: [
                      const Icon(Icons.location_on_outlined, size: 14, color: AppColors.muted),
                      const SizedBox(width: 3),
                      Expanded(child: Text(sousTitre, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(color: AppColors.muted, fontSize: 13))),
                    ]),
                  ],
                  const SizedBox(height: 8),
                  Wrap(spacing: 6, runSpacing: 6, children: [
                    _pastille(active ? 'Actif' : 'Inactif', active ? AppColors.successSoft : AppColors.dangerSoft,
                        active ? AppColors.success : AppColors.danger),
                    if (abonnement != null) _pastille(abonnement.$1, abonnement.$2, abonnement.$3),
                  ]),
                ]),
              ),
              // Profil de la personne dans CE business (Administrateur ici, Vente ailleurs…)
              if (Droits.peutDans(s, Droits.reglages) || Droits.peutDans(s, Droits.business))
                PopupMenuButton<String>(
                  tooltip: "Plus d'actions",
                  onSelected: (val) => _handleMenuAction(val, s),
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'edit',
                      child: Row(children: [
                        Icon(Icons.edit_rounded, color: AppColors.primary, size: 18),
                        SizedBox(width: 8),
                        Text("Modifier"),
                      ]),
                    ),
                    if (Droits.peutDans(s, Droits.business))
                      PopupMenuItem(
                        value: active ? 'deactivate' : 'activate',
                        child: Row(children: [
                          Icon(active ? Icons.block_rounded : Icons.check_circle_rounded,
                              color: active ? AppColors.danger : AppColors.success, size: 18),
                          const SizedBox(width: 8),
                          Text(active ? "Désactiver" : "Activer"),
                        ]),
                      ),
                  ],
                  icon: const Icon(Icons.more_vert_rounded, color: AppColors.muted),
                ),
            ]),
            if (jour != null && !expired) ...[
              const SizedBox(height: 14),
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(color: AppColors.surfaceAlt, borderRadius: BorderRadius.circular(12)),
                child: Row(children: [
                  _chiffre("Aujourd'hui", fcfa(jour['ventes']), '${jour['nombreVentes']} vente(s)'),
                  _chiffre('Encaissé', fcfa(jour['encaisse']), null),
                  _chiffre('À recouvrer', fcfa(jour['totalNonRegle']), null,
                      couleur: ((jour['totalNonRegle'] as num?) ?? 0) > 0 ? AppColors.warning : null),
                ]),
              ),
            ],
            if (expired) ...[
              const SizedBox(height: 12),
              Container(
                margin: const EdgeInsets.only(right: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: AppColors.dangerSoft, borderRadius: BorderRadius.circular(10)),
                child: const Row(children: [
                  Icon(Icons.warning_amber_rounded, color: AppColors.danger, size: 18),
                  SizedBox(width: 8),
                  Expanded(child: Text("Abonnement expiré : renouvelez-le pour gérer ce business.",
                      style: TextStyle(color: AppColors.danger, fontSize: 12, fontWeight: FontWeight.w600))),
                ]),
              ),
            ],
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(children: [
                if (Droits.peutDans(s, Droits.business)) ...[
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: expired ? AppColors.danger : AppColors.inkSoft,
                        side: BorderSide(color: expired ? AppColors.danger : AppColors.border),
                        minimumSize: const Size.fromHeight(46),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      onPressed: () => _changerAbonnement(s, id),
                      icon: const Icon(Icons.card_membership_rounded, size: 18),
                      // Sur une seule ligne : réduit plutôt que coupé (« Abonnemen / t »)
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(expired ? "Renouveler" : "Abonnement",
                            maxLines: 1, softWrap: false, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      backgroundColor: AppColors.primary,
                      disabledBackgroundColor: AppColors.border,
                      minimumSize: const Size.fromHeight(46),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                    ),
                    onPressed: expired ? null : () => _navigateToAdmin(s),
                    icon: const Icon(Icons.dashboard_customize_rounded, size: 18),
                    label: const Text("Gérer", style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
                ),
              ]),
            ),
          ]),
        ),
      ),
    );
  }

  Widget _chiffre(String libelle, String valeur, String? detail, {Color? couleur}) => Expanded(
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(libelle, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
          const SizedBox(height: 2),
          FittedBox(child: Text(valeur, style: TextStyle(fontWeight: FontWeight.w800, color: couleur ?? AppColors.ink))),
          if (detail != null) Text(detail, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
        ]),
      );
}
