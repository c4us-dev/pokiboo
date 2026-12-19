import 'dart:convert';
import 'package:pokiboo/theme/app_theme.dart';
import 'dart:io';
import 'dart:async';
import 'package:pokiboo/services/database/database_helper.dart';
import 'package:pokiboo/services/sync_service.dart';
import 'package:flutter/material.dart';
import 'package:pokiboo/widgets/form_kit.dart';
import 'package:geolocator/geolocator.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../utils/constants.dart';
import '../services/structure_service.dart';
import '../services/droits.dart';
import 'structures_screen.dart';

class AddStructureScreen extends StatefulWidget {
  final String plan;
  const AddStructureScreen({super.key, required this.plan});

  @override
  State<AddStructureScreen> createState() => _AddStructureScreenState();
}

class _AddStructureScreenState extends State<AddStructureScreen> {
  final _formKey = GlobalKey<FormState>();
  final StructureService _structureService = StructureService();

  bool isLoading = false;
  bool isTypesLoading = true;
  bool isVillesLoading = true;
  bool isGpsLoading = false;
  bool isOnline = true;
  bool isCheckingName = false;
  bool nomValide = false; // nom vérifié disponible auprès du serveur

  String? nameError;
  late StreamSubscription<List<ConnectivityResult>> _connectivitySubscription;
  final FocusNode _nomFocusNode = FocusNode();

  final nomCtrl = TextEditingController();
  final descriptionCtrl = TextEditingController();
  final disponibiliteCtrl = TextEditingController();
  final rueCtrl = TextEditingController();
  final codePosteCtrl = TextEditingController();
  final geoLocCtrl = TextEditingController();

  List<dynamic> _typesStructures = [];
  List<dynamic> _villesStructures = [];
  String? _selectedTypeId;
  String? _selectedVille;
  File? _selectedImage;

