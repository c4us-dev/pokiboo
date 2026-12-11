import 'package:flutter/services.dart';
import '../utils/format.dart';
import 'package:flutter/material.dart';
import 'package:pokiboo/theme/app_theme.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:intl/intl.dart';
import '../services/user_service.dart';
import 'register_screen.dart';

class UserListScreen extends StatefulWidget {
  const UserListScreen({super.key});

  @override
  State<UserListScreen> createState() => _UserListScreenState();
}

class _UserListScreenState extends State<UserListScreen> {
  final UserService _userService = UserService();
  List<dynamic> users = [];
  bool isLoading = true;

  @override
  void initState() {
    super.initState();
    _fetchUsers();
  }

  int get activeCount => users.where((u) {
    final dynamic activeField = u['active'] ?? u['isActive'];
    return activeField == true || activeField == 1 || activeField.toString().toLowerCase() == 'true';
  }).length;

  Future<void> _fetchUsers() async {
    if (!mounted) return;
    setState(() => isLoading = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      final String? structureId = prefs.getString('selected_structure_id') ?? prefs.getString('codeStructure');

      if (structureId != null && structureId.isNotEmpty) {
        final fetchedUsers = await _userService.getAllUsersByStructure(structureId);
        if (mounted) {
          setState(() {
            users = fetchedUsers ?? [];
            isLoading = false;
          });
        }
      } else {
        if (mounted) setState(() => isLoading = false);
      }
    } catch (e) {
      debugPrint("❌ Erreur : $e");
      if (mounted) setState(() => isLoading = false);
    }
  }

  // Méthode utilitaire pour formater la date venant de l'API
  String _formatSyncDate(dynamic syncDate) {
    if (syncDate == null) return "Jamais";
    try {
      DateTime dateTime = DateTime.parse(syncDate.toString());
      return DateFormat('dd/MM à HH:mm').format(dateTime);
    } catch (e) {
      return "Date invalide";
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.background,
      appBar: AppBar(
        title: const Text("Gestion des Agents", style: TextStyle(color: Colors.black87, fontWeight: FontWeight.bold)),
        backgroundColor: Colors.white,
        elevation: 0.5,
        centerTitle: true,
        actions: [IconButton(icon: const Icon(Icons.refresh, color: AppColors.primary), onPressed: _fetchUsers)],
      ),
      body: isLoading
          ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
          : Column(
        children: [
          _buildModernHeader(),
          Expanded(
            child: users.isEmpty
                ? _buildEmptyState()
                : RefreshIndicator(
              onRefresh: _fetchUsers,
              color: AppColors.primary,
              child: ListView.separated(
                padding: const EdgeInsets.all(16),
                separatorBuilder: (_, __) => const SizedBox(height: 12),
                itemCount: users.length,
                itemBuilder: (context, index) => _buildAgentCard(users[index]),
              ),
            ),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const RegisterScreen(isFromLogin: false))).then((_) => _fetchUsers()),
        backgroundColor: AppColors.primary,
        icon: const Icon(Icons.add, color: Colors.white),
        label: const Text("Ajouter un agent", style: TextStyle(fontWeight: FontWeight.bold, color: Colors.white)),
      ),
    );
  }

