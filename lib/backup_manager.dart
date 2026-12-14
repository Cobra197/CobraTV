import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'main.dart';
import 'parental_control_manager.dart';

class BackupFileEntry {
  final File file;
  final String fileName;
  final DateTime modified;
  final int sizeBytes;

  const BackupFileEntry({
    required this.file,
    required this.fileName,
    required this.modified,
    required this.sizeBytes,
  });
}

class BackupManager {
  static const int backupSchemaVersion = 1;

  static const String _favChannelsKey = 'tv_favorite_channels';
  static const String _hiddenChannelsKey = 'tv_hidden_channels';
  static const String _hiddenGroupsKey = 'tv_hidden_groups';

  static const String _pinHashKey = 'parental_pin_hash_v1';
  static const String _lockedLiveKey = 'parental_locked_live_categories';
  static const String _lockedVodKey = 'parental_locked_vod_categories';

  static const String _watchProgressKey = 'vod_watch_progress_v1';

  /// Prikuplja sve postavke iz SharedPreferences i pretvara ih u formatirani JSON
  static Future<String> buildBackupJson() async {
    final prefs = await SharedPreferences.getInstance();
    final sourceConfig = await IptvSourceConfig.load();

    Map<String, dynamic> watchProgress = {};
    final rawProgress = prefs.getString(_watchProgressKey);
    if (rawProgress != null && rawProgress.isNotEmpty) {
      try {
        watchProgress = jsonDecode(rawProgress) as Map<String, dynamic>;
      } catch (_) {}
    }

    final payload = <String, dynamic>{
      'schemaVersion': backupSchemaVersion,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'sourceConfig': sourceConfig.toJson(),
      'library': {
        'favoriteChannels': prefs.getStringList(_favChannelsKey) ?? <String>[],
        'hiddenChannels': prefs.getStringList(_hiddenChannelsKey) ?? <String>[],
        'hiddenGroups': prefs.getStringList(_hiddenGroupsKey) ?? <String>[],
      },
      'parentalControl': {
        'pinHash': prefs.getString(_pinHashKey),
        'lockedLiveCategories':
            prefs.getStringList(_lockedLiveKey) ?? <String>[],
        'lockedVodCategories':
            prefs.getStringList(_lockedVodKey) ?? <String>[],
      },
      'watchProgress': watchProgress,
    };

    const encoder = JsonEncoder.withIndent('  ');
    return encoder.convert(payload);
  }

  /// Vraća listu direktorija u kojima se spremaju i traže backup datoteke
  static Future<List<Directory>> _resolveBackupDirectories() async {
    final List<Directory> dirs = [];

    if (Platform.isAndroid) {
      final publicDownload = Directory('/storage/emulated/0/Download');
      if (await publicDownload.exists()) {
        dirs.add(publicDownload);
      }
      final extDir = await getExternalStorageDirectory();
      if (extDir != null) {
        dirs.add(extDir);
      }
    }

    final appDocs = await getApplicationDocumentsDirectory();
    dirs.add(appDocs);
    return dirs;
  }

  /// Izvozi JSON backup u Download direktorij (ili rezervnu mapu aplikacije)
  static Future<File> exportToFile() async {
    final jsonContent = await buildBackupJson();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}_'
        '${now.hour.toString().padLeft(2, '0')}${now.minute.toString().padLeft(2, '0')}';
    final fileName = 'iptv_backup_$stamp.json';

    final candidateDirs = await _resolveBackupDirectories();
    Object? lastError;

    for (final dir in candidateDirs) {
      try {
        if (!await dir.exists()) {
          await dir.create(recursive: true);
        }
        final targetFile = File('${dir.path}/$fileName');
        await targetFile.writeAsString(jsonContent, flush: true);
        return targetFile;
      } catch (e) {
        lastError = e;
      }
    }

