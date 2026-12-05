/// Adresse de l'API. Production par défaut ; pour tester avec un serveur local :
///   flutter run --dart-define=API_URL=http://10.0.2.2:8080
const String baseUrl = String.fromEnvironment('API_URL', defaultValue: 'https://api.c4uslabs.io');
