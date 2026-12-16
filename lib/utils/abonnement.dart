/// Abonnement d'un business : mêmes règles que le serveur et le site web.
/// L'accès dure jusqu'à la date de fin + le délai de grâce ; une offre gratuite (coût 0) n'expire pas.
/// Expiré, seuls les catégories et les produits restent accessibles : ni vente, ni consultation des ventes.
class Abonnement {
  Abonnement._();

  static const String messageExpire =
      "L'abonnement de ce business a expiré : seuls les catégories et les produits restent accessibles. "
      "Pour le renouveler, contactez Pokiboo sur WhatsApp au +226 61 61 61 34 ou à support@c4uslabs.io.";

  /// Fin de l'accès (fin + délai de grâce) ; null si pas de date ou offre gratuite.
  static DateTime? finAcces(Map<dynamic, dynamic> s) {
    final cout = double.tryParse('${s['cout'] ?? ''}');
    if (cout != null && cout <= 0) return null;
    final fin = DateTime.tryParse('${s['endSub'] ?? ''}');
    if (fin == null) return null;
    final grace = int.tryParse('${s['gracePeriode'] ?? ''}') ?? 0;
    return fin.add(Duration(days: grace < 0 ? 0 : grace));
  }

  static bool expire(Map<dynamic, dynamic> s, [DateTime? maintenant]) {
    final fin = finAcces(s);
    return fin != null && (maintenant ?? DateTime.now()).isAfter(fin);
  }

  /// Abonnement terminé mais accès maintenu (délai de grâce).
  static bool enGrace(Map<dynamic, dynamic> s, [DateTime? maintenant]) {
    final m = maintenant ?? DateTime.now();
    final fin = DateTime.tryParse('${s['endSub'] ?? ''}');
    return finAcces(s) != null && !expire(s, m) && fin != null && m.isAfter(fin);
  }
}