    throw Exception('Nije moguće spremiti datoteku: $lastError');
  }

  /// Skenira dostupne .json backup datoteke na uređaju za D-pad odabir
  static Future<List<BackupFileEntry>> listAvailableBackups() async {
    final dirs = await _resolveBackupDirectories();
    final Map<String, BackupFileEntry> found = {};

    for (final dir in dirs) {
      try {
        if (!await dir.exists()) continue;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is File &&
              entity.path.toLowerCase().endsWith('.json') &&
              !found.containsKey(entity.path)) {
            final stat = await entity.stat();
            final name = entity.uri.pathSegments.isNotEmpty
                ? entity.uri.pathSegments.last
                : entity.path;
            found[entity.path] = BackupFileEntry(
              file: entity,
              fileName: name,
              modified: stat.modified,
              sizeBytes: stat.size,
            );
          }
        }
      } catch (_) {}
    }

    final list = found.values.toList()
      ..sort((a, b) => b.modified.compareTo(a.modified));
    return list;
  }

  /// Validira i upisuje podatke iz JSON stringa u SharedPreferences
  static Future<IptvSourceConfig> restoreFromJsonString(
    String rawJson, {
    required TvLibraryManager library,
    required ParentalControlManager parental,
  }) async {
    final decoded = jsonDecode(rawJson);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Neispravan format JSON datoteke.');
    }

    final sourceMap = decoded['sourceConfig'];
    if (sourceMap is! Map<String, dynamic>) {
      throw const FormatException(
        'Datoteka ne sadrži konfiguraciju IPTV izvora (sourceConfig).',
      );
    }

    final prefs = await SharedPreferences.getInstance();

    final restoredConfig = IptvSourceConfig.fromJson(sourceMap);
    await restoredConfig.save();

    final libMap = decoded['library'];
    if (libMap is Map<String, dynamic>) {
      await prefs.setStringList(
        _favChannelsKey,
        _toStringList(libMap['favoriteChannels']),
      );
      await prefs.setStringList(
        _hiddenChannelsKey,
        _toStringList(libMap['hiddenChannels']),
      );
      await prefs.setStringList(
        _hiddenGroupsKey,
        _toStringList(libMap['hiddenGroups']),
      );
    }

    final parentalMap = decoded['parentalControl'];
    if (parentalMap is Map<String, dynamic>) {
      final pinHash = parentalMap['pinHash']?.toString();
      if (pinHash != null && pinHash.isNotEmpty) {
        await prefs.setString(_pinHashKey, pinHash);
      } else {
        await prefs.remove(_pinHashKey);
      }
      await prefs.setStringList(
        _lockedLiveKey,
        _toStringList(parentalMap['lockedLiveCategories']),
      );
      await prefs.setStringList(
        _lockedVodKey,
        _toStringList(parentalMap['lockedVodCategories']),
      );
    }

    final progressMap = decoded['watchProgress'];
    if (progressMap is Map<String, dynamic>) {
      await prefs.setString(_watchProgressKey, jsonEncode(progressMap));
    }

    await library.load();
    await parental.load();

    return restoredConfig;
  }

  static Future<IptvSourceConfig> restoreFromFile(
    File file, {
    required TvLibraryManager library,
    required ParentalControlManager parental,
  }) async {
    final content = await file.readAsString();
    return restoreFromJsonString(
      content,
      library: library,
      parental: parental,
    );
  }

  static Future<IptvSourceConfig> restoreFromUrl(
    String url, {
    required TvLibraryManager library,
    required ParentalControlManager parental,
  }) async {
    final response = await http
        .get(Uri.parse(url.trim()))
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception('HTTP greška ${response.statusCode} pri preuzimanju.');
    }
    final content = utf8.decode(response.bodyBytes, allowMalformed: true);
    return restoreFromJsonString(
      content,
      library: library,
      parental: parental,
    );
  }

  static List<String> _toStringList(dynamic raw) {
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return <String>[];
  }
}

class TvBackupRestoreDialog extends StatefulWidget {
  final TvLibraryManager library;
  final ParentalControlManager parental;

  const TvBackupRestoreDialog({
    super.key,
    required this.library,
    required this.parental,
  });

  @override
  State<TvBackupRestoreDialog> createState() => _TvBackupRestoreDialogState();
}

class _TvBackupRestoreDialogState extends State<TvBackupRestoreDialog> {
  final TextEditingController _urlController = TextEditingController();
  List<BackupFileEntry> _localBackups = [];
  bool _isLoadingFiles = true;
  bool _isBusy = false;
  String? _statusMessage;
  bool _isError = false;

  @override
  void initState() {
    super.initState();
    _scanLocalFiles();
  }

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _scanLocalFiles() async {
    setState(() => _isLoadingFiles = true);
    final files = await BackupManager.listAvailableBackups();
    if (!mounted) return;
    setState(() {
      _localBackups = files;
      _isLoadingFiles = false;
    });
  }

