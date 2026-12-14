import 'package:pokiboo/services/droits.dart';
import 'package:pokiboo/services/session_jeton.dart';
import 'package:intl/intl.dart';
import 'package:intl/date_symbol_data_local.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/home_screen.dart';
import 'package:pokiboo/screens/structures_screen.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:pokiboo/services/update_service.dart';
import 'package:pokiboo/screens/welcome_screen.dart'; // ✅ Import du nouvel écran de bienvenue
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'providers/cart_provider.dart';
import 'screens/login_screen.dart';
import 'screens/register_screen.dart';
import 'screens/reset_password_screen.dart';
import 'screens/cart_screen.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Dates en français dans toute l'app (« 05 déc. 2026 » et non « 05 Dec 2026 »)
  Intl.defaultLocale = 'fr_FR';
  await initializeDateFormatting('fr_FR');
  // En production, les journaux de débogage (très nombreux, parfois des tables entières)
  // ralentissent l'application : on les coupe.
  if (kReleaseMode) {
    debugPrint = (String? message, {int? wrapWidth}) {};
  }
  // Session ouverte : on va directement à l'accueil au lieu de l'écran de bienvenue
  final prefs = await SharedPreferences.getInstance();
  final connecte = (prefs.getString('userId') ?? '').isNotEmpty;
  // Fonctionnalités du profil connecté (gardées sur le téléphone : valables hors connexion)
  await Droits.charger();
  // Jeton de connexion (envoyé avec chaque requête)
  await SessionJeton.charger();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider(create: (_) => CartProvider()),
      ],
      child: MyApp(connecte: connecte),
    ),
  );
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, this.connecte = false});

  final bool connecte;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      title: 'Pokiboo',
      theme: AppTheme.light,
      scaffoldMessengerKey: messagerGlobal,
      navigatorKey: navigateurGlobal,
      // Contrôle de version : bloque si trop ancienne, propose la mise à jour sinon
      builder: (context, child) => PorteMiseAJour(child: child ?? const SizedBox.shrink()),

      // 👇 Modification de la route initiale pour démarrer sur le Bienvenue
      initialRoute: connecte ? '/home' : '/welcome',

      routes: {
        '/welcome': (context) => const WelcomeScreen(),
        '/home': (context) => const HomeScreen(),
        '/login': (context) => const LoginScreen(),
        '/register': (context) => const RegisterScreen(),
        '/reset-password': (context) => const ResetPasswordScreen(),
        '/structures': (context) => const StructuresScreen(),
        '/cart': (context) => const CartScreen(),
      },
    );
  }
}