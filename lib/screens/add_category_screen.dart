import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:pokiboo/widgets/form_kit.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:pokiboo/services/cat_service.dart';
import 'package:pokiboo/screens/mon_espace_screen.dart';

class AddCategoryScreen extends StatefulWidget {
  final String structureId;
  const AddCategoryScreen({super.key, required this.structureId});

  @override
  State<AddCategoryScreen> createState() => _AddCategoryScreenState();
}

class _AddCategoryScreenState extends State<AddCategoryScreen> {
  final _formKey = GlobalKey<FormState>();
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final CatService _catService = CatService();

  // 🔹 États pour le doublon et la connexion
  final FocusNode _nameFocusNode = FocusNode();
  String? _nameError;
  bool _isCheckingName = false;
  bool _isNameValid = false;
  bool _isOnline = true;
  late StreamSubscription<List<ConnectivityResult>> _connectivitySubscription;

  File? _imageFile;
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _checkConnectivity();

    // Surveiller la connexion
    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) {
        setState(() => _isOnline = !results.contains(ConnectivityResult.none));
      }
    });

    // 🔹 Écouter quand l'utilisateur quitte le champ Nom pour vérifier le doublon
    _nameFocusNode.addListener(() {
      if (!_nameFocusNode.hasFocus && _nameController.text.isNotEmpty) {
        _validateNameUniqueness();
      }
    });
  }

  @override
  void dispose() {
    _connectivitySubscription.cancel();
    _nameFocusNode.dispose();
    _nameController.dispose();
    _descriptionController.dispose();
    super.dispose();
  }

  Future<void> _checkConnectivity() async {
    final result = await Connectivity().checkConnectivity();
    if (mounted) {
      setState(() => _isOnline = !result.contains(ConnectivityResult.none));
    }
  }

  // 🔹 Fonction de vérification du doublon
  Future<void> _validateNameUniqueness() async {
    if (!_isOnline) return;

    setState(() {
      _isCheckingName = true;
      _nameError = null;
      _isNameValid = false;
    });

    try {
      final exists = await _catService.checkCategoryNameExists(
        _nameController.text.trim(),
        widget.structureId,
      );

      if (mounted) {
        setState(() {
          if (exists) {
            _nameError = "Cette catégorie existe déjà dans votre business";
            _isNameValid = false;
          } else {
            _nameError = null;
            _isNameValid = true;
          }
        });
      }
    } catch (e) {
      debugPrint("Erreur validation: $e");
    } finally {
      if (mounted) setState(() => _isCheckingName = false);
    }
  }

  Future<void> _pickImage() async {
    final f = await choisirPhoto(context);
    if (f != null && mounted) setState(() => _imageFile = f);
  }

  // 🔹 Navigation vers MonEspaceScreen
  void _navigateToMonEspace() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const MonEspaceScreen(),
      ),
    );
  }

  // 🔹 Dialogue d'alerte limite atteinte
  void _showLimitReachedDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.workspace_premium_outlined, color: AppColors.primary, size: 32),
        title: const Text("Limite de votre plan atteinte"),
        content: Text(
          "${"Le nombre maximum de catégories de votre plan est atteint."}\n\nPassez à un plan supérieur depuis Mon espace, ou contactez l'équipe Pokiboo.",
          textAlign: TextAlign.center,
          style: const TextStyle(color: AppColors.inkSoft),
        ),
        actionsAlignment: MainAxisAlignment.center,
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text("Plus tard")),
          FilledButton(
            onPressed: () {
              Navigator.of(ctx).pop();
              _navigateToMonEspace();
            },
            child: const Text("Voir mon plan"),
          ),
        ],
      ),
    );
  }


  Future<void> _saveCategory() async {
    if (!_isOnline || _nameError != null) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isLoading = true);

    try {
      final response = await _catService.createCategory(
        name: _nameController.text.trim(),
        description: _descriptionController.text.trim(),
        structureId: widget.structureId,
      );

      final categoryId = response["id"]?.toString();
      if (_imageFile != null && categoryId != null) {
        await _catService.uploadPhoto(categoryId, _imageFile!);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Catégorie ajoutée !"), backgroundColor: AppColors.success),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        String errorMsg = e.toString().replaceAll("Exception: ", "");

        if (errorMsg.contains("Limite atteinte") || errorMsg.contains("maximum")) {
          _showLimitReachedDialog();
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Erreur: $errorMsg"), backgroundColor: AppColors.danger),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final peutEnregistrer = _isOnline && _nameError == null;
    return Scaffold(
      appBar: AppBar(title: const Text("Nouvelle catégorie")),
      bottomNavigationBar: SaveBar(
        libelle: _isOnline ? "Enregistrer la catégorie" : "Connexion requise",
        chargement: _isLoading,
        onPressed: peutEnregistrer ? _saveCategory : null,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.lg),
          children: [
            if (!_isOnline)
              const OfflineBanner(message: "Vous êtes hors ligne : la catégorie pourra être enregistrée une fois connecté."),
            FormSection(
              titre: "Image",
              sousTitre: "Elle s'affiche dans la caisse pour retrouver vite vos produits.",
              icone: Icons.image_outlined,
              children: [PhotoPicker(fichier: _imageFile, onTap: _isLoading ? null : _pickImage, hauteur: 150)],
            ),
            FormSection(
              titre: "Informations",
              icone: Icons.category_outlined,
              children: [
                TextFormField(
                  controller: _nameController,
                  focusNode: _nameFocusNode,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.next,
                  decoration: champ("Nom de la catégorie", Icons.label_outline,
                      indice: "Ex. Boissons, Téléphones…",
                      erreur: _nameError,
                      suffixe: etatVerification(enCours: _isCheckingName, valide: _isNameValid)),
                  validator: (v) => (v == null || v.trim().isEmpty) ? "Donnez un nom à la catégorie" : _nameError,
                  onChanged: (_) {
                    if (_nameError != null || _isNameValid) {
                      setState(() { _nameError = null; _isNameValid = false; });
                    }
                  },
                ),
                TextFormField(
                  controller: _descriptionController,
                  maxLines: 3,
                  minLines: 2,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: champ("Description", Icons.notes_rounded, aide: "Facultatif"),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
