import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

/// Copies a picked logo image into the app-support directory so the database
/// only stores a safe local file path (never a large image BLOB).
final class LogoStorageService {
  const LogoStorageService();

  static const int maxLogoBytes = 5 * 1024 * 1024; // 5 MB safety limit
  static const Set<String> allowedExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.webp',
  };

  Future<String> saveBusinessLogo({
    required String businessId,
    required String sourcePath,
  }) async {
    final source = File(sourcePath);
    if (!await source.exists()) {
      throw ArgumentError('Selected logo file does not exist.');
    }

    final ext = p.extension(sourcePath).toLowerCase();
    if (!allowedExtensions.contains(ext)) {
      throw ArgumentError(
        'Unsupported logo format ($ext). Use PNG, JPG, or WEBP.',
      );
    }

    final size = await source.length();
    if (size > maxLogoBytes) {
      throw ArgumentError('Logo file must be 5 MB or smaller.');
    }

    final supportDir = await getApplicationSupportDirectory();
    final logosDir = Directory(p.join(supportDir.path, 'logos'));
    if (!logosDir.existsSync()) {
      await logosDir.create(recursive: true);
    }

    final targetPath = p.join(
      logosDir.path,
      '${businessId}_${DateTime.now().millisecondsSinceEpoch}$ext',
    );
    await source.copy(targetPath);
    return targetPath;
  }
}
