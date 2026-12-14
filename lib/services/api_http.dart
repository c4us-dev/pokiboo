/// Client HTTP partagé par toute l'application.
///
/// `http.get(...)` (fonction globale du paquet http) ouvre une nouvelle connexion TLS à chaque
/// appel : sur réseau mobile cela ajoute souvent 0,5 à 2 s par requête. Ce client garde les
/// connexions ouvertes (keep-alive) et les réutilise. S'importe à la place du paquet :
///   import 'package:pokiboo/services/api_http.dart' as http;
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as base;

import 'session_jeton.dart';

export 'package:http/http.dart'
    show Response, StreamedResponse, BaseRequest, Request, MultipartRequest, MultipartFile, ByteStream, ClientException;

/// Client partagé : ajoute le jeton de connexion à chaque requête et signale une session refusée.
final base.Client client = _ClientJeton(base.Client());

class _ClientJeton extends base.BaseClient {
  _ClientJeton(this._interne);
  final base.Client _interne;

  static const _refus = ['SESSION_EXPIREE', 'CONNEXION_REQUISE'];

  @override
  Future<base.StreamedResponse> send(base.BaseRequest request) async {
    final jeton = SessionJeton.jeton;
    if (jeton != null && !request.headers.containsKey('Authorization')) {
      request.headers['Authorization'] = 'Bearer $jeton';
    }
    final reponse = await _interne.send(request);
    if (reponse.statusCode != 401 || request.url.path.endsWith('/user/login')) return reponse;

    // 401 : on lit le corps pour savoir si c'est la session (et non un PIN faux), puis on le rend intact
    final octets = await reponse.stream.toBytes();
    try {
      final corps = jsonDecode(utf8.decode(octets));
      if (corps is Map && _refus.contains(corps['code'])) {
        unawaited(SessionJeton.sessionRefusee('${corps['message'] ?? 'Session expirée : reconnectez-vous.'}'));
      }
    } catch (_) {}
    return base.StreamedResponse(Stream.value(octets), reponse.statusCode,
        contentLength: octets.length, request: reponse.request, headers: reponse.headers,
        isRedirect: reponse.isRedirect, persistentConnection: reponse.persistentConnection,
        reasonPhrase: reponse.reasonPhrase);
  }

  @override
  void close() => _interne.close();
}

Future<base.Response> get(Uri url, {Map<String, String>? headers}) => client.get(url, headers: headers);

Future<base.Response> post(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.post(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> put(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.put(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> patch(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.patch(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> delete(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.delete(url, headers: headers, body: body, encoding: encoding);
