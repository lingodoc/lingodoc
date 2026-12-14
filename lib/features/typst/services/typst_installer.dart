import 'dart:developer' as developer;
import 'dart:ffi' show Abi;
import 'dart:io';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:http/http.dart' as http;
import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as path;
import 'package:path_provider/path_provider.dart';
import 'package:crypto/crypto.dart';
import 'typst_path_resolver.dart';

/// Result of checksum verification
enum ChecksumResult {
  /// Checksum matched expected value
  valid,

  /// Checksum did not match expected value
  invalid,

  /// No checksum configured for this platform
  notConfigured,
}

/// Service for installing and managing Typst binaries
class TypstInstaller {
  final TypstPathResolver _pathResolver;

  /// If true, allows installation when checksum is not configured.
  /// Set to false in production for maximum security.
  final bool allowUnverifiedInstall;

  TypstInstaller(this._pathResolver, {this.allowUnverifiedInstall = false});

  /// Typst release the installer downloads.
  static const String typstVersion = '0.15.1';
  static const String _githubReleaseBase =
      'https://github.com/typst/typst/releases/download';

  /// SHA256 checksums of the Typst [typstVersion] release archives, keyed by
  /// the platform triple in the archive name.
  ///
  /// Computed from the archives published at
  /// `$_githubReleaseBase/v$typstVersion/`. They must be replaced together
  /// with [typstVersion]; recompute each one with:
  /// ```bash
  /// curl -sL <release-url> | sha256sum
  /// ```
  @visibleForTesting
  static const Map<String, String> checksums = {
    // Linux
    'x86_64-unknown-linux-musl':
        'a6d077d0a95eed5a2eba715b2dae06be954f624ccbf85758a03f389ded33118c',
    'aarch64-unknown-linux-musl':
        '5aa8d74a3d906e60ea12a66ac2f37f8eef1b14cbad7182a745e393a10c23dcee',
    // macOS
    'x86_64-apple-darwin':
        '7f9fdd9584866245de9a79e0add8f9236fae6f40a8a45e2c4771ccc14db4e0fa',
    'aarch64-apple-darwin':
        '48f62ed034aa3a7978309579ac6ca00045e2ef0da73114e8af27cfd8e74dc05a',
    // Windows
    'x86_64-pc-windows-msvc':
        '19ce3551153c2fe7ee9fa2f95208310c8f4d3209fedb699e0333faf8913f6736',
  };

  /// Placeholder value indicating checksum needs to be verified
  static const String _checksumPlaceholder =
      'VERIFY_CHECKSUM_FROM_OFFICIAL_RELEASE';

  /// Check if Typst is installed and accessible
  Future<bool> isInstalled() async {
    final executable = await _pathResolver.findExecutable();
    if (executable == null) {
      return false;
    }

    try {
      final result = await Process.run(executable, ['--version']).timeout(
        const Duration(seconds: 5),
        onTimeout: () => ProcessResult(0, 1, '', 'timeout'),
      );
      return result.exitCode == 0;
    } catch (e) {
      return false;
    }
  }

  /// Get the version of the installed Typst binary
  Future<String?> getInstalledVersion() async {
    final executable = await _pathResolver.findExecutable();
    if (executable == null) {
      return null;
    }

    try {
      final result = await Process.run(executable, ['--version']).timeout(
        const Duration(seconds: 5),
        onTimeout: () => ProcessResult(0, 1, '', 'timeout'),
      );
      if (result.exitCode == 0) {
        // Output looks like "typst 0.15.1 (9dfd3a08)".
        final parts = result.stdout.toString().trim().split(' ');
        final version = parts.length > 1 ? parts[1] : parts.last;
        return version;
      }
      return null;
    } catch (e) {
      return null;
    }
  }

