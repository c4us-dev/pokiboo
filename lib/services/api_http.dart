/// Client HTTP partagé par toute l'application.
///
/// `http.get(...)` (fonction globale du paquet http) ouvre une nouvelle connexion TLS à chaque
/// appel : sur réseau mobile cela ajoute souvent 0,5 à 2 s par requête. Ce client garde les
/// connexions ouvertes (keep-alive) et les réutilise. S'importe à la place du paquet :
///   import 'package:pokiboo/services/api_http.dart' as http;
library;

import 'dart:convert';

import 'package:http/http.dart' as base;

export 'package:http/http.dart'
    show Response, StreamedResponse, BaseRequest, Request, MultipartRequest, MultipartFile, ByteStream, ClientException;

final base.Client client = base.Client();

Future<base.Response> get(Uri url, {Map<String, String>? headers}) => client.get(url, headers: headers);

Future<base.Response> post(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.post(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> put(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.put(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> patch(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.patch(url, headers: headers, body: body, encoding: encoding);

Future<base.Response> delete(Uri url, {Map<String, String>? headers, Object? body, Encoding? encoding}) =>
    client.delete(url, headers: headers, body: body, encoding: encoding);
