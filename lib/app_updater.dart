import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'main.dart'; // Za TvFocusableButton

class AppReleaseInfo {
  final String versionName;
  final int buildNumber;
  final String changelog;
  final String apkUrlArm64;
  final String apkUrlArm32;
  final String fallbackApkUrl;

  const AppReleaseInfo({
    required this.versionName,
    required this.buildNumber,
    required this.changelog,
    required this.apkUrlArm64,
    required this.apkUrlArm32,
    required this.fallbackApkUrl,
  });

  factory AppReleaseInfo.fromJson(Map<String, dynamic> json) {
    return AppReleaseInfo(
      versionName: json['versionName']?.toString() ?? '1.0.0',
      buildNumber: int.tryParse(json['buildNumber']?.toString() ?? '1') ?? 1,
      changelog: json['changelog']?.toString() ?? 'Poboljšanja stabilnosti i performansi.',
      apkUrlArm64: json['apkUrlArm64']?.toString() ?? '',
      apkUrlArm32: json['apkUrlArm32']?.toString() ?? '',
      fallbackApkUrl: json['apkUrl']?.toString() ?? '',
    );
  }

  String selectApkForAbis(List<String> abis) {
    if (abis.contains('arm64-v8a') && apkUrlArm64.isNotEmpty) {
      return apkUrlArm64;
    }
    if ((abis.contains('armeabi-v7a') || abis.contains('armeabi')) &&
        apkUrlArm32.isNotEmpty) {
      return apkUrlArm32;
    }
    if (apkUrlArm64.isNotEmpty) return apkUrlArm64;
    if (apkUrlArm32.isNotEmpty) return apkUrlArm32;
    return fallbackApkUrl;
  }
}

class AppUpdater {
  static const MethodChannel _channel =
      MethodChannel('com.primjer.iptv_player/updater');

  /// URL manifesta nove verzije u vašem GitHub repozitoriju
  static const String versionManifestUrl =
      'https://raw.githubusercontent.com/Cobra197/CobraTV/main/version.json';

  /// Briše stare preuzete APK datoteke iz privremene memorije
  static Future<void> cleanupOldApks() async {
    try {
      final tempDir = await getTemporaryDirectory();
      final updateDir = Directory('${tempDir.path}/apk_updates');
      if (await updateDir.exists()) {
        await updateDir.delete(recursive: true);
      }
    } catch (_) {}
  }

  /// Provjerava postoji li novija verzija i prikazuje D-pad dijalog za ažuriranje
  static Future<void> checkAndPrompt(
    BuildContext context, {
    bool notifyIfUpToDate = false,
  }) async {
    if (!Platform.isAndroid) return;

    try {
      final info = await PackageInfo.fromPlatform();
      final currentBuild = int.tryParse(info.buildNumber) ?? 1;

      final response = await http
          .get(Uri.parse(versionManifestUrl))
          .timeout(const Duration(seconds: 8));

      if (response.statusCode != 200) {
        if (notifyIfUpToDate && context.mounted) {
          _showSnack(context, 'Trenutno koristite najnoviju verziju (${info.version}).');
        }
        return;
      }

      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) return;

      final release = AppReleaseInfo.fromJson(decoded);
      if (release.buildNumber <= currentBuild) {
        if (notifyIfUpToDate && context.mounted) {
          _showSnack(context, 'Aplikacija je ažurna (v${info.version}).');
        }
        return;
      }

      final abis = await _getSupportedAbis();
      final downloadUrl = release.selectApkForAbis(abis);
      if (downloadUrl.isEmpty) return;

      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (_) => _AppUpdateDialog(
          currentVersion: info.version,
          release: release,
          downloadUrl: downloadUrl,
        ),
      );
    } catch (_) {
      if (notifyIfUpToDate && context.mounted) {
        _showSnack(context, 'Nije moguće provjeriti ažuriranja.');
      }
    }
  }

  static Future<List<String>> _getSupportedAbis() async {
    try {
      final result = await _channel.invokeMethod<List<dynamic>>('getSupportedAbis');
      if (result != null) {
        return result.map((e) => e.toString()).toList();
      }
    } catch (_) {}
    return const ['arm64-v8a'];
  }

  static Future<void> installApkFile(String filePath) async {
    await _channel.invokeMethod<void>('installApk', {'filePath': filePath});
  }

  static void _showSnack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        duration: const Duration(seconds: 3),
      ),
    );
  }
}