  /// Verify the SHA256 checksum of downloaded bytes.
  ///
  /// Returns [ChecksumResult] indicating the verification status.
  ///
  /// Security Note: This method now distinguishes between:
  /// - valid: checksum matched
  /// - invalid: checksum did NOT match (security risk!)
  /// - notConfigured: no checksum available for this platform
  @visibleForTesting
  ChecksumResult verifyChecksum(List<int> bytes, String platform) {
    final expectedHash = checksums[platform];

    // Check if checksum is not configured for this platform
    if (expectedHash == null || expectedHash == _checksumPlaceholder) {
      developer.log(
        'WARNING: No checksum configured for platform: $platform',
        name: 'TypstInstaller',
      );
      return ChecksumResult.notConfigured;
    }

    // Calculate SHA256 of the downloaded bytes
    final actualHash = sha256.convert(bytes).toString().toLowerCase();
    final expected = expectedHash.toLowerCase();

    // Compare checksums
    if (actualHash == expected) {
      developer.log(
        'Checksum verified successfully for $platform',
        name: 'TypstInstaller',
      );
      return ChecksumResult.valid;
    }

    // Checksum mismatch - log details for debugging
    developer.log(
      'SECURITY WARNING: Checksum mismatch for $platform!\n'
      'Expected: $expected\n'
      'Actual:   $actualHash',
      name: 'TypstInstaller',
    );
    return ChecksumResult.invalid;
  }

  /// Download and install Typst binary to application directory
  ///
  /// Throws [Exception] if:
  /// - Checksum verification fails (security risk)
  /// - Checksum is not configured and [allowUnverifiedInstall] is false
  /// - Download or extraction fails
  Future<void> install({
    required void Function(double progress) onProgress,
    required void Function(String message) onMessage,
  }) async {
    try {
      onMessage('Detecting platform...');
      final platform = _detectPlatform();

      onMessage('Downloading Typst $typstVersion for $platform...');
      final downloadUrl = _getDownloadUrl(platform);
      final archiveBytes = await _downloadWithProgress(downloadUrl, onProgress);

      // Verify checksum before extraction
      onMessage('Verifying download integrity...');
      final checksumResult = verifyChecksum(archiveBytes, platform);

      switch (checksumResult) {
        case ChecksumResult.invalid:
          // Checksum mismatch - NEVER allow installation
          throw Exception(
            'Security Error: Checksum verification failed!\n'
            'The downloaded file may be corrupted or tampered with.\n'
            'Please try again or download Typst manually from:\n'
            'https://github.com/typst/typst/releases',
          );

        case ChecksumResult.notConfigured:
          // No checksum available - check policy
          if (!allowUnverifiedInstall) {
            throw Exception(
              'Security Error: No verified checksum available for platform: $platform\n'
              'Cannot verify download integrity.\n'
              'Please download Typst manually from:\n'
              'https://github.com/typst/typst/releases\n\n'
              'Or enable allowUnverifiedInstall (not recommended for production).',
            );
          }
          onMessage('WARNING: Proceeding without checksum verification');
          developer.log(
            'Installing without checksum verification - security risk!',
            name: 'TypstInstaller',
          );

        case ChecksumResult.valid:
          onMessage('Checksum verified successfully');
      }

      onMessage('Extracting archive...');
      final installDir = await _getInstallDirectory();
      await _extractArchive(archiveBytes, installDir, platform, onMessage);

      onMessage('Verifying installation...');

      // Clear the cache to force re-detection of the newly installed binary
      _pathResolver.clearCache();

      final typstPath = await _pathResolver.findExecutable();
      if (typstPath == null) {
        throw Exception(
          'Typst binary not found after extraction. Install directory: ${installDir.path}',
        );
      }

      final isNowInstalled = await isInstalled();
      if (!isNowInstalled) {
        throw Exception(
          'Typst binary exists at $typstPath but failed to execute. Try running: chmod +x $typstPath',
        );
      }

      final version = await getInstalledVersion();
      onMessage('Typst $version installed successfully');
    } catch (e) {
      throw Exception('Failed to install Typst: $e');
    }
  }

  /// Platform triple of the Typst release archive for this machine.
  String _detectPlatform() => platformFor(Abi.current());

  /// Platform triple of the Typst release archive for [abi].
  @visibleForTesting
  static String platformFor(Abi abi) {
    if (abi == Abi.linuxX64) return 'x86_64-unknown-linux-musl';
    if (abi == Abi.linuxArm64) return 'aarch64-unknown-linux-musl';
    if (abi == Abi.macosX64) return 'x86_64-apple-darwin';
    if (abi == Abi.macosArm64) return 'aarch64-apple-darwin';
    if (abi == Abi.windowsX64) return 'x86_64-pc-windows-msvc';
    throw UnsupportedError('Typst cannot be installed automatically on $abi');
  }

