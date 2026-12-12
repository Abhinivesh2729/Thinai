/// What a skill's result does in the world: files to share, the calendar,
/// the contacts app. Kept behind one class so pages can be tested with a
/// fake.
library;

import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';

import 'skills/contact_skill.dart';

class ThiranActions {
  const ThiranActions();

  static const _native = MethodChannel('thinai/native');

  /// Opens the calendar's new-event screen, filled in. False when the phone
  /// has no calendar app.
  Future<bool> addToCalendar(String title, DateTime at) async {
    final ok = await _native.invokeMethod<bool>('insertCalendarEvent', {
      'title': title,
      'begin': at.millisecondsSinceEpoch,
      'end': at.add(const Duration(minutes: 30)).millisecondsSinceEpoch,
    });
    return ok ?? false;
  }

  /// Opens the contacts app's new-contact screen, filled in.
  Future<bool> saveContact(Contact c) async {
    final ok = await _native.invokeMethod<bool>('insertContact', {
      'name': c.name,
      'company': c.company,
      'title': c.title,
      'city': c.city,
      'phones': c.phones,
      'emails': c.emails,
      'website': c.website,
    });
    return ok ?? false;
  }

  /// Writes [content] to a file named [name] and opens the share sheet.
  Future<void> shareText(String name, String content, String mime) async {
    final file = await _tempFile(name);
    await file.writeAsString(content);
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: mime)]),
    );
  }

  /// Captures the widget behind [boundary] as a one-page A4 PDF and shares
  /// it. The page is a picture of what Flutter drew, which is what keeps
  /// Tamil right: Flutter shapes Tamil script, the PDF library does not.
  Future<void> sharePdf(String name, RenderRepaintBoundary boundary) async {
    final png = await capturePng(boundary);
    final doc = pw.Document();
    final image = pw.MemoryImage(png);
    doc.addPage(
      pw.Page(
        pageFormat: PdfPageFormat.a4,
        margin: const pw.EdgeInsets.all(24),
        build: (_) => pw.Center(child: pw.Image(image, fit: pw.BoxFit.contain)),
      ),
    );
    final file = await _tempFile(name);
    await file.writeAsBytes(await doc.save());
    await SharePlus.instance.share(
      ShareParams(files: [XFile(file.path, mimeType: 'application/pdf')]),
    );
  }

  static Future<Uint8List> capturePng(RenderRepaintBoundary boundary) async {
    final image = await boundary.toImage(pixelRatio: 3);
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    return data!.buffer.asUint8List();
  }

  Future<File> _tempFile(String name) async {
    final dir = await getTemporaryDirectory();
    final out = Directory('${dir.path}/thiran');
    await out.create(recursive: true);
    return File('${out.path}/$name');
  }
}