class _AppUpdateDialog extends StatefulWidget {
  final String currentVersion;
  final AppReleaseInfo release;
  final String downloadUrl;

  const _AppUpdateDialog({
    required this.currentVersion,
    required this.release,
    required this.downloadUrl,
  });

  @override
  State<_AppUpdateDialog> createState() => _AppUpdateDialogState();
}

class _AppUpdateDialogState extends State<_AppUpdateDialog> {
  bool _isDownloading = false;
  double _progress = 0.0;
  String? _error;

  Future<void> _startDownloadAndInstall() async {
    setState(() {
      _isDownloading = true;
      _progress = 0.0;
      _error = null;
    });

    try {
      final tempDir = await getTemporaryDirectory();
      final updateDir = Directory('${tempDir.path}/apk_updates');
      if (!await updateDir.exists()) {
        await updateDir.create(recursive: true);
      }

      final apkFile = File('${updateDir.path}/cobratv_update.apk');
      final client = http.Client();

      try {
        final request = http.Request('GET', Uri.parse(widget.downloadUrl));
        final streamedResponse = await client.send(request);

        if (streamedResponse.statusCode != 200) {
          throw Exception('HTTP greška ${streamedResponse.statusCode}');
        }

        final totalBytes = streamedResponse.contentLength ?? 0;
        int receivedBytes = 0;
        final sink = apkFile.openWrite();

        await for (final chunk in streamedResponse.stream) {
          sink.add(chunk);
          receivedBytes += chunk.length;
          if (totalBytes > 0 && mounted) {
            setState(() {
              _progress = (receivedBytes / totalBytes).clamp(0.0, 1.0);
            });
          }
        }
        await sink.flush();
        await sink.close();
      } finally {
        client.close();
      }

      await AppUpdater.installApkFile(apkFile.path);
      if (mounted) {
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isDownloading = false;
        _error = 'Greška pri preuzimanju: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final percent = (_progress * 100).toStringAsFixed(0);

    return Dialog(
      backgroundColor: const Color(0xFF161920),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Container(
        width: 520,
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.system_update, color: Colors.blueAccent, size: 30),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Dostupna nova verzija ${widget.release.versionName}',
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Trenutna verzija: ${widget.currentVersion}',
              style: const TextStyle(fontSize: 13, color: Colors.white54),
            ),
            const SizedBox(height: 16),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF0F1115),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white12),
              ),
              child: Text(
                widget.release.changelog,
                style: const TextStyle(fontSize: 14, color: Colors.white70),
              ),
            ),
            const SizedBox(height: 18),
            if (_isDownloading) ...[
              Text(
                'Preuzimanje ažuriranja... $percent%',
                style: const TextStyle(fontSize: 14, color: Colors.blueAccent),
              ),
              const SizedBox(height: 8),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: _progress > 0 ? _progress : null,
                  minHeight: 6,
                  backgroundColor: Colors.white12,
                  valueColor:
                      const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
                ),
              ),
            ] else if (_error != null) ...[
              Text(
                _error!,
                style: const TextStyle(fontSize: 13, color: Colors.redAccent),
              ),
              const SizedBox(height: 14),
            ],
            if (!_isDownloading) ...[
              const SizedBox(height: 6),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TvFocusableButton(
                    icon: Icons.close,
                    label: 'Kasnije',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(width: 12),
                  TvFocusableButton(
                    autofocus: true,
                    isPrimary: true,
                    icon: Icons.download,
                    label: 'Preuzmi i instaliraj',
                    onPressed: _startDownloadAndInstall,
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
