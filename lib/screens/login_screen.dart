import '../services/photo_profil.dart';
import 'package:pokiboo/services/droits.dart';
import 'dart:convert';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/services/database/database_helper.dart';
import 'package:pokiboo/utils/app_exception.dart';
import 'package:flutter/material.dart';
import 'package:pokiboo/widgets/signature_c4us.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:pokiboo/services/user_service.dart';
import 'package:pokiboo/services/structure_service.dart';
import 'package:pokiboo/services/network_checker.dart';
import 'package:pokiboo/services/sync_service.dart';
import 'package:pokiboo/screens/register_screen.dart';
import 'package:pokiboo/screens/subscription_screen.dart';
import 'home_screen.dart';

class LoginScreen extends StatefulWidget {
  /// Numéro à pré-remplir (venu de l'inscription quand il a déjà un compte).
  final String? telephone;

  /// Après la connexion, ouvrir le choix de l'offre pour créer une entreprise à soi
  /// (un employé qui veut aussi son propre business, avec le même numéro).
  final bool creerEntreprise;

  const LoginScreen({super.key, this.telephone, this.creerEntreprise = false});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController _loginController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();

  bool _isLoading = false;
  bool _obscurePassword = true;

  final UserService _userService = UserService();
  final StructureService _structureService = StructureService();

  @override
  void initState() {
    super.initState();
    if (widget.telephone != null) _loginController.text = widget.telephone!;
  }

