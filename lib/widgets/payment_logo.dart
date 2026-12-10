import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../services/payment_mode_service.dart';
import '../theme/app_theme.dart';

/// Logo d'un mode de paiement (gardé en cache), ou une icône s'il n'y en a pas.
class PaymentLogo extends StatelessWidget {
  final PaymentMode mode;
  final double largeur;
  final double hauteur;

  const PaymentLogo({super.key, required this.mode, this.largeur = 48, this.hauteur = 36});

  @override
  Widget build(BuildContext context) {
    final url = mode.logoComplet;
    final icone = Container(
      width: largeur,
      height: hauteur,
      decoration: BoxDecoration(color: AppColors.primarySoft, borderRadius: BorderRadius.circular(10)),
      child: Icon(mode.estEspeces ? Icons.payments_rounded : Icons.account_balance_wallet_rounded,
          color: AppColors.primaryDark, size: hauteur * 0.55),
    );
    if (url == null) return icone;
    return Container(
      width: largeur,
      height: hauteur,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: AppColors.border),
      ),
      child: CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.contain,
        memCacheWidth: (largeur * 3).round(),
        placeholder: (_, __) => const SizedBox.shrink(),
        errorWidget: (_, __, ___) => Icon(Icons.account_balance_wallet_rounded, color: AppColors.subtle, size: hauteur * 0.5),
      ),
    );
  }
}
