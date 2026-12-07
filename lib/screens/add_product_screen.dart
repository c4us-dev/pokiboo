import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'dart:async';
import 'package:pokiboo/screens/scanner_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:pokiboo/utils/format.dart';
import 'package:pokiboo/widgets/form_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import '../services/product_service.dart';
import 'package:pokiboo/screens/mon_espace_screen.dart';

class AddProductScreen extends StatefulWidget {
  final String categoryId;

  const AddProductScreen({super.key, required this.categoryId});

  @override
  State<AddProductScreen> createState() => _AddProductScreenState();
}

class _AddProductScreenState extends State<AddProductScreen> {
  final _formKey = GlobalKey<FormState>();

  // Contrôleurs
  final _nameController = TextEditingController();
  final _descriptionController = TextEditingController();
  final _priceController = TextEditingController();
  final _purchasePriceController = TextEditingController();
  final _productQteController = TextEditingController();
  final _stockAlertController = TextEditingController();
  final _qrCodeController = TextEditingController();

  // Focus et Validation Nom
  final FocusNode _nameFocusNode = FocusNode();
  String? _nameError;
  bool _isCheckingName = false;
  bool _isNameValid = false;

  // État de connexion
  bool _isOnline = true;
  late StreamSubscription<List<ConnectivityResult>> _connectivitySubscription;

  File? _imageFile;
  bool _loading = false;
  final ProductService _service = ProductService();

  @override
  void initState() {
    super.initState();
    _checkInitialConnectivity();

    _connectivitySubscription = Connectivity().onConnectivityChanged.listen((results) {
      if (mounted) setState(() => _isOnline = !results.contains(ConnectivityResult.none));
    });

    _nameFocusNode.addListener(() {
      if (!_nameFocusNode.hasFocus && _nameController.text.isNotEmpty) {
        _validateProductName();
      }
    });
  }

  @override
  void dispose() {
    _connectivitySubscription.cancel();
    _nameFocusNode.dispose();
    _nameController.dispose();
    _descriptionController.dispose();
    _priceController.dispose();
    _purchasePriceController.dispose();
    _productQteController.dispose();
    _stockAlertController.dispose();
    _qrCodeController.dispose();
    super.dispose();
  }

  Future<void> _checkInitialConnectivity() async {
    final result = await Connectivity().checkConnectivity();
    if (mounted) setState(() => _isOnline = !result.contains(ConnectivityResult.none));
  }

