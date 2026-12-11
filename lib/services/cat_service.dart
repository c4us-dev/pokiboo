import 'database/database_helper.dart';
import 'dart:convert';
import 'dart:io';
import 'package:pokiboo/utils/constants.dart';
import 'package:flutter/foundation.dart';
import 'package:pokiboo/services/api_http.dart' as http;

class CatService {

  // 🔹 1. Vérifier si le nom existe déjà (Validation en temps réel)
  Future<bool> checkCategoryNameExists(String name, String codeStructure) async {
    try {
      final url = Uri.parse('$baseUrl/category/exists').replace(
        queryParameters: {
          'name': name.trim(),
          'codeStructure': codeStructure,
        },
      );

      final response = await http.get(
        url,
        headers: {'Content-Type': 'application/json'},
      );

      if (response.statusCode == 200) {
        return jsonDecode(response.body) as bool;
      } else {
        debugPrint("Erreur validation existence: ${response.statusCode}");
        return false;
      }
    } catch (e) {
      debugPrint("Erreur lors de la vérification de la catégorie: $e");
      return false;
    }
  }

  // 🔹 2. Récupérer toutes les catégories d'une structure
  Future<List<dynamic>> getCategoriesByStructure(String structureId) async {
    final url = Uri.parse('$baseUrl/category/structure/$structureId');
    final response = await http.get(url);

    if (response.statusCode == 200) {
      final body = jsonDecode(response.body);
      if (body is List) return body;
      if (body is Map) return [body];
      return [];
    } else {
      throw Exception('Erreur serveur: ${response.statusCode} ${response.reasonPhrase}');
    }
  }

  // 🔹 3. Créer une catégorie (avec upload photo optionnel)
  Future<Map<String, dynamic>> createCategory({
    required String name,
    required String description,
    required String structureId,
    File? imageFile,
  }) async {
    final url = Uri.parse('$baseUrl/category');
    final body = jsonEncode({
      "nameCat": name,
      "description": description,
      "codeStructure": structureId,
      "isActive": true,
      "deleted": false,
    });

    final response = await http.post(
      url,
      headers: {'Content-Type': 'application/json'},
      body: body,
    );

    if (response.statusCode == 201 || response.statusCode == 200) {
      final Map<String, dynamic> result = jsonDecode(response.body);

      // Si une photo est fournie, on la téléverse immédiatement après la création
      if (imageFile != null && await imageFile.exists()) {
        final String categoryId = result['id'].toString();
        await uploadPhoto(categoryId, imageFile);
      }

      return result;
    } else {
      final errorMsg = response.body.isNotEmpty ? response.body : 'Erreur ${response.statusCode}';
      throw Exception(errorMsg);
    }
  }

  // 🔹 4. Mettre à jour une catégorie (met à jour les infos puis la photo si sélectionnée)
  Future<Map<String, dynamic>> updateCategory({
    required String categoryId,
    required String name,
    required String description,
    required String structureId,
    File? imageFile, // 👈 Ajout du paramètre optionnel imageFile
  }) async {
    final url = Uri.parse('$baseUrl/category/$categoryId');
    final body = jsonEncode({
      "nameCat": name,
      "description": description,
      "codeStructure": structureId,
    });

    final response = await http.put(
      url,
      headers: {'Content-Type': 'application/json'},
      body: body,
    );

    if (response.statusCode == 200) {
      final Map<String, dynamic> result = jsonDecode(response.body);

      // Si une nouvelle image est sélectionnée, on effectue l'upload multipart
      if (imageFile != null && await imageFile.exists()) {
        await uploadPhoto(categoryId, imageFile);
      }

      return result;
    } else {
      throw Exception('Erreur mise à jour catégorie: ${response.statusCode}');
    }
  }

  // 🔹 5. Supprimer une catégorie
  Future<void> deleteCategory(String categoryId) async {
    final url = Uri.parse('$baseUrl/category/$categoryId');
    final response = await http.delete(url);

    if (response.statusCode != 200) {
      throw Exception('Erreur suppression catégorie: ${response.statusCode}');
    }
  }

  // 🔹 6. Envoyer la photo (PUT)
  Future<String> uploadPhoto(String idCategory, File imageFile) async {
    final url = Uri.parse("$baseUrl/category/photo");

    final request = http.MultipartRequest('PUT', url)
      ..fields['id'] = idCategory
      ..files.add(await http.MultipartFile.fromPath('file', imageFile.path));

    debugPrint('📤 Upload photo => Category ID: $idCategory');

    final response = await http.client.send(request);

    if (response.statusCode == 200) {
      final respStr = await response.stream.bytesToString();
      debugPrint('✅ Photo envoyée avec succès');
      return respStr;
    } else {
      final error = await response.stream.bytesToString();
      debugPrint('❌ Erreur upload (${response.statusCode}) : $error');
      throw Exception("Erreur upload photo : $error");
    }
  }

  // 🔹 7. Mettre à jour le statut actif/inactif
  Future<Map<String, dynamic>> updateStatus({
    required String categoryId,
    required bool isActive,
  }) async {
    final url = Uri.parse('$baseUrl/category/updateStatus/$categoryId');
    final body = jsonEncode({"active": isActive});

    final response = await http.patch(
      url,
      headers: {'Content-Type': 'application/json'},
      body: body,
    );

    if (response.statusCode == 200) {
      await DatabaseHelper().setActiveLocal('categories', categoryId, isActive);
      return jsonDecode(response.body);
    } else {
      throw Exception('Erreur mise à jour statut: ${response.statusCode}');
    }
  }
}