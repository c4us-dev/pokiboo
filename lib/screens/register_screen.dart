import 'package:pokiboo/services/droits.dart';
import 'dart:io';
import 'package:pokiboo/theme/app_theme.dart';
import 'dart:math';
import 'package:pokiboo/utils/app_exception.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/user_service.dart';
import '../services/network_checker.dart';

class RegisterScreen extends StatefulWidget {
  final bool isFromLogin;

  const RegisterScreen({super.key, this.isFromLogin = false});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  final _formKey = GlobalKey<FormState>();
  final TextEditingController nameController = TextEditingController();
  final TextEditingController phoneController = TextEditingController();
  final TextEditingController emailController = TextEditingController();
  final TextEditingController passwordController = TextEditingController();
  final TextEditingController confirmPasswordController = TextEditingController();
  /// Salaire de base mensuel d'un employé (facultatif) : la ristourne de ses ventes s'y ajoute en fin de mois.
  final TextEditingController salaireController = TextEditingController();

  String userProfile = "Vente";
  /// Profils gérés par le super-admin (nom + description) ; repli sur les profils historiques.
  List<Map<String, dynamic>> _profils = const [
    {'nom': 'Administrateur'}, {'nom': 'Vente'}, {'nom': 'Gestionnaire de stock'},
  ];
  bool isLoading = false;
  bool obscurePassword = true;
  bool obscureConfirm = true;

  bool _isCheckingConnectivity = true;
  bool _isOnline = false;

  final UserService userService = UserService();

  @override
  void initState() {
    super.initState();
    if (widget.isFromLogin) {
      userProfile = "Administrateur";
    } else {
      _chargerProfils();
    }
    _checkInitialConnectivity();
  }

  Future<void> _chargerProfils() async {
    try {
      // Business où le membre est ajouté : seuls les profils que son offre permet sont proposés
      final prefs = await SharedPreferences.getInstance();
      String? business = prefs.getString('codeStructure');
      if (business == null || business.isEmpty) {
        business = prefs.getString('selected_structure_id') ?? prefs.getString('current_structure_code');
      }
      final liste = await Droits.profilsProposes(business: business);
      if (!mounted || liste.isEmpty) return;
      setState(() {
        _profils = liste;
        final noms = liste.map((p) => p['nom'].toString()).toList();
        if (!noms.contains(userProfile)) userProfile = noms.contains('Vente') ? 'Vente' : noms.first;
      });
    } catch (e) {
      debugPrint('Profils du serveur indisponibles : $e');
    }
  }

  @override
  void dispose() {
    nameController.dispose();
    phoneController.dispose();
    emailController.dispose();
    passwordController.dispose();
    confirmPasswordController.dispose();
    super.dispose();
  }

  Future<void> _checkInitialConnectivity() async {
    if (!mounted) return;
    setState(() => _isCheckingConnectivity = true);

    final bool backendAccessible = await NetworkChecker.isBackendAccessible();

    if (!mounted) return;
    setState(() {
      _isOnline = backendAccessible;
      _isCheckingConnectivity = false;
    });
  }

  String _generateRandomPin() {
    final random = Random();
    int pin = 1000 + random.nextInt(9000);
    return pin.toString();
  }