  Future<void> _handleExport() async {
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });

    try {
      final savedFile = await BackupManager.exportToFile();
      await _scanLocalFiles();
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _isError = false;
        _statusMessage = 'Spremljeno u:\n${savedFile.path}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _isError = true;
        _statusMessage = e.toString().replaceFirst('Exception: ', '');
      });
    }
  }

  Future<void> _handleRestoreFromFile(BackupFileEntry entry) async {
    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });

    try {
      final restoredConfig = await BackupManager.restoreFromFile(
        entry.file,
        library: widget.library,
        parental: widget.parental,
      );
      if (!mounted) return;
      Navigator.of(context).pop(restoredConfig);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _isError = true;
        _statusMessage = 'Greška pri uvozu: $e';
      });
    }
  }

  Future<void> _handleRestoreFromUrl() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) return;

    setState(() {
      _isBusy = true;
      _statusMessage = null;
    });

    try {
      final restoredConfig = await BackupManager.restoreFromUrl(
        url,
        library: widget.library,
        parental: widget.parental,
      );
      if (!mounted) return;
      Navigator.of(context).pop(restoredConfig);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _isError = true;
        _statusMessage = 'Greška pri preuzimanju: $e';
      });
    }
  }

  String _formatTimestamp(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d.$m.${dt.year}. $h:$min';
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: const Color(0xFF161920),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: Colors.white12),
      ),
      child: Container(
        width: 680,
        padding: const EdgeInsets.all(28),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.import_export,
                    color: Colors.blueAccent,
                    size: 28,
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Text(
                      'Sigurnosna kopija i vraćanje postavki',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  TvFocusableButton(
                    icon: Icons.close,
                    label: 'Zatvori',
                    onPressed: () => Navigator.of(context).pop(null),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              const Text(
                'Izvezite ili vratite M3U/Xtream prijavu, favorite, skrivene grupe, EPG pomak i roditeljski PIN.',
                style: TextStyle(fontSize: 14, color: Colors.white60),
              ),
              const SizedBox(height: 20),

              Row(
                children: [
                  TvFocusableButton(
                    autofocus: true,
                    isPrimary: true,
                    icon: Icons.upload_file,
                    label: _isBusy ? 'Radim...' : 'Izvezi postavke u JSON',
                    onPressed: _isBusy ? () {} : _handleExport,
                  ),
                  const SizedBox(width: 12),
                  TvFocusableButton(
                    icon: Icons.refresh,
                    label: 'Osvježi listu',
                    onPressed: _isBusy ? () {} : _scanLocalFiles,
                  ),
                ],
              ),

              if (_statusMessage != null) ...[
                const SizedBox(height: 14),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: (_isError ? Colors.redAccent : Colors.greenAccent)
                        .withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _isError ? Colors.redAccent : Colors.greenAccent,
                    ),
                  ),
                  child: Text(
                    _statusMessage!,
                    style: TextStyle(
                      fontSize: 13,
                      color: _isError ? Colors.redAccent : Colors.greenAccent,
                    ),
                  ),
                ),
              ],

              const SizedBox(height: 22),
              const Divider(height: 1, color: Colors.white12),
              const SizedBox(height: 18),

              const Text(
                'Uvoz iz pronađene JSON datoteke na uređaju:',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),

              if (_isLoadingFiles)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_localBackups.isEmpty)
                const Text(
                  'Nema pronađenih .json datoteka u mapi Download.',
                  style: TextStyle(fontSize: 14, color: Colors.white54),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 190),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _localBackups.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, index) {
                      final entry = _localBackups[index];
                      final kb = (entry.sizeBytes / 1024).toStringAsFixed(1);
                      return TvFocusableButton(
                        icon: Icons.description_outlined,
                        label:
                            '${entry.fileName}  (${_formatTimestamp(entry.modified)} • $kb KB)',
                        onPressed: _isBusy
                            ? () {}
                            : () => _handleRestoreFromFile(entry),
                      );
                    },
                  ),
                ),

              const SizedBox(height: 22),
              const Divider(height: 1, color: Colors.white12),
              const SizedBox(height: 18),

              const Text(
                'Ili uvezite putem direktnog HTTPS linka (npr. GitHub Gist / Pastebin):',
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _urlController,
                      style: const TextStyle(fontSize: 15),
                      decoration: InputDecoration(
                        hintText: 'https://.../iptv_backup.json',
                        filled: true,
                        fillColor: const Color(0xFF0F1115),
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 12,
                        ),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10),
                          borderSide: const BorderSide(color: Colors.white12),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  TvFocusableButton(
                    icon: Icons.cloud_download_outlined,
                    label: 'Uvezi URL',
                    onPressed: _isBusy ? () {} : _handleRestoreFromUrl,
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