  void _navigateToMonEspace() {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (context) => const MonEspaceScreen(),
      ),
    );
  }

  void _generateAutomaticQrCode() async {
    final prefs = await SharedPreferences.getInstance();
    final String codeStructure = prefs.getString('selected_structure_id') ?? "PBM";
    final int timestamp = DateTime.now().millisecondsSinceEpoch;

    setState(() {
      _qrCodeController.text = "${codeStructure.toUpperCase()}-$timestamp";
    });
  }

  Future<void> _scanProductCode() async {
    final String? codeScanne = await Navigator.push<String>(
      context,
      MaterialPageRoute(builder: (context) => const ScannerScreen()),
    );

    if (codeScanne != null && codeScanne.isNotEmpty) {
      await _checkQrCodeAndHandleStockUpdate(codeScanne.trim());
    }
  }

  Future<void> _checkQrCodeAndHandleStockUpdate(String codeScanne) async {
    final prefs = await SharedPreferences.getInstance();
    final String codeStructure = prefs.getString('selected_structure_id') ?? "DEFAUT";

    try {
      final existingProduct = await _service.getProductByQrCode(
        qrCode: codeScanne,
        codeStructure: codeStructure,
      );

      if (existingProduct != null) {
        if (mounted) {
          _showUpdateStockDialog(existingProduct, codeScanne);
        }
      } else {
        setState(() {
          _qrCodeController.text = codeScanne;
        });

        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text("Code produit récupéré : $codeScanne ✅"),
              backgroundColor: AppColors.success,
            ),
          );
        }
      }
    } catch (e) {
      debugPrint("Erreur lors de la vérification du QR code : $e");
      setState(() {
        _qrCodeController.text = codeScanne;
      });
    }
  }

  void _showUpdateStockDialog(Map<String, dynamic> product, String qrCode) {
    final TextEditingController stockInputController = TextEditingController();
    final String productName = product["productName"] ?? "Ce produit";

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (BuildContext ctx) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Row(
            children: [
              Icon(Icons.inventory_2_rounded, color: AppColors.primary, size: 28),
              SizedBox(width: 10),
              Text("Produit existant", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 18)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                "Le produit \"$productName\" existe déjà avec le code : $qrCode.",
                style: const TextStyle(fontSize: 14),
              ),
              const SizedBox(height: 15),
              const Text(
                "Voulez-vous ajouter de la quantité au stock de ce produit ?",
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 15),
              TextField(
                controller: stockInputController,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  labelText: "Quantité à ajouter",
                  prefixIcon: const Icon(Icons.add_box, color: AppColors.primary),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                setState(() {
                  _qrCodeController.text = qrCode;
                });
              },
              child: const Text("Non, nouveau produit"),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: () async {
                final double? addedQte = double.tryParse(stockInputController.text.trim());

                if (addedQte == null || addedQte <= 0) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text("Veuillez saisir une quantité valide !"),
                      backgroundColor: AppColors.primary,
                    ),
                  );
                  return;
                }

                Navigator.of(ctx).pop();

                final prefs = await SharedPreferences.getInstance();
                final String codeStructure = product["codeStructure"] ??
                    prefs.getString('selected_structure_id') ??
                    "DEFAUT";

                final String productQrCode = product["productQrCode"] ?? qrCode;

                await _updateStock(
                  productQrCode: productQrCode,
                  codeStructure: codeStructure,
                  addedQte: addedQte,
                );
              },
              child: const Text("Ajouter au stock"),
            ),
          ],
        );
      },
    );
  }

  Future<void> _updateStock({
    required String productQrCode,
    required String codeStructure,
    required double addedQte,
  }) async {
    setState(() => _loading = true);
    try {
      await _service.addStockByQrCode(
        productQrCode: productQrCode,
        codeStructure: codeStructure,
        quantity: addedQte,
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Stock mis à jour avec succès (+ $addedQte) ! ✅"),
            backgroundColor: AppColors.success,
          ),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        final String errorMsg = e.toString().replaceAll("Exception: ", "");
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Erreur lors de la mise à jour : $errorMsg"),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _validateProductName() async {
    if (!_isOnline) return;

    setState(() {
      _isCheckingName = true;
      _nameError = null;
      _isNameValid = false;
    });

    try {
      final prefs = await SharedPreferences.getInstance();
      final String codeStructure = prefs.getString('selected_structure_id') ?? "DEFAUT";

      final bool exists = await _service.checkProductNameExists(
        productName: _nameController.text.trim(),
        categoryId: widget.categoryId,
        codeStructure: codeStructure,
      );

      if (!mounted) return;
      setState(() {
        if (exists) {
          _nameError = "Un produit porte déjà ce nom dans cette catégorie";
          _isNameValid = false;
        } else {
          _nameError = null;
          _isNameValid = true;
        }
      });
    } catch (e) {
      debugPrint("Erreur validation nom: $e");
    } finally {
      if (mounted) setState(() => _isCheckingName = false);
    }
  }

  Future<void> _pickImage() async {
    final f = await choisirPhoto(context);
    if (f != null && mounted) setState(() => _imageFile = f);
  }

  void _showLimitReachedDialog(String errorMessage) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        icon: const Icon(Icons.workspace_premium_outlined, color: AppColors.primary, size: 32),
        title: const Text("Limite de votre plan atteinte"),
        content: Text(
          "${errorMessage}\n\nPassez à un plan supérieur depuis Mon espace, ou contactez l'équipe Pokiboo.",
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


  Future<void> _saveProduct() async {
    if (!_isOnline || _nameError != null) return;
    if (!_formKey.currentState!.validate()) return;

    setState(() => _loading = true);
    final prefs = await SharedPreferences.getInstance();
    final String codeStructure = prefs.getString('selected_structure_id') ?? "DEFAUT";

    final data = {
      "productName": _nameController.text.trim(),
      "productDescription": _descriptionController.text.trim(),
      "productQrCode": _qrCodeController.text.trim(),
      "productPrice": _nombre(_priceController) ?? 0.0,
      "prixAchat": _nombre(_purchasePriceController) ?? 0.0,
      "categoryId": widget.categoryId,
      "productQte": _nombre(_productQteController) ?? 0.0,
      "stockAlert": _nombre(_stockAlertController) ?? 0.0,
      "codeStructure": codeStructure,
    };

    try {
      final created = await _service.createProduct(data);
      final String? id = created["id"]?.toString();

      if (_imageFile != null && id != null) {
        await _service.uploadPhoto(id, _imageFile!);
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text("Produit ajouté !"), backgroundColor: AppColors.success),
        );
        Navigator.pop(context);
      }
    } catch (e) {
      if (mounted) {
        String errorMsg = e.toString().replaceAll("Exception: ", "");

        if (errorMsg.contains("Limite atteinte") || errorMsg.contains("maximum")) {
          _showLimitReachedDialog(errorMsg);
        } else {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text("Erreur : $errorMsg"), backgroundColor: AppColors.danger),
          );
        }
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  static double? _nombre(TextEditingController c) =>
      double.tryParse(c.text.replaceAll(RegExp(r'\s'), '').replaceAll(',', '.'));

  static final _chiffres = [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))];

  /// Marge calculée en direct à partir des deux prix.
  Widget _apercuMarge() {
    return ListenableBuilder(
      listenable: Listenable.merge([_priceController, _purchasePriceController]),
      builder: (context, _) {
        final vente = _nombre(_priceController);
        final achat = _nombre(_purchasePriceController);
        if (vente == null || achat == null || achat <= 0) {
          return const Text("Renseignez les deux prix pour voir votre marge.",
              style: TextStyle(fontSize: 12.5, color: AppColors.muted));
        }
        final marge = vente - achat;
        final perte = marge < 0;
        final pct = (marge / achat * 100).round();
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: perte ? AppColors.dangerSoft : AppColors.successSoft,
            borderRadius: BorderRadius.circular(AppSpace.radiusSm),
          ),
          child: Row(children: [
            Icon(perte ? Icons.trending_down_rounded : Icons.trending_up_rounded,
                color: perte ? AppColors.danger : AppColors.success, size: 20),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                perte
                    ? "Vente à perte : ${fcfa(-marge)} par unité"
                    : "Marge : ${fcfa(marge)} par unité (+$pct %)",
                style: TextStyle(
                    color: perte ? AppColors.danger : AppColors.success, fontWeight: FontWeight.w600, fontSize: 13),
              ),
            ),
          ]),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final peutEnregistrer = _isOnline && _nameError == null;
    return Scaffold(
      appBar: AppBar(title: const Text("Nouveau produit")),
      bottomNavigationBar: SaveBar(
        libelle: _isOnline ? "Enregistrer le produit" : "Connexion requise",
        chargement: _loading,
        onPressed: peutEnregistrer ? _saveProduct : null,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(AppSpace.lg),
          children: [
            if (!_isOnline)
              const OfflineBanner(message: "Vous êtes hors ligne : le produit pourra être enregistré une fois connecté."),
            FormSection(
              titre: "Photo",
              icone: Icons.image_outlined,
              children: [PhotoPicker(fichier: _imageFile, onTap: _loading ? null : _pickImage)],
            ),
            FormSection(
              titre: "Informations",
              icone: Icons.inventory_2_outlined,
              children: [
                TextFormField(
                  controller: _nameController,
                  focusNode: _nameFocusNode,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.next,
                  decoration: champ("Nom du produit", Icons.shopping_bag_outlined,
                      indice: "Ex. Coca-Cola 33 cl",
                      erreur: _nameError,
                      suffixe: etatVerification(enCours: _isCheckingName, valide: _isNameValid)),
                  validator: (v) => (v == null || v.trim().isEmpty) ? "Donnez un nom au produit" : _nameError,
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
                  decoration: champ("Caractéristiques", Icons.notes_rounded,
                      indice: "Rouge, 128 Go, Neuf",
                      aide: "Séparez chaque caractéristique par une virgule. Facultatif."),
                ),
              ],
            ),
            FormSection(
              titre: "Prix",
              icone: Icons.sell_outlined,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: TextFormField(
                      controller: _purchasePriceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: _chiffres,
                      textInputAction: TextInputAction.next,
                      decoration: champ("Prix d'achat", Icons.south_west_rounded, suffixeTexte: "FCFA"),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: TextFormField(
                      controller: _priceController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: _chiffres,
                      textInputAction: TextInputAction.next,
                      decoration: champ("Prix de vente", Icons.north_east_rounded, suffixeTexte: "FCFA"),
                      validator: (v) => _nombre(_priceController) == null ? "Prix requis" : null,
                    ),
                  ),
                ]),
                _apercuMarge(),
              ],
            ),
            FormSection(
              titre: "Stock",
              sousTitre: "Vous serez alerté quand la quantité descend sous le seuil.",
              icone: Icons.warehouse_outlined,
              children: [
                Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Expanded(
                    child: TextFormField(
                      controller: _productQteController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: _chiffres,
                      textInputAction: TextInputAction.next,
                      decoration: champ("Quantité", Icons.inventory_outlined, indice: "0"),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: TextFormField(
                      controller: _stockAlertController,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: _chiffres,
                      decoration: champ("Seuil d'alerte", Icons.notifications_none_rounded, indice: "0"),
                    ),
                  ),
                ]),
              ],
            ),
            FormSection(
              titre: "Code-barres / QR",
              sousTitre: "Pour vendre en scannant le produit. Facultatif.",
              icone: Icons.qr_code_2_rounded,
              children: [
                TextFormField(
                  controller: _qrCodeController,
                  decoration: champ("Code", Icons.tag_rounded, indice: "Scannez ou générez un code"),
                ),
                Row(children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : _scanProductCode,
                      icon: const Icon(Icons.qr_code_scanner_rounded, size: 18),
                      label: const Text("Scanner"),
                    ),
                  ),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: _loading ? null : _generateAutomaticQrCode,
                      icon: const Icon(Icons.auto_awesome_outlined, size: 18),
                      label: const Text("Générer"),
                    ),
                  ),
                ]),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