  void _showQuotaLimitDialog(AppException exception) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) {
        return AlertDialog(
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(20.0),
          ),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded, color: AppColors.primary, size: 28),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  "Limite d'utilisateurs atteinte",
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.bold,
                    color: AppColors.ink,
                  ),
                ),
              ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                exception.message,
                style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.inkSoft,
                  height: 1.4,
                ),
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.primary.withOpacity(0.2)),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.workspace_premium_rounded, color: AppColors.primary, size: 20),
                    SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Passez à une formule supérieure pour débloquer la création de nouveaux comptes collaborateurs.",
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.ink,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          actionsPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                if (mounted) Navigator.pop(context);
              },
              child: const Text(
                "Fermer",
                style: TextStyle(color: AppColors.muted, fontWeight: FontWeight.bold),
              ),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(dialogContext);
                if (mounted) Navigator.pushNamed(context, '/subscription');
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: AppColors.primary,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: const Text(
                "Changer de plan",
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        );
      },
    );
  }

  String _buildMessageContent(String userName, String pin) {
    return "Bonjour $userName, voici vos accès à l'application POKIBOO.\n\n"
        "Profil : $userProfile\n"
        "Identifiant (Email) : ${emailController.text.trim()}\n"
        "Votre Code PIN secret : *$pin*\n\n"
        "Veuillez modifier votre code dès votre première connexion.";
  }

  Future<void> _sendAccessCode(String method, String phone, String userName, String pin) async {
    final cleanPhone = phone.replaceAll(' ', '');
    final message = _buildMessageContent(userName, pin);

    Uri url;
    if (method == 'whatsapp') {
      url = Uri.parse("https://wa.me/$cleanPhone?text=${Uri.encodeComponent(message)}");
    } else {
      if (Platform.isAndroid) {
        url = Uri.parse("sms:$cleanPhone?body=${Uri.encodeComponent(message)}");
      } else if (Platform.isIOS) {
        url = Uri.parse("sms:$cleanPhone&body=${Uri.encodeComponent(message)}");
      } else {
        url = Uri.parse("sms:$cleanPhone");
      }
    }

    try {
      if (!await launchUrl(url, mode: LaunchMode.externalApplication)) {
        throw 'Impossible d\'ouvrir l\'application de messagerie.';
      }
    } catch (e) {
      if (mounted) {
        _showSnackBar("Impossible d'ouvrir l'application sélectionnée ❌ ($e)", AppColors.danger);
      }
    }
  }

  /// 💬 Modale avec option de copie et choix WhatsApp / SMS
  void _showShareOptions(String phone, String userName, String pin) {
    final messageText = _buildMessageContent(userName, pin);

    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (bottomSheetContext) {
        return Padding(
          padding: const EdgeInsets.all(20.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                "Collaborateur créé avec succès !",
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.bold, color: AppColors.ink),
              ),
              const SizedBox(height: 5),
              Text(
                "Code PIN généré : $pin",
                style: const TextStyle(color: AppColors.primary, fontWeight: FontWeight.bold, fontSize: 13),
              ),
              const SizedBox(height: 15),

              // 📋 Bouton Copier le message
              OutlinedButton.icon(
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: messageText));
                  if (mounted) {
                    Navigator.pop(bottomSheetContext);
                    Navigator.pop(context);
                    _showSnackBar("Message copié dans le presse-papier ! 📋", AppColors.success);
                  }
                },
                icon: const Icon(Icons.copy_rounded, size: 18, color: AppColors.ink),
                label: const Text("Copier le message d'accès", style: TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold)),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(double.infinity, 44),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  side: BorderSide(color: AppColors.border),
                ),
              ),
              const SizedBox(height: 10),
              const Divider(),

              ListTile(
                leading: const Icon(Icons.phone_android, color: AppColors.success, size: 24),
                title: const Text("Envoyer via WhatsApp", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                subtitle: const Text("Ouvre WhatsApp avec le message pré-rempli", style: TextStyle(fontSize: 11, color: AppColors.muted)),
                onTap: () async {
                  Navigator.pop(bottomSheetContext);
                  await _sendAccessCode('whatsapp', phone, userName, pin);
                  if (mounted) Navigator.pop(context);
                },
              ),
              ListTile(
                leading: const Icon(Icons.message, color: AppColors.info, size: 24),
                title: const Text("Envoyer par SMS", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
                subtitle: const Text("Futur canal automatisé / application SMS", style: TextStyle(fontSize: 11, color: AppColors.muted)),
                onTap: () async {
                  Navigator.pop(bottomSheetContext);
                  // TODO: Implémenter ton futur service SMS ici
                  await _sendAccessCode('sms', phone, userName, pin);
                  if (mounted) Navigator.pop(context);
                },
              ),
              const SizedBox(height: 10),
            ],
          ),
        );
      },
    );
  }

  Future<void> handleRegister() async {
    if (!_formKey.currentState!.validate()) return;

    if (!await NetworkChecker.isBackendAccessible()) {
      _showSnackBar("OFFLINE_ERROR|Connexion requise pour cette action.", AppColors.danger);
      return;
    }

    setState(() => isLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      String? codeStructure = prefs.getString('codeStructure');

      if (!widget.isFromLogin && (codeStructure == null || codeStructure.isEmpty)) {
        codeStructure = prefs.getString('selected_structure_id') ?? prefs.getString('current_structure_code');
      }

      if (!widget.isFromLogin && (codeStructure == null || codeStructure.isEmpty)) {
        throw Exception("STRUCTURE_NOT_FOUND|Impossible de lier l'utilisateur à une structure active.");
      }

      final targetEmail = emailController.text.trim();
      final targetPhone = phoneController.text.trim();
      final targetName = nameController.text.trim();

      if (targetEmail.isNotEmpty) {
        bool emailAvailable = await userService.checkEmailAvailable(targetEmail);
        if (!emailAvailable) {
          throw Exception("EMAIL_EXISTS|Cette adresse e-mail est déjà utilisée.");
        }
      }

      bool phoneAvailable = await userService.checkPhoneAvailable(targetPhone);
      if (!phoneAvailable) {
        throw Exception("PHONE_EXISTS|Ce numéro de téléphone est déjà utilisé.");
      }

      String finalPassword = widget.isFromLogin ? passwordController.text.trim() : _generateRandomPin();

      final success = await userService.registerUser(
        targetName,
        targetPhone,
        targetEmail,
        finalPassword,
        userProfile,
        widget.isFromLogin ? null : codeStructure,
        salaireBase: widget.isFromLogin ? null : double.tryParse(salaireController.text.replaceAll(RegExp(r'[\s\u00A0]'), '').replaceAll(',', '.')),
      );

      if (mounted) setState(() => isLoading = false);

      if (success) {
        if (mounted) {
          if (widget.isFromLogin) {
            _showSnackBar("SUCCÈS|Compte administrateur configuré avec succès !", AppColors.success);
            Navigator.pop(context);
          } else {
            _showShareOptions(targetPhone, targetName, finalPassword);
          }
        }
      }
    } catch (e) {
      if (mounted) setState(() => isLoading = false);

      final appErr = AppException.fromRaw(e);

      if (appErr.code == "QUOTA_EXCEEDED") {
        _showQuotaLimitDialog(appErr);
      } else {
        _showSnackBar("[${appErr.code}] ${appErr.message}", AppColors.danger);
      }
    }
  }

  void _showSnackBar(String fullMessage, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(fullMessage),
        backgroundColor: color,
        duration: const Duration(seconds: 4),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isCheckingConnectivity) {
      return const Scaffold(
        backgroundColor: AppColors.background,
        body: Center(
          child: CircularProgressIndicator(color: AppColors.primary),
        ),
      );
    }

    if (!_isOnline) {
      return Scaffold(
        backgroundColor: AppColors.background,
        appBar: AppBar(
          backgroundColor: Colors.white,
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: AppColors.ink),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20.0),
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
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Icon(Icons.cloud_off_rounded, size: 64, color: AppColors.primary),
                  const SizedBox(height: 20),
                  const Text(
                    "Serveur Central Injoignable",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 20, fontWeight: FontWeight.bold, color: AppColors.ink),
                  ),
                  const SizedBox(height: 10),
                  const Text(
                    "L'application n'arrive pas à joindre les services de synchronisation réseau. L'enregistrement de nouveaux comptes est désactivé en mode hors-ligne.",
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: AppColors.muted, height: 1.5),
                  ),
                  const SizedBox(height: 24),
                  SizedBox(
                    height: 46,
                    child: ElevatedButton.icon(
                      onPressed: _checkInitialConnectivity,
                      icon: const Icon(Icons.sync_rounded, color: Colors.white, size: 16),
                      label: const Text("TENTER UNE RECONNEXION", style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppColors.primary,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        elevation: 0,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: Text(
          widget.isFromLogin ? "Création de votre compte" : "Nouvel Utilisateur",
          style: const TextStyle(color: AppColors.ink, fontWeight: FontWeight.bold, fontSize: 16),
        ),
        backgroundColor: Colors.white,
        elevation: 0,
        centerTitle: true,
        iconTheme: const IconThemeData(color: AppColors.ink),
      ),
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
                            Text(
                              widget.isFromLogin ? "CONFIGURATION ADMIN" : "CRÉATION DE COMPTE",
                              style: const TextStyle(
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
                    const Divider(color: AppColors.background, thickness: 1),
                    const SizedBox(height: 16),
                    _buildTextField(nameController, 'Nom complet', Icons.person_outline_rounded, TextInputType.name),
                    const SizedBox(height: 12),
                    _buildTextField(phoneController, 'Téléphone', Icons.phone_outlined, TextInputType.phone),
                    const SizedBox(height: 12),
                    _buildTextField(emailController, 'Adresse Email (Optionnel)', Icons.email_outlined, TextInputType.emailAddress),
                    if (widget.isFromLogin) ...[
                      const SizedBox(height: 12),
                      _buildPasswordField(passwordController, 'Code PIN (4 chiffres)', obscurePassword, () => setState(() => obscurePassword = !obscurePassword)),
                      const SizedBox(height: 12),
                      _buildPasswordField(confirmPasswordController, 'Confirmer le Code PIN', obscureConfirm, () => setState(() => obscureConfirm = !obscureConfirm), isConfirm: true),
                    ] else ...[
                      const SizedBox(height: 8),
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withOpacity(0.06),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.primary.withOpacity(0.2)),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.info_outline_rounded, color: AppColors.primary, size: 18),
                            SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                "Le code PIN sera généré automatiquement et pourra être copié ou partagé via WhatsApp/SMS.",
                                style: TextStyle(color: AppColors.inkSoft, fontSize: 11, fontWeight: FontWeight.w500, height: 1.3),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 16),
                    if (!widget.isFromLogin) ...[
                      const Text("Type de profil d'accès :", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.ink)),
                      const SizedBox(height: 8),
                      Container(
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: Column(
                          children: [
                            for (final p in _profils) _buildRadio(p['nom'].toString(), p['description']?.toString()),
                          ],
                        ),
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: salaireController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                        decoration: const InputDecoration(
                          labelText: 'Salaire de base (FCFA par mois)',
                          hintText: 'Ex. 60000',
                          helperText: "Facultatif. La ristourne de ses ventes s'y ajoute en fin de mois.",
                          helperMaxLines: 2,
                          prefixIcon: Icon(Icons.payments_outlined),
                        ),
                      ),
                    ] else ...[
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.background,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: AppColors.border),
                        ),
                        child: const Row(
                          children: [
                            Icon(Icons.admin_panel_settings_rounded, color: AppColors.primary, size: 18),
                            SizedBox(width: 10),
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text("Profil assigné : Administrateur", style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: AppColors.ink)),
                                Text("Gestionnaire suprême de la plateforme.", style: TextStyle(fontSize: 11, color: AppColors.muted)),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                    const SizedBox(height: 24),
                    SizedBox(
                      width: double.infinity,
                      height: 46,
                      child: ElevatedButton(
                        onPressed: isLoading ? null : handleRegister,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: AppColors.primary,
                          elevation: 0,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: isLoading
                            ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                            : Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(widget.isFromLogin ? Icons.check_circle_outline_rounded : Icons.send_rounded, color: Colors.white, size: 16),
                            const SizedBox(width: 8),
                            Text(
                              widget.isFromLogin ? 'INITIALISER MON COMPTE' : 'GÉNÉRER & ENVOYER',
                              style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 13, letterSpacing: 0.5),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTextField(TextEditingController controller, String label, IconData icon, TextInputType type) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: TextFormField(
        controller: controller,
        keyboardType: type,
        style: const TextStyle(fontSize: 13, color: AppColors.ink),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 13, color: AppColors.muted),
          prefixIcon: Icon(icon, color: AppColors.primary, size: 18),
          filled: true,
          fillColor: Colors.transparent,
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        ),
        validator: (val) {
          if (val == null || val.trim().isEmpty) {
            if (label.contains('Optionnel')) return null;
            return 'Champ requis';
          }
          if (label.contains('Email') && !val.contains('@')) return 'Email invalide';
          return null;
        },
      ),
    );
  }

  Widget _buildPasswordField(TextEditingController controller, String label, bool obscure, VoidCallback toggle, {bool isConfirm = false}) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.background,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border),
      ),
      child: TextFormField(
        controller: controller,
        obscureText: obscure,
        keyboardType: TextInputType.number,
        maxLength: 4,
        inputFormatters: [FilteringTextInputFormatter.digitsOnly],
        style: const TextStyle(fontSize: 13, color: AppColors.ink),
        decoration: InputDecoration(
          labelText: label,
          labelStyle: const TextStyle(fontSize: 13, color: AppColors.muted),
          prefixIcon: Icon(isConfirm ? Icons.lock_outline_rounded : Icons.lock_rounded, color: AppColors.primary, size: 18),
          suffixIcon: IconButton(
            icon: Icon(obscure ? Icons.visibility_off : Icons.visibility, color: AppColors.muted, size: 18),
            onPressed: toggle,
          ),
          filled: true,
          fillColor: Colors.transparent,
          counterText: "",
          border: InputBorder.none,
          contentPadding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
        ),
        validator: (val) {
          if (val == null || val.isEmpty) return 'Champ requis';
          if (val.length != 4) return 'Doit faire 4 chiffres';
          if (isConfirm && val != passwordController.text) return 'Les codes diffèrent';
          return null;
        },
      ),
    );
  }

  Widget _buildRadio(String value, [String? description]) {
    return RadioListTile<String>(
      title: Text(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: AppColors.ink)),
      subtitle: description == null || description.isEmpty
          ? null
          : Text(description, style: const TextStyle(fontSize: 11, color: AppColors.muted)),
      value: value,
      groupValue: userProfile,
      activeColor: AppColors.primary,
      dense: true,
      onChanged: (val) => setState(() => userProfile = val!),
    );
  }
}