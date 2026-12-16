import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';
import '../theme/app_theme.dart';

/// Numéro WhatsApp de Pokiboo : les clients ne changent pas d'offre eux-mêmes.
const String whatsappPokiboo = '22661616134';

/// Limite de l'offre atteinte (catégories, produits, équipe, business) : le message du serveur, qui dit
/// ce qui bloque et quoi faire, et un bouton pour demander une offre supérieure à Pokiboo.
Future<void> montrerLimiteOffre(BuildContext context, String message, {String titre = "Limite de votre offre atteinte"}) {
  return showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      icon: const Icon(Icons.workspace_premium_outlined, color: AppColors.primary, size: 32),
      title: Text(titre, textAlign: TextAlign.center),
      content: Text(message, style: const TextStyle(color: AppColors.inkSoft, height: 1.4)),
      actionsAlignment: MainAxisAlignment.center,
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text("Plus tard")),
        FilledButton.icon(
          icon: const Icon(Icons.chat_outlined, size: 18),
          onPressed: () async {
            Navigator.of(ctx).pop();
            final texte = "Bonjour Pokiboo, je voudrais passer à une offre supérieure. Message reçu : $message";
            final url = Uri.parse("https://wa.me/$whatsappPokiboo?text=${Uri.encodeComponent(texte)}");
            if (!await launchUrl(url, mode: LaunchMode.externalApplication) && context.mounted) {
              ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                content: Text("WhatsApp introuvable : écrivez à support@c4uslabs.io ou au +226 61 61 61 34."),
              ));
            }
          },
          label: const Text("Contacter Pokiboo"),
        ),
      ],
    ),
  );
}