  @override
  void initState() {
    super.initState();
    _checkInitialConnectivity();
    _loadInitialData();

    _nomFocusNode.addListener(() {
      if (!_nomFocusNode.hasFocus && nomCtrl.text.trim().isNotEmpty) {
        _checkNameAvailability(nomCtrl.text.trim());
      }
    });

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) setState(() => isOnline = !results.contains(ConnectivityResult.none));
    });
  }

  @override
  void dispose() {
    _connectivitySubscription.cancel();
    _nomFocusNode.dispose();
    nomCtrl.dispose();
    descriptionCtrl.dispose();
    disponibiliteCtrl.dispose();
    rueCtrl.dispose();
    codePosteCtrl.dispose();
    geoLocCtrl.dispose();
    super.dispose();
  }

  Future<void> _checkInitialConnectivity() async {
    final result = await Connectivity().checkConnectivity();
    if (mounted) setState(() => isOnline = !result.contains(ConnectivityResult.none));
  }

  Future<void> _loadInitialData() async {
    try {
      final results = await Future.wait([
        _structureService.getAllTypeStructures(),
        _structureService.getAllVilleStructures(),
      ]);
      if (!mounted) return;
      setState(() {
        _typesStructures = results[0].where((t) => (t['active'] == true || t['isActive'] == true)).toList();
        _villesStructures = results[1].where((v) => (v['active'] == true || v['isActive'] == true)).toList();
        isTypesLoading = false;
        isVillesLoading = false;
      });
    } catch (e) {
      if (mounted) setState(() { isTypesLoading = false; isVillesLoading = false; });
    }
  }

  Future<void> _checkNameAvailability(String nom) async {
    if (!isOnline) return;
    setState(() { isCheckingName = true; nameError = null; nomValide = false; });
    try {
      final response = await http.get(Uri.parse('$baseUrl/structure/exists?nom=${Uri.encodeComponent(nom)}'));
      if (!mounted) return;
      if (response.statusCode == 200) {
        final pris = jsonDecode(response.body) == true;
        setState(() {
          nameError = pris ? "Ce nom est déjà utilisé par un autre business" : null;
          nomValide = !pris;
        });
      }
    } catch (e) {
      debugPrint("Erreur validation nom: $e");
    } finally {
      if (mounted) setState(() => isCheckingName = false);
    }
  }

  Future<void> _pickImage() async {
    final f = await choisirPhoto(context);
    if (f != null && mounted) setState(() => _selectedImage = f);
  }

  Future<void> _getCurrentLocation() async {
    setState(() => isGpsLoading = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        throw "Activez la localisation du téléphone puis réessayez.";
      }
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      if (permission == LocationPermission.denied || permission == LocationPermission.deniedForever) {
        throw "Autorisez l'accès à la position pour Pokiboo dans les réglages.";
      }
      final position = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high)
          .timeout(const Duration(seconds: 15));
      if (mounted) {
        setState(() => geoLocCtrl.text =
            "${position.latitude.toStringAsFixed(6)}, ${position.longitude.toStringAsFixed(6)}");
      }
    } on TimeoutException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Position introuvable : rapprochez-vous d'une fenêtre et réessayez.")));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("$e")));
    } finally {
      if (mounted) setState(() => isGpsLoading = false);
    }
  }

  Future<void> handleSubmit() async {
    if (!isOnline || nameError != null || !_formKey.currentState!.validate()) return;

    setState(() => isLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final String? userId = prefs.getString('userId');

      if (userId == null || userId.isEmpty) {
        throw Exception("Utilisateur non identifié. Veuillez vous reconnecter.");
      }

      final String finalUrl = '$baseUrl/structure?userId=${Uri.encodeComponent(userId.trim())}';
      final Map<String, dynamic> structureData = {
        "nomStructure": nomCtrl.text.trim(),
        "typeStructure": _selectedTypeId,
        "descriptionStructure": descriptionCtrl.text.trim(),
        "disponibiliteStructure": disponibiliteCtrl.text.trim(),
        "paysStructure": "Burkina Faso",
        "villeStructure": _selectedVille,
        "rueStructure": rueCtrl.text.trim(),
        "codePoste": codePosteCtrl.text.trim(),
        "geoLocStructure": geoLocCtrl.text.trim(),
        "planStructure": widget.plan,
      };

      final response = await http.post(
        Uri.parse(finalUrl),
        headers: {"Content-Type": "application/json"},
        body: jsonEncode(structureData),
      );

      if (response.statusCode == 200 || response.statusCode == 201) {
        final decodedStructure = jsonDecode(utf8.decode(response.bodyBytes));
        final String? structureId = (decodedStructure['id'] ?? decodedStructure['idStructure'])?.toString();

        if (structureId != null && _selectedImage != null) {
          try {
            final request = http.MultipartRequest("PUT", Uri.parse("$baseUrl/structure/photo"))
              ..fields['id'] = structureId
              ..files.add(await http.MultipartFile.fromPath('file', _selectedImage!.path));

            final photoResp = await http.client.send(request);
            if (photoResp.statusCode == 200) {
              final photoResponseBody = await photoResp.stream.bytesToString();
              final photoData = jsonDecode(photoResponseBody);
              if (photoData['structPhotoUrl'] != null) {
                decodedStructure['structPhotoUrl'] = photoData['structPhotoUrl'];
              }
            }
          } catch (e) {
            debugPrint("⚠️ Échec d'envoi de l'image sur le serveur : $e");
          }
        }

        final DatabaseHelper dbHelper = DatabaseHelper();
        await dbHelper.syncStructuresLocal([decodedStructure]);
        // Son profil dans ce business (Administrateur, même si elle est vendeuse ailleurs)
        if (decodedStructure is Map && decodedStructure['monProfil'] != null) {
          await Droits.retenirBusiness(decodedStructure);
        }

        if (structureId != null) {
          final Map<String, dynamic> userStructureRelation = {
            'id': '${userId}_$structureId',
            'user_id': userId,
            'structure_id': structureId,
            'role_in_structure': 'ADMIN',
            'updated_at': DateTime.now().toIso8601String(),
          };
          await dbHelper.syncUserStructuresLocal([userStructureRelation]);

          if (_selectedImage != null) {
            await dbHelper.updateEntityPhotoPath('structures', structureId, _selectedImage!.path);
          }
        }

        debugPrint("✅ Base SQLite locale mise à jour pour la structure : $structureId");

        // Le business est déjà en base locale : la synchro complète tourne en arrière-plan
        // au lieu de faire attendre l'utilisateur devant un écran de chargement.
        unawaited(SyncService().fullSynchronization(userId).catchError((e) {
          debugPrint("⚠️ Synchro après création : $e");
        }));

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text("Business créé ✅"), backgroundColor: AppColors.success),
          );
        }

        if (mounted) {
          Navigator.pushReplacement(
            context,
            MaterialPageRoute(builder: (context) => const StructuresScreen()),
          );
        }
      } else {
        throw Exception("Erreur serveur (${response.statusCode}) : ${response.body}");
      }
    } catch (e) {
      debugPrint("❌ Erreur dans handleSubmit : $e");
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Échec de la création : $e"),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final peutEnregistrer = isOnline && nameError == null;
    return Scaffold(
      appBar: AppBar(title: const Text("Nouveau business")),
      bottomNavigationBar: SaveBar(
        libelle: isOnline ? "Créer le business" : "Connexion requise",
        chargement: isLoading,
        onPressed: peutEnregistrer ? handleSubmit : null,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.lg),
          children: [
            if (!isOnline)
              const OfflineBanner(message: "Vous êtes hors ligne : la création d'un business nécessite une connexion."),
            FormSection(
              titre: "Photo ou logo",
              icone: Icons.image_outlined,
              children: [
                PhotoPicker(
                  fichier: _selectedImage,
                  onTap: isLoading ? null : _pickImage,
                  libelle: "Ajouter une photo ou un logo",
                ),
              ],
            ),
            FormSection(
              titre: "Identité",
              icone: Icons.storefront_outlined,
              children: [
                TextFormField(
                  controller: nomCtrl,
                  focusNode: _nomFocusNode,
                  enabled: !isLoading,
                  textCapitalization: TextCapitalization.words,
                  textInputAction: TextInputAction.next,
                  decoration: champ("Nom du business", Icons.storefront_outlined,
                      indice: "Ex. Boutique Wendkouni",
                      erreur: nameError,
                      suffixe: etatVerification(enCours: isCheckingName, valide: nomValide)),
                  validator: (v) => (v == null || v.trim().isEmpty) ? "Donnez un nom à votre business" : nameError,
                  onChanged: (_) {
                    if (nameError != null || nomValide) setState(() { nameError = null; nomValide = false; });
                  },
                ),
                isTypesLoading
                    ? const _ChampEnChargement(label: "Type d'activité")
                    : DropdownButtonFormField<String>(
                        value: _selectedTypeId,
                        isExpanded: true,
                        decoration: champ("Type d'activité", Icons.category_outlined),
                        items: _typesStructures
                            .map((t) => DropdownMenuItem<String>(
                                value: t['id'].toString(), child: Text(t['nomType'] ?? "Type")))
                            .toList(),
                        onChanged: isLoading ? null : (val) => setState(() => _selectedTypeId = val),
                      ),
                TextFormField(
                  controller: descriptionCtrl,
                  enabled: !isLoading,
                  maxLines: 3,
                  minLines: 2,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: champ("Description", Icons.notes_rounded,
                      indice: "Ce que vous vendez, vos spécialités…", aide: "Facultatif"),
                ),
                TextFormField(
                  controller: disponibiliteCtrl,
                  enabled: !isLoading,
                  decoration: champ("Horaires", Icons.schedule_rounded, indice: "Ex. Lun-Sam, 8h-20h", aide: "Facultatif"),
                ),
              ],
            ),
            FormSection(
              titre: "Adresse",
              sousTitre: "Aide vos clients à vous trouver.",
              icone: Icons.place_outlined,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    flex: 3,
                    child: isVillesLoading
                        ? const _ChampEnChargement(label: "Ville")
                        : DropdownButtonFormField<String>(
                            value: _selectedVille,
                            isExpanded: true,
                            decoration: champ("Ville", Icons.location_city_outlined),
                            items: _villesStructures
                                .map((v) => DropdownMenuItem<String>(
                                    value: v['nomVille'], child: Text(v['nomVille'] ?? "Ville")))
                                .toList(),
                            onChanged: isLoading ? null : (val) => setState(() => _selectedVille = val),
                          ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: codePosteCtrl,
                      enabled: !isLoading,
                      decoration: champ("Code postal", Icons.markunread_mailbox_outlined),
                    ),
                  ),
                ]),
                TextFormField(
                  controller: rueCtrl,
                  enabled: !isLoading,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: champ("Quartier, rue", Icons.signpost_outlined, indice: "Ex. Ouaga 2000, près du marché"),
                ),
                TextFormField(
                  controller: geoLocCtrl,
                  readOnly: true,
                  decoration: champ("Position GPS", Icons.my_location_rounded,
                      indice: "Touchez « Me localiser »",
                      suffixe: geoLocCtrl.text.isEmpty
                          ? null
                          : IconButton(
                              tooltip: "Effacer",
                              icon: const Icon(Icons.close_rounded),
                              onPressed: () => setState(() => geoLocCtrl.clear()),
                            )),
                ),
                OutlinedButton.icon(
                  onPressed: (isLoading || isGpsLoading) ? null : _getCurrentLocation,
                  icon: isGpsLoading
                      ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                      : const Icon(Icons.gps_fixed_rounded, size: 18),
                  label: Text(isGpsLoading ? "Localisation…" : "Me localiser ici"),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// Emplacement d'une liste déroulante pendant le chargement de ses valeurs.
class _ChampEnChargement extends StatelessWidget {
  final String label;
  const _ChampEnChargement({required this.label});

  @override
  Widget build(BuildContext context) {
    return InputDecorator(
      decoration: InputDecoration(labelText: label, prefixIcon: const Icon(Icons.hourglass_empty_rounded, size: 20)),
      child: const SizedBox(height: 20, child: Align(alignment: Alignment.centerLeft, child: LinearProgressIndicator())),
    );
  }
}
