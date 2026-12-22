import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:xml/xml.dart';

class EpgProgram {
  final String channelId;
  final String title;
  final String description;
  final DateTime start;
  final DateTime stop;

  const EpgProgram({
    required this.channelId,
    required this.title,
    required this.description,
    required this.start,
    required this.stop,
  });

  EpgProgram withOffset(Duration offset) {
    if (offset == Duration.zero) return this;
    return EpgProgram(
      channelId: channelId,
      title: title,
      description: description,
      start: start.add(offset),
      stop: stop.add(offset),
    );
  }

  double progressAt(DateTime nowUtc) {
    final totalSeconds = stop.difference(start).inSeconds;
    if (totalSeconds <= 0) return 0.0;
    final elapsedSeconds = nowUtc.difference(start).inSeconds;
    return (elapsedSeconds / totalSeconds).clamp(0.0, 1.0);
  }
}

class NowNextEpg {
  final EpgProgram? current;
  final EpgProgram? next;

  const NowNextEpg({this.current, this.next});
}

class EpgService {
  Duration timeOffset = Duration.zero;

  Map<String, List<EpgProgram>> _programsByChannel = {};
  Map<String, String> _displayNameToId = {};

  bool get isLoaded => _programsByChannel.isNotEmpty;

  Future<void> loadFromUrl(String url) async {
    final response = await http
        .get(Uri.parse(url.trim()))
        .timeout(const Duration(seconds: 25));

    if (response.statusCode != 200) {
      throw Exception('EPG HTTP ${response.statusCode}');
    }

    List<int> rawBytes = response.bodyBytes;
    // Automatska GZip dekompresija za .xml.gz EPG izvore
    if (rawBytes.length >= 2 && rawBytes[0] == 0x1f && rawBytes[1] == 0x8b) {
      rawBytes = gzip.decode(rawBytes);
    }

    final xmlString = utf8.decode(rawBytes, allowMalformed: true);
    _parseXmltv(xmlString);
  }

  void _parseXmltv(String xmlString) {
    final document = XmlDocument.parse(xmlString);
    final Map<String, List<EpgProgram>> grouped = {};
    final Map<String, String> nameMap = {};

    for (final channelElem in document.findAllElements('channel')) {
      final id = (channelElem.getAttribute('id') ?? '').trim().toLowerCase();
      if (id.isEmpty) continue;

      for (final nameElem in channelElem.findElements('display-name')) {
        final displayName = nameElem.innerText.trim().toLowerCase();
        if (displayName.isNotEmpty) {
          nameMap[displayName] = id;
        }
      }
    }

    for (final progElem in document.findAllElements('programme')) {
      final channelId =
          (progElem.getAttribute('channel') ?? '').trim().toLowerCase();
      final startRaw = progElem.getAttribute('start') ?? '';
      final stopRaw = progElem.getAttribute('stop') ?? '';

      if (channelId.isEmpty || startRaw.isEmpty || stopRaw.isEmpty) continue;

      final start = _parseXmltvDate(startRaw);
      final stop = _parseXmltvDate(stopRaw);
      if (start == null || stop == null || !stop.isAfter(start)) continue;

      final titleElem = progElem.findElements('title').firstOrNull;
      final descElem = progElem.findElements('desc').firstOrNull;

      final title = titleElem?.innerText.trim() ?? 'Bez naslova';
      final description = descElem?.innerText.trim() ?? '';

      grouped.putIfAbsent(channelId, () => []).add(
            EpgProgram(
              channelId: channelId,
              title: title,
              description: description,
              start: start,
              stop: stop,
            ),
          );
    }

    for (final list in grouped.values) {
      list.sort((a, b) => a.start.compareTo(b.start));
    }

    _programsByChannel = grouped;
    _displayNameToId = nameMap;
  }

  /// Pretvara XMLTV format vremena (npr. "20261214201500 +0100") u UTC
  DateTime? _parseXmltvDate(String raw) {
    final cleaned = raw.trim();
    final match = RegExp(
      r'^(\d{4})(\d{2})(\d{2})(\d{2})(\d{2})(\d{2})(?:\s*([+-])(\d{2})(\d{2}))?',
    ).firstMatch(cleaned);

    if (match == null) return null;

    final year = int.parse(match.group(1)!);
    final month = int.parse(match.group(2)!);
    final day = int.parse(match.group(3)!);
    final hour = int.parse(match.group(4)!);
    final minute = int.parse(match.group(5)!);
    final second = int.parse(match.group(6)!);

    var utc = DateTime.utc(year, month, day, hour, minute, second);

    final sign = match.group(7);
    if (sign != null) {
      final offHours = int.parse(match.group(8)!);
      final offMinutes = int.parse(match.group(9)!);
      final offset = Duration(hours: offHours, minutes: offMinutes);
      utc = sign == '+' ? utc.subtract(offset) : utc.add(offset);
    }

    return utc;
  }

  String _resolveChannelKey(String tvgId, String channelName) {
    final idKey = tvgId.trim().toLowerCase();
    if (idKey.isNotEmpty && _programsByChannel.containsKey(idKey)) {
      return idKey;
    }
    return _displayNameToId[channelName.trim().toLowerCase()] ?? '';
  }

  NowNextEpg getNowAndNext({
    required String tvgId,
    required String channelName,
    DateTime? atTime,
  }) {
    final nowUtc = (atTime ?? DateTime.now()).toUtc();
    final adjustedNow = nowUtc.subtract(timeOffset);

    final key = _resolveChannelKey(tvgId, channelName);
    final programs = _programsByChannel[key];
    if (programs == null || programs.isEmpty) {
      return const NowNextEpg();
    }

    EpgProgram? current;
    EpgProgram? next;

    for (int i = 0; i < programs.length; i++) {
      final p = programs[i];

      if (!p.start.isAfter(adjustedNow) && p.stop.isAfter(adjustedNow)) {
        current = p.withOffset(timeOffset);
        if (i + 1 < programs.length) {
          next = programs[i + 1].withOffset(timeOffset);
        }
        break;
      }

      if (p.start.isAfter(adjustedNow)) {
        next = p.withOffset(timeOffset);
        break;
      }
    }

    return NowNextEpg(current: current, next: next);
  }

  List<EpgProgram> getProgramsForDay({
    required String tvgId,
    required String channelName,
    required DateTime localDate,
  }) {
    final key = _resolveChannelKey(tvgId, channelName);
    final programs = _programsByChannel[key];
    if (programs == null || programs.isEmpty) return [];

    final dayStartLocal =
        DateTime(localDate.year, localDate.month, localDate.day);
    final dayEndLocal = dayStartLocal.add(const Duration(days: 1));

    return programs.map((p) => p.withOffset(timeOffset)).where((shifted) {
      final startLocal = shifted.start.toLocal();
      final stopLocal = shifted.stop.toLocal();
      return startLocal.isBefore(dayEndLocal) &&
          stopLocal.isAfter(dayStartLocal);
    }).toList();
  }

  List<DateTime> getAvailableDates({
    required String tvgId,
    required String channelName,
  }) {
    final key = _resolveChannelKey(tvgId, channelName);
    final programs = _programsByChannel[key];
    if (programs == null || programs.isEmpty) return [];

    final Set<DateTime> uniqueDays = {};
    for (final p in programs) {
      final local = p.start.add(timeOffset).toLocal();
      uniqueDays.add(DateTime(local.year, local.month, local.day));
    }

    final sorted = uniqueDays.toList()..sort();
    return sorted;
  }
}
