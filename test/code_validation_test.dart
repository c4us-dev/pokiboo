import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:pokiboo/services/code_validation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Vérification hors connexion du code QR d'un caissier, avec une empreinte produite par le serveur
/// (BCryptPasswordEncoder de Spring).
void main() {
  const boutique = 'B1';
  const code = 'PKB1:caissier-1:secret-de-test-pokiboo';
  final caissierId = code.split(':')[1];
  const empreinteServeur = r'$2a$10$Q.RHSvDCJMRHWwaRQMOpO.yUeZE9gTg5MPYk4JNDPAEw2H6PtilF.';

  setUp(() {
    SharedPreferences.setMockInitialValues({
      'validateurs_$boutique': jsonEncode([
        {'userId': caissierId, 'userName': 'Binta Caisse', 'empreinte': empreinteServeur},
      ]),
    });
  });

  test('le code du caissier est reconnu sans connexion', () async {
    final v = await CodeValidation.verifier(code, boutique);
    expect(v?.nom, 'Binta Caisse');
    expect(v?.userId, caissierId);
  });

  test('un code changé, inconnu ou mal formé est refusé', () async {
    expect(await CodeValidation.verifier('PKB1:$caissierId:autre-secret', boutique), isNull);
    expect(await CodeValidation.verifier('PKB1:inconnu:${code.split(':')[2]}', boutique), isNull);
    expect(await CodeValidation.verifier('6111234567890', boutique), isNull);
    expect(await CodeValidation.verifier(code, 'autre-boutique'), isNull);
  });
}