  // ✅ OFFLINE-FIRST : Navigation rapide basée sur l'état local ou en ligne
  Future<void> _checkAndNavigate(String userId, String codeStructure, bool isOnlineTarget) async {
    if (widget.creerEntreprise) {
      // Synchro complète (comme à l'ouverture de l'accueil) : les business où la personne travaille
      // déjà restent dans « Mes business » à côté de celui qu'elle va créer
      if (isOnlineTarget && await NetworkChecker.isBackendAccessible()) {
        try {
          await SyncService().fullSynchronization(userId);
        } catch (e) {
          debugPrint('⚠️ Synchro avant création d\'entreprise : $e');
        }
      }
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const SubscriptionScreen(structureId: null)),
      );
      return;
    }
    try {
      List<dynamic> structures;
      if (isOnlineTarget && await NetworkChecker.isBackendAccessible()) {
        structures = await _structureService.getStructuresByUser(userId);
        await DatabaseHelper().syncStructuresLocal(structures);
      } else {
        structures = await DatabaseHelper().getLocalStructuresByUser(userId);
      }

      if (!mounted) return;

      if (structures.isEmpty && codeStructure.isEmpty) {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(
            builder: (context) => const SubscriptionScreen(
              structureId: null,
            ),
          ),
        );
      } else {
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (context) => const HomeScreen()),
        );
      }
    } catch (e) {
      debugPrint('⚠️ Erreur de pré-chargement des structures (Bascule locale automatique) : $e');
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (context) => const HomeScreen()),
      );
    }
  }

  // ✅ LE CŒUR DU OFFLINE-FIRST SÉCURISÉ
  void _login() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _isLoading = true);

    final String loginValue = _loginController.text.trim();
    final String passwordValue = _passwordController.text.trim();

    try {
      // 1. VÉRIFICATION DE LA DISPONIBILITÉ DU RÉSEAU
      bool isOnline = await NetworkChecker.isBackendAccessible();

      final db = await DatabaseHelper().database;
      final List<Map<String, dynamic>> localUserExists = await db.query(
        'users',
        where: 'userEmail = ? OR userName = ? OR userPhone = ?',
        whereArgs: [loginValue, loginValue, loginValue],
        limit: 1,
      );

      if (isOnline) {
        try {
          final userData = await _userService.login(loginValue, passwordValue);

          final String serverCodeUser = (userData['codeUser'] ?? '').toString();
          final bool isFirstLogin = userData['isFirstLogin'] == true;

          final SharedPreferences prefs = await SharedPreferences.getInstance();
          final String userId = userData['id'].toString();

          List<dynamic> structuresAssociees = userData['structures'] ?? [];
          String codeStructure = structuresAssociees.isNotEmpty
              ? structuresAssociees.first['codeStructure']?.toString() ?? ''
              : '';

          String profileValue = userData['userProfile']?.toString() ?? 'Administrateur';

          Map<String, dynamic> localUserMap = {
            'id': userId,
            'userName': userData['userName'] ?? loginValue,
            'userEmail': userData['userEmail'],
            'userPhone': userData['userPhone'],
            'userProfile': profileValue,
            'codeStructure': codeStructure,
            'codeUser': serverCodeUser.isNotEmpty ? serverCodeUser : null,
            'isActive': 1,
            'updatedAt': DateTime.now().toIso8601String(),
          };

          if (mounted) {
            setState(() => _isLoading = false);
            if (isFirstLogin) {
              _showChangePasswordDialog(userId, codeStructure, localUserMap);
            } else {
              await DatabaseHelper().saveOrUpdateUserLocal(localUserMap);
              await _saveSession(prefs, userData, codeStructure);

              _showSnackBar('Connexion réussie 🚀', AppColors.success);
              _checkAndNavigate(userId, codeStructure, true);
            }
          }
          return;
        } catch (apiError) {
          if (localUserExists.isEmpty) {
            throw apiError;
          }
        }
      }

      // 2. SI PAS DE RÉSEAU (OU HORS LIGNE)
      if (localUserExists.isNotEmpty) {
        final localUser = await DatabaseHelper().checkLoginOffline(loginValue, passwordValue);

        if (localUser != null) {
          final SharedPreferences prefs = await SharedPreferences.getInstance();
          final String cachedCodeStructure = localUser['codeStructure']?.toString() ?? '';
          final String userId = localUser['id'].toString();

          await _saveSession(prefs, Map<String, dynamic>.from(localUser), cachedCodeStructure);

          if (mounted) {
            _showSnackBar('Connexion réussie (Mode Local) 📴', AppColors.muted);
            setState(() => _isLoading = false);
          }

          await _checkAndNavigate(userId, cachedCodeStructure, false);
          _triggerBackgroundSync(loginValue, passwordValue);
          return;
        } else {
          throw Exception("INVALID_CREDENTIALS|Identifiant ou code PIN local incorrect.");
        }
      } else {
        throw Exception("OFFLINE_LOGIN_FAILED|Connexion Internet requise pour cette première authentification.");
      }

    } catch (e) {
      setState(() => _isLoading = false);
      final appErr = AppException.fromRaw(e);
      _showSnackBar(appErr.message, AppColors.danger);
    }
  }

  // 🛰️ Tâche asynchrone en arrière-plan
  void _triggerBackgroundSync(String login, String password) async {
    try {
      if (await NetworkChecker.isBackendAccessible()) {
        final userData = await _userService.login(login, password);
        if (userData != null) {
          final String userId = userData['id'].toString();
          List<dynamic> structuresAssociees = userData['structures'] ?? [];
          String codeStructure = structuresAssociees.isNotEmpty
              ? (structuresAssociees.first['codeStructure']?.toString() ?? '')
              : '';

          String profileValue = userData['userProfile']?.toString() ?? 'Administrateur';

          Map<String, dynamic> localUserMap = {
            'id': userId,
            'userName': userData['userName'] ?? login,
            'userEmail': userData['userEmail'],
            'userPhone': userData['userPhone'],
            'userProfile': profileValue,
            'codeStructure': codeStructure,
            'codeUser': userData['codeUser'],
            'isActive': 1,
            'updatedAt': DateTime.now().toIso8601String(),
          };
          await DatabaseHelper().saveOrUpdateUserLocal(localUserMap);
          debugPrint("🔄 [Sync Arrière-plan] Données utilisateur synchronisées.");
        }
      }
    } catch (e) {
      debugPrint("⚠️ [Sync Arrière-plan] Échec silencieux : $e");
    }
  }

  void _showChangePasswordDialog(String userId, String codeStructure, Map<String, dynamic> localUserMap) {
    final _dialogFormKey = GlobalKey<FormState>();
    final TextEditingController _newPinController = TextEditingController();
    final TextEditingController _confirmPinController = TextEditingController();
    bool _isDialogLoading = false;
    bool _obscureNew = true;
    bool _obscureConfirm = true;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: const Row(children: [Icon(Icons.security, color: AppColors.primary), SizedBox(width: 10), Text("Sécurité requise")]),
              content: Form(
                key: _dialogFormKey,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text("Première connexion : veuillez personnaliser votre code PIN à 4 chiffres.", style: TextStyle(color: Colors.black54, fontSize: 13)),
                      const SizedBox(height: 20),
                      TextFormField(
                        controller: _newPinController,
                        obscureText: _obscureNew,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          labelText: "Nouveau Code PIN",
                          prefixIcon: const Icon(Icons.lock, color: AppColors.primary),
                          suffixIcon: IconButton(icon: Icon(_obscureNew ? Icons.visibility_off : Icons.visibility), onPressed: () => setDialogState(() => _obscureNew = !_obscureNew)),
                        ),
                        validator: (v) => (v == null || v.length != 4) ? "Requis (4 chiffres)" : null,
                      ),
                      const SizedBox(height: 15),
                      TextFormField(
                        controller: _confirmPinController,
                        obscureText: _obscureConfirm,
                        keyboardType: TextInputType.number,
                        maxLength: 4,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: InputDecoration(
                          labelText: "Confirmer le Code PIN",
                          prefixIcon: const Icon(Icons.lock_outline, color: AppColors.primary),
                          suffixIcon: IconButton(icon: Icon(_obscureConfirm ? Icons.visibility_off : Icons.visibility), onPressed: () => setDialogState(() => _obscureConfirm = !_obscureConfirm)),
                        ),
                        validator: (v) => v != _newPinController.text ? "Les codes ne correspondent pas" : null,
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                SizedBox(
                  width: double.infinity,
                  height: 48,
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
                    onPressed: _isDialogLoading ? null : () async {
                      if (!_dialogFormKey.currentState!.validate()) return;
                      setDialogState(() => _isDialogLoading = true);

                      String dynamicNewPin = _newPinController.text.trim();

                      bool updateSuccess = await _userService.changeFirstPassword(userId, dynamicNewPin, oldPassword: _passwordController.text.trim());
                      setDialogState(() => _isDialogLoading = false);

                      if (updateSuccess) {
                        if (context.mounted) {
                          Navigator.pop(dialogContext);
                          _passwordController.clear();
                          _showSnackBar('Code PIN mis à jour avec succès ! Veuillez vous reconnecter. 🎉', AppColors.success);
                        }
                      } else {
                        _showSnackBar('Erreur lors de la mise à jour ❌', AppColors.danger);
                      }
                    },
                    child: _isDialogLoading ? const CircularProgressIndicator(color: Colors.white) : const Text("VALIDER MON NOUVEAU PIN", style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // 🔑 LOGIQUE MOT DE PASSE / PIN OUBLIÉ
  void _showForgotPasswordDialog() {
    final _forgotFormKey = GlobalKey<FormState>();
    final TextEditingController _identifierController = TextEditingController();
    bool _isDialogLoading = false;

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
              title: const Row(
                children: [
                  Icon(Icons.help_outline_rounded, color: AppColors.primary),
                  SizedBox(width: 10),
                  Text("Récupération du PIN"),
                ],
              ),
              content: Form(
                key: _forgotFormKey,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      "Entrez votre adresse e-mail (pour un envoi par mail) ou votre numéro de téléphone (pour un envoi via WhatsApp).",
                      style: TextStyle(color: Colors.black54, fontSize: 13),
                    ),
                    const SizedBox(height: 20),
                    TextFormField(
                      controller: _identifierController,
                      keyboardType: TextInputType.text,
                      decoration: InputDecoration(
                        labelText: "Email ou Téléphone",
                        prefixIcon: const Icon(Icons.person_outline, color: AppColors.primary),
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      validator: (v) => (v == null || v.trim().isEmpty) ? "Champ requis" : null,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: _isDialogLoading ? null : () => Navigator.pop(dialogContext),
                  child: const Text("Annuler", style: TextStyle(color: AppColors.muted)),
                ),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  onPressed: _isDialogLoading ? null : () async {
                    if (!_forgotFormKey.currentState!.validate()) return;
                    setDialogState(() => _isDialogLoading = true);

                    try {
                      String identifier = _identifierController.text.trim();
                      // Appel de la méthode existante dans UserService
                      await _userService.forgotPassword(identifier);

                      if (context.mounted) {
                        Navigator.pop(dialogContext);
                        _showSnackBar("Si ce compte a une adresse email, un code PIN temporaire vient d'y être envoyé 📩", AppColors.success);
                      }
                    } catch (e) {
                      setDialogState(() => _isDialogLoading = false);
                      final appErr = AppException.fromRaw(e);
                      _showSnackBar(appErr.message, AppColors.danger);
                    }
                  },
                  child: _isDialogLoading
                      ? const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2),
                  )
                      : const Text("VALIDER", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Future<void> _saveSession(SharedPreferences prefs, Map<String, dynamic> data, String codeStructure) async {
    await prefs.setString('userId', data['id'].toString());
    await prefs.setString('userName', data['userName'] ?? '');
    await prefs.setString('userPhone', data['userPhone']?.toString() ?? '');
    await prefs.setString('userEmail', data['userEmail']?.toString() ?? '');
    await PhotoProfil.enregistrer(data['userPhoto']?.toString());
    await prefs.setString('userProfile', data['userProfile'] ?? 'Administrateur');
    // Droits du profil envoyés par le serveur ; connexion hors ligne : derniers droits connus
    await Droits.enregistrer(data['userProfile'], data['fonctionnalites']);
    await prefs.setString('codeStructure', codeStructure);
    await prefs.setString('selected_structure_id', codeStructure);
    await prefs.setString('last_sync_date', data['updatedAt'] ?? 'Jamais');
    if (data['structures'] != null) {
      await prefs.setString('cached_user_structures', jsonEncode(data['structures']));
      // Profil de la personne dans le business ouvert à la connexion
      await Droits.pourBusinessId(codeStructure);
    }
  }

  void _showSnackBar(String message, Color color) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message), backgroundColor: color));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 16.0),
            child: Container(
              constraints: const BoxConstraints(maxWidth: 440),
              padding: const EdgeInsets.all(24.0),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24.0),
                border: Border.all(color: AppColors.border, width: 1),
                boxShadow: [
                  BoxShadow(
                    color: AppColors.ink.withOpacity(0.04),
                    blurRadius: 20,
                    offset: const Offset(0, 10),
                  ),
                ],
              ),
              child: Form(
                key: _formKey,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // 🏢 Badge SaaS Header
                    Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withOpacity(0.08),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: AppColors.primary.withOpacity(0.2)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: const BoxDecoration(
                                color: AppColors.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 6),
                            const Text(
                              "ESPACE SÉCURISÉ SaaS",
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: AppColors.primary,
                                letterSpacing: 1.0,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 18),

                    // 🏷️ Logo & Nom de la marque
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: const BoxDecoration(
                            color: AppColors.primarySoft,
                            shape: BoxShape.circle,
                          ),
                          child: Image.asset('assets/icon/icon.png', width: 44, height: 44),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          "POKIBOO",
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w900,
                            color: AppColors.ink,
                            letterSpacing: 1.5,
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.creerEntreprise
                              ? "Ce numéro a déjà un compte Pokiboo. Entrez votre code PIN habituel pour créer votre entreprise avec ce même numéro."
                              : "Connectez-vous à votre tableau de bord",
                          textAlign: TextAlign.center,
                          style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: AppColors.muted,
                          ),
                        ),
                      ],
                    ),

                    const SizedBox(height: 22),
                    const Divider(color: AppColors.background, thickness: 1),
                    const SizedBox(height: 16),

                    // 📝 Champs du Formulaire
                    _buildTextField(
                      controller: _loginController,
                      label: "Identifiant",
                      icon: Icons.person_outline_rounded,
                    ),
                    const SizedBox(height: 14),
                    _buildTextField(
                      controller: _passwordController,
                      label: "Code PIN (4 chiffres)",
                      icon: Icons.lock_outline_rounded,
                      isPassword: true,
                      obscureText: _obscurePassword,
                      onToggleVisibility: () => setState(() => _obscurePassword = !_obscurePassword),
                      keyboardType: TextInputType.number,
                      isNumericPin: true,
                    ),

                    const SizedBox(height: 24),

                    // 🔘 Bouton Connexion Compact
                    _isLoading
                        ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                        : SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: _login,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.login_rounded, color: Colors.white, size: 16),
                            SizedBox(width: 8),
                            Text(
                              "SE CONNECTER",
                              style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.5),
                            ),
                          ],
                        ),
                      ),
                    ),

                    const SizedBox(height: 16),

                    // Liens bas de page
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        TextButton(
                          onPressed: () {
                            _showForgotPasswordDialog(); // 👈 Appel de la modale de réinitialisation
                          },
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          child: const Text(
                            "Code PIN oublié ?",
                            style: TextStyle(color: AppColors.muted, fontSize: 12, fontWeight: FontWeight.w600),
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            Navigator.push(
                              context,
                              MaterialPageRoute(
                                builder: (context) => const RegisterScreen(isFromLogin: true),
                              ),
                            );
                          },
                          style: TextButton.styleFrom(padding: EdgeInsets.zero),
                          child: const Text(
                            "Créer un compte",
                            style: TextStyle(color: AppColors.primary, fontSize: 12, fontWeight: FontWeight.bold),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    const SignatureC4us(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField({
    required TextEditingController controller,
    required String label,
    required IconData icon,
    bool isPassword = false,
    bool obscureText = false,
    VoidCallback? onToggleVisibility,
    TextInputType keyboardType = TextInputType.text,
    bool isNumericPin = false,
  }) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: TextFormField(
        controller: controller,
        obscureText: obscureText,
        keyboardType: keyboardType,
        maxLength: isNumericPin ? 4 : null,
        inputFormatters: isNumericPin ? [FilteringTextInputFormatter.digitsOnly] : null,
        style: const TextStyle(fontSize: 13, color: AppColors.ink),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 13, color: AppColors.muted),
          prefixIcon: Icon(icon, color: AppColors.primary, size: 18),
          counterText: "",
          suffixIcon: isPassword
              ? IconButton(
            icon: Icon(obscureText ? Icons.visibility_off : Icons.visibility, size: 18, color: AppColors.muted),
            onPressed: onToggleVisibility,
          )
              : null,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          filled: false, // le conteneur gris dessine déjà le fond et la bordure
          contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        ),
        validator: (value) => (value == null || value.isEmpty)
            ? "Champ requis"
            : (isNumericPin && value.length != 4 ? "Doit faire 4 chiffres" : null),
      ),
    );
  }
}