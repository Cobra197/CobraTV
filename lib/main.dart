import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import 'xtream_vod_models.dart';
import 'xtream_vod_service.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  WakelockPlus.enable();
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  runApp(const CobraTvApp());
}

class CobraTvApp extends StatelessWidget {
  const CobraTvApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'CobraTV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0B1120),
        colorScheme: const ColorScheme.dark(
          primary: Color(0xFF2563EB),
          secondary: Color(0xFF38BDF8),
          surface: Color(0xFF111827),
        ),
      ),
      home: const HomeScreen(),
    );
  }
}

class IptvSourceConfig {
  final bool isXtream;
  final String m3uUrl;
  final String xtreamServer;
  final String xtreamUsername;
  final String xtreamPassword;
  final int epgOffsetMinutes;

  const IptvSourceConfig({
    this.isXtream = true,
    this.m3uUrl = '',
    this.xtreamServer = '',
    this.xtreamUsername = '',
    this.xtreamPassword = '',
    this.epgOffsetMinutes = 0,
  });

  bool get isConfigured {
    if (isXtream) {
      return xtreamServer.trim().isNotEmpty &&
          xtreamUsername.trim().isNotEmpty &&
          xtreamPassword.trim().isNotEmpty;
    }
    return m3uUrl.trim().isNotEmpty;
  }

  Map<String, dynamic> toJson() => {
        'isXtream': isXtream,
        'm3uUrl': m3uUrl,
        'xtreamServer': xtreamServer,
        'xtreamUsername': xtreamUsername,
        'xtreamPassword': xtreamPassword,
        'epgOffsetMinutes': epgOffsetMinutes,
      };

  factory IptvSourceConfig.fromJson(Map<String, dynamic> json) {
    return IptvSourceConfig(
      isXtream: json['isXtream'] is bool ? json['isXtream'] as bool : true,
      m3uUrl: (json['m3uUrl']?.toString() ?? '').trim(),
      xtreamServer: (json['xtreamServer']?.toString() ?? '').trim(),
      xtreamUsername: (json['xtreamUsername']?.toString() ?? '').trim(),
      xtreamPassword: (json['xtreamPassword']?.toString() ?? '').trim(),
      epgOffsetMinutes: int.tryParse(json['epgOffsetMinutes']?.toString() ?? '') ?? 0,
    );
  }
}

class Channel {
  final String id;
  final String name;
  final String group;
  final String logo;
  final String url;

