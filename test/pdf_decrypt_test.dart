import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:pdf_manipulator/pdf_manipulator.dart';
import 'package:campus_vault/features/pdf_tools/pdf_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUpAll(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (MethodCall methodCall) async {
        if (methodCall.method == 'getTemporaryDirectory') {
          return Directory.systemTemp.path;
        }
        return null;
      },
    );
  });

  test('PdfService encrypt and decrypt preserves text content on multi-page PDF', () async {
    final tmp = await Directory.systemTemp.createTemp('pdf_test_');
    final srcFile = File('${tmp.path}/multipage_source.pdf');

    // Create a 3-page PDF with diverse content
    final doc = pw.Document();
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Document Title: Important Financial Report',
                  style: pw.TextStyle(fontSize: 20, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 10),
              pw.Text('Page 1: Account details for user 987654321.'),
              pw.Text('Balance: \$12,500.00 USD.'),
            ],
          );
        },
      ),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Page 2: Attendance and Performance Records',
                  style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 10),
              pw.Text('Attendance Score: 95.5% (Present: 45 days, Absent: 2 days).'),
              pw.Text('Remarks: Excellent consistency throughout semester.'),
            ],
          );
        },
      ),
    );
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        build: (pw.Context context) {
          return pw.Column(
            crossAxisAlignment: pw.CrossAxisAlignment.start,
            children: [
              pw.Text('Page 3: Terms and Verification',
                  style: pw.TextStyle(fontSize: 18, fontWeight: pw.FontWeight.bold)),
              pw.SizedBox(height: 10),
              pw.Text('Verified on: 2026-08-16. Confidential document.'),
            ],
          );
        },
      ),
    );
    await srcFile.writeAsBytes(await doc.save());

    final initialText = await PdfService.instance.extractText(srcFile);
    expect(initialText.contains('Important Financial Report'), isTrue);
    expect(initialText.contains('Attendance Score: 95.5%'), isTrue);
    expect(initialText.contains('Confidential document'), isTrue);

    // 1. Encrypt the PDF
    final encryptedFile = await PdfService.instance.encrypt(srcFile, 'securePassword123');
    expect(await encryptedFile.exists(), isTrue);

    // Verify it requires password
    final textFromEncrypted = await PdfService.instance.extractText(
      encryptedFile,
      password: 'securePassword123',
    );
    expect(textFromEncrypted.contains('Important Financial Report'), isTrue);
    expect(textFromEncrypted.contains('Attendance Score: 95.5%'), isTrue);

    // 2. Decrypt the PDF (Unlock password)
    final decryptedFile = await PdfService.instance.decrypt(encryptedFile, 'securePassword123');
    expect(await decryptedFile.exists(), isTrue);

    // Verify page count is preserved
    final pages = await PdfService.instance.pageCount(decryptedFile);
    expect(pages, equals(3));

    // Verify ALL text across ALL pages is preserved
    final textFromDecrypted = await PdfService.instance.extractText(decryptedFile);
    expect(textFromDecrypted.contains('Important Financial Report'), isTrue);
    expect(textFromDecrypted.contains('Balance: \$12,500.00 USD'), isTrue);
    expect(textFromDecrypted.contains('Attendance Score: 95.5%'), isTrue);
    expect(textFromDecrypted.contains('Confidential document'), isTrue);

    // 3. Verify wrong password throws PdfWrongPassword
    expect(
      () => PdfService.instance.decrypt(encryptedFile, 'incorrectPass'),
      throwsA(isA<PdfWrongPassword>()),
    );

    await tmp.delete(recursive: true);
  });
}
