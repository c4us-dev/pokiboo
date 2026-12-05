import 'dart:convert';
import 'package:pokiboo/theme/app_theme.dart';
import 'dart:io';
import 'dart:async';
import 'package:pokiboo/services/database/database_helper.dart';
import 'package:pokiboo/services/sync_service.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:geolocator/geolocator.dart';
import 'package:pokiboo/services/api_http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../utils/constants.dart';
import '../services/structure_service.dart';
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
      setState(() => isOnline = !results.contains(ConnectivityResult.none));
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
    setState(() => isOnline = !result.contains(ConnectivityResult.none));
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
    setState(() { isCheckingName = true; nameError = null; });
    try {
      final response = await http.get(Uri.parse('$baseUrl/structure/exists?nom=${Uri.encodeComponent(nom)}'));
      if (!mounted) return;
      if (response.statusCode == 200) {
        setState(() => nameError = jsonDecode(response.body) ? "Ce nom est déjà utilisé ❌" : null);
      }
    } catch (e) {
      debugPrint("Erreur validation nom: $e");
    } finally {
      if (mounted) setState(() => isCheckingName = false);
    }
  }

  Future<void> _pickImage() async {
    final picked = await ImagePicker().pickImage(source: ImageSource.gallery, imageQuality: 80);
    if (picked != null) setState(() => _selectedImage = File(picked.path));
  }

  Future<void> _getCurrentLocation() async {
    setState(() => isGpsLoading = true);
    try {
      LocationPermission permission = await Geolocator.checkPermission();
      if (permission == LocationPermission.denied) permission = await Geolocator.requestPermission();
      final position = await Geolocator.getCurrentPosition(desiredAccuracy: LocationAccuracy.high);
      if (mounted) setState(() => geoLocCtrl.text = "${position.latitude}, ${position.longitude}");
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text("Erreur GPS : $e")));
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

        debugPrint("🚀 Lancement du Full Sync global...");
        final SyncService syncService = SyncService();
        await syncService.fullSynchronization(userId);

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

  InputDecoration _fieldStyle(String label, IconData icon) => InputDecoration(
    labelText: label,
    prefixIcon: Icon(icon, color: AppColors.primary),
    filled: true,
    fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.border)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide(color: AppColors.border)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: const BorderSide(color: AppColors.primary, width: 2)),
  );

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text("NOUVELLE STRUCTURE", style: TextStyle(fontWeight: FontWeight.w900)),
        centerTitle: true,
        backgroundColor: Colors.white,
        foregroundColor: AppColors.ink,
        elevation: 0,
      ),
      body: Stack(
        children: [
          Column(
            children: [
              if (!isOnline)
                Container(
                  width: double.infinity,
                  color: AppColors.danger,
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: const Text(
                    "⚠️ Pas d'internet. Enregistrement désactivé.",
                    textAlign: TextAlign.center,
                    style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              Expanded(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Form(
                    key: _formKey,
                    child: Column(
                      children: [
                        GestureDetector(
                          onTap: isLoading ? null : _pickImage,
                          child: Container(
                            width: double.infinity,
                            height: 180,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(16),
                              border: Border.all(color: AppColors.border),
                            ),
                            child: _selectedImage == null
                                ? const Center(child: Text("AJOUTER UNE PHOTO"))
                                : ClipRRect(
                              borderRadius: BorderRadius.circular(16),
                              child: Image.file(_selectedImage!, fit: BoxFit.cover),
                            ),
                          ),
                        ),
                        const SizedBox(height: 25),
                        TextFormField(
                          controller: nomCtrl,
                          focusNode: _nomFocusNode,
                          enabled: !isLoading,
                          decoration: _fieldStyle("NOM", Icons.storefront).copyWith(
                            suffixIcon: isCheckingName
                                ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                                : (nameError == null && nomCtrl.text.isNotEmpty ? const Icon(Icons.check_circle, color: AppColors.success) : null),
                            errorText: nameError,
                          ),
                          validator: (v) => (v == null || v.isEmpty) ? "Obligatoire" : nameError,
                          onChanged: (val) { if(nameError != null) setState(() => nameError = null); },
                        ),
                        const SizedBox(height: 15),
                        isTypesLoading
                            ? const LinearProgressIndicator()
                            : DropdownButtonFormField<String>(
                          value: _selectedTypeId,
                          decoration: _fieldStyle("TYPE", Icons.category),
                          items: _typesStructures.map((t) => DropdownMenuItem<String>(value: t['id'].toString(), child: Text(t['nomType'] ?? "Type"))).toList(),
                          onChanged: isLoading ? null : (val) => setState(() => _selectedTypeId = val),
                        ),
                        const SizedBox(height: 15),
                        TextFormField(
                          controller: descriptionCtrl,
                          enabled: !isLoading,
                          maxLines: 2,
                          decoration: _fieldStyle("DESCRIPTION", Icons.description),
                        ),
                        const SizedBox(height: 15),
                        Row(
                          children: [
                            Expanded(
                              flex: 2,
                              child: isVillesLoading
                                  ? const LinearProgressIndicator()
                                  : DropdownButtonFormField<String>(
                                value: _selectedVille,
                                decoration: _fieldStyle("VILLE", Icons.location_city),
                                items: _villesStructures.map((v) => DropdownMenuItem<String>(value: v['nomVille'], child: Text(v['nomVille'] ?? "Ville"))).toList(),
                                onChanged: isLoading ? null : (val) => setState(() => _selectedVille = val),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: TextFormField(
                                controller: codePosteCtrl,
                                enabled: !isLoading,
                                decoration: _fieldStyle("C.P", Icons.mail),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 15),
                        TextFormField(
                          controller: rueCtrl,
                          enabled: !isLoading,
                          decoration: _fieldStyle("ADRESSE", Icons.map),
                        ),
                        const SizedBox(height: 15),
                        TextFormField(
                          controller: geoLocCtrl,
                          readOnly: true,
                          decoration: _fieldStyle("GPS", Icons.my_location).copyWith(
                            suffixIcon: isGpsLoading
                                ? const Padding(padding: EdgeInsets.all(12), child: CircularProgressIndicator(strokeWidth: 2))
                                : IconButton(icon: const Icon(Icons.gps_fixed), onPressed: isLoading ? null : _getCurrentLocation),
                          ),
                        ),
                        const SizedBox(height: 30),
                        SizedBox(
                          width: double.infinity,
                          height: 55,
                          child: ElevatedButton(
                            onPressed: (isLoading || !isOnline || nameError != null) ? null : handleSubmit,
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              disabledBackgroundColor: AppColors.subtle,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
                            ),
                            child: const Text("ENREGISTRER", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white, fontSize: 16)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),

          // 🔄 LOADER SPINNER OVERLAY
          if (isLoading)
            Container(
              color: AppColors.ink.withOpacity(0.55),
              width: double.infinity,
              height: double.infinity,
              child: Center(
                child: Card(
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
                  elevation: 8,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: const [
                        SizedBox(
                          width: 45,
                          height: 45,
                          child: CircularProgressIndicator(
                            color: AppColors.primary,
                            strokeWidth: 4,
                          ),
                        ),
                        SizedBox(height: 20),
                        Text(
                          "Création et synchronisation...",
                          style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                        ),
                        SizedBox(height: 6),
                        Text(
                          "Veuillez patienter un instant",
                          style: TextStyle(color: AppColors.muted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}