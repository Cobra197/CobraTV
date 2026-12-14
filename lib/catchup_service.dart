import 'epg_service.dart';
import 'main.dart';

class CatchupService {
  /// Prüft, ob für den Kanal und die gewählte Sendung eine Archiv-Wiedergabe verfügbar ist
  static bool isAvailable(Channel channel, EpgProgram program) {
    if (!channel.hasCatchup) return false;

    final nowUtc = DateTime.now().toUtc();
    // Sendung muss bereits begonnen haben
    if (!program.start.isBefore(nowUtc)) return false;

    final maxDays = channel.catchupDays > 0 ? channel.catchupDays : 7;
    final oldestAllowed = nowUtc.subtract(Duration(days: maxDays));
    return program.stop.isAfter(oldestAllowed);
  }

  /// Erzeugt die passende Catch-up-/Timeshift-Stream-URL (Xtream Codes & M3U)
  static String buildCatchupUrl({
    required Channel channel,
    required EpgProgram program,
    required IptvSourceConfig config,
  }) {
    final startUtc = program.start.toUtc();
    final stopUtc = program.stop.toUtc();
    final durationSeconds =
        stopUtc.difference(startUtc).inSeconds.clamp(60, 86400);
    final durationMinutes = (durationSeconds / 60).ceil();

    // 1. Xtream Codes API Timeshift-Format
    if ((channel.catchupType == 'xc' ||
            config.type == IptvSourceType.xtream) &&
        channel.streamId.isNotEmpty &&
        config.xtreamServer.isNotEmpty) {
      final server =
          config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
      final user = Uri.encodeComponent(config.xtreamUsername.trim());
      final pass = Uri.encodeComponent(config.xtreamPassword.trim());
      final startFormatted = _formatXtreamStart(startUtc);

      return '$server/timeshift/$user/$pass/$durationMinutes/$startFormatted/${channel.streamId}.ts';
    }

    // 2. M3U catchup-source Platzhalter ersetzen
    if (channel.catchupSource.isNotEmpty) {
      final resolved = _replacePlaceholders(
        template: channel.catchupSource,
        startUtc: startUtc,
        stopUtc: stopUtc,
        durationSeconds: durationSeconds,
      );

      if (channel.catchupType == 'append') {
        return '${channel.url}$resolved';
      }
      if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
        return resolved;
      }
      return '${channel.url}$resolved';
    }

    // 3. Standard-Fallback (Query-Parameter utc & lutc)
    final startEpoch = startUtc.millisecondsSinceEpoch ~/ 1000;
    final nowEpoch = DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000;
    final separator = channel.url.contains('?') ? '&' : '?';
    return '${channel.url}${separator}utc=$startEpoch&lutc=$nowEpoch';
  }

  static String _formatXtreamStart(DateTime utc) {
    final y = utc.year.toString().padLeft(4, '0');
    final m = utc.month.toString().padLeft(2, '0');
    final d = utc.day.toString().padLeft(2, '0');
    final h = utc.hour.toString().padLeft(2, '0');
    final min = utc.minute.toString().padLeft(2, '0');
    return '$y-$m-$d:$h-$min';
  }

  static String _replacePlaceholders({
    required String template,
    required DateTime startUtc,
    required DateTime stopUtc,
    required int durationSeconds,
  }) {
    final startEpoch = (startUtc.millisecondsSinceEpoch ~/ 1000).toString();
    final stopEpoch = (stopUtc.millisecondsSinceEpoch ~/ 1000).toString();
    final nowEpoch =
        (DateTime.now().toUtc().millisecondsSinceEpoch ~/ 1000).toString();

    return template
        .replaceAll('{utc}', startEpoch)
        .replaceAll(r'${start}', startEpoch)
        .replaceAll('{utcend}', stopEpoch)
        .replaceAll(r'${end}', stopEpoch)
        .replaceAll('{lutc}', nowEpoch)
        .replaceAll(r'${timestamp}', nowEpoch)
        .replaceAll('{duration}', durationSeconds.toString())
        .replaceAll(r'${duration}', durationSeconds.toString())
        .replaceAll('{Y}', startUtc.year.toString().padLeft(4, '0'))
        .replaceAll('{m}', startUtc.month.toString().padLeft(2, '0'))
        .replaceAll('{d}', startUtc.day.toString().padLeft(2, '0'))
        .replaceAll('{H}', startUtc.hour.toString().padLeft(2, '0'))
        .replaceAll('{M}', startUtc.minute.toString().padLeft(2, '0'))
        .replaceAll('{S}', startUtc.second.toString().padLeft(2, '0'));
  }
}
