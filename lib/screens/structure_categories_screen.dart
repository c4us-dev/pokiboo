import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/utils/format.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../services/cat_service.dart';
import '../services/network_checker.dart';
import 'category_products_screen.dart';
import 'add_category_screen.dart';

class StructureCategoriesScreen extends StatefulWidget {
  final String structureId;
  final String structureName;

  const StructureCategoriesScreen({
    super.key,
    required this.structureId,
    required this.structureName,
  });

  @override
  State<StructureCategoriesScreen> createState() => _StructureCategoriesScreenState();
}

class _StructureCategoriesScreenState extends State<StructureCategoriesScreen> {
  final CatService _catService = CatService();

  bool isLoading = true;
  bool isCheckingNetwork = false;
  bool isBackendAccessible = true;
  List<dynamic> categories = [];

  @override
  void initState() {
    super.initState();
    _checkNetworkAndLoad();
  }

  /// 🔹 Vérification réseau et chargement des catégories
  Future<void> _checkNetworkAndLoad() async {
    if (!mounted) return;
    setState(() {
      if (categories.isEmpty) {
        isLoading = true;
      } else {
        isCheckingNetwork = true;
      }
    });

    try {
      bool online = await NetworkChecker.isBackendAccessible();

      if (!online) {
        if (mounted) {
          setState(() {
            isBackendAccessible = false;
            isLoading = false;
            isCheckingNetwork = false;
          });
        }
        return;
      }

      if (mounted) {
        setState(() => isBackendAccessible = true);
      }
      await _loadCategories();
    } catch (e) {
      debugPrint("❌ Erreur réseau catégories : $e");
      if (mounted) {
        setState(() {
          isBackendAccessible = false;
          isLoading = false;
          isCheckingNetwork = false;
        });
      }
    }
  }

  Future<void> _loadCategories() async {
    try {
      final result = await _catService.getCategoriesByStructure(widget.structureId);
      if (mounted) {
        setState(() {
          categories = result ?? [];
          isLoading = false;
          isCheckingNetwork = false;
        });
      }
    } catch (e) {
      debugPrint("❌ Erreur chargement catégories : $e");
      if (mounted) {
        setState(() {
          isLoading = false;
          isCheckingNetwork = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Erreur de chargement des données"), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  Future<void> _ajouterCategorie() async {
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => AddCategoryScreen(structureId: widget.structureId)),
    );
    _checkNetworkAndLoad();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: isBackendAccessible ? AppColors.background : Colors.white,
      appBar: AppBar(
        title: Text(
          isBackendAccessible ? 'Catégories' : '',
          style: const TextStyle(fontWeight: FontWeight.bold, letterSpacing: 0.3, fontSize: 16),
        ),
        backgroundColor: Colors.white,
        foregroundColor: AppColors.ink,
        elevation: 0,
        centerTitle: false,
        leading: const BackButton(color: Colors.black87),
        actions: isBackendAccessible
            ? [
          IconButton(
            icon: const Icon(Icons.refresh_rounded),
            tooltip: "Actualiser",
            onPressed: _checkNetworkAndLoad,
          ),
        ]
            : null,
      ),
      floatingActionButton: (isBackendAccessible && !isLoading)
          ? FloatingActionButton(
        onPressed: _ajouterCategorie,
        tooltip: "Ajouter une catégorie",
        backgroundColor: AppColors.primary,
        elevation: 4,
        child: const Icon(Icons.add_rounded, color: Colors.white, size: 30),
      )
          : null,
      body: AnimatedSwitcher(
        duration: const Duration(milliseconds: 350),
        switchInCurve: Curves.easeOut,
        switchOutCurve: Curves.easeIn,
        child: _buildCurrentState(),
      ),
    );
  }

  /// 🔹 Routeur d'états d'affichage
  Widget _buildCurrentState() {
    if (isLoading) {
      return const Center(
        key: ValueKey('loading_cats'),
        child: CircularProgressIndicator(color: AppColors.primary),
      );
    }

    if (!isBackendAccessible) {
      return _buildOfflineView();
    }

    if (categories.isEmpty) {
      return _buildEmptyState();
    }

    return RefreshIndicator(
      key: const ValueKey('content_cats'),
      onRefresh: _checkNetworkAndLoad,
      color: AppColors.primary,
      child: ListView.separated(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 96),
        itemCount: categories.length,
        separatorBuilder: (_, __) => const SizedBox(height: 12),
        itemBuilder: (context, index) => _buildCategoryCard(categories[index]),
      ),
    );
  }

