import 'package:intl/intl.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pokiboo/utils/format.dart';
import 'package:printing/printing.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'database/database_helper.dart';

/// Reçu d'une vente, au format ticket 80 mm.
/// Même contenu que le reçu du web (src/ui/Recu.jsx) : en-tête du business, n°, date,
/// vendeur, client, articles, total, paiement et QR code du numéro de vente.
class ReceiptService {
  static double _nombre(dynamic v) => v is num ? v.toDouble() : double.tryParse('${v ?? 0}') ?? 0.0;

  /// [order] : vente telle que lue par DatabaseHelper.getLocalCommands.
  /// [reglement] / [modeReglement] : renseignés quand on imprime juste après le règlement d'un crédit.
  Future<void> imprimer(Map<String, dynamic> order, {double? reglement, String? modeReglement}) async {
    final prefs = await SharedPreferences.getInstance();
    final structureId = prefs.getString('selected_structure_id') ?? '';
    String nom = prefs.getString('selected_structure_name') ?? 'Pokiboo';
    String ville = '';
    String tel = '';
    try {
      final db = await DatabaseHelper().database;
      final rows = await db.query('structures',
          columns: ['nomStructure', 'villeStructure', 'phone1Structure'], where: 'id = ?', whereArgs: [structureId], limit: 1);
      if (rows.isNotEmpty) {
        nom = (rows.first['nomStructure'] ?? nom).toString();
        ville = (rows.first['villeStructure'] ?? '').toString();
        tel = (rows.first['phone1Structure'] ?? '').toString();
      }
    } catch (_) {}

    final id = (order['id'] ?? '').toString();
    final statut = (order['status'] ?? '').toString().toUpperCase();
    final paye = _nombre(order['totalAmount']);
    final credit = _nombre(order['totalCredit']);
    final total = paye + credit;
    final vendeur = (order['userName'] ?? '').toString().trim();
    final client = [order['customerName'], order['customerNum']]
        .map((e) => (e ?? '').toString().trim())
        .where((e) => e.isNotEmpty && e.toLowerCase() != 'inconnu')
        .join(' · ');
    DateTime date;
    try {
      date = DateTime.parse(order['orderDate'].toString()).toLocal();
    } catch (_) {
      date = DateTime.now();
    }
    final List items = (order['items'] as List?) ?? [];

    pw.Widget texte(String t, {bool gras = false, double taille = 9}) =>
        pw.Text(t, style: pw.TextStyle(fontSize: taille, fontWeight: gras ? pw.FontWeight.bold : pw.FontWeight.normal));

    pw.Widget ligne(String gauche, String droite, {bool gras = false, double taille = 9}) =>
        pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
          texte(gauche, gras: gras, taille: taille),
          texte(droite, gras: gras, taille: taille),
        ]);

    final separateur = pw.Padding(
      padding: const pw.EdgeInsets.symmetric(vertical: 6),
      child: pw.Divider(thickness: 0.5, color: PdfColors.grey600),
    );

    final points = _nombre(order['pointsAttribues']);
    final paiement = statut == 'PENDING' ? 'À crédit' : (order['paymentMethod'] ?? '').toString();

    final pdf = pw.Document();
    pdf.addPage(pw.Page(
      pageFormat: PdfPageFormat.roll80,
      margin: const pw.EdgeInsets.all(12),
      build: (context) => pw.Column(
        crossAxisAlignment: pw.CrossAxisAlignment.start,
        children: [
          pw.Center(
            child: pw.Column(children: [
              texte(nom, gras: true, taille: 12),
              if (ville.isNotEmpty) texte(ville),
              if (tel.isNotEmpty) texte('Tél. $tel'),
              pw.SizedBox(height: 3),
              texte('REÇU DE VENTE', gras: true),
            ]),
          ),
          separateur,
          texte('N° $id'),
          texte(DateFormat('dd/MM/yyyy HH:mm').format(date)),
          if (vendeur.isNotEmpty) texte('Vendeur : $vendeur'),
          if (client.isNotEmpty) texte('Client : $client'),
          separateur,
          ...items.map((item) {
            final q = _nombre(item['quantity']);
            final pu = _nombre(item['unitPrice']);
            final qte = q == q.roundToDouble() ? q.toInt().toString() : q.toString();
            return pw.Padding(
              padding: const pw.EdgeInsets.only(bottom: 3),
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                texte((item['productName'] ?? 'Produit').toString()),
                ligne('$qte × ${fcfa(pu)}', fcfa(q * pu)),
              ]),
            );
          }),
          separateur,
          ligne('TOTAL', fcfa(total), gras: true, taille: 11),
          if (credit > 0 && reglement == null) ...[
            ligne('Payé', fcfa(paye)),
            ligne('Reste dû', fcfa(credit), gras: true),
          ],
          if (reglement != null) ...[
            ligne('Déjà payé', fcfa(paye)),
            ligne('Règlement${modeReglement != null ? ' ($modeReglement)' : ''}', fcfa(reglement)),
            ligne('Reste dû', fcfa((credit - reglement).clamp(0, double.infinity)), gras: true),
          ],
          pw.SizedBox(height: 3),
          if (reglement == null) texte('Paiement : $paiement'),
          if (points > 0 && statut != 'CANCELLED')
            texte('Points fidélité gagnés : ${points == points.roundToDouble() ? points.toInt() : points}'),
          if (statut == 'CANCELLED') texte('VENTE ANNULÉE', gras: true),
          pw.SizedBox(height: 8),
          pw.Center(
            child: pw.BarcodeWidget(barcode: pw.Barcode.qrCode(), data: id, width: 70, height: 70),
          ),
          separateur,
          pw.Center(child: texte('Merci de votre visite !')),
          pw.Center(child: texte('Pokiboo · Une solution C4US', taille: 7)),
        ],
      ),
    ));

    await Printing.layoutPdf(name: 'Reçu $id', onLayout: (PdfPageFormat format) async => pdf.save());
  }
}