  String _getDownloadUrl(String platform) {
    // Example: .../download/v0.15.1/typst-x86_64-unknown-linux-musl.tar.xz
    final ext = Platform.isWindows ? 'zip' : 'tar.xz';
    return '$_githubReleaseBase/v$typstVersion/typst-$platform.$ext';
  }

  Future<List<int>> _downloadWithProgress(
    String url,
    void Function(double progress) onProgress,
  ) async {
    final request = await http.Client().send(
      http.Request('GET', Uri.parse(url)),
    );

    if (request.statusCode != 200) {
      throw Exception('Failed to download: HTTP ${request.statusCode}');
    }

    final totalBytes = request.contentLength ?? 0;
    final bytes = <int>[];
    var receivedBytes = 0;

    await for (final chunk in request.stream) {
      bytes.addAll(chunk);
      receivedBytes += chunk.length;

      if (totalBytes > 0) {
        onProgress(receivedBytes / totalBytes);
      }
    }

    return bytes;
  }

  Future<Directory> _getInstallDirectory() async {
    if (Platform.isLinux || Platform.isMacOS) {
      // Install to ~/.local/bin on Unix-like systems
      final homeDir = Platform.environment['HOME'];
      if (homeDir == null) {
        throw Exception('HOME environment variable not set');
      }
      final binDir = Directory(path.join(homeDir, '.local', 'bin'));
      await binDir.create(recursive: true);
      return binDir;
    } else if (Platform.isWindows) {
      // Install to application support directory on Windows
      final appSupportDir = await getApplicationSupportDirectory();
      final binDir = Directory(path.join(appSupportDir.path, 'bin'));
      await binDir.create(recursive: true);
      return binDir;
    } else {
      throw UnsupportedError('Platform not supported');
    }
  }

  Future<void> _extractArchive(
    List<int> archiveBytes,
    Directory installDir,
    String platform,
    void Function(String message) onMessage,
  ) async {
    if (Platform.isWindows) {
      // Extract ZIP archive
      final archive = ZipDecoder().decodeBytes(archiveBytes);
      bool foundBinary = false;
      for (final file in archive) {
        // The archive contains typst-{platform}/typst.exe
        // We only want to extract the typst.exe binary to installDir
        if (file.isFile && file.name.endsWith('typst.exe')) {
          final targetPath = path.join(installDir.path, 'typst.exe');
          final outFile = File(targetPath);
          await outFile.writeAsBytes(file.content as List<int>);
          onMessage('Extracted typst.exe to $targetPath');
          foundBinary = true;
          break;
        }
      }
      if (!foundBinary) {
        throw Exception('Typst binary not found in archive');
      }
    } else {
      // Extract tar.xz archive
      // First decompress XZ
      onMessage('Decompressing XZ archive...');
      final tarBytes = XZDecoder().decodeBytes(archiveBytes);
      // Then extract TAR
      onMessage('Extracting TAR archive...');
      final archive = TarDecoder().decodeBytes(tarBytes);

      bool foundBinary = false;
      for (final file in archive) {
        // The archive contains typst-{platform}/typst
        // We only want to extract the typst binary to installDir
        if (file.isFile &&
            file.name.endsWith('typst') &&
            !file.name.contains('.')) {
          final targetPath = path.join(installDir.path, 'typst');
          final outFile = File(targetPath);
          await outFile.writeAsBytes(file.content as List<int>);
          onMessage('Extracted typst to $targetPath');

          // Make executable on Unix-like systems
          onMessage('Making binary executable...');
          final chmodResult = await Process.run('chmod', ['+x', targetPath])
              .timeout(
                const Duration(seconds: 5),
                onTimeout: () => ProcessResult(0, 1, '', 'timeout'),
              );
          if (chmodResult.exitCode != 0) {
            onMessage('Warning: chmod failed - ${chmodResult.stderr}');
          }
          foundBinary = true;
          break;
        }
      }
      if (!foundBinary) {
        throw Exception('Typst binary not found in archive');
      }
    }
  }

  /// Uninstall Typst binary
  Future<void> uninstall() async {
    final installDir = await _getInstallDirectory();
    final binaryName = Platform.isWindows ? 'typst.exe' : 'typst';
    final binaryPath = path.join(installDir.path, binaryName);

    final binaryFile = File(binaryPath);
    if (await binaryFile.exists()) {
      await binaryFile.delete();
    }

    // Clear the cache after uninstallation
    _pathResolver.clearCache();
  }
}
