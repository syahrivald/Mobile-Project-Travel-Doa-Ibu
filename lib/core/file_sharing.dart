import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

/// Menyimpan berkas ke HP dan membuka menu "Bagikan" bawaan sistem.
class FileSharing {
  FileSharing._();

  /// Pengguna memilih lokasi simpan; mengembalikan null bila dibatalkan.
  /// Dapat diganti pada test.
  static Future<String?> Function(String name, Uint8List bytes) save = _save;

  /// Dapat diganti pada test.
  static Future<void> Function({required String text, String? imageName, Uint8List? image}) share = _share;

  static void reset() {
    save = _save;
    share = _share;
  }

  static Future<String?> _save(String name, Uint8List bytes) =>
      FilePicker.platform.saveFile(dialogTitle: 'Simpan berkas', fileName: name, bytes: bytes);

  static Future<void> _share({required String text, String? imageName, Uint8List? image}) async {
    if (image == null) {
      await SharePlus.instance.share(ShareParams(text: text));
      return;
    }
    final directory = await getTemporaryDirectory();
    final file = File('${directory.path}/${imageName ?? 'berkas.png'}');
    await file.writeAsBytes(image, flush: true);
    await SharePlus.instance.share(
      ShareParams(text: text, files: [XFile(file.path, mimeType: 'image/png')]),
    );
  }
}