  Widget _buildModernHeader() {
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 16, 16, 0),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), boxShadow: [BoxShadow(color: AppColors.ink.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 4))]),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceAround,
        children: [
          _statTile("Total", "${users.length}", Icons.people_outline, AppColors.muted),
          Container(width: 1, height: 40, color: AppColors.border),
          _statTile("Actifs", "$activeCount", Icons.check_circle_outline, AppColors.success),
        ],
      ),
    );
  }

  Widget _statTile(String label, String value, IconData icon, Color color) {
    return Column(children: [Icon(icon, color: color, size: 24), const SizedBox(height: 8), Text(value, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.bold)), Text(label, style: const TextStyle(fontSize: 12, color: AppColors.muted))]);
  }

  Widget _buildAgentCard(dynamic user) {
    final dynamic activeField = user['active'] ?? user['isActive'];
    final bool isActive = activeField == true || activeField == 1 || activeField.toString().toLowerCase() == 'true';
    final String displayName = user['userName'] ?? user['name'] ?? "Agent sans nom";
    final String displayProfile = user['userProfile'] ?? user['profile'] ?? "Vente";

    // Récupération de la date depuis l'objet user (backend)
    final String lastSync = _formatSyncDate(user['lastSyncDate']);

    return Container(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: AppColors.muted.withOpacity(0.1))),
      child: ListTile(
        contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        leading: CircleAvatar(backgroundColor: isActive ? AppColors.primarySoft : AppColors.background, child: Text(displayName[0].toUpperCase(), style: TextStyle(color: isActive ? AppColors.primary : AppColors.muted, fontWeight: FontWeight.bold))),
        title: Text(displayName, style: const TextStyle(fontWeight: FontWeight.bold)),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(displayProfile, style: TextStyle(color: AppColors.muted, fontSize: 13)),
            if (user['salaireBase'] is num && (user['salaireBase'] as num) > 0)
              Text("Salaire de base : ${fcfa(user['salaireBase'])}", style: const TextStyle(color: AppColors.muted, fontSize: 12)),
            Text("Synchro : $lastSync", style: const TextStyle(fontSize: 10, color: AppColors.muted, fontStyle: FontStyle.italic)),
          ],
        ),
        trailing: PopupMenuButton<String>(
          icon: const Icon(Icons.more_vert),
          onSelected: (value) async {
            if (value == 'edit') {
              await _modifier(user);
            } else if (value == 'toggle') {
              await _userService.toggleUserStatus(user['id'], !isActive);
              _fetchUsers();
            }
          },
          itemBuilder: (context) => [
            const PopupMenuItem(
              value: 'edit',
              child: Row(
                children: [
                  Icon(Icons.edit, color: AppColors.info, size: 20),
                  SizedBox(width: 8),
                  Text("Modifier"),
                ],
              ),
            ),
            PopupMenuItem(
              value: 'toggle',
              child: Row(
                children: [
                  Icon(
                      isActive ? Icons.block : Icons.check_circle_outline,
                      color: isActive ? AppColors.danger : AppColors.success,
                      size: 20
                  ),
                  const SizedBox(width: 8),
                  Text(
                    isActive ? "Désactiver l'agent" : "Activer l'agent",
                    style: TextStyle(color: isActive ? AppColors.danger : AppColors.success),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Nom, téléphone et salaire de base de l'employé.
  Future<void> _modifier(dynamic user) async {
    final nom = TextEditingController(text: '${user['userName'] ?? ''}');
    final tel = TextEditingController(text: '${user['userPhone'] ?? ''}');
    final s = user['salaireBase'];
    final salaire = TextEditingController(text: s is num && s > 0 ? '${s.round()}' : '');
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text("Modifier l'employé"),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: nom, decoration: const InputDecoration(labelText: 'Nom complet')),
            const SizedBox(height: 12),
            TextField(controller: tel, keyboardType: TextInputType.phone, decoration: const InputDecoration(labelText: 'Téléphone')),
            const SizedBox(height: 12),
            TextField(
              controller: salaire,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: const InputDecoration(
                labelText: 'Salaire de base (FCFA par mois)',
                helperText: "La ristourne de ses ventes s'y ajoute en fin de mois.",
                helperMaxLines: 2,
              ),
            ),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Annuler')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Enregistrer')),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    try {
      await _userService.modifierEmploye('${user['id']}', nom.text.trim(), tel.text.trim(), double.tryParse(salaire.text));
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Employé modifié ✅'), backgroundColor: AppColors.success));
      _fetchUsers();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString().replaceFirst('Exception: ', '')), backgroundColor: AppColors.danger));
    }
  }

  Widget _buildEmptyState() => Center(child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(Icons.person_search, size: 80, color: AppColors.border), const Text("Aucun agent trouvé", style: TextStyle(color: AppColors.muted))]));
}