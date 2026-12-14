import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'xtream_vod_models.dart';

class WatchProgressEntry {
  final String key;
  final VodSection section;
  final String itemId;
  final String seriesId;
  final String title;
  final String subtitle;
  final String posterUrl;
  final String streamUrl;
  final String categoryId;
  final String containerExtension;
  final int seasonNumber;
  final int episodeNumber;
  final int positionSeconds;
  final int durationSeconds;
  final int updatedAtMs;

  const WatchProgressEntry({
    required this.key,
    required this.section,
    required this.itemId,
    this.seriesId = '',
    required this.title,
    this.subtitle = '',
    this.posterUrl = '',
    required this.streamUrl,
    this.categoryId = '',
    this.containerExtension = 'mp4',
    this.seasonNumber = 0,
    this.episodeNumber = 0,
    required this.positionSeconds,
    required this.durationSeconds,
    required this.updatedAtMs,
  });

  double get progressFraction {
    if (durationSeconds <= 0) return 0.0;
    return (positionSeconds / durationSeconds).clamp(0.0, 1.0);
  }

  bool get isCompleted => durationSeconds > 0 && progressFraction >= 0.95;

  Map<String, dynamic> toJson() => {
        'key': key,
        'section': section.name,
        'itemId': itemId,
        'seriesId': seriesId,
        'title': title,
        'subtitle': subtitle,
        'posterUrl': posterUrl,
        'streamUrl': streamUrl,
        'categoryId': categoryId,
        'containerExtension': containerExtension,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
        'positionSeconds': positionSeconds,
        'durationSeconds': durationSeconds,
        'updatedAtMs': updatedAtMs,
      };

  factory WatchProgressEntry.fromJson(String key, Map<String, dynamic> json) {
    final secStr = json['section']?.toString() ?? 'movies';
    return WatchProgressEntry(
      key: json['key']?.toString() ?? key,
      section: secStr == 'series' ? VodSection.series : VodSection.movies,
      itemId: json['itemId']?.toString() ?? '',
      seriesId: json['seriesId']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Naslov',
      subtitle: json['subtitle']?.toString() ?? '',
      posterUrl: json['posterUrl']?.toString() ?? '',
      streamUrl: json['streamUrl']?.toString() ?? '',
      categoryId: json['categoryId']?.toString() ?? '',
      containerExtension: json['containerExtension']?.toString() ?? 'mp4',
      seasonNumber:
          int.tryParse(json['seasonNumber']?.toString() ?? '0') ?? 0,
      episodeNumber:
          int.tryParse(json['episodeNumber']?.toString() ?? '0') ?? 0,
      positionSeconds:
          int.tryParse(json['positionSeconds']?.toString() ?? '0') ?? 0,
      durationSeconds:
          int.tryParse(json['durationSeconds']?.toString() ?? '0') ?? 0,
      updatedAtMs:
          int.tryParse(json['updatedAtMs']?.toString() ?? '0') ?? 0,
    );
  }
}

class WatchProgressManager extends ChangeNotifier {
  static const String storageKey = 'vod_watch_progress_v1';

  final Map<String, WatchProgressEntry> _entries = {};

  static String movieKey(String streamId) => 'movie:$streamId';
  static String episodeKey(String episodeId) => 'episode:$episodeId';

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _entries.clear();

    final raw = prefs.getString(storageKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map<String, dynamic>) {
          decoded.forEach((k, v) {
            if (v is Map<String, dynamic>) {
              _entries[k] = WatchProgressEntry.fromJson(k, v);
            }
          });
        }
      } catch (_) {}
    }
    notifyListeners();
  }

  WatchProgressEntry? getEntry(String key) => _entries[key];

  List<WatchProgressEntry> get continueWatching {
    final active = _entries.values
        .where((e) => e.positionSeconds >= 15 && !e.isCompleted)
        .toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return active;
  }

  Future<void> saveProgress(WatchProgressEntry entry) async {
    // Ignoriraj prekratka pokretanja (< 10 sekundi)
    if (entry.positionSeconds < 10) return;

    if (entry.isCompleted) {
      _entries.remove(entry.key);
    } else {
      _entries[entry.key] = entry;
    }

    notifyListeners();
    await _persist();
  }

  Future<void> removeEntry(String key) async {
    if (_entries.remove(key) != null) {
      notifyListeners();
      await _persist();
    }
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    final map = <String, dynamic>{};
    _entries.forEach((k, v) => map[k] = v.toJson());
    await prefs.setString(storageKey, jsonEncode(map));
  }
}
