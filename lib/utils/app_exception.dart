import 'dart:convert';

class AppException implements Exception {
  final String code;
  final String message;

  AppException(this.code, this.message);

  /// Le refus est-il une limite de l'offre (catégories, produits, équipe, business) ?
  bool get estLimite => code == "QUOTA_EXCEEDED";

  factory AppException.fromRaw(dynamic error) {
    final String str = error.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();

    String code = "UNKNOWN_ERROR";
    String message = str;

    if (str.contains('|')) {
      final parts = str.split('|');
      code = parts[0].trim();
      message = parts.sublist(1).join('|').trim();
    }

    // Corps JSON du serveur ({"code", "message"}) : on garde son code et son message
    final json = _json(message);
    if (json != null) {
      code = (json['code'] ?? code).toString();
      message = (json['message'] ?? json['error'] ?? '').toString();
    }
    message = lisible(message);

    // Limite de l'offre : le message du serveur dit déjà ce qui bloque et quoi faire, on le garde tel quel
    if (code.toLowerCase().contains("quota") || message.startsWith("Limite atteinte")) {
      return AppException("QUOTA_EXCEEDED", message.isNotEmpty ? message
          : "La limite de votre offre est atteinte. Pour passer à une offre supérieure, contactez Pokiboo sur WhatsApp au +226 61 61 61 34.");
    }

    return AppException(code, message.isNotEmpty ? message : "Une erreur inattendue est survenue.");
  }

  /// Message lisible à partir d'une erreur brute : sans « Exception: », « Erreur 400: », ni JSON du serveur.
  static String lisible(dynamic brut) {
    var s = brut.toString().replaceFirst(RegExp(r'^Exception:\s*'), '').trim();
    s = s.replaceFirst(RegExp(r'^(HTTP_\d+|[A-Z_]{3,})\|'), '').trim();
    s = s.replaceFirst(RegExp(r'^Erreur \d{3}\s*:\s*'), '').trim();
    final json = _json(s);
    if (json != null) s = (json['message'] ?? json['error'] ?? '').toString().trim();
    return s;
  }

  static Map<String, dynamic>? _json(String s) {
    final t = s.trim();
    if (!t.startsWith('{')) return null;
    try {
      final d = jsonDecode(t);
      return d is Map<String, dynamic> ? d : null;
    } catch (_) {
      return null;
    }
  }

  @override
  String toString() => "$code|$message";
}