  const Channel({
    required this.id,
    required this.name,
    required this.group,
    required this.logo,
    required this.url,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group': group,
        'logo': logo,
        'url': url,
      };

  factory Channel.fromJson(Map<String, dynamic> json) {
    return Channel(
      id: json['id']?.toString() ?? '',
      name: (json['name']?.toString() ?? 'Kanal').trim(),
      group: (json['group']?.toString() ?? 'Ostalo').trim(),
      logo: (json['logo']?.toString() ?? '').trim(),
      url: (json['url']?.toString() ?? '').trim(),
    );
  }
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const String _prefsConfigKey = 'cobratv_config_v2';
  static const String _prefsChannelsKey = 'cobratv_channels_cache_v2';

  IptvSourceConfig _config = const IptvSourceConfig();
  List<Channel> _allChannels = [];
  List<String> _categories = ['Svi kanali'];
  String _selectedCategory = 'Svi kanali';
  String _searchQuery = '';
  bool _isLoading = false;
  String? _errorMessage;

  late final Player _player;
  late final VideoController _videoController;
  Channel? _currentChannel;
  String? _currentStreamTitle;
  bool _isFullScreen = false;
  bool _isVodPlayback = false;
  int _playRequestId = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initPlayer();
    _loadSavedData();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      _stopPlayback();
    }
  }

  Future<void> _initPlayer() async {
    _player = Player(
      configuration: const PlayerConfiguration(
        bufferSize: 24 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    _videoController = VideoController(_player);

    if (_player.platform is NativePlayer) {
      final native = _player.platform as NativePlayer;
      await native.setProperty('hwdec', 'mediacodec-copy');
      await native.setProperty('vd-lavc-dr', 'no');
      await native.setProperty('framedrop', 'vo');
      await native.setProperty('cache', 'yes');
      await native.setProperty('cache-secs', '8');
      await native.setProperty('demuxer-max-bytes', '25165824');
      await native.setProperty('demuxer-max-back-bytes', '8388608');
      await native.setProperty('network-timeout', '15');
      await native.setProperty('reconnect', 'yes');
      await native.setProperty('reconnect-streamed', 'yes');
      await native.setProperty('audio-stream-silence', 'no');
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _player.stop();
    _player.dispose();
    super.dispose();
  }

  Future<void> _stopPlayback() async {
    _playRequestId++;
    await _player.stop();
    if (mounted) {
      setState(() {
        _currentChannel = null;
        _currentStreamTitle = null;
        _isFullScreen = false;
        _isVodPlayback = false;
      });
    }
  }

  Future<void> _exitFullScreen() async {
    if (_isVodPlayback) {
      await _stopPlayback();
    } else {
      setState(() => _isFullScreen = false);
    }
  }

  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    final rawConfig = prefs.getString(_prefsConfigKey);
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawConfig);
        if (decoded is Map<String, dynamic>) {
          _config = IptvSourceConfig.fromJson(decoded);
        }
      } catch (_) {}
    }

    final rawCache = prefs.getString(_prefsChannelsKey);
    if (rawCache != null && rawCache.isNotEmpty) {
      try {
        final decodedList = jsonDecode(rawCache);
        if (decodedList is List) {
          final List<Channel> cached = [];
          for (final item in decodedList) {
            if (item is Map<String, dynamic>) {
              final ch = Channel.fromJson(item);
              if (ch.url.isNotEmpty) cached.add(ch);
            }
          }
          if (cached.isNotEmpty) {
            _applyChannels(cached);
          }
        }
      } catch (_) {}
    }

    if (_config.isConfigured) {
      await _refreshPlaylist(silentIfCached: _allChannels.isNotEmpty);
    } else if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) => _openSettings());
    }
  }

  void _applyChannels(List<Channel> channels) {
    final Set<String> groups = {'Svi kanali'};
    for (final ch in channels) {
      if (ch.group.isNotEmpty) {
        groups.add(ch.group);
      }
    }
    setState(() {
      _allChannels = channels;
      _categories = groups.toList();
      if (!_categories.contains(_selectedCategory)) {
        _selectedCategory = 'Svi kanali';
      }
      _errorMessage = null;
    });
  }

  Future<void> _saveConfig(IptvSourceConfig newConfig) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsConfigKey, jsonEncode(newConfig.toJson()));
    setState(() {
      _config = newConfig;
    });
    await _refreshPlaylist(silentIfCached: false);
  }

  Future<void> _refreshPlaylist({bool silentIfCached = false}) async {
    if (!_config.isConfigured) return;
    if (!silentIfCached) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      final List<Channel> loaded = _config.isXtream
          ? await _fetchXtreamChannels(_config)
          : await _fetchM3uChannels(_config.m3uUrl);

      if (loaded.isEmpty) {
        throw Exception('Popis ne sadrži nijedan aktivan kanal.');
      }

      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsChannelsKey,
        jsonEncode(loaded.map((c) => c.toJson()).toList()),
      );

      if (mounted) {
        _applyChannels(loaded);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorMessage = 'Pogreška pri učitavanju popisa: $e';
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<List<Channel>> _fetchXtreamChannels(IptvSourceConfig cfg) async {
    final server = cfg.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final user = cfg.xtreamUsername.trim();
    final pass = cfg.xtreamPassword.trim();

    final catUri = Uri.parse('$server/player_api.php').replace(
      queryParameters: {
        'username': user,
        'password': pass,
        'action': 'get_live_categories',
      },
    );
    final streamUri = Uri.parse('$server/player_api.php').replace(
      queryParameters: {
        'username': user,
        'password': pass,
        'action': 'get_live_streams',
      },
    );

    final responses = await Future.wait([
      http.get(catUri).timeout(const Duration(seconds: 20)),
      http.get(streamUri).timeout(const Duration(seconds: 25)),
    ]);

    if (responses[1].statusCode != 200) {
      throw Exception('Poslužitelj je vratio HTTP ${responses[1].statusCode}');
    }

    final Map<String, String> catNames = {};
    if (responses[0].statusCode == 200) {
      final decodedCats = jsonDecode(
        utf8.decode(responses[0].bodyBytes, allowMalformed: true),
      );
      if (decodedCats is List) {
        for (final item in decodedCats) {
          if (item is Map<String, dynamic>) {
            final id = item['category_id']?.toString() ?? '';
            final name = (item['category_name']?.toString() ?? '').trim();
            if (id.isNotEmpty && name.isNotEmpty) {
              catNames[id] = name;
            }
          }
        }
      }
    }

    final decodedStreams = jsonDecode(
      utf8.decode(responses[1].bodyBytes, allowMalformed: true),
    );
    if (decodedStreams is! List) {
      throw Exception('Neispravan odgovor Xtream poslužitelja.');
    }

    final encodedUser = Uri.encodeComponent(user);
    final encodedPass = Uri.encodeComponent(pass);
    final List<Channel> channels = [];

    for (final item in decodedStreams) {
      if (item is Map<String, dynamic>) {
        final streamId = item['stream_id']?.toString() ?? '';
        if (streamId.isEmpty) continue;
        final name = (item['name']?.toString() ?? 'Kanal').trim();
        final catId = item['category_id']?.toString() ?? '';
        final group = catNames[catId] ?? 'Ostalo';
        final logo = (item['stream_icon']?.toString() ?? '').trim();
        final url = '$server/live/$encodedUser/$encodedPass/$streamId.ts';

        channels.add(
          Channel(
            id: streamId,
            name: name,
            group: group,
            logo: logo,
            url: url,
          ),
        );
      }
    }
    return channels;
  }

  Future<List<Channel>> _fetchM3uChannels(String m3uUrl) async {
    final response = await http
        .get(Uri.parse(m3uUrl.trim()))
        .timeout(const Duration(seconds: 25));
    if (response.statusCode != 200) {
      throw Exception('M3U poslužitelj je vratio HTTP ${response.statusCode}');
    }

    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    final lines = const LineSplitter().convert(text);
    final List<Channel> channels = [];

    String pendingName = '';
    String pendingGroup = 'Ostalo';
    String pendingLogo = '';
    String pendingId = '';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;
      if (line.startsWith('#EXTINF:')) {
        final commaIdx = line.lastIndexOf(',');
        pendingName =
            commaIdx != -1 ? line.substring(commaIdx + 1).trim() : 'Kanal';

        final groupMatch = RegExp(r'group-title="([^"]*)"').firstMatch(line);
        pendingGroup = (groupMatch?.group(1) ?? 'Ostalo').trim();
        if (pendingGroup.isEmpty) pendingGroup = 'Ostalo';

        final logoMatch = RegExp(r'tvg-logo="([^"]*)"').firstMatch(line);
        pendingLogo = (logoMatch?.group(1) ?? '').trim();

        final idMatch = RegExp(r'tvg-id="([^"]*)"').firstMatch(line);
        pendingId = (idMatch?.group(1) ?? '').trim();
      } else if (!line.startsWith('#')) {
        channels.add(
          Channel(
            id: pendingId.isNotEmpty ? pendingId : '${channels.length + 1}',
            name: pendingName.isNotEmpty ? pendingName : 'Kanal ${channels.length + 1}',
            group: pendingGroup,
            logo: pendingLogo,
            url: line,
          ),
        );
        pendingName = '';
        pendingGroup = 'Ostalo';
        pendingLogo = '';
        pendingId = '';
      }
    }
    return channels;
  }

  List<Channel> get _filteredChannels {
    final q = _searchQuery.trim().toLowerCase();
    return _allChannels.where((ch) {
      final matchesCat =
          _selectedCategory == 'Svi kanali' || ch.group == _selectedCategory;
      if (!matchesCat) return false;
      if (q.isEmpty) return true;
      return ch.name.toLowerCase().contains(q) ||
          ch.group.toLowerCase().contains(q);
    }).toList();
  }

  Future<void> _playChannel(Channel channel, {bool fullScreen = false}) async {
    final reqId = ++_playRequestId;
    setState(() {
      _currentChannel = channel;
      _currentStreamTitle = channel.name;
      _isVodPlayback = false;
      if (fullScreen) _isFullScreen = true;
    });
    await _player.stop();
    if (reqId != _playRequestId) return;
    await _player.open(Media(channel.url), play: true);
  }

  Future<void> _playVodUrl(String url, String title) async {
    final reqId = ++_playRequestId;
    setState(() {
      _currentChannel = null;
      _currentStreamTitle = title;
      _isVodPlayback = true;
      _isFullScreen = true;
    });
    await _player.stop();
    if (reqId != _playRequestId) return;
    await _player.open(Media(url), play: true);
  }

  void _switchChannelRelative(int delta) {
    if (_isVodPlayback) return;
    final list = _filteredChannels;
    if (list.isEmpty || _currentChannel == null) return;
    final idx = list.indexWhere((c) => c.url == _currentChannel!.url);
    if (idx == -1) return;
    final nextIdx = (idx + delta) % list.length;
    final resolvedIdx = nextIdx < 0 ? list.length - 1 : nextIdx;
    _playChannel(list[resolvedIdx], fullScreen: _isFullScreen);
  }

  Future<void> _openSettings() async {
    final updated = await Navigator.of(context).push<IptvSourceConfig>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(initialConfig: _config),
      ),
    );
    if (updated != null) {
      await _saveConfig(updated);
    }
  }

  void _openVodSection(VodSection section) {
    if (!_config.isConfigured || !_config.isXtream) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Filmovi i serije zahtijevaju Xtream prijavu u Postavkama.'),
        ),
      );
      return;
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => SimpleVodPage(
          config: _config,
          section: section,
          onPlayStream: _playVodUrl,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isFullScreen) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) {
            _exitFullScreen();
          }
        },
        child: Scaffold(
          backgroundColor: Colors.black,
          body: KeyboardListener(
            focusNode: FocusNode()..requestFocus(),
            autofocus: true,
            onKeyEvent: (event) {
              if (event is! KeyDownEvent) return;
              if (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack) {
                _exitFullScreen();
              } else if (event.logicalKey == LogicalKeyboardKey.channelUp ||
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                _switchChannelRelative(-1);
              } else if (event.logicalKey == LogicalKeyboardKey.channelDown ||
                  event.logicalKey == LogicalKeyboardKey.arrowDown) {
                _switchChannelRelative(1);
              }
            },
            child: Stack(
              children: [
                Center(
                  child: Video(
                    controller: _videoController,
                    controls: AdaptiveVideoControls,
                  ),
                ),
                Positioned(
                  top: 20,
                  left: 24,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      _currentStreamTitle ?? '',
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final visibleChannels = _filteredChannels;

    return Scaffold(
      body: SafeArea(
        child: Row(
          children: [
            Container(
              width: 270,
              color: const Color(0xFF0F172A),
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.tv, color: Color(0xFF38BDF8), size: 26),
                      const SizedBox(width: 8),
                      const Text(
                        'CobraTV',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const Spacer(),
                      ElevatedButton.icon(
                        onPressed: _openSettings,
                        icon: const Icon(Icons.settings, size: 16),
                        label: const Text('Postavke'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 8,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openVodSection(VodSection.movies),
                          icon: const Icon(Icons.movie_outlined, size: 16),
                          label: const Text('Filmovi'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: () => _openVodSection(VodSection.series),
                          icon: const Icon(Icons.video_library_outlined, size: 16),
                          label: const Text('Serije'),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Expanded(
                    child: ListView.builder(
                      itemCount: _categories.length,
                      itemBuilder: (context, index) {
                        final cat = _categories[index];
                        final selected = cat == _selectedCategory;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 4),
                          child: ListTile(
                            dense: true,
                            selected: selected,
                            selectedTileColor: const Color(0xFF1E3A8A),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                            title: Text(
                              cat,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontWeight: selected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: Colors.white,
                              ),
                            ),
                            onTap: () => setState(() => _selectedCategory = cat),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),

            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            decoration: InputDecoration(
                              hintText: 'Pretraži kanale...',
                              prefixIcon: const Icon(Icons.search),
                              filled: true,
                              fillColor: const Color(0xFF1E293B),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: BorderSide.none,
                              ),
                            ),
                            onChanged: (val) =>
                                setState(() => _searchQuery = val),
                          ),
                        ),
                        const SizedBox(width: 10),
                        IconButton(
                          tooltip: 'Osvježi popis',
                          onPressed: () => _refreshPlaylist(silentIfCached: false),
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: _isLoading
                          ? const Center(child: CircularProgressIndicator())
                          : _errorMessage != null
                              ? Center(
                                  child: Padding(
                                    padding: const EdgeInsets.all(16),
                                    child: Text(
                                      _errorMessage!,
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.redAccent,
                                        fontSize: 16,
                                      ),
                                    ),
                                  ),
                                )
                              : visibleChannels.isEmpty
                                  ? const Center(
                                      child: Text('Nije pronađen nijedan kanal.'),
                                    )
                                  : ListView.builder(
                                      itemCount: visibleChannels.length,
                                      itemBuilder: (context, index) {
                                        final ch = visibleChannels[index];
                                        final isPlaying =
                                            _currentChannel?.url == ch.url;
                                        return Card(
                                          color: isPlaying
                                              ? const Color(0xFF1D4ED8)
                                              : const Color(0xFF111827),
                                          margin:
                                              const EdgeInsets.only(bottom: 6),
                                          child: ListTile(
                                            leading: ch.logo.isNotEmpty
                                                ? Image.network(
                                                    ch.logo,
                                                    width: 40,
                                                    height: 40,
                                                    fit: BoxFit.contain,
                                                    errorBuilder: (_, __, ___) =>
                                                        const Icon(Icons.live_tv),
                                                  )
                                                : const Icon(Icons.live_tv),
                                            title: Text(
                                              ch.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            subtitle: Text(
                                              ch.group,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            trailing: IconButton(
                                              icon: const Icon(Icons.fullscreen),
                                              onPressed: () => _playChannel(
                                                ch,
                                                fullScreen: true,
                                              ),
                                            ),
                                            onTap: () {
                                              if (isPlaying) {
                                                setState(
                                                    () => _isFullScreen = true);
                                              } else {
                                                _playChannel(ch);
                                              }
                                            },
                                          ),
                                        );
                                      },
                                    ),
                    ),
                  ],
                ),
              ),
            ),

            Expanded(
              flex: 5,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: Container(
                          color: Colors.black,
                          child: _currentStreamTitle == null
                              ? const Center(
                                  child: Text(
                                    'Odaberite kanal za reprodukciju',
                                    style: TextStyle(color: Colors.white70),
                                  ),
                                )
                              : Video(
                                  controller: _videoController,
                                  controls: AdaptiveVideoControls,
                                ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            _currentStreamTitle ?? 'Spremno',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        if (_currentStreamTitle != null) ...[
                          OutlinedButton.icon(
                            onPressed: _stopPlayback,
                            icon: const Icon(Icons.stop),
                            label: const Text('Zaustavi'),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton.icon(
                            onPressed: () =>
                                setState(() => _isFullScreen = true),
                            icon: const Icon(Icons.fullscreen),
                            label: const Text('Cijeli ekran'),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class SettingsPage extends StatefulWidget {
  final IptvSourceConfig initialConfig;

  const SettingsPage({super.key, required this.initialConfig});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late bool _isXtream;
  late TextEditingController _m3uCtrl;
  late TextEditingController _serverCtrl;
  late TextEditingController _userCtrl;
  late TextEditingController _passCtrl;
  late int _epgOffset;

  @override
  void initState() {
    super.initState();
    _isXtream = widget.initialConfig.isXtream;
    _m3uCtrl = TextEditingController(text: widget.initialConfig.m3uUrl);
    _serverCtrl = TextEditingController(text: widget.initialConfig.xtreamServer);
    _userCtrl = TextEditingController(text: widget.initialConfig.xtreamUsername);
    _passCtrl = TextEditingController(text: widget.initialConfig.xtreamPassword);
    _epgOffset = widget.initialConfig.epgOffsetMinutes;
  }

  @override
  void dispose() {
    _m3uCtrl.dispose();
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _openQrDialog() async {
    final result = await showDialog<IptvSourceConfig>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const QrConfigDialog(),
    );
    if (result != null && mounted) {
      Navigator.of(context).pop(result);
    }
  }

  void _saveAndClose() {
    final cfg = IptvSourceConfig(
      isXtream: _isXtream,
      m3uUrl: _m3uCtrl.text.trim(),
      xtreamServer: _serverCtrl.text.trim(),
      xtreamUsername: _userCtrl.text.trim(),
      xtreamPassword: _passCtrl.text.trim(),
      epgOffsetMinutes: _epgOffset,
    );
    Navigator.of(context).pop(cfg);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Postavke IPTV liste'),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 16),
            child: ElevatedButton.icon(
              onPressed: _saveAndClose,
              icon: const Icon(Icons.check),
              label: const Text('Spremi i učitaj kanale'),
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF16A34A),
                foregroundColor: Colors.white,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        autofocus: true,
                        onPressed: _openQrDialog,
                        icon: const Icon(Icons.qr_code_2, size: 24),
                        label: const Text('Unos liste s mobitela (QR kod)'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF2563EB),
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(vertical: 14),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: _saveAndClose,
                      icon: const Icon(Icons.check),
                      label: const Text('Spremi i učitaj'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF16A34A),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 14,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    ChoiceChip(
                      label: const Text('Xtream Codes prijava'),
                      selected: _isXtream,
                      onSelected: (_) => setState(() => _isXtream = true),
                    ),
                    const SizedBox(width: 12),
                    ChoiceChip(
                      label: const Text('M3U URL poveznica'),
                      selected: !_isXtream,
                      onSelected: (_) => setState(() => _isXtream = false),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (_isXtream) ...[
                  TextField(
                    controller: _serverCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'URL poslužitelja (npr. http://domena.com:8080)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _userCtrl,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Korisničko ime',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: _passCtrl,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveAndClose(),
                    decoration: const InputDecoration(
                      labelText: 'Lozinka',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ] else ...[
                  TextField(
                    controller: _m3uCtrl,
                    textInputAction: TextInputAction.done,
                    onSubmitted: (_) => _saveAndClose(),
                    decoration: const InputDecoration(
                      labelText: 'M3U URL adresa popisa',
                      border: OutlineInputBorder(),
                    ),
                  ),
                ],
                const SizedBox(height: 24),
                ElevatedButton.icon(
                  onPressed: _saveAndClose,
                  icon: const Icon(Icons.check),
                  label: const Text('Spremi i učitaj kanale'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF16A34A),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 16),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class QrConfigDialog extends StatefulWidget {
  const QrConfigDialog({super.key});

  @override
  State<QrConfigDialog> createState() => _QrConfigDialogState();
}

class _QrConfigDialogState extends State<QrConfigDialog> {
  HttpServer? _server;
  String? _localUrl;
  String? _error;

  @override
  void initState() {
    super.initState();
    _startServer();
  }

  @override
  void dispose() {
    _server?.close(force: true);
    super.dispose();
  }

  Future<String?> _findLocalIp() async {
    final interfaces = await NetworkInterface.list(
      type: InternetAddressType.IPv4,
      includeLoopback: false,
    );
    for (final iface in interfaces) {
      for (final addr in iface.addresses) {
        if (!addr.isLoopback) return addr.address;
      }
    }
    return null;
  }

  Future<void> _startServer() async {
    try {
      final ip = await _findLocalIp();
      if (ip == null) {
        setState(() => _error = 'TV nije povezan na lokalnu Wi-Fi/LAN mrežu.');
        return;
      }
      final srv = await HttpServer.bind(InternetAddress.anyIPv4, 0);
      _server = srv;
      setState(() {
        _localUrl = 'http://$ip:${srv.port}';
      });

      srv.listen((HttpRequest req) async {
        if (req.method == 'GET') {
          req.response.headers.contentType = ContentType.html;
          req.response.write(_mobileHtmlPage());
          await req.response.close();
        } else if (req.method == 'POST') {
          final body = await utf8.decoder.bind(req).join();
          final params = Uri.splitQueryString(body);
          final mode = params['mode'] ?? 'xtream';
          final cfg = IptvSourceConfig(
            isXtream: mode == 'xtream',
            m3uUrl: (params['m3u'] ?? '').trim(),
            xtreamServer: (params['server'] ?? '').trim(),
            xtreamUsername: (params['user'] ?? '').trim(),
            xtreamPassword: (params['pass'] ?? '').trim(),
          );
          req.response.headers.contentType = ContentType.html;
          req.response.write(
            '<html><body style="font-family:sans-serif;background:#0f172a;color:#fff;padding:24px;"><h2>Poslano na CobraTV!</h2><p>Kanali se automatski spremaju i učitavaju na TV-u.</p></body></html>',
          );
          await req.response.close();
          if (mounted) {
            Navigator.of(context).pop(cfg);
          }
        }
      });
    } catch (e) {
      if (mounted) {
        setState(() => _error = 'Pogreška lokalnog poslužitelja: $e');
      }
    }
  }

  String _mobileHtmlPage() {
    return '''
<!DOCTYPE html>
<html>
<head>
<meta name="viewport" content="width=device-width, initial-scale=1">
<title>CobraTV Unos</title>
<style>
  body { font-family: sans-serif; background: #0f172a; color: #f8fafc; padding: 20px; }
  input, select, button { width: 100%; padding: 12px; margin: 8px 0 16px; border-radius: 8px; border: 1px solid #334155; background: #1e293b; color: #fff; font-size: 16px; box-sizing: border-box; }
  button { background: #2563eb; border: none; font-weight: bold; }
</style>
</head>
<body>
  <h2>CobraTV - Unos popisa</h2>
  <form method="POST">
    <label>Vrsta izvora</label>
    <select name="mode">
      <option value="xtream">Xtream Codes</option>
      <option value="m3u">M3U URL</option>
    </select>
    <label>Xtream URL poslužitelja (npr. http://domena.com:8080)</label>
    <input type="text" name="server" placeholder="http://...">
    <label>Korisničko ime</label>
    <input type="text" name="user">
    <label>Lozinka</label>
    <input type="text" name="pass">
    <label>Ili M3U URL poveznica</label>
    <input type="text" name="m3u" placeholder="http://.../get.php?...">
    <button type="submit">Pošalji na TV</button>
  </form>
</body>
</html>
''';
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      backgroundColor: const Color(0xFF0F172A),
      title: Row(
        children: [
          const Icon(Icons.qr_code_2, color: Color(0xFF38BDF8)),
          const SizedBox(width: 10),
          const Expanded(child: Text('Unos liste s mobitela')),
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Otkaži'),
          ),
        ],
      ),
      content: _error != null
          ? Text(_error!, style: const TextStyle(color: Colors.redAccent))
          : _localUrl == null
              ? const SizedBox(
                  height: 120,
                  child: Center(child: CircularProgressIndicator()),
                )
              : Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: QrImageView(
                        data: _localUrl!,
                        version: QrVersions.auto,
                        size: 200,
                      ),
                    ),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 320,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('1. Povežite mobitel na istu Wi-Fi mrežu kao i TV.'),
                          const SizedBox(height: 10),
                          const Text('2. Skenirajte QR kod ili otvorite u pregledniku:'),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              border: Border.all(color: const Color(0xFF38BDF8)),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              _localUrl!,
                              style: const TextStyle(
                                color: Color(0xFF38BDF8),
                                fontWeight: FontWeight.bold,
                                fontSize: 16,
                              ),
                            ),
                          ),
                          const SizedBox(height: 10),
                          const Text('3. Upišite podatke i pritisnite Pošalji na TV.'),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }
}

class SimpleVodPage extends StatefulWidget {
  final IptvSourceConfig config;
  final VodSection section;
  final Future<void> Function(String url, String title) onPlayStream;

  const SimpleVodPage({
    super.key,
    required this.config,
    required this.section,
    required this.onPlayStream,
  });

  @override
  State<SimpleVodPage> createState() => _SimpleVodPageState();
}

class _SimpleVodPageState extends State<SimpleVodPage> {
  late final XtreamVodService _service;
  List<VodCategory> _categories = [];
  String _selectedCatId = 'all';
  List<VodMovie> _movies = [];
  List<VodSeries> _series = [];
  String _searchQuery = '';
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _service = XtreamVodService(widget.config);
    _loadInitial();
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.section == VodSection.movies) {
        final cats = await _service.fetchVodCategories();
        final movies = await _service.fetchVodStreams();
        if (mounted) {
          setState(() {
            _categories = [
              const VodCategory(id: 'all', name: 'Svi filmovi'),
              ...cats,
            ];
            _movies = movies;
          });
        }
      } else {
        final cats = await _service.fetchSeriesCategories();
        final series = await _service.fetchSeries();
        if (mounted) {
          setState(() {
            _categories = [
              const VodCategory(id: 'all', name: 'Sve serije'),
              ...cats,
            ];
            _series = series;
          });
        }
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Pogreška: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _selectCategory(String catId) async {
    setState(() {
      _selectedCatId = catId;
      _loading = true;
      _error = null;
    });
    try {
      if (widget.section == VodSection.movies) {
        final movies = await _service.fetchVodStreams(categoryId: catId);
        if (mounted) setState(() => _movies = movies);
      } else {
        final series = await _service.fetchSeries(categoryId: catId);
        if (mounted) setState(() => _series = series);
      }
    } catch (e) {
      if (mounted) setState(() => _error = 'Pogreška: $e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _openMovieDetails(VodMovie movie) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    VodMovieDetail detail = VodMovieDetail(movie: movie);
    try {
      detail = await _service.fetchVodInfo(movie);
    } catch (_) {}

    if (!mounted) return;
    Navigator.of(context).pop();

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        contentPadding: const EdgeInsets.all(24),
        content: SizedBox(
          width: 720,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 190,
                  height: 280,
                  child: detail.movie.posterUrl.isNotEmpty
                      ? Image.network(
                          detail.movie.posterUrl,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) =>
                              const Icon(Icons.movie, size: 64),
                        )
                      : const Icon(Icons.movie, size: 64),
                ),
              ),
              const SizedBox(width: 24),
              Expanded(
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        detail.movie.name,
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 6,
                        children: [
                          if (detail.movie.rating.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 4,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.star,
                                    color: Colors.amber,
                                    size: 16,
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    detail.movie.rating,
                                    style: const TextStyle(
                                      color: Colors.amber,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          if (detail.releaseDate.isNotEmpty)
                            Chip(label: Text(detail.releaseDate)),
                          if (detail.duration.isNotEmpty)
                            Chip(label: Text(detail.duration)),
                          if (detail.genre.isNotEmpty)
                            Chip(label: Text(detail.genre)),
                        ],
                      ),
                      const SizedBox(height: 14),
                      if (detail.plot.isNotEmpty) ...[
                        const Text(
                          'Kratak sadržaj:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF38BDF8),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          detail.plot,
                          style: const TextStyle(
                            fontSize: 14,
                            height: 1.4,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(height: 12),
                      ],
                      if (detail.cast.isNotEmpty) ...[
                        const Text(
                          'Glumci:',
                          style: TextStyle(
                            fontWeight: FontWeight.bold,
                            color: Color(0xFF38BDF8),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          detail.cast,
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white70,
                          ),
                        ),
                        const SizedBox(height: 10),
                      ],
                      if (detail.director.isNotEmpty) ...[
                        Text(
                          'Redatelj: ${detail.director}',
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white60,
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Row(
                        children: [
                          ElevatedButton.icon(
                            autofocus: true,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).pop();
                              widget.onPlayStream(
                                detail.movie.buildStreamUrl(widget.config),
                                detail.movie.name,
                              );
                            },
                            icon: const Icon(Icons.play_arrow),
                            label: const Text('Reproduciraj film'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF16A34A),
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                                vertical: 14,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          OutlinedButton(
                            onPressed: () => Navigator.of(ctx).pop(),
                            child: const Text('Zatvori'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openSeriesEpisodes(VodSeries item) async {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );
    try {
      final detail = await _service.fetchSeriesInfo(item);
      if (!mounted) return;
      Navigator.of(context).pop();

      final List<VodEpisode> allEpisodes = [];
      for (final s in detail.seasons) {
        allEpisodes.addAll(detail.episodesBySeason[s] ?? const []);
      }

      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF0F172A),
          title: Row(
            children: [
              Expanded(child: Text(item.name)),
              if (item.rating.isNotEmpty) ...[
                const Icon(Icons.star, color: Colors.amber, size: 18),
                const SizedBox(width: 4),
                Text(
                  item.rating,
                  style: const TextStyle(color: Colors.amber, fontSize: 16),
                ),
              ],
            ],
          ),
          content: SizedBox(
            width: 620,
            height: 440,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (item.plot.isNotEmpty) ...[
                  Text(
                    item.plot,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, color: Colors.white70),
                  ),
                  const SizedBox(height: 8),
                ],
                if (item.cast.isNotEmpty) ...[
                  Text(
                    'Glumci: ${item.cast}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.white60),
                  ),
                  const SizedBox(height: 10),
                ],
                Expanded(
                  child: allEpisodes.isEmpty
                      ? const Center(child: Text('Nema dostupnih epizoda.'))
                      : ListView.builder(
                          itemCount: allEpisodes.length,
                          itemBuilder: (_, i) {
                            final ep = allEpisodes[i];
                            return ListTile(
                              title: Text(
                                'S${ep.seasonNumber} E${ep.episodeNumber} - ${ep.title}',
                              ),
                              subtitle: ep.duration.isNotEmpty
                                  ? Text(ep.duration)
                                  : null,
                              onTap: () {
                                Navigator.of(ctx).pop();
                                Navigator.of(context).pop();
                                widget.onPlayStream(
                                  ep.buildStreamUrl(widget.config),
                                  '${item.name} - S${ep.seasonNumber}E${ep.episodeNumber}',
                                );
                              },
                            );
                          },
                        ),
                ),
              ],
            ),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Pogreška pri učitavanju epizoda: $e')),
        );
      }
    }
  }

  Widget _buildPosterWithRating({
    required String posterUrl,
    required String rating,
    required IconData fallbackIcon,
  }) {
    return Stack(
      fit: StackFit.expand,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: posterUrl.isNotEmpty
              ? Image.network(
                  posterUrl,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => Icon(fallbackIcon, size: 48),
                )
              : Icon(fallbackIcon, size: 48),
        ),
        if (rating.isNotEmpty && rating != '0')
          Positioned(
            top: 6,
            right: 6,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.star, color: Colors.amber, size: 13),
                  const SizedBox(width: 3),
                  Text(
                    rating,
                    style: const TextStyle(
                      color: Colors.amber,
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final isMovies = widget.section == VodSection.movies;
    final q = _searchQuery.trim().toLowerCase();
    final filteredMovies = q.isEmpty
        ? _movies
        : _movies.where((m) => m.name.toLowerCase().contains(q)).toList();
    final filteredSeries = q.isEmpty
        ? _series
        : _series.where((s) => s.name.toLowerCase().contains(q)).toList();

    return Scaffold(
      appBar: AppBar(
        title: Text(isMovies ? 'Filmovi' : 'Serije'),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          SizedBox(
            width: 280,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              child: TextField(
                decoration: InputDecoration(
                  hintText: isMovies ? 'Pretraži filmove...' : 'Pretraži serije...',
                  prefixIcon: const Icon(Icons.search, size: 18),
                  filled: true,
                  fillColor: const Color(0xFF1E293B),
                  contentPadding: EdgeInsets.zero,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(8),
                    borderSide: BorderSide.none,
                  ),
                ),
                onChanged: (val) => setState(() => _searchQuery = val),
              ),
            ),
          ),
        ],
      ),
      body: Row(
        children: [
          Container(
            width: 250,
            color: const Color(0xFF0F172A),
            child: ListView.builder(
              itemCount: _categories.length,
              itemBuilder: (_, idx) {
                final cat = _categories[idx];
                return ListTile(
                  selected: cat.id == _selectedCatId,
                  selectedTileColor: const Color(0xFF1E3A8A),
                  title: Text(
                    cat.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  onTap: () => _selectCategory(cat.id),
                );
              },
            ),
          ),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : _error != null
                    ? Center(child: Text(_error!))
                    : GridView.builder(
                        padding: const EdgeInsets.all(16),
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 5,
                          childAspectRatio: 0.66,
                          crossAxisSpacing: 12,
                          mainAxisSpacing: 12,
                        ),
                        itemCount: isMovies
                            ? filteredMovies.length
                            : filteredSeries.length,
                        itemBuilder: (_, idx) {
                          if (isMovies) {
                            final m = filteredMovies[idx];
                            return InkWell(
                              onTap: () => _openMovieDetails(m),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _buildPosterWithRating(
                                      posterUrl: m.posterUrl,
                                      rating: m.rating,
                                      fallbackIcon: Icons.movie,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    m.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ],
                              ),
                            );
                          } else {
                            final s = filteredSeries[idx];
                            return InkWell(
                              onTap: () => _openSeriesEpisodes(s),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Expanded(
                                    child: _buildPosterWithRating(
                                      posterUrl: s.posterUrl,
                                      rating: s.rating,
                                      fallbackIcon: Icons.tv,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    s.name,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 13),
                                  ),
                                ],
                              ),
                            );
                          }
                        },
                      ),
          ),
        ],
      ),
    );
  }
}
