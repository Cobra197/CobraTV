import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:qr_flutter/qr_flutter.dart';

import 'backup_manager.dart';
import 'main.dart';
import 'parental_control_manager.dart';

class TvQrTransferDialog extends StatefulWidget {
  final TvLibraryManager library;
  final ParentalControlManager parental;

  const TvQrTransferDialog({
    super.key,
    required this.library,
    required this.parental,
  });

  @override
  State<TvQrTransferDialog> createState() => _TvQrTransferDialogState();
}

class _TvQrTransferDialogState extends State<TvQrTransferDialog> {
  HttpServer? _server;
  String? _serverUrl;
  String? _errorMessage;
  bool _isStarting = true;

  @override
  void initState() {
    super.initState();
    _startLocalServer();
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  Future<String?> _findLocalIpv4Address() async {
    try {
      final interfaces = await NetworkInterface.list(
        type: InternetAddressType.IPv4,
        includeLoopback: false,
      );

      String? fallbackIp;
      for (final iface in interfaces) {
        for (final addr in iface.addresses) {
          final ip = addr.address;
          if (ip.startsWith('192.168.') ||
              ip.startsWith('10.') ||
              ip.startsWith('172.')) {
            return ip;
          }
          fallbackIp ??= ip;
        }
      }
      return fallbackIp;
    } catch (_) {
      return null;
    }
  }

  Future<void> _startLocalServer() async {
    try {
      final ip = await _findLocalIpv4Address();
      if (ip == null || ip.isEmpty) {
        if (!mounted) return;
        setState(() {
          _isStarting = false;
          _errorMessage =
              'TV nije povezan na lokalnu Wi-Fi ili LAN mrežu.';
        });
        return;
      }

      final server = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = server;
      server.listen(_handleHttpRequest);

      if (!mounted) return;
      setState(() {
        _isStarting = false;
        _serverUrl = 'http://$ip:${server.port}';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isStarting = false;
        _errorMessage = 'Greška pri pokretanju lokalnog servera: $e';
      });
    }
  }

  Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;

      if (request.method == 'GET' && path == '/') {
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.html
          ..write(_mobileWebFormHtml);
        await request.response.close();
        return;
      }

      if (request.method == 'GET' && path == '/backup.json') {
        final backupJson = await BackupManager.buildBackupJson();
        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..headers.add(
            'Content-Disposition',
            'attachment; filename="cobratv_backup.json"',
          )
          ..write(backupJson);
        await request.response.close();
        return;
      }

      if (request.method == 'POST' && path == '/submit') {
        final bodyBytes = await request.fold<List<int>>(
          <int>[],
          (prev, chunk) => prev..addAll(chunk),
        );
        final rawBody = utf8.decode(bodyBytes, allowMalformed: true);
        final data = jsonDecode(rawBody) as Map<String, dynamic>;

        final mode = data['mode']?.toString() ?? 'm3u';
        late IptvSourceConfig resultConfig;

        if (mode == 'backup') {
          final backupRaw = data['backupJson']?.toString() ?? '';
          resultConfig = await BackupManager.restoreFromJsonString(
            backupRaw,
            library: widget.library,
            parental: widget.parental,
          );
        } else if (mode == 'xtream') {
          final existing = await IptvSourceConfig.load();
          resultConfig = IptvSourceConfig(
            type: IptvSourceType.xtream,
            m3uUrl: existing.m3uUrl,
            xtreamServer: (data['xtreamServer']?.toString() ?? '')
                .trim()
                .replaceAll(RegExp(r'/+$'), ''),
            xtreamUsername: (data['xtreamUsername']?.toString() ?? '').trim(),
            xtreamPassword: (data['xtreamPassword']?.toString() ?? '').trim(),
            epgOffsetMinutes: existing.epgOffsetMinutes,
          );
          await resultConfig.save();
        } else {
          final existing = await IptvSourceConfig.load();
          resultConfig = IptvSourceConfig(
            type: IptvSourceType.m3u,
            m3uUrl: (data['m3uUrl']?.toString() ?? '').trim(),
            xtreamServer: existing.xtreamServer,
            xtreamUsername: existing.xtreamUsername,
            xtreamPassword: existing.xtreamPassword,
            epgOffsetMinutes: existing.epgOffsetMinutes,
          );
          await resultConfig.save();
        }

        request.response
          ..statusCode = HttpStatus.ok
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': true}));
        await request.response.close();

        if (mounted) {
          Navigator.of(context).pop(resultConfig);
        }
        return;
      }

      request.response
        ..statusCode = HttpStatus.notFound
        ..write('Not found');
      await request.response.close();
    } catch (e) {
      try {
        request.response
          ..statusCode = HttpStatus.badRequest
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'ok': false, 'error': e.toString()}));
        await request.response.close();
      } catch (_) {}
    }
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
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.qr_code_2,
                  color: Colors.blueAccent,
                  size: 30,
                ),
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Unos liste sa telefona',
                    style: TextStyle(
                      fontSize: 22,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                TvFocusableButton(
                  autofocus: true,
                  icon: Icons.close,
                  label: 'Otkaži',
                  onPressed: () => Navigator.of(context).pop(null),
                ),
              ],
            ),
            const SizedBox(height: 20),
            if (_isStarting)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 40),
                child: CircularProgressIndicator(),
              )
            else if (_errorMessage != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Text(
                  _errorMessage!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    color: Colors.redAccent,
                    fontSize: 16,
                  ),
                ),
              )
            else if (_serverUrl != null)
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: _serverUrl!,
                      version: QrVersions.auto,
                      size: 210,
                      backgroundColor: Colors.white,
                    ),
                  ),
                  const SizedBox(width: 26),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '1. Povežite telefon na istu Wi-Fi mrežu kao i TV.',
                          style: TextStyle(fontSize: 15, height: 1.4),
                        ),
                        const SizedBox(height: 10),
                        const Text(
                          '2. Skenirajte QR kod kamerom telefona ili otvorite adresu u pregledaču:',
                          style: TextStyle(fontSize: 15, height: 1.4),
                        ),
                        const SizedBox(height: 12),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F1115),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.blueAccent),
                          ),
                          child: Text(
                            _serverUrl!,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              color: Colors.lightBlueAccent,
                            ),
                          ),
                        ),
                        const SizedBox(height: 12),
                        const Text(
                          '3. Zalijepite M3U link, Xtream prijavu ili JSON backup i pritisnite Pošalji na TV.',
                          style: TextStyle(
                            fontSize: 14,
                            color: Colors.white60,
                            height: 1.4,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }

  static const String _mobileWebFormHtml = r'''
<!DOCTYPE html>
<html lang="hr">
<head>
  <meta charset="UTF-8" />
  <meta name="viewport" content="width=device-width, initial-scale=1.0" />
  <title>CobraTV - Daljinski unos</title>
  <style>
    body {
      margin: 0;
      padding: 20px;
      font-family: -apple-system, BlinkMacSystemFont, "Segoe UI", Roboto, sans-serif;
      background: #0f1115;
      color: #ffffff;
    }
    .card {
      max-width: 480px;
      margin: 0 auto;
      background: #161920;
      border: 1px solid rgba(255,255,255,0.12);
      border-radius: 16px;
      padding: 20px;
    }
    h2 { margin-top: 0; font-size: 20px; }
    .tabs {
      display: flex;
      gap: 8px;
      margin-bottom: 16px;
    }
    .tab {
      flex: 1;
      padding: 10px;
      border-radius: 10px;
      border: 1px solid rgba(255,255,255,0.15);
      background: #0f1115;
      color: #ccc;
      font-weight: 600;
      cursor: pointer;
    }
    .tab.active {
      background: #2979ff;
      color: #fff;
      border-color: #2979ff;
    }
    label {
      display: block;
      font-size: 13px;
      color: #aaa;
      margin: 12px 0 6px;
    }
    input, textarea {
      width: 100%;
      box-sizing: border-box;
      padding: 12px;
      border-radius: 10px;
      border: 1px solid rgba(255,255,255,0.16);
      background: #0f1115;
      color: #fff;
      font-size: 15px;
    }
    button.submit {
      width: 100%;
      margin-top: 18px;
      padding: 14px;
      border: none;
      border-radius: 10px;
      background: #2979ff;
      color: #fff;
      font-size: 16px;
      font-weight: bold;
      cursor: pointer;
    }
    a.dl {
      display: inline-block;
      margin-top: 12px;
      color: #82b1ff;
      font-size: 14px;
      text-decoration: none;
    }
    .hidden { display: none; }
    #status {
      margin-top: 14px;
      font-size: 14px;
      text-align: center;
    }
  </style>
</head>
<body>
  <div class="card">
    <h2>CobraTV • Podešavanje</h2>
    <div class="tabs">
      <button class="tab active" id="tab-m3u" onclick="setMode('m3u')">M3U URL</button>
      <button class="tab" id="tab-xtream" onclick="setMode('xtream')">Xtream</button>
      <button class="tab" id="tab-backup" onclick="setMode('backup')">Backup</button>
    </div>

    <div id="sec-m3u">
      <label>M3U / M3U8 link liste</label>
      <input id="m3uUrl" type="url" placeholder="http://primer.com/playlist.m3u" />
    </div>

    <div id="sec-xtream" class="hidden">
      <label>Server URL</label>
      <input id="xtreamServer" type="url" placeholder="http://primer.com:8080" />
      <label>Korisničko ime (Username)</label>
      <input id="xtreamUsername" type="text" placeholder="username" />
      <label>Lozinka (Password)</label>
      <input id="xtreamPassword" type="password" placeholder="password" />
    </div>

    <div id="sec-backup" class="hidden">
      <label>Zalijepite sadržaj JSON backup datoteke</label>
      <textarea id="backupJson" rows="6" placeholder='{"schemaVersion": 1, ...}'></textarea>
      <a class="dl" href="/backup.json">⬇ Preuzmi trenutni backup s TV-a</a>
    </div>

    <button class="submit" onclick="sendToTv()">Pošalji na TV</button>
    <div id="status"></div>
  </div>

  <script>
    let currentMode = 'm3u';
    function setMode(mode) {
      currentMode = mode;
      ['m3u', 'xtream', 'backup'].forEach(m => {
        document.getElementById('tab-' + m).classList.toggle('active', m === mode);
        document.getElementById('sec-' + m).classList.toggle('hidden', m !== mode);
      });
    }

    async function sendToTv() {
      const status = document.getElementById('status');
      status.style.color = '#82b1ff';
      status.textContent = 'Slanje podataka na TV...';

      const payload = {
        mode: currentMode,
        m3uUrl: document.getElementById('m3uUrl').value,
        xtreamServer: document.getElementById('xtreamServer').value,
        xtreamUsername: document.getElementById('xtreamUsername').value,
        xtreamPassword: document.getElementById('xtreamPassword').value,
        backupJson: document.getElementById('backupJson').value
      };

      try {
        const res = await fetch('/submit', {
          method: 'POST',
          headers: { 'Content-Type': 'application/json' },
          body: JSON.stringify(payload)
        });
        const json = await res.json();
        if (json.ok) {
          status.style.color = '#69f0ae';
          status.textContent = 'Uspješno poslano! TV učitava listu.';
        } else {
          status.style.color = '#ff5252';
          status.textContent = 'Greška: ' + (json.error || 'Neuspješno');
        }
      } catch (e) {
        status.style.color = '#ff5252';
        status.textContent = 'Greška u vezi s TV-om: ' + e;
      }
    }
  </script>
</body>
</html>
''';
}