  /// 🛰️ 1. Vue Hors-ligne unifiée et propre
  Widget _buildOfflineView() {
    return SafeArea(
      key: const ValueKey('offline_cats'),
      child: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 32.0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(color: AppColors.dangerSoft, shape: BoxShape.circle),
                child: Icon(Icons.wifi_off_rounded, size: 72, color: AppColors.danger),
              ),
              const SizedBox(height: 32),
              const Text(
                "Service déconnecté",
                style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold, color: AppColors.ink, letterSpacing: -0.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 12),
              const Text(
                "La gestion des catégories requiert une connexion en direct avec le serveur. Vérifiez votre réseau ou réessayez.",
                style: TextStyle(fontSize: 14, color: AppColors.muted, height: 1.5),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 40),
              SizedBox(
                width: double.infinity,
                height: 54,
                child: ElevatedButton(
                  onPressed: isCheckingNetwork ? null : _checkNetworkAndLoad,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    disabledBackgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                    elevation: 0,
                  ),
                  child: isCheckingNetwork
                      ? const SizedBox(
                    height: 24,
                    width: 24,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2.5),
                  )
                      : const Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(Icons.refresh_rounded, color: Colors.white),
                      SizedBox(width: 8),
                      Text("VÉRIFIER À NOUVEAU", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 15, letterSpacing: 0.5)),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 📦 2. Vue Liste des Catégories (Moderne & Épurée)
  Widget _buildCategoryCard(dynamic cat) {
    final String? imageUrl = cat['categoryPhotoUrl'];
    final bool isActive = estActif(cat);

    return Opacity(
      opacity: isActive ? 1.0 : 0.6,
      child: Container(
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [BoxShadow(color: AppColors.ink.withOpacity(0.02), blurRadius: 10, offset: const Offset(0, 4))],
            border: Border.all(color: isActive ? Colors.transparent : AppColors.border, width: 1)
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(16),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            leading: _buildCategoryImage(imageUrl),
            title: Text(
              cat['nameCat'] ?? 'Sans nom',
              style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16, color: AppColors.ink),
            ),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 4.0),
              child: isActive
                  ? Text(
                      cat['description'] ?? 'Pas de description',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(color: AppColors.muted, fontSize: 13),
                    )
                  : const Text("Désactivée · masquée en caisse avec ses produits",
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.danger)),
            ),
            onTap: () {
              Navigator.push(
                context,
                MaterialPageRoute(
                  builder: (_) => CategoryProductsScreen(
                    categoryId: cat['id'].toString(),
                    categoryName: cat['nameCat'] ?? 'Produits',
                  ),
                ),
              );
            },
            trailing: PopupMenuButton<String>(
              icon: const Icon(Icons.more_vert_rounded, color: AppColors.primary),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              onSelected: (value) {
                if (value == 'toggle') {
                  _toggleStatus(cat);
                } else if (value == 'edit') {
                  _showEditDialog(cat);
                }
              },
              itemBuilder: (context) => [
                PopupMenuItem(
                  value: 'toggle',
                  child: Row(children: [
                    Icon(isActive ? Icons.block_rounded : Icons.check_circle_rounded,
                        size: 18, color: isActive ? AppColors.danger : AppColors.success),
                    const SizedBox(width: 8),
                    Text(isActive ? "Désactiver" : "Activer"),
                  ]),
                ),
                const PopupMenuItem(
                  value: 'edit',
                  child: Row(children: [
                    Icon(Icons.edit_rounded, color: AppColors.info, size: 18),
                    const SizedBox(width: 8),
                    Text("Modifier"),
                  ]),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// ✏️ Pop-up de modification avec sélection d'image
  void _showEditDialog(dynamic cat) {
    final TextEditingController nameController = TextEditingController(text: cat['nameCat']);
    final TextEditingController descController = TextEditingController(text: cat['description']);
    File? selectedImage;
    bool isSaving = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          Future<void> pickImage(ImageSource source) async {
            final ImagePicker picker = ImagePicker();
            final XFile? image = await picker.pickImage(source: source, imageQuality: 80, maxWidth: 1600, maxHeight: 1600);
            if (image != null) {
              setDialogState(() {
                selectedImage = File(image.path);
              });
            }
          }

          return AlertDialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
            title: const Text("Modifier la catégorie", style: TextStyle(fontWeight: FontWeight.bold)),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // Zone de prévisualisation et sélection de l'image
                  GestureDetector(
                    onTap: () {
                      showModalBottomSheet(
                        context: context,
                        shape: const RoundedRectangleBorder(
                          borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                        ),
                        builder: (_) => SafeArea(
                          child: Wrap(
                            children: [
                              ListTile(
                                leading: const Icon(Icons.photo_library_rounded, color: AppColors.primary),
                                title: const Text("Galerie"),
                                onTap: () {
                                  Navigator.pop(context);
                                  pickImage(ImageSource.gallery);
                                },
                              ),
                              ListTile(
                                leading: const Icon(Icons.camera_alt_rounded, color: AppColors.primary),
                                title: const Text("Appareil photo"),
                                onTap: () {
                                  Navigator.pop(context);
                                  pickImage(ImageSource.camera);
                                },
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        Container(
                          width: 100,
                          height: 100,
                          decoration: BoxDecoration(
                            color: AppColors.primary.withOpacity(0.08),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.primary, width: 1.5),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(16),
                            child: selectedImage != null
                                ? Image.file(selectedImage!, fit: BoxFit.cover)
                                : (cat['categoryPhotoUrl'] != null &&
                                cat['categoryPhotoUrl'].toString().isNotEmpty &&
                                cat['categoryPhotoUrl'].toString().startsWith('http'))
                                ? Image.network(cat['categoryPhotoUrl'], fit: BoxFit.cover)
                                : const Icon(Icons.category_rounded, size: 40, color: AppColors.primary),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.all(6),
                          decoration: const BoxDecoration(
                            color: AppColors.primary,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.camera_alt, color: Colors.white, size: 16),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: "Nom",
                      labelStyle: TextStyle(color: AppColors.muted),
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descController,
                    maxLines: 2,
                    decoration: const InputDecoration(
                      labelText: "Description",
                      labelStyle: TextStyle(color: AppColors.muted),
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: isSaving ? null : () => Navigator.pop(context),
                child: const Text("Annuler", style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.bold)),
              ),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: isSaving
                    ? null
                    : () async {
                  setDialogState(() => isSaving = true);
                  try {
                    await _catService.updateCategory(
                      categoryId: cat['id'].toString(),
                      name: nameController.text.trim(),
                      description: descController.text.trim(),
                      structureId: widget.structureId,
                      imageFile: selectedImage, // Transmission de la nouvelle image
                    );
                    if (context.mounted) Navigator.pop(context);
                    _checkNetworkAndLoad();
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text("✅ Modifié avec succès !"), backgroundColor: AppColors.success),
                      );
                    }
                  } catch (e) {
                    setDialogState(() => isSaving = false);
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(content: Text("Erreur modification : $e"), backgroundColor: AppColors.danger),
                      );
                    }
                  }
                },
                child: isSaving
                    ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                )
                    : const Text("Enregistrer", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          );
        },
      ),
    );
  }

  void _toggleStatus(dynamic cat) async {
    final bool currentStatus = estActif(cat);
    try {
      await _catService.updateStatus(categoryId: cat['id'].toString(), isActive: !currentStatus);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(currentStatus
              ? "Catégorie désactivée : elle et ses produits sont masqués en caisse"
              : "Catégorie réactivée : de nouveau visible en caisse"),
          backgroundColor: currentStatus ? AppColors.ink : AppColors.success,
        ));
      }
      _checkNetworkAndLoad();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text("Erreur mise à jour"), backgroundColor: AppColors.danger));
      }
    }
  }

  Widget _buildCategoryImage(String? imageUrl) {
    return Container(
      width: 48,
      height: 48,
      decoration: BoxDecoration(
        color: AppColors.primary.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: (imageUrl != null && imageUrl.isNotEmpty && imageUrl.startsWith('http'))
            ? Image.network(
          imageUrl,
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => const Icon(Icons.category_rounded, color: AppColors.primary),
        )
            : const Icon(Icons.category_rounded, color: AppColors.primary, size: 24),
      ),
    );
  }

  /// 📭 3. Vue État Vide
  Widget _buildEmptyState() {
    return Center(
      key: const ValueKey('empty_cats'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AppColors.background, shape: BoxShape.circle),
              child: Icon(Icons.inventory_2_outlined, size: 60, color: AppColors.subtle),
            ),
            const SizedBox(height: 24),
            const Text("Aucune catégorie trouvée", style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold, fontSize: 16)),
            const SizedBox(height: 8),
            const Text("Appuyez sur + pour créer votre première catégorie.", textAlign: TextAlign.center, style: TextStyle(color: AppColors.muted, fontSize: 13)),
            const SizedBox(height: 20),
            ElevatedButton.icon(
              onPressed: _ajouterCategorie,
              icon: const Icon(Icons.add_rounded, color: Colors.white),
              label: const Text("Ajouter une catégorie", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
            ),
          ],
        ),
      ),
    );
  }
}