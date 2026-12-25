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
import 'epg_service.dart';
import 'web_admin.dart';
final EpgService extraEpgService = EpgService();
const String kAppVersion = 'v117';

// Globalni izbor jezika (hr, de, en, es)
final ValueNotifier<String> appLang = ValueNotifier<String>('hr');

String tr(String hr, String de, String en, String es) {
  switch (appLang.value) {
    case 'de': return de;
    case 'en': return en;
    case 'es': return es;
    default: return hr;
  }
}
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
    return ValueListenableBuilder<String>(valueListenable: appLang, builder: (context, lang, _) => MaterialApp(key: ValueKey(lang),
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
    ));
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
  final bool hasArchive;
  final int archiveDays;

  const Channel({
    required this.id,
    required this.name,
    required this.group,
    required this.logo,
    required this.url,
    this.hasArchive = false,
    this.archiveDays = 0,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'group': group,
        'logo': logo,
        'url': url,
        'hasArchive': hasArchive,
        'archiveDays': archiveDays,
      };

  factory Channel.fromJson(Map<String, dynamic> json) {
    final days = int.tryParse(json['archiveDays']?.toString() ?? '0') ?? 0;
    final archiveFlag = json['hasArchive'] == true || days > 0;
    return Channel(
      id: json['id']?.toString() ?? '',
      name: (json['name']?.toString() ?? 'Kanal').trim(),
      group: (json['group']?.toString() ?? 'Ostalo').trim(),
      logo: (json['logo']?.toString() ?? '').trim(),
      url: (json['url']?.toString() ?? '').trim(),
      hasArchive: archiveFlag,
      archiveDays: days,
    );
  }
}

class EpgProgramEntry {
  final String title;
  final String description;
  final DateTime startUtc;
  final DateTime endUtc;
  final String rawStartStr;

  const EpgProgramEntry({
    required this.title,
    required this.description,
    required this.startUtc,
    required this.endUtc,
    this.rawStartStr = '',
  });

  int get fullDurationMinutes {
    final mins = endUtc.difference(startUtc).inMinutes;
    return mins > 0 ? mins : 60;
  }

  /// Za emisiju koja trenutno traje: trajanje od početka emisije do sada (+2 min)
  /// jer Xtream timeshift odbija zahtjev ako zatraženo trajanje prelazi u budućnost.
  int effectiveArchiveDurationMinutes(DateTime nowUtc) {
    if (nowUtc.isBefore(endUtc) && nowUtc.isAfter(startUtc)) {
      final elapsed = nowUtc.difference(startUtc).inMinutes + 2;
      return elapsed < 5 ? 5 : elapsed;
    }
    return fullDurationMinutes;
  }
}

class ShortEpgInfo {
  final String nowTitle;
  final String nowTimeRange;
  final String nextTitle;
  final String nextTimeRange;
  final EpgProgramEntry? currentEntry;

  const ShortEpgInfo({
    this.nowTitle = '',
    this.nowTimeRange = '',
    this.nextTitle = '',
    this.nextTimeRange = '',
    this.currentEntry,
  });

  bool get hasAny => nowTitle.isNotEmpty || nextTitle.isNotEmpty;
}

enum ChannelSortMode {
  custom,
  az,
  za,
}

class GroupManagementResult {
  final List<String> groupOrder;
  final Map<String, String> groupAliases;
  final List<String> customGroups;
  final Set<String> hiddenGroups;
  final bool enableChannelReorder;
  final List<String> movieCategoryOrder;
  final List<String> seriesCategoryOrder;

  const GroupManagementResult({
    required this.groupOrder,
    required this.groupAliases,
    required this.customGroups,
    required this.hiddenGroups,
    required this.enableChannelReorder,
    required this.movieCategoryOrder,
    required this.seriesCategoryOrder,
  });
}

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> with WidgetsBindingObserver {
  static const String _prefsConfigKey = 'cobratv_config_v2';
  static const String _prefsChannelsKey = 'cobratv_channels_cache_v3';
  static const String _prefsRecentKey = 'cobratv_recent_v1';
  final List<Channel> _recentChannels = [];
  static const String _prefsGroupOrderKey = 'cobratv_group_order_v1';
  static const String _prefsGroupAliasesKey = 'cobratv_group_aliases_v1';
  static const String _prefsCustomGroupsKey = 'cobratv_custom_groups_v1';
  static const String _prefsCustomGroupMembersKey = 'cobratv_custom_group_members_v1';
  static const String _prefsHiddenGroupsKey = 'cobratv_hidden_groups_v1';
  static const String _prefsHiddenChannelsKey = 'cobratv_hidden_channels_v1';
  static const String _prefsChannelOrderKey = 'cobratv_channel_order_v1';
  static const String _prefsSortModeKey = 'cobratv_sort_mode_v1';
  static const String _prefsMovieCatOrderKey = 'cobratv_movie_cat_order_v1';
  static const String _prefsSeriesCatOrderKey = 'cobratv_series_cat_order_v1';

  IptvSourceConfig _config = const IptvSourceConfig();
  List<Channel> _allChannels = [];
  List<String> _allDiscoveredGroups = [];
  List<String> _visibleCategories = [tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales')];
  String _selectedCategory = tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales');
  String _searchQuery = '';
  bool _isLoading = false;
  bool _isUpdatingEpg = false;
  String? _errorMessage;

  List<String> _customGroupOrder = [];
  Map<String, String> _groupAliases = {};
  List<String> _customGroups = [];
  Map<String, List<String>> _customGroupMembers = {};
  Set<String> _hiddenGroups = {};
  Set<String> _hiddenChannels = {};
  Map<String, List<String>> _customChannelOrder = {};
  List<String> _movieCategoryOrder = [];
  List<String> _seriesCategoryOrder = [];
  ChannelSortMode _sortMode = ChannelSortMode.custom;
  bool _editChannelsMode = false;
  String? _movingChannelUrl;
  bool _showQuickChannelOverlay = false;
  int _quickOverlayIndex = 0;
  final FocusNode _quickOverlayFocusNode = FocusNode();
  final ScrollController _quickOverlayScrollCtrl = ScrollController();

  WebAdminServer? _webAdmin;
  String? _webAdminIp;
  static _HomeScreenState? _current;
  final Map<String, ShortEpgInfo> _epgCache = {};
  final Set<String> _epgInFlight = {};
  ShortEpgInfo _currentEpg = const ShortEpgInfo();

  bool _showOsdOverlay = false;
  Timer? _osdTimer;
  DateTime? _okKeyDownTime;

  late final Player _player;
  late final VideoController _videoController;
  Channel? _currentChannel;
  String? _currentStreamTitle;
  bool _isFullScreen = false;
  bool _isVodPlayback = false;
  VodSection? _lastVodSection;
  bool _isCatchupPlayback = false;
  String? _expDateText;
  int _playRequestId = 0;
  String _uiMode = 'auto';

  Future<void> _loadUiMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final m = prefs.getString('ui_mode') ?? 'auto';
      if (mounted && m != _uiMode) {
        setState(() => _uiMode = m);
      }
    } catch (_) {}
  }

  bool _isMobileLayout(BuildContext context) {
    if (_uiMode == 'tv') return false;
    if (_uiMode == 'mobile') return true;
    return MediaQuery.of(context).size.width < 900;
  }

  Widget _buildMobileLayout() {
    final channels = _filteredChannels;
    return Column(
      children: [
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          color: const Color(0xFF0F172A),
          child: Row(
            children: [
              const Expanded(
                child: Text(
                  'CobraTV',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.tv, color: Colors.white70),
                tooltip: tr('TV način', 'TV-Modus', 'TV mode', 'Modo TV'),
                onPressed: () async {
                  final prefs = await SharedPreferences.getInstance();
                  await prefs.setString('ui_mode', 'tv');
                  if (mounted) setState(() => _uiMode = 'tv');
                },
              ),
            ],
          ),
        ),
        Expanded(
          child: ListView.builder(
                  controller: _quickOverlayScrollCtrl,
                  itemExtent: 44.0,
                  physics: const AlwaysScrollableScrollPhysics(),
            itemCount: channels.length,
            itemBuilder: (ctx, i) {
              final ch = channels[i];
              final isPlaying = _currentChannel?.url == ch.url;
              return ListTile(
                leading: Text('.', style: const TextStyle(color: Colors.white54)),
                title: Text(
                  ch.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: isPlaying ? const Color(0xFF38BDF8) : Colors.white,
                    fontWeight: isPlaying ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
                trailing: const Icon(Icons.play_arrow, color: Colors.white54),
                onTap: () => _playChannel(ch, fullScreen: true),
              );
            },
          ),
        ),
      ],
    );
  }
  Timer? _liveWatchdogTimer;
  Duration _lastWatchdogPos = Duration.zero;
  int _watchdogStallCount = 0;
  DateTime _lastWatchdogReconnect = DateTime.fromMillisecondsSinceEpoch(0);

  void _startLiveWatchdog() {
    _liveWatchdogTimer?.cancel();
    _liveWatchdogTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (!mounted || _isVodPlayback || _isCatchupPlayback) return;
      final ch = _currentChannel;
      if (ch == null || !_player.state.playing) {
        _watchdogStallCount = 0;
        return;
      }
      final pos = _player.state.position;
      if (pos != _lastWatchdogPos) {
        _lastWatchdogPos = pos;
        _watchdogStallCount = 0;
        return;
      }
      _watchdogStallCount++;
      if (_watchdogStallCount >= 4) {
        final now = DateTime.now();
        if (now.difference(_lastWatchdogReconnect).inSeconds >= 20) {
          _lastWatchdogReconnect = now;
          _watchdogStallCount = 0;
          _playChannel(ch, fullScreen: _isFullScreen);
        }
      }
    });
  }
  double _subtitleFontSize = 54.0;

  @override
  void initState() {
    _current = this;
    super.initState();
    _loadUiMode();
    SharedPreferences.getInstance().then((prefs) { final saved = (prefs.getString('cobratv_extra_epg_url') ?? '').trim(); final u = saved.isEmpty ? _kDefaultExtraEpgUrls : saved; if (u.isNotEmpty) { if (mounted) setState(() => _isUpdatingEpg = true); extraEpgService.loadFromMultipleUrls(u)
        .timeout(const Duration(seconds: 90))
        .then((_) {
          if (!mounted) return;
          setState(() {
            _isUpdatingEpg = false;
            _epgCache.clear();
            _epgInFlight.clear();
          });
          _refreshEpgForVisibleChannels();
        })
        .catchError((_) {
          if (mounted) setState(() => _isUpdatingEpg = false);
        }); } });
    _startLiveWatchdog();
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
        bufferSize: 64 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    final platform = _player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty('hwdec', 'auto-safe');
      await platform.setProperty('cache', 'yes');
      await platform.setProperty('cache-secs', '15');
      await platform.setProperty('demuxer-max-bytes', '64MiB');
      await platform.setProperty('demuxer-max-back-bytes', '16MiB');
      await platform.setProperty(
        'stream-lavf-o',
        'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5',
      );
      await platform.setProperty('video-sync', 'audio');
      await platform.setProperty('framedrop', 'vo');
    }
    _videoController = VideoController(_player);

    if (_player.platform is NativePlayer) {
      final native = _player.platform as NativePlayer;
    final prefs = await SharedPreferences.getInstance();
      final savedHwdec = prefs.getString('hwdec_mode') ?? 'auto-safe';
    await native.setProperty('hwdec', savedHwdec);
    await native.setProperty('video-sync', 'audio');
    await native.setProperty('deinterlace', 'auto');
      await native.setProperty('vd-lavc-dr', 'no');
      await native.setProperty('framedrop', 'vo');
      await native.setProperty('cache', 'yes');
      await native.setProperty('cache-secs', '15');
      await native.setProperty('demuxer-max-bytes', '67108864');
      await native.setProperty('demuxer-max-back-bytes', '16777216');
      await native.setProperty('network-timeout', '15');
      await native.setProperty('reconnect', 'yes');
      await native.setProperty('reconnect-streamed', 'yes');
      await native.setProperty('audio-stream-silence', 'yes');
      await native.setProperty('audio-buffer', '0.2');
      await native.setProperty('demuxer-lavf-o', 'reconnect=1,reconnect_streamed=1,reconnect_delay_max=5');
    }
  }

  @override
  void dispose() {
    _vodProgressTimer?.cancel();
    _liveWatchdogTimer?.cancel();
    _osdTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _player.stop();
    _player.dispose();
    super.dispose();
  }

  void _triggerOsdBanner({bool toggleIfVisible = false}) {
    if (toggleIfVisible && _showOsdOverlay) {
      _osdTimer?.cancel();
      setState(() => _showOsdOverlay = false);
      return;
    }
    _osdTimer?.cancel();
    setState(() => _showOsdOverlay = true);
    _osdTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) {
        setState(() => _showOsdOverlay = false);
      }
    });
  }

  Future<void> _stopPlayback() async {
    _playRequestId++;
    _osdTimer?.cancel();
    await _player.stop();
    if (mounted) {
      setState(() {
        _currentChannel = null;
        _currentStreamTitle = null;
        _currentEpg = const ShortEpgInfo();
        _isFullScreen = false;
        _isVodPlayback = false;
        _isCatchupPlayback = false;
        _showOsdOverlay = false;
      });
    }
  }

  Future<void> _exitFullScreen() async {
    _osdTimer?.cancel();
    if (_isVodPlayback) {
    await _player.stop(); final backSection = _lastVodSection; _lastVodSection = null; setState(() { _isVodPlayback = false; _isFullScreen = false; _showOsdOverlay = false; }); if (mounted && backSection != null) { _openVodSection(backSection); }
    } else {
      setState(() {
        _isFullScreen = false;
        _showOsdOverlay = false;
      });
    }
  }

  Future<void> _confirmExitApp() async {
    final shouldExit = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Izlaz iz aplikacije'),
        content: const Text('Želite li zatvoriti CobraTV?'),
        actions: [
          TextButton(
            autofocus: true,
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Ostani'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Izađi', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (shouldExit == true) {
      await _stopPlayback();
      SystemNavigator.pop();
    }
  }

  Future<String?> _startWebAdminServer() async {
    _webAdmin = WebAdminServer();
    final ip = await _webAdmin!.start(
      getState: () => {
        'groups': _allDiscoveredGroups,
        'groupOrder': _customGroupOrder,
        'customGroups': _customGroups,
        'members': _customGroupMembers,
        'aliases': _groupAliases,
        'hiddenGroups': _hiddenGroups.toList(),
        'hiddenChannels': _hiddenChannels.toList(),
        'channels': _allChannels.map((c) => {'id': c.id, 'name': c.name, 'url': c.url, 'group': c.group, 'logo': c.logo}).toList(),
      },
      onAction: (form) async {
        final action = form['action'] ?? '';
        if (action == 'reorderGroups') {
          final order = (form['order'] ?? '').split('|').where((e) => e.isNotEmpty).toList();
          setState(() => _customGroupOrder = order);
        } else if (action == 'renameGroup') {
          final old = form['old'] ?? ''; final nw = form['new'] ?? '';
          if (old.isNotEmpty && nw.isNotEmpty) setState(() {
            _groupAliases[old] = nw;
            final i = _customGroupOrder.indexOf(old); if (i >= 0) _customGroupOrder[i] = nw;
            if (_customGroups.contains(old)) { _customGroups[_customGroups.indexOf(old)] = nw; _customGroupMembers[nw] = _customGroupMembers.remove(old) ?? []; }
          });
        } else if (action == 'addGroup') {
          final name = (form['name'] ?? '').trim();
          if (name.isNotEmpty) setState(() {
            if (!_customGroups.contains(name)) _customGroups.add(name);
            if (!_customGroupOrder.contains(name)) _customGroupOrder.add(name);
            _customGroupMembers.putIfAbsent(name, () => []);
          });
        } else if (action == 'deleteGroup') {
          final name = form['name'] ?? '';
          setState(() { _customGroups.remove(name); _customGroupOrder.remove(name); _customGroupMembers.remove(name); _hiddenGroups.remove(name); });
        } else if (action == 'moveChannel') {
          final url = form['url'] ?? ''; final from = form['from'] ?? ''; final to = form['to'] ?? '';
          setState(() {
            final list = List<String>.from(_customGroupMembers[from] ?? _allChannels.where((c) => c.group == from).map((c) => c.url).toList());
            list.remove(url);
            final dest = List<String>.from(_customGroupMembers[to] ?? []);
            if (!dest.contains(url)) dest.add(url);
            _customGroupMembers[from] = list; _customGroupMembers[to] = dest;
          });
        } else if (action == 'reorderChannels') {
          final group = form['group'] ?? '';
          final order = (form['order'] ?? '').split('|').where((e) => e.isNotEmpty).toList();
          setState(() => _customGroupMembers[group] = order);
        } else if (action == 'toggleHideChannel') {
          final url = form['url'] ?? '';
          setState(() { if (_hiddenChannels.contains(url)) _hiddenChannels.remove(url); else _hiddenChannels.add(url); });
        } else if (action == 'toggleHideGroup') {
          final g = form['group'] ?? '';
          setState(() { if (_hiddenGroups.contains(g)) _hiddenGroups.remove(g); else _hiddenGroups.add(g); });
        }
        await _persistCustomizations();
        if (mounted) setState(() {});
      },
    );
    _webAdminIp = ip;
    return ip;
  }

  Future<String?> _ensureWebAdmin() async {
    if (_webAdminIp != null) return _webAdminIp;
    return await _startWebAdminServer();
  }

  Future<void> _openWebAdminDialog() async {
    final ip = await _ensureWebAdmin();
    if (!mounted) return;
    if (ip == null) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Web server nije uspio (port zauzet?)')));
      return;
    }
    final url = 'http://$ip:8080';
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: Text(tr('Web Admin', 'Web-Admin', 'Web Admin', 'Admin Web')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            QrImageView(data: url, size: 220, backgroundColor: Colors.white),
            const SizedBox(height: 12),
            SelectableText(url, style: const TextStyle(color: Color(0xFF38BDF8), fontSize: 16)),
            const SizedBox(height: 6),
            Text(tr('Skeniraj QR ili upisi adresu na laptopu/mobitelu (isti WiFi)', 'QR scannen oder Adresse auf Laptop/Smartphone eingeben (gleiches WLAN)', 'Scan QR or enter the address on laptop/phone (same WiFi)', 'Escanea QR o escribe la direccion en portatil/movil (misma WiFi)'), textAlign: TextAlign.center),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: Text(tr('Zatvori', 'Schliessen', 'Close', 'Cerrar'))),
        ],
      ),
    );
  }
  Future<void> _loadSavedData() async {
    final prefs = await SharedPreferences.getInstance();
    final savedLang = prefs.getString('cobratv_lang');
    if (savedLang != null && ['hr', 'de', 'en', 'es'].contains(savedLang)) {
      appLang.value = savedLang;
    }

    final rawConfig = prefs.getString(_prefsConfigKey);
    if (rawConfig != null && rawConfig.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawConfig);
        if (decoded is Map<String, dynamic>) {
          _config = IptvSourceConfig.fromJson(decoded);
        }
      } catch (_) {}
    }

    _customGroupOrder = prefs.getStringList(_prefsGroupOrderKey) ?? [];
    _customGroups = prefs.getStringList(_prefsCustomGroupsKey) ?? [];
    _hiddenGroups = (prefs.getStringList(_prefsHiddenGroupsKey) ?? []).toSet();
    _hiddenChannels = (prefs.getStringList(_prefsHiddenChannelsKey) ?? []).toSet();
    _movieCategoryOrder = prefs.getStringList(_prefsMovieCatOrderKey) ?? [];
    _seriesCategoryOrder = prefs.getStringList(_prefsSeriesCatOrderKey) ?? [];

    final rawAliases = prefs.getString(_prefsGroupAliasesKey);
    if (rawAliases != null && rawAliases.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawAliases);
        if (decoded is Map) {
          _groupAliases = decoded.map(
            (k, v) => MapEntry(k.toString(), v.toString()),
          );
        }
      } catch (_) {}
    }

    final rawMembers = prefs.getString(_prefsCustomGroupMembersKey);
    if (rawMembers != null && rawMembers.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawMembers);
        if (decoded is Map) {
          _customGroupMembers = decoded.map(
            (k, v) => MapEntry(
              k.toString(),
              (v is List) ? v.map((e) => e.toString()).toList() : <String>[],
            ),
          );
        }
      } catch (_) {}
    }

    final rawChannelOrder = prefs.getString(_prefsChannelOrderKey);
    if (rawChannelOrder != null && rawChannelOrder.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawChannelOrder);
        if (decoded is Map) {
          _customChannelOrder = decoded.map(
            (k, v) => MapEntry(
              k.toString(),
              (v is List) ? v.map((e) => e.toString()).toList() : <String>[],
            ),
          );
        }
      } catch (_) {}
    }

    final savedSort = prefs.getString(_prefsSortModeKey);
    if (savedSort == 'az') {
      _sortMode = ChannelSortMode.az;
    } else if (savedSort == 'za') {
      _sortMode = ChannelSortMode.za;
    } else {
      _sortMode = ChannelSortMode.custom;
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

  Future<void> _persistCustomizations() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefsGroupOrderKey, _customGroupOrder);
    await prefs.setStringList(_prefsCustomGroupsKey, _customGroups);
    await prefs.setStringList(_prefsHiddenGroupsKey, _hiddenGroups.toList());
    await prefs.setStringList(_prefsHiddenChannelsKey, _hiddenChannels.toList());
    await prefs.setStringList(_prefsMovieCatOrderKey, _movieCategoryOrder);
    await prefs.setStringList(_prefsSeriesCatOrderKey, _seriesCategoryOrder);
    await prefs.setString(_prefsGroupAliasesKey, jsonEncode(_groupAliases));
    await prefs.setString(
      _prefsCustomGroupMembersKey,
      jsonEncode(_customGroupMembers),
    );
    await prefs.setString(
      _prefsChannelOrderKey,
      jsonEncode(_customChannelOrder),
    );
    final sortStr = _sortMode == ChannelSortMode.az
        ? 'az'
        : _sortMode == ChannelSortMode.za
            ? 'za'
            : 'custom';
    await prefs.setString(_prefsSortModeKey, sortStr);
  }

  String _displayGroupName(String rawGroup) {
    final alias = _groupAliases[rawGroup];
    if (alias != null && alias.trim().isNotEmpty) {
      return alias.trim();
    }
    return rawGroup;
  }

  bool _isCustomGroup(String groupId) => _customGroups.contains(groupId);

  List<String> _computeAllGroupsOrdered(List<Channel> channels) {
    final Set<String> discovered = {..._customGroups};
    for (final ch in channels) {
      if (ch.group.isNotEmpty) {
        discovered.add(ch.group);
      }
    }

    final List<String> ordered = [];
    for (final g in _customGroupOrder) {
      if (g != tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales') && discovered.contains(g)) {
        ordered.add(g);
      }
    }
    for (final g in discovered) {
      if (!ordered.contains(g)) {
        ordered.add(g);
      }
    }
    return ordered;
  }

  void _applyChannels(List<Channel> channels) {
    final allOrdered = _computeAllGroupsOrdered(channels);
    // "Svi kanali" na samom dnu stupca grupa (zahtjev #2)
    final visible = [
      ...allOrdered.where((g) => !_hiddenGroups.contains(g)),
      tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales'),
    ];

    setState(() {
      _allChannels = channels;
      _allDiscoveredGroups = allOrdered;
      _visibleCategories = visible;
      if (!_visibleCategories.contains(_selectedCategory)) {
        _selectedCategory = visible.first;
      }
      _errorMessage = null;
    });
  }

  Future<void> _moveChannelInCurrentGroup(Channel channel, int delta) async {
    final currentList = _filteredChannels;
    final idx = currentList.indexWhere((c) => c.url == channel.url);
    if (idx == -1) return;
    final target = idx + delta;
    if (target < 0 || target >= currentList.length) return;

    final reordered = List<Channel>.from(currentList);
    final moved = reordered.removeAt(idx);
    reordered.insert(target, moved);

    setState(() {
      _sortMode = ChannelSortMode.custom;
      _customChannelOrder[_selectedCategory] =
          reordered.map((c) => c.url).toList();
      if (_isCustomGroup(_selectedCategory)) {
        _customGroupMembers[_selectedCategory] =
            reordered.map((c) => c.url).toList();
      }
    });
    await _persistCustomizations();
  }

  /// Dijalog otvoren klikom na žuti folder: prikazuje i vlastite i ostale grupe (zahtjev #1)
  Future<void> _assignChannelToGroupsDialog(Channel channel) async {
    final allTargetGroups = _allDiscoveredGroups
        .where((g) => !_hiddenGroups.contains(g))
        .toList();

    if (allTargetGroups.isEmpty) return;

    final selectedSet = <String>{};
    for (final g in allTargetGroups) {
      final members = _customGroupMembers[g] ?? const <String>[];
      if (members.contains(channel.url) || g == channel.group) {
        selectedSet.add(g);
      }
    }

    String filterText = '';

    final saveFocusNode = FocusNode();
    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final visibleTargets = filterText.trim().isEmpty
              ? allTargetGroups
              : allTargetGroups
                  .where(
                    (g) => _displayGroupName(g)
                        .toLowerCase()
                        .contains(filterText.trim().toLowerCase()),
                  )
                  .toList();

          return AlertDialog(
            backgroundColor: const Color(0xFF0F172A),
            title: Text(
              'Grupe za: ${channel.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            content: SizedBox(
              width: 500,
              height: 420,
              child: Column(
                children: [
                  TextField(
                    decoration: InputDecoration(isDense: true, 
                      hintText: 'Filtriraj grupe...',
                      prefixIcon: const Icon(Icons.search, size: 18),
                      filled: true,
                      fillColor: const Color(0xFF1E293B),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide.none,
                      ),
                    ),
                    onChanged: (v) => setDialogState(() => filterText = v),
                  ),
                  const SizedBox(height: 8),
                  Expanded(
                    child: ListView.builder(
                      itemCount: visibleTargets.length,
                      itemBuilder: (_, i) {
                        final g = visibleTargets[i];
                        final isCustom = _isCustomGroup(g);
                        final checked = selectedSet.contains(g);
                        return Focus(canRequestFocus: false, onKeyEvent: (_, event) { if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.arrowRight) { saveFocusNode.requestFocus(); return KeyEventResult.handled; } return KeyEventResult.ignored; }, child: CheckboxListTile(
                          value: checked,
                          activeColor: const Color(0xFF2563EB),
                          secondary: Icon(
                            isCustom
                                ? Icons.folder_special
                                : Icons.folder_outlined,
                            color: isCustom
                                ? Colors.amber
                                : const Color(0xFF38BDF8),
                            size: 20,
                          ),
                          title: Text(
                            _displayGroupName(g),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: isCustom
                              ? const Text(
                                  'Vlastita grupa',
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: Colors.amber,
                                  ),
                                )
                              : null,
                          onChanged: (val) {
                            setDialogState(() {
                              if (val == true) {
                                selectedSet.add(g);
                              } else {
                                selectedSet.remove(g);
                              }
                            });
                          },
                        ));
                      },
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: const Text('Odustani'),
              ),
              ElevatedButton(
                focusNode: saveFocusNode,
                onPressed: () => Navigator.of(ctx).pop(true),
                child: const Text('Spremi'),
              ),
            ],
          );
        },
      ),
    );

    if (saved == true) {
      setState(() {
        for (final g in allTargetGroups) {
          final list = List<String>.from(_customGroupMembers[g] ?? []);
          if (selectedSet.contains(g)) {
            if (!list.contains(channel.url)) list.add(channel.url);
          } else {
            list.remove(channel.url);
          }
          _customGroupMembers[g] = list;
        }
      });
      await _persistCustomizations();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Raspored kanala po grupama je spremljen.')),
        );
      }
    }
  }

  void _cycleSortMode() {
    setState(() {
      if (_sortMode == ChannelSortMode.custom) {
        _sortMode = ChannelSortMode.az;
      } else if (_sortMode == ChannelSortMode.az) {
        _sortMode = ChannelSortMode.za;
      } else {
        _sortMode = ChannelSortMode.custom;
      }
    });
    _persistCustomizations();
  }

  String get _sortModeLabel {
    switch (_sortMode) {
      case ChannelSortMode.custom:
        return 'Sortiranje: Prilagođeno';
      case ChannelSortMode.az:
        return 'Sortiranje: A–Ž';
      case ChannelSortMode.za:
        return 'Sortiranje: Ž–A';
    }
  }

  Future<void> _saveConfig(IptvSourceConfig newConfig) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_prefsConfigKey, jsonEncode(newConfig.toJson()));
    _epgCache.clear();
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

  void _refreshEpgForVisibleChannels() {
    if (!extraEpgService.isLoaded) return;
    var changed = false;
    for (final ch in _filteredChannels) {
      final key = ch.id;
      if (key.isEmpty) continue;
      if (_epgCache.containsKey(key)) continue;
      final nn = extraEpgService.getNowAndNext(tvgId: ch.id, channelName: ch.name);
      final cur = nn.current;
      final nxt = nn.next;
      if (cur == null && nxt == null) continue;
      String hm(DateTime d) {
        final l = d.toLocal();
        return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
      }
      _epgCache[key] = ShortEpgInfo(
        nowTitle: cur?.title ?? '',
        nowTimeRange: cur != null ? '${hm(cur.start)} - ${hm(cur.stop)}' : '',
        nextTitle: nxt?.title ?? '',
        nextTimeRange: nxt != null ? '${hm(nxt.start)} - ${hm(nxt.stop)}' : '',
        currentEntry: cur == null ? null : EpgProgramEntry(
          title: cur.title,
          description: cur.description,
          startUtc: cur.start,
          endUtc: cur.stop,
          rawStartStr: cur.start.toIso8601String(),
        ),
      );
      changed = true;
    }
    if (changed && mounted) setState(() {});
  }

  String _decodeBase64Safe(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return '';
    try {
      final normalized = base64.normalize(trimmed);
      return utf8.decode(base64Decode(normalized), allowMalformed: true).trim();
    } catch (_) {
      return trimmed;
    }
  }

  DateTime? _parseEpgTimestampUtc(dynamic rawTs, dynamic rawDateStr) {
    final tsInt = int.tryParse(rawTs?.toString() ?? '');
    if (tsInt != null && tsInt > 1000000000) {
      return DateTime.fromMillisecondsSinceEpoch(tsInt * 1000, isUtc: true);
    }
    final dateStr = (rawDateStr?.toString() ?? '').trim();
    if (dateStr.isNotEmpty) {
      final parsed = DateTime.tryParse(dateStr.replaceFirst(' ', 'T'));
      if (parsed != null) return parsed.toUtc();
    }
    return null;
  }

  String _formatLocalHm(DateTime utcDt) {
    final localAdjusted =
        utcDt.toLocal().add(Duration(minutes: _config.epgOffsetMinutes));
    final hh = localAdjusted.hour.toString().padLeft(2, '0');
    final mm = localAdjusted.minute.toString().padLeft(2, '0');
    return '$hh:$mm';
  }

  String _formatLocalDayAndHm(DateTime utcDt) {
    final localAdjusted =
        utcDt.toLocal().add(Duration(minutes: _config.epgOffsetMinutes));
    final nowLocal = DateTime.now();
    final today = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
    final itemDay = DateTime(
      localAdjusted.year,
      localAdjusted.month,
      localAdjusted.day,
    );
    final diffDays = today.difference(itemDay).inDays;
    final hm =
        '${localAdjusted.hour.toString().padLeft(2, '0')}:${localAdjusted.minute.toString().padLeft(2, '0')}';

    if (diffDays == 0) return '${tr('Danas', 'Heute', 'Today', 'Hoy')} $hm';
    if (diffDays == 1) return 'Jučer $hm';
    if (diffDays == 2) return 'Prekjučer $hm';
    return '${localAdjusted.day.toString().padLeft(2, '0')}.${localAdjusted.month.toString().padLeft(2, '0')}. $hm';
  }

  /// Gradi ispravan Xtream timeshift URL:
  /// - Ako poslužitelj šalje `start` ("YYYY-MM-DD HH:MM:SS"), koristi točno vrijeme poslužitelja
  /// - Za trenutnu emisiju koja još traje računa proteklo vrijeme (elapsed + 2 min), inače cijelo trajanje
  String _buildXtreamArchiveUrl(Channel channel, EpgProgramEntry entry) {
    final server = _config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final user = Uri.encodeComponent(_config.xtreamUsername.trim());
    final pass = Uri.encodeComponent(_config.xtreamPassword.trim());

    final nowUtc = DateTime.now().toUtc();
    final duration = entry.effectiveArchiveDurationMinutes(nowUtc);

    String startFormatted = '';
    final raw = entry.rawStartStr.trim();
    final match = RegExp(r'^(\d{4}-\d{2}-\d{2})\s+(\d{2}):(\d{2})').firstMatch(raw);
    if (match != null) {
      startFormatted = '${match.group(1)}:${match.group(2)}-${match.group(3)}';
    } else {
      final dt = entry.startUtc;
      startFormatted =
          '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}:${dt.hour.toString().padLeft(2, '0')}-${dt.minute.toString().padLeft(2, '0')}';
    }

    return '$server/timeshift/$user/$pass/$duration/$startFormatted/${channel.id}.ts';
  }

  Future<List<EpgProgramEntry>> _fetchFullEpgTable(Channel channel) async {
    if (!_config.isXtream || !_config.isConfigured || channel.id.isEmpty) {
      return [];
    }
    final server = _config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final uri = Uri.parse('$server/player_api.php').replace(
      queryParameters: {
        'username': _config.xtreamUsername.trim(),
        'password': _config.xtreamPassword.trim(),
        'action': 'get_simple_data_table',
        'stream_id': channel.id,
      },
    );

    final res = await http.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return [];

    final decoded = jsonDecode(
      utf8.decode(res.bodyBytes, allowMalformed: true),
    );
    if (decoded is! Map<String, dynamic>) return [];
    final listings = decoded['epg_listings'];
    if (listings is! List) return [];

    final nowUtc = DateTime.now().toUtc();
    final cutoffUtc = nowUtc.subtract(const Duration(hours: 48));
    final List<EpgProgramEntry> entries = [];

    for (final item in listings) {
      if (item is! Map<String, dynamic>) continue;
      final rawStart = item['start']?.toString() ?? '';
      final startUtc = _parseEpgTimestampUtc(
        item['start_timestamp'],
        rawStart,
      );
      final endUtc = _parseEpgTimestampUtc(
        item['stop_timestamp'],
        item['end'],
      );
      if (startUtc == null || endUtc == null) continue;
      if (startUtc.isBefore(cutoffUtc) || startUtc.isAfter(nowUtc)) continue;

      final title = _decodeBase64Safe(item['title']?.toString() ?? '');
      final desc = _decodeBase64Safe(item['description']?.toString() ?? '');
      if (title.isEmpty) continue;

      entries.add(
        EpgProgramEntry(
          title: title,
          description: desc,
          startUtc: startUtc,
          endUtc: endUtc,
          rawStartStr: rawStart,
        ),
      );
    }

    entries.sort((a, b) => b.startUtc.compareTo(a.startUtc));
    return entries;
  }

  Future<ShortEpgInfo?> _fetchShortEpgFromApi(Channel channel) async {
    if (!_config.isXtream || !_config.isConfigured || channel.id.isEmpty) {
      return null;
    }
    if (_epgInFlight.contains(channel.id)) return _epgCache[channel.id];
    _epgInFlight.add(channel.id);
    if (extraEpgService.isLoaded) {
      final extProgs = extraEpgService.getProgramsForDay(
        tvgId: channel.id,
        channelName: channel.name,
        localDate: DateTime.now(),
      );
      if (extProgs.isNotEmpty) {
        final nowUtc = DateTime.now().toUtc();
        EpgProgram? cur;
        EpgProgram? nxt;
        for (final pr in extProgs) {
          if (pr.start.isBefore(nowUtc) && pr.stop.isAfter(nowUtc)) {
            cur = pr;
          } else if (pr.start.isAfter(nowUtc) && nxt == null) {
            nxt = pr;
          }
        }
        if (cur != null || nxt != null) {
          String fmtRange(EpgProgram? p) {
            if (p == null) return '';
            final s = p.start.toLocal();
            final e = p.stop.toLocal();
            final sH = s.hour.toString().padLeft(2, '0');
            final sM = s.minute.toString().padLeft(2, '0');
            final eH = e.hour.toString().padLeft(2, '0');
            final eM = e.minute.toString().padLeft(2, '0');
            return '$sH:$sM–$eH:$eM';
          }
          final info = ShortEpgInfo(
            nowTitle: cur?.title ?? '',
            nowTimeRange: fmtRange(cur),
            nextTitle: nxt?.title ?? '',
            nextTimeRange: fmtRange(nxt),
          );
          _epgCache[channel.id] = info;
          _epgInFlight.remove(channel.id);
          return info;
        }
      }
    }

    try {
      final server = _config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
      final uri = Uri.parse('$server/player_api.php').replace(
        queryParameters: {
          'username': _config.xtreamUsername.trim(),
          'password': _config.xtreamPassword.trim(),
          'action': 'get_short_epg',
          'stream_id': channel.id,
          'limit': '4',
        },
      );

      final res = await http.get(uri).timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;

      final decoded = jsonDecode(
        utf8.decode(res.bodyBytes, allowMalformed: true),
      );
      if (decoded is! Map<String, dynamic>) return null;
      final listings = decoded['epg_listings'];
      if (listings is! List || listings.isEmpty) {
        if (extraEpgService.isLoaded) {
          final extProgs = extraEpgService.getProgramsForDay(
            tvgId: channel.id,
            channelName: channel.name,
            localDate: DateTime.now(),
          );
          if (extProgs.isNotEmpty) {
            final nowUtc = DateTime.now().toUtc();
            EpgProgram? cur;
            EpgProgram? nxt;
            for (final pr in extProgs) {
              if (pr.start.isBefore(nowUtc) && pr.stop.isAfter(nowUtc)) {
                cur = pr;
              } else if (pr.start.isAfter(nowUtc) && nxt == null) {
                nxt = pr;
              }
            }
            if (cur != null || nxt != null) {
              final info = ShortEpgInfo(
                nowTitle: cur?.title ?? '',
                nextTitle: nxt?.title ?? '',
              );
              _epgCache[channel.id] = info;
              return info;
            }
          }
        }
        const emptyInfo = ShortEpgInfo();
        _epgCache[channel.id] = emptyInfo;
        return emptyInfo;
      }

      final nowUtc = DateTime.now().toUtc();
      Map<String, dynamic>? currentItem;
      Map<String, dynamic>? nextItem;

      for (int i = 0; i < listings.length; i++) {
        final item = listings[i];
        if (item is! Map<String, dynamic>) continue;
        final startUtc = _parseEpgTimestampUtc(
          item['start_timestamp'],
          item['start'],
        );
        final endUtc = _parseEpgTimestampUtc(
          item['stop_timestamp'],
          item['end'],
        );
        if (startUtc != null && endUtc != null) {
          if (!nowUtc.isBefore(startUtc) && nowUtc.isBefore(endUtc)) {
            currentItem = item;
            if (i + 1 < listings.length && listings[i + 1] is Map<String, dynamic>) {
              nextItem = listings[i + 1] as Map<String, dynamic>;
            }
            break;
          }
        }
      }

      if (currentItem == null && listings.first is Map<String, dynamic>) {
        currentItem = listings.first as Map<String, dynamic>;
        if (listings.length > 1 && listings[1] is Map<String, dynamic>) {
          nextItem = listings[1] as Map<String, dynamic>;
        }
      }

      String nowTitle = '';
      String nowRange = '';
      EpgProgramEntry? currentEntry;
      if (currentItem != null) {
        nowTitle = _decodeBase64Safe(currentItem['title']?.toString() ?? '');
        final rawStart = currentItem['start']?.toString() ?? '';
        final s = _parseEpgTimestampUtc(
          currentItem['start_timestamp'],
          rawStart,
        );
        final e = _parseEpgTimestampUtc(
          currentItem['stop_timestamp'],
          currentItem['end'],
        );
        if (s != null && e != null) {
          nowRange = '${_formatLocalHm(s)}–${_formatLocalHm(e)}';
          currentEntry = EpgProgramEntry(
            title: nowTitle,
            description: _decodeBase64Safe(
              currentItem['description']?.toString() ?? '',
            ),
            startUtc: s,
            endUtc: e,
            rawStartStr: rawStart,
          );
        }
      }

      String nextTitle = '';
      String nextRange = '';
      if (nextItem != null) {
        nextTitle = _decodeBase64Safe(nextItem['title']?.toString() ?? '');
        final s = _parseEpgTimestampUtc(
          nextItem['start_timestamp'],
          nextItem['start'],
        );
        final e = _parseEpgTimestampUtc(
          nextItem['stop_timestamp'],
          nextItem['end'],
        );
        if (s != null && e != null) {
          nextRange = '${_formatLocalHm(s)}–${_formatLocalHm(e)}';
        }
      }

      final info = ShortEpgInfo(
        nowTitle: nowTitle,
        nowTimeRange: nowRange,
        nextTitle: nextTitle,
        nextTimeRange: nextRange,
        currentEntry: currentEntry,
      );
      _epgCache[channel.id] = info;

      if (mounted) {
        setState(() {
          if (_currentChannel?.id == channel.id) {
            _currentEpg = info;
          }
        });
      }
      return info;
    } catch (_) {
      return null;
    } finally {
      _epgInFlight.remove(channel.id);
    }
  }

  Future<void> _loadShortEpgForChannel(Channel channel) async {
    if (!_config.isXtream || !_config.isConfigured || channel.id.isEmpty) {
      setState(() => _currentEpg = const ShortEpgInfo());
      return;
    }

    final cached = _epgCache[channel.id];
    if (cached != null) {
      setState(() => _currentEpg = cached);
    } else {
      setState(() => _currentEpg = const ShortEpgInfo());
    }

    await _fetchShortEpgFromApi(channel);
  }

  Future<void> _openChannelCatchupDialog(Channel channel) async {
    if (!_config.isXtream || !_config.isConfigured) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Vraćanje programa zahtijeva Xtream prijavu.'),
        ),
      );
      return;
    }

    if (!channel.hasArchive) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Kanal "${channel.name}" ne podržava vraćanje programa unatrag.',
          ),
        ),
      );
      return;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => const Center(child: CircularProgressIndicator()),
    );

    List<EpgProgramEntry> archiveItems = [];
    try {
      archiveItems = await _fetchFullEpgTable(channel);
    } catch (_) {}

    if (!mounted) return;
    Navigator.of(context).pop();

    final nowUtc = DateTime.now().toUtc();
    EpgProgramEntry? runningNow;
    for (final entry in archiveItems) {
      if (!nowUtc.isBefore(entry.startUtc) && nowUtc.isBefore(entry.endUtc)) {
        runningNow = entry;
        break;
      }
    }
    runningNow ??= _epgCache[channel.id]?.currentEntry;
    if (runningNow == null && archiveItems.isNotEmpty) {
      runningNow = archiveItems.first;
    }

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: Row(
          children: [
            const Icon(Icons.history, color: Color(0xFF38BDF8)),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                'TV Arhiva – ${channel.name}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
            ),
          ],
        ),
        content: SizedBox(
          width: 680,
          height: 460,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (runningNow != null) ...[
                ElevatedButton.icon(
                  autofocus: true,
                  onPressed: () {
                    Navigator.of(ctx).pop();
                    _playArchiveProgram(channel, runningNow!);
                  },
                  icon: const Icon(Icons.replay),
                  label: Text(
                    '${tr('Vrati trenutnu emisiju na početak', 'Aktuelle Sendung von Anfang an starten', 'Restart current show', 'Reiniciar programa actual')} (${_formatLocalHm(runningNow.startUtc)} – ${runningNow.title})',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 14,
                    ),
                  ),
                ),
                const SizedBox(height: 6),
              ],
              Text(
                tr('Emisije iz zadnja 2 dana (odaberite za reprodukciju):', 'Sendungen der letzten 2 Tage (zur Wiedergabe auswählen):', 'Shows from the last 2 days (select to play):', 'Programas de los últimos 2 días (seleccione para reproducir):'),
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.white70,
                ),
              ),
              const SizedBox(height: 8),
              Expanded(
                child: archiveItems.isEmpty
                    ? const Center(
                        child: Text(
                          'Poslužitelj nema popis EPG emisija za ovaj kanal.',
                          style: TextStyle(color: Colors.white60),
                        ),
                      )
                    : ListView.builder(
                        itemCount: archiveItems.length,
                        itemBuilder: (_, idx) {
                          final entry = archiveItems[idx];
                          final isCurrent = !nowUtc.isBefore(entry.startUtc) &&
                              nowUtc.isBefore(entry.endUtc);
                          return Card(
                            color: isCurrent
                                ? const Color(0xFF1E3A8A)
                                : const Color(0xFF111827),
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              leading: Icon(
                                isCurrent ? Icons.replay : Icons.history,
                                color: const Color(0xFF38BDF8),
                              ),
                              title: Text(
                                entry.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              subtitle: Text(
                                '${_formatLocalDayAndHm(entry.startUtc)} – ${_formatLocalHm(entry.endUtc)} (${entry.fullDurationMinutes} min)${isCurrent ? ' • ${tr('TRENUTNO IDE', 'LÄUFT GERADE', 'LIVE NOW', 'EN DIRECTO')}' : ''}',
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Colors.white70,
                                ),
                              ),
                              onTap: () {
                                Navigator.of(ctx).pop();
                                _playArchiveProgram(channel, entry);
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
    );
  }

  Future<void> _playArchiveProgram(
    Channel channel,
    EpgProgramEntry entry,
  ) async {
    final reqId = ++_playRequestId;
    final archiveUrl = _buildXtreamArchiveUrl(channel, entry);
    setState(() {
      _currentChannel = channel;
      _currentStreamTitle =
          '${channel.name} • ${entry.title} (${_formatLocalDayAndHm(entry.startUtc)})';
      _isVodPlayback = false;
      _isCatchupPlayback = true;
      _isFullScreen = true;
    });
    _triggerOsdBanner();
    await _player.stop();
    if (reqId != _playRequestId) return;

    // Brže pokretanje arhive (manji početni bafer za timeshift)
    if (_player.platform is NativePlayer) {
      await (_player.platform as NativePlayer).setProperty('cache-secs', '3');
    }
    await Future.delayed(const Duration(milliseconds: 150));
    try { await _player.open(Media(archiveUrl), play: true); } catch (_) {}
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

        final tvArchiveRaw =
            int.tryParse(item['tv_archive']?.toString() ?? '0') ?? 0;
        final tvArchiveDuration =
            int.tryParse(item['tv_archive_duration']?.toString() ?? '0') ?? 0;
        final hasArchive = tvArchiveRaw == 1 || tvArchiveDuration > 0;

        channels.add(
          Channel(
            id: streamId,
            name: name,
            group: group,
            logo: logo,
            url: url,
            hasArchive: hasArchive,
            archiveDays:
                tvArchiveDuration > 0 ? tvArchiveDuration : (hasArchive ? 2 : 0),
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
    final isCustom = _isCustomGroup(_selectedCategory);
    final assignedUrls =
        _customGroupMembers[_selectedCategory] ?? const <String>[];

    List<Channel> result = _allChannels.where((ch) {
      if (!_editChannelsMode && _hiddenChannels.contains(ch.url)) { return false; }
      if (_selectedCategory == tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales') && _hiddenGroups.contains(ch.group)) {
        return false;
      }

      if (isCustom) {
        if (!assignedUrls.contains(ch.url)) return false;
      } else if (_selectedCategory != tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales')) {
        final belongsNormally = ch.group == _selectedCategory;
        final belongsExtra = assignedUrls.contains(ch.url);
        if (!belongsNormally && !belongsExtra) return false;
      }

      if (q.isEmpty) return true;
      return ch.name.toLowerCase().contains(q) ||
          _displayGroupName(ch.group).toLowerCase().contains(q);
    }).toList();

    if (_sortMode == ChannelSortMode.az) {
      result.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } else if (_sortMode == ChannelSortMode.za) {
      result.sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
    } else {
      final savedUrls = _customChannelOrder[_selectedCategory] ??
          (isCustom ? assignedUrls : null);
      if (savedUrls != null && savedUrls.isNotEmpty) {
        final Map<String, int> rank = {};
        for (int i = 0; i < savedUrls.length; i++) {
          rank[savedUrls[i]] = i;
        }
        result.sort((a, b) {
          final ra = rank[a.url] ?? 999999;
          final rb = rank[b.url] ?? 999999;
          return ra.compareTo(rb);
        });
      }
    }

    return result;
  }

  String _cleanMovieTitle(String raw) {
    var s = raw;
    s = s.replaceAll(RegExp(r'^[A-Z]{2,3}\s*[\|\-:]\s*'), '');
    s = s.replaceAll(RegExp(r'\s*-\s*(19|20)\d{2}.*$'), '');
    s = s.replaceAll(RegExp(r'\s*\((19|20)\d{2}\).*$'), '');
    s = s.replaceAll(RegExp(r'\b(4K|UHD|FHD|HD|SD|1080p|720p|BLURAY|WEB-DL|HEVC)\b', caseSensitive: false), '');
    return s.trim();
  }

  Future<void> _showOnlineSubtitlesDialog() async {
    final rawTitle = _currentChannel?.name ?? '';
    final cleanTitle = _cleanMovieTitle(rawTitle);
    if (cleanTitle.isEmpty) return;

    showDialog(
      context: context,
      builder: (dlgCtx) {
        return AlertDialog(
          backgroundColor: const Color(0xFF0F172A),
          title: Text(
            ' ',
            style: const TextStyle(color: Colors.white, fontSize: 16),
          ),
          content: SizedBox(
            width: 420,
            height: 320,
            child: FutureBuilder<http.Response>(
              future: http.get(
                Uri.parse('https://rest.opensubtitles.org/search/query-'),
                headers: {'User-Agent': 'TemporaryUserAgent'},
              ),
              builder: (ctx, snap) {
                if (snap.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                if (snap.hasError || snap.data == null || snap.data!.statusCode != 200) {
                  return Center(
                    child: Text(
                      tr('Nije moguće dohvatiti titlove.', 'Untertitel konnten nicht geladen werden.', 'Could not fetch subtitles.', 'No se pudieron obtener subtítulos.'),
                      style: const TextStyle(color: Colors.white70),
                      textAlign: TextAlign.center,
                    ),
                  );
                }
                List<dynamic> items = [];
                try {
                  items = (jsonDecode(snap.data!.body) as List<dynamic>);
                } catch (_) {}
                if (items.isEmpty) {
                  return Center(
                    child: Text(
                      tr('Nema pronađenih titlova.', 'Keine Untertitel gefunden.', 'No subtitles found.', 'No se encontraron subtítulos.'),
                      style: const TextStyle(color: Colors.white70),
                    ),
                  );
                }
                final top = items.take(20).toList();
                return ListView.builder(
                  itemCount: top.length,
                  itemBuilder: (c, i) {
                    final item = top[i] as Map<String, dynamic>;
                    final lang = (item['LanguageName'] ?? item['ISO639'] ?? '').toString();
                    final name = (item['SubFileName'] ?? item['MovieReleaseName'] ?? 'Subtitle').toString();
                    final dlUrl = (item['SubDownloadLink'] ?? '').toString().replaceAll('.gz', '');
                    return ListTile(
                      dense: true,
                      leading: const Icon(Icons.subtitles, color: Color(0xFF38BDF8)),
                      title: Text(lang.isNotEmpty ? '[] ' : name, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white, fontSize: 13)),
                      onTap: () async {
                        if (dlUrl.isEmpty) return;
                        Navigator.of(dlgCtx).pop();
                        await _player.setSubtitleTrack(SubtitleTrack.uri(dlUrl, title: name, language: lang));
                      },
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dlgCtx).pop(),
              child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
            ),
          ],
        );
      },
    );
  }

  void _showTracksDialog() {
    showGeneralDialog(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Tracks',
      barrierColor: Colors.black38,
      transitionDuration: const Duration(milliseconds: 200),
      pageBuilder: (ctx, _, __) => Align(
        alignment: Alignment.centerRight,
        child: Material(
          color: const Color(0xE60B1120),
          child: Container(
            width: 360,
            height: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
            decoration: const BoxDecoration(
              border: Border(left: BorderSide(color: Colors.white24, width: 1)),
            ),
            child: StreamBuilder<Tracks>(
              stream: _player.stream.tracks,
              initialData: _player.state.tracks,
              builder: (context, snapTracks) {
                final tracks = snapTracks.data ?? _player.state.tracks;
                final audioTracks = tracks.audio.where((t) => t.id != 'auto' && t.id != 'no').toList();
                final subTracks = tracks.subtitle.where((t) => t.id != 'auto' && t.id != 'no').toList();
                return StreamBuilder<Track>(
                  stream: _player.stream.track,
                  initialData: _player.state.track,
                  builder: (context, snapActive) {
                    final active = snapActive.data ?? _player.state.track;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              tr('Audio i Titlovi', 'Audio & Untertitel', 'Audio & Subtitles', 'Audio y Subtítulos'),
                              style: const TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                            ),
                            IconButton(
                              icon: const Icon(Icons.close, color: Colors.white70),
                              onPressed: () => Navigator.of(ctx).pop(),
                            ),
                          ],
                        ),
                        const Divider(color: Colors.white24),
                        Expanded(
                          child: ListView(
                            children: [
                              const SizedBox(height: 6),
                              Text(
                                tr('Audio jezici', 'Audios', 'Audios', 'Audios'),
                                style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              const SizedBox(height: 6),
                              if (audioTracks.isEmpty)
                                Padding(
                                  padding: const EdgeInsets.symmetric(vertical: 8),
                                  child: Text(
                                    tr('Nema dodatnih audio traka', 'Keine weiteren Audiospuren', 'No extra audio tracks', 'Sin pistas de audio adicionales'),
                                    style: const TextStyle(color: Colors.white54, fontSize: 13),
                                  ),
                                ),
                              ...audioTracks.map((t) {
                                final label = [t.title, t.language].where((s) => s != null && s.isNotEmpty).join(' - ');
                                final isSel = t.id == active.audio.id;
                                return ListTile(
                                  dense: true,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  focusColor: Colors.white24,
                                  leading: Icon(
                                    isSel ? Icons.check : Icons.audiotrack,
                                    color: isSel ? const Color(0xFF22C55E) : Colors.white54,
                                  ),
                                  title: Text(
                                    label.isNotEmpty ? label : 'Audio ' + t.id,
                                    style: TextStyle(color: isSel ? Colors.white : Colors.white70, fontWeight: isSel ? FontWeight.bold : FontWeight.normal),
                                  ),
                                  onTap: () {
                                    _player.setAudioTrack(t);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              }),
                              const Divider(color: Colors.white24, height: 24),
                              Text(
                                tr('Titlovi / Prijevodi', 'Subtitles', 'Subtitles', 'Subtítulos'),
                                style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                              ),
                              const SizedBox(height: 6),
                              ListTile(
                                dense: true,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                focusColor: Colors.white24,
                                leading: Icon(
                                  active.subtitle.id == 'no' ? Icons.check : Icons.subtitles_off,
                                  color: active.subtitle.id == 'no' ? const Color(0xFF22C55E) : Colors.white54,
                                ),
                                title: Text(
                                  tr('Isključeni titlovi', 'Untertitel aus', 'Subtitles off', 'Subtítulos desactivados'),
                                  style: const TextStyle(color: Colors.white),
                                ),
                                onTap: () {
                                  _player.setSubtitleTrack(SubtitleTrack.no());
                                  Navigator.of(ctx).pop();
                                },
                              ),
                              if (subTracks.isEmpty)
                                ListTile(
                                  dense: true,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  focusColor: Colors.white24,
                                  leading: const Icon(Icons.cloud_download, color: Color(0xFF38BDF8)),
                                  title: Text(
                                    tr('Preuzmi titlove online', 'Untertitel online laden', 'Download subtitles online', 'Descargar subtítulos online'),
                                    style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.w600),
                                  ),
                                  onTap: () {
                                    Navigator.of(ctx).pop();
                                    _showOnlineSubtitlesDialog();
                                  },
                                ),
                              ...subTracks.map((t) {
                                final label = [t.title, t.language].where((s) => s != null && s.isNotEmpty).join(' - ');
                                final isSel = t.id == active.subtitle.id;
                                return ListTile(
                                  dense: true,
                                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                                  focusColor: Colors.white24,
                                  leading: Icon(
                                    isSel ? Icons.check : Icons.subtitles,
                                    color: isSel ? const Color(0xFF22C55E) : Colors.white54,
                                  ),
                                  title: Text(
                                    label.isNotEmpty ? label : 'Subtitle ' + t.id,
                                    style: TextStyle(color: isSel ? Colors.white : Colors.white70, fontWeight: isSel ? FontWeight.bold : FontWeight.normal),
                                  ),
                                  onTap: () {
                                    _player.setSubtitleTrack(t);
                                    Navigator.of(ctx).pop();
                                  },
                                );
                              }),
                    const Divider(color: Colors.white24, height: 24),
                    Text(
                      tr('Veličina titlova', 'Untertitelgröße', 'Subtitle size', 'Tamaño de subtítulos'),
                      style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold, fontSize: 14),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [24.0, 34.0, 44.0, 54.0].map((sz) {
                        final isSel = (_subtitleFontSize - sz).abs() < 1;
                        return ChoiceChip(
                          label: Text(sz.toInt().toString()),
                          selected: isSel,
                          selectedColor: const Color(0xFF22C55E),
                          backgroundColor: Colors.white12,
                          labelStyle: TextStyle(color: isSel ? Colors.black : Colors.white, fontWeight: FontWeight.bold),
                          onSelected: (_) {
                            setState(() => _subtitleFontSize = sz);
                            Navigator.of(ctx).pop();
                          },
                        );
                      }).toList(),
                    ),
                            ],
                          ),
                        ),
                      ],
                    );
                  },
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  void _showRecentChannelsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: Text(
          tr('Zadnjih 5 kanala', 'Letzte 5 Kanäle', 'Last 5 channels', 'Últimos 5 canales'),
          style: const TextStyle(color: Colors.white),
        ),
        content: SizedBox(
          width: 420,
          child: _recentChannels.isEmpty
              ? Text(
                  tr('Nema otvorenih kanala.', 'Noch keine Kanäle geöffnet.', 'No recent channels yet.', 'Aún no hay canales recientes.'),
                  style: const TextStyle(color: Colors.white70),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: _recentChannels.map((ch) => ListTile(
                    leading: ch.logo.isNotEmpty
                        ? ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: Image.network(
                              ch.logo,
                              width: 44,
                              height: 32,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) => const Icon(Icons.tv, color: Color(0xFF38BDF8)),
                            ),
                          )
                        : const Icon(Icons.tv, color: Color(0xFF38BDF8)),
                    title: Text(ch.name, style: const TextStyle(color: Colors.white)),
                    onTap: () {
                      Navigator.of(ctx).pop();
                      _playChannel(ch);
                    },
                  )).toList(),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
          ),
        ],
      ),
    );
  }

  Future<void> _playChannel(Channel channel, {bool fullScreen = false}) async {
    final reqId = ++_playRequestId;
    setState(() {
      _currentChannel = channel;
      _currentStreamTitle = channel.name;
      _recentChannels.removeWhere((c) => c.url == channel.url);
      _recentChannels.insert(0, channel);
      if (_recentChannels.length > 5) _recentChannels.removeLast();
      _isVodPlayback = false;
      _isCatchupPlayback = false;
      if (fullScreen) _isFullScreen = true;
    });
    if (fullScreen || _isFullScreen) {
      _triggerOsdBanner();
    }
    _loadShortEpgForChannel(channel);
    await _player.stop();
    if (reqId != _playRequestId) return;
    if (_player.platform is NativePlayer) {
      final np = _player.platform as NativePlayer;
        await np.setProperty('cache-secs', '15');
        await np.setProperty('cache-on-disk', 'no');
        await np.setProperty('demuxer-readahead-secs', '15');
        await np.setProperty('network-timeout', '15');
        await np.setProperty('reconnect', 'yes');
        await np.setProperty('reconnect-streamed', 'yes');
        await np.setProperty('reconnect-delay-max', '5');
        await np.setProperty('demuxer-lavf-probesize', '524288');
        await np.setProperty('demuxer-lavf-analyzeduration', '1.0');
    }
    await Future.delayed(const Duration(milliseconds: 150));
    try { await _player.open(Media(channel.url), play: true); } catch (_) {}
  }

  Timer? _vodProgressTimer;
  String? _currentVodUrl;

  String _formatVodTime(int totalSeconds) {
    final d = Duration(seconds: totalSeconds);
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  String _vodPosKey(String url) => 'vod_pos_${url.hashCode}';

  void _startVodProgressSaver(String url) {
    _vodProgressTimer?.cancel();
    _currentVodUrl = url;
    _vodProgressTimer = Timer.periodic(const Duration(seconds: 5), (_) async {
      if (!mounted || !_isVodPlayback || _currentVodUrl != url) return;
      final pos = _player.state.position.inSeconds;
      final dur = _player.state.duration.inSeconds;
      if (pos > 15 && (dur <= 0 || pos < dur - 30)) {
        try {
          final prefs = await SharedPreferences.getInstance();
          await prefs.setInt(_vodPosKey(url), pos);
        } catch (_) {}
      }
    });
  }

  Future<void> _playVodUrl(String url, String title) async {
    final reqId = ++_playRequestId;
    int resumeSeconds = 0;
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getInt(_vodPosKey(url)) ?? 0;
      if (saved > 15 && mounted) {
        final formatted = _formatVodTime(saved);
        final shouldResume = await showDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(tr('Nastaviti gledanje?', 'Weiterschauen?', 'Continue watching?', '¿Continuar viendo?')),
            content: Text(
              tr(
                'Želite li nastaviti gledanje od $formatted?',
                'Möchten Sie ab $formatted weiterschauen?',
                'Do you want to continue watching from $formatted?',
                '¿Desea continuar viendo desde $formatted?',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: Text(tr('Počni ispočetka', 'Von vorne', 'Start over', 'Empezar de nuevo')),
              ),
              ElevatedButton(
                autofocus: true,
                onPressed: () => Navigator.pop(ctx, true),
                child: Text(tr('Nastavi', 'Fortsetzen', 'Resume', 'Continuar')),
              ),
            ],
          ),
        );
        if (shouldResume == null || !mounted || reqId != _playRequestId) return;
        if (shouldResume) {
          resumeSeconds = saved;
        } else {
          await prefs.remove(_vodPosKey(url));
        }
      }
    } catch (_) {}

    setState(() {
      _currentChannel = null;
      _currentStreamTitle = title;
      _currentEpg = const ShortEpgInfo();
      _isVodPlayback = true;
      _isCatchupPlayback = false;
      _isFullScreen = true;
    });
    _triggerOsdBanner();
    try { await _player.stop(); } catch (_) {}
    if (reqId != _playRequestId || !mounted) return;
    await Future.delayed(const Duration(milliseconds: 100));
    if (reqId != _playRequestId || !mounted) return;
    try {
      await _player.open(Media(url), play: true);
      if (resumeSeconds > 0) {
        await Future.delayed(const Duration(milliseconds: 700));
        if (reqId == _playRequestId && mounted) {
          await _player.seek(Duration(seconds: resumeSeconds));
        }
      }
    } catch (_) {}
    if (reqId == _playRequestId && mounted) {
      _startVodProgressSaver(url);
    }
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

  Future<void> _seekRelativeSeconds(int seconds) async {
    if (!_isCatchupPlayback && !_isVodPlayback) return;
    final pos = _player.state.position;
    final target = pos + Duration(seconds: seconds);
    await _player.seek(target.isNegative ? Duration.zero : target);
    _triggerOsdBanner();
  }

  Future<void> _openSettings() async {
    final result = await Navigator.of(context).push<SettingsPageOutcome>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          initialConfig: _config,
          allGroups: _allDiscoveredGroups,
          groupAliases: Map<String, String>.from(_groupAliases),
          onEditChannelsModeChanged: (v) { if (mounted) setState(() { _editChannelsMode = v; if (!v) _movingChannelUrl = null; }); },
          customGroups: List<String>.from(_customGroups),
          hiddenGroups: Set<String>.from(_hiddenGroups),
          editChannelsMode: _editChannelsMode,
          movieCategoryOrder: List<String>.from(_movieCategoryOrder),
          seriesCategoryOrder: List<String>.from(_seriesCategoryOrder),
        ),
      ),
    );
    if (result != null) {
      setState(() {
        _customGroupOrder = result.groupManagement.groupOrder;
        _groupAliases = result.groupManagement.groupAliases;
        _customGroups = result.groupManagement.customGroups;
        _hiddenGroups = result.groupManagement.hiddenGroups;
        _editChannelsMode = result.groupManagement.enableChannelReorder;
        _movieCategoryOrder = result.groupManagement.movieCategoryOrder;
        _seriesCategoryOrder = result.groupManagement.seriesCategoryOrder;
        _customGroupMembers.removeWhere((key, _) => !_customGroups.contains(key) && !_allDiscoveredGroups.contains(key));
      });
      await _persistCustomizations();

      if (result.configChanged) {
        await _saveConfig(result.config);
      } else {
        _applyChannels(_allChannels);
      }
    }
  }

  void _openVodSection(VodSection section) {
    _lastVodSection = section;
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
          categoryOrder: section == VodSection.movies
              ? _movieCategoryOrder
              : _seriesCategoryOrder,
          onPlayStream: _playVodUrl,
        ),
      ),
    );
  }

  void _scrollQuickOverlayToIndex(int index) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_quickOverlayScrollCtrl.hasClients) return;
      const double itemExtent = 44.0;
      final double targetOffset = (index * itemExtent) - 88.0;
      final double clamped = targetOffset.clamp(
        0.0,
        _quickOverlayScrollCtrl.position.maxScrollExtent,
      );
      _quickOverlayScrollCtrl.animateTo(
        clamped,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }
  Widget _buildQuickChannelOverlay() {
    final groupName = _currentChannel?.group ?? _selectedCategory;
    final channels = _currentChannel == null
        ? _filteredChannels
        : _allChannels.where((c) => c.group == _currentChannel!.group).toList();
    if (channels.isEmpty) return const SizedBox.shrink();
    final safeIdx = _quickOverlayIndex.clamp(0, channels.length - 1);
    return Positioned(
      top: 0,
      bottom: 0,
      left: 0,
      width: MediaQuery.of(context).size.width * 0.33,
      child: Focus(
      focusNode: _quickOverlayFocusNode,
      autofocus: true,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent || event is KeyRepeatEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              final nextIdx = (safeIdx + 1) % channels.length; setState(() => _quickOverlayIndex = nextIdx); _scrollQuickOverlayToIndex(nextIdx);
              WidgetsBinding.instance.addPostFrameCallback((_) { _quickOverlayFocusNode.requestFocus(); _scrollQuickOverlayToIndex(_quickOverlayIndex); });
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
              final prevIdx = (safeIdx - 1 + channels.length) % channels.length; setState(() => _quickOverlayIndex = prevIdx); _scrollQuickOverlayToIndex(prevIdx);
              WidgetsBinding.instance.addPostFrameCallback((_) { _quickOverlayFocusNode.requestFocus(); _scrollQuickOverlayToIndex(_quickOverlayIndex); });
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter) {
              final target = channels[safeIdx];
              setState(() => _showQuickChannelOverlay = false);
              _playChannel(target);
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.escape ||
                event.logicalKey == LogicalKeyboardKey.goBack ||
                event.logicalKey == LogicalKeyboardKey.arrowLeft ||
                event.logicalKey == LogicalKeyboardKey.arrowRight) {
              setState(() => _showQuickChannelOverlay = false);
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: Container(
          color: Colors.black.withValues(alpha: 0.72),
          padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                child: Text(
                  groupName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.amberAccent,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const Divider(color: Colors.white24, height: 12),
              Expanded(
                child: ListView.builder(
                  controller: _quickOverlayScrollCtrl,
                  itemExtent: 44.0,
                  physics: const AlwaysScrollableScrollPhysics(),
                  itemCount: channels.length,
                  itemBuilder: (context, i) {
                    final ch = channels[i];
                    final isSelected = i == safeIdx;
                    final isPlayingNow = _currentChannel?.url == ch.url;
                    return InkWell(
                      onTap: () {
                        setState(() => _showQuickChannelOverlay = false);
                        _playChannel(ch);
                      },
                      child: Container(
                        margin: const EdgeInsets.symmetric(vertical: 2),
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? Colors.blueAccent.withValues(alpha: 0.55)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(8),
                          border: isSelected
                              ? Border.all(color: Colors.white70, width: 1.2)
                              : null,
                        ),
                        child: Row(
                          children: [
                            Text(
                              '\.',
                              style: const TextStyle(color: Colors.white60, fontSize: 13),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                ch.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: isPlayingNow ? Colors.amberAccent : Colors.white,
                                  fontSize: 14,
                                  fontWeight: isPlayingNow || isSelected ? FontWeight.bold : FontWeight.normal,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFullScreenOsdBanner() {
    final now = DateTime.now();
    final clockText =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';

    return Positioned(
      left: 28,
      right: 28,
      bottom: 28,
      child: AnimatedOpacity(
        opacity: _showOsdOverlay ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 220),
        child: IgnorePointer(
          ignoring: !_showOsdOverlay,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
            decoration: BoxDecoration(
              color: const Color(0xFF0F172A).withValues(alpha: 0.92),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: const Color(0xFF38BDF8).withValues(alpha: 0.6),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.6),
                  blurRadius: 16,
                ),
              ],
            ),
            child: Row(
              children: [
                if (_currentChannel != null &&
                    _currentChannel!.logo.isNotEmpty) ...[
                  Image.network(
                    _currentChannel!.logo,
                    width: 48,
                    height: 48,
                    fit: BoxFit.contain,
                    errorBuilder: (_, __, ___) =>
                        const Icon(Icons.tv, size: 40, color: Color(0xFF38BDF8)),
                  ),
                  const SizedBox(width: 16),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_isVodPlayback || _isCatchupPlayback)
                        StreamBuilder<Duration>(
                          stream: _player.stream.duration,
                          initialData: _player.state.duration,
                          builder: (context, durSnap) {
                            final total = durSnap.data ?? Duration.zero;
                            return StreamBuilder<Duration>(
                              stream: _player.stream.position,
                              initialData: _player.state.position,
                              builder: (context, posSnap) {
                                final pos = posSnap.data ?? Duration.zero;
                                final maxMs = total.inMilliseconds > 0
                                    ? total.inMilliseconds.toDouble()
                                    : 1.0;
                                final valMs = pos.inMilliseconds
                                    .toDouble()
                                    .clamp(0.0, maxMs);
                                String fmt(Duration d) {
                                  final h = d.inHours;
                                  final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
                                  final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
                                  return h > 0 ? '$h:$m:$s' : '$m:$s';
                                }
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 6),
                                  child: Row(
                                    children: [
                                      Text(
                                        fmt(pos),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Color(0xFF38BDF8),
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      Expanded(
                                        child: SliderTheme(
                                          data: SliderTheme.of(context).copyWith(
                                            trackHeight: 4,
                                            thumbShape: const RoundSliderThumbShape(
                                              enabledThumbRadius: 7,
                                            ),
                                            overlayShape: const RoundSliderOverlayShape(
                                              overlayRadius: 14,
                                            ),
                                            activeTrackColor: const Color(0xFF38BDF8),
                                            inactiveTrackColor: Colors.white24,
                                            thumbColor: Colors.white,
                                          ),
                                          child: Slider(
                                            value: valMs,
                                            min: 0.0,
                                            max: maxMs,
                                            onChanged: total.inMilliseconds > 0
                                                ? (v) {
                                                    _triggerOsdBanner();
                                                    _player.seek(
                                                      Duration(milliseconds: v.round()),
                                                    );
                                                  }
                                                : null,
                                          ),
                                        ),
                                      ),
                                      Text(
                                        fmt(total),
                                        style: const TextStyle(
                                          fontSize: 12,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              },
                            );
                          },
                        ),
                      Row(
                        children: [
                          if (_isCatchupPlayback) ...[
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.amber.withValues(alpha: 0.25),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: const Text(
                                'ARHIVA',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.amber,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              _currentStreamTitle ?? '',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.white,
                              ),
                            ),
                          ),
                          if (_currentChannel != null) ...[
                            const SizedBox(width: 10),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 3,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF1E3A8A),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _displayGroupName(_currentChannel!.group),
                                style: const TextStyle(
                                  fontSize: 12,
                                  color: Color(0xFF93C5FD),
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (!_isCatchupPlayback && _currentEpg.hasAny) ...[
                        const SizedBox(height: 6),
                        if (_currentEpg.nowTitle.isNotEmpty)
                          Text(
                            '\ (${_currentEpg.nowTimeRange}): ${_currentEpg.nowTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              color: Color(0xFF38BDF8),
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        if (_currentEpg.nextTitle.isNotEmpty)
                          Text(
                            '\ (${_currentEpg.nextTimeRange}): ${_currentEpg.nextTitle}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13,
                              color: Colors.white70,
                            ),
                          ),
                      ] else if (_isCatchupPlayback) ...[
                        const SizedBox(height: 6),
                        const Text(
                          'Strelica lijevo/desno: -30s / +30s  |  Dugi OK: Arhiva',
                          style: TextStyle(fontSize: 12, color: Colors.white70),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 16),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: const Icon(Icons.subtitles, color: Colors.white, size: 22),
                          tooltip: tr('Audio i Titlovi', 'Audio & Untertitel', 'Audio & Subtitles', 'Audio y Subtítulos'),
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          onPressed: _showTracksDialog,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          clockText,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _currentChannel?.hasArchive == true
                          ? 'OK: Info  |  Dugi OK: Arhiva'
                          : 'OK: Info  |  Nazad: Popis',
                      style: const TextStyle(fontSize: 11, color: Colors.white54),
                    ),
                  ],
                ),
              ],
            ),
          ),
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
          focusNode: _showQuickChannelOverlay ? FocusNode() : (FocusNode()..requestFocus()),
          autofocus: !_showQuickChannelOverlay,
            onKeyEvent: (event) {
              if (event.logicalKey == LogicalKeyboardKey.select ||
                  event.logicalKey == LogicalKeyboardKey.enter) {
                if (event is KeyDownEvent) {
                  _okKeyDownTime ??= DateTime.now();
                } else if (event is KeyUpEvent) {
                  final downAt = _okKeyDownTime;
                  _okKeyDownTime = null;
                  final heldMs = downAt == null
                      ? 0
                      : DateTime.now().difference(downAt).inMilliseconds;
                  if (heldMs >= 550 && _currentChannel != null) {
                    _openChannelCatchupDialog(_currentChannel!);
                  } else {
                    _triggerOsdBanner(toggleIfVisible: true);
                  }
                }
                return;
              }

              if (event is! KeyDownEvent) return;
          if (false) {
            // Back tipku sada obrađuje isključivo PopScope (bez duplog klika)
            // _exitFullScreen();
              } else if (event.logicalKey == LogicalKeyboardKey.info) {
                _triggerOsdBanner(toggleIfVisible: true);
          } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            if (_isVodPlayback || _isCatchupPlayback) {
              _seekRelativeSeconds(-30);
            } else {
              _switchChannelRelative(-1);
            }
          } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            if (_isVodPlayback || _isCatchupPlayback) {
              _seekRelativeSeconds(30);
            } else {
              _switchChannelRelative(1);
            }
          } else if (event.logicalKey == LogicalKeyboardKey.channelUp) {
            _switchChannelRelative(-1);
          } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            _showTracksDialog();
              } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                if (!_showQuickChannelOverlay) {
                  final groupChannels = _currentChannel == null
                      ? _filteredChannels
                      : _allChannels.where((c) => c.group == _currentChannel!.group).toList();
                  final curIdx = _currentChannel == null
                      ? 0
                      : groupChannels.indexWhere((c) => c.url == _currentChannel!.url);
                  setState(() {
                    _quickOverlayIndex = curIdx >= 0 ? curIdx : 0;
                    _showQuickChannelOverlay = true;
          WidgetsBinding.instance.addPostFrameCallback((_) { _quickOverlayFocusNode.requestFocus(); _scrollQuickOverlayToIndex(_quickOverlayIndex); });
                  });
                } else {
                  setState(() => _showQuickChannelOverlay = false);
                }
          } else if (event.logicalKey == LogicalKeyboardKey.channelDown) {
            _switchChannelRelative(1);
              }
            },
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _triggerOsdBanner(toggleIfVisible: true),
              onLongPress: () {
                if (_currentChannel != null) {
                  _openChannelCatchupDialog(_currentChannel!);
                }
              },
              child: Stack(
                children: [
                  Center(
                    child: Transform.scale(scaleY: 1.0, child: Video(
                      controller: _videoController,
                      controls: NoVideoControls,
                subtitleViewConfiguration: SubtitleViewConfiguration(style: TextStyle(fontSize: _subtitleFontSize, fontWeight: FontWeight.w500, color: Colors.white, backgroundColor: const Color(0xAA000000)), textAlign: TextAlign.center, padding: const EdgeInsets.all(24)),
                    )),
                  ),
                  _buildFullScreenOsdBanner(),
                    if (_showQuickChannelOverlay) _buildQuickChannelOverlay(),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final visibleChannels = _filteredChannels;

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          final allCat = tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales');
          if (_showQuickChannelOverlay) {
            setState(() => _showQuickChannelOverlay = false);
          } else if (_showOsdOverlay) {
            setState(() => _showOsdOverlay = false);
          } else if (_isFullScreen) {
            _exitFullScreen();
          } else if (_isVodPlayback || _isCatchupPlayback) {
            _player.stop();
            setState(() {
              _isVodPlayback = false;
              _isCatchupPlayback = false;
            });
          } else if (Navigator.of(context).canPop()) {
            Navigator.of(context).pop();
          } else if (_editChannelsMode) {
            setState(() => _editChannelsMode = false);
          } else if (_searchQuery.isNotEmpty) {
            setState(() => _searchQuery = '');
          } else if (_selectedCategory != allCat) {
            setState(() => _selectedCategory = allCat);
          } else {
            _confirmExitApp();
          }
        }
      },
      child: Scaffold(
        body: Stack(children: [SafeArea(
          child: _isMobileLayout(context)
              ? _buildMobileLayout()
              : Row(
            children: [
              // 1. STUPAC: Kaligrafski logo CobraTV, ikona Postavki, Filmovi/Serije i Grupe
              Container(
                width: 280,
                color: const Color(0xFF0F172A),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              _TvFocusableVodPillButton(
                                icon: Icons.movie_outlined,
                                label: tr('Filmovi', 'Filme', 'Movies', 'Películas'),
                                onTap: () => _openVodSection(VodSection.movies),
                              ),
                              const SizedBox(height: 8),
                                _TvFocusableVodPillButton(
                                  icon: Icons.video_library_outlined,
                                  label: tr('Serije', 'Serien', 'Series', 'Series'),
                                  onTap: () => _openVodSection(VodSection.series),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () {
                            showDialog(
                              context: context,
                              builder: (ctx) => AlertDialog(
                                backgroundColor: const Color(0xFF0F172A),
          title: Text(tr('Cobra 71 TV – Podaci liste', 'Cobra 71 TV – Listendaten', 'Cobra 71 TV – Playlist info', 'Cobra 71 TV – Datos de lista')),
                                content: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                        Text(': CobraTV $kAppVersion', style: const TextStyle(fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
              Text('${tr('Korisnik', 'Benutzer', 'User', 'Usuario')}: ${_config.isXtream ? _config.xtreamUsername : 'M3U lista'}'),
                                    const SizedBox(height: 6),
                                    Text('Server: ${_config.isXtream ? _config.xtreamServer : 'URL poveznica'}'),
                                    const SizedBox(height: 6),
                                    Text(tr('Učitano kanala: ', 'Geladene Kanäle: ', 'Loaded channels: ', 'Canales cargados: ') + _allChannels.length.toString()),
                      const SizedBox(height: 6),
                      if (_config.isXtream)
                        FutureBuilder<http.Response>(
                          future: http.get(
                            Uri.parse('${_config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '')}/player_api.php').replace(
                              queryParameters: {
                                'username': _config.xtreamUsername.trim(),
                                'password': _config.xtreamPassword.trim(),
                              },
                            ),
                          ).timeout(const Duration(seconds: 8)),
                          builder: (ctx, snap) {
                            String txt = tr('Učitavanje...', 'Wird geladen...', 'Loading...', 'Cargando...');
                            if (snap.hasData && snap.data!.statusCode == 200) {
                              try {
                                final data = jsonDecode(snap.data!.body);
                                final exp = data['user_info']?['exp_date']?.toString();
                                if (exp == null || exp.isEmpty || exp == 'null' || exp == '0') {
                                  txt = tr('Neograničeno', 'Unbegrenzt', 'Unlimited', 'Ilimitado');
                                } else {
                                  final sec = int.tryParse(exp);
                                  if (sec != null) {
                                    final dt = DateTime.fromMillisecondsSinceEpoch(sec * 1000).toLocal();
                                    final d = dt.day.toString().padLeft(2, '0');
                                    final m = dt.month.toString().padLeft(2, '0');
                                    final h = dt.hour.toString().padLeft(2, '0');
                                    final min = dt.minute.toString().padLeft(2, '0');
                                    txt = '$d.$m.${dt.year}. $h:$min';
                                  } else {
                                    txt = exp;
                                  }
                                }
                              } catch (_) {
                                txt = tr('Nedostupno', 'Nicht verfügbar', 'Unavailable', 'No disponible');
                              }
                            } else if (snap.hasError) {
                              txt = tr('Greška pri dohvaćanju', 'Fehler beim Abrufen', 'Error fetching', 'Error al obtener');
                            }
                            return Text(
                              '$txt',
                              style: const TextStyle(color: Color(0xFF38BDF8), fontWeight: FontWeight.bold),
                            );
                          },
                        )
                      else
                        Text(tr('Ističe: Nepoznato (M3U)', 'Läuft ab: Unbekannt (M3U)', 'Expires: Unknown (M3U)', 'Expira: Desconocido (M3U)')),
                                  ],
                                ),
                                actions: [
                                  TextButton(
                                    onPressed: () => Navigator.pop(ctx),
                                    child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
                                  ),
                                ],
                              ),
                            );
                          },
            child: Focus(
              child: Builder(
                builder: (ctx) {
                  final hasFocus = Focus.of(ctx).hasFocus;
                  return Container(
                    width: 92,
                    height: 92,
                    padding: EdgeInsets.all(hasFocus ? 5 : 0),
                    decoration: BoxDecoration(
                      color: hasFocus ? Colors.white : Colors.transparent,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: hasFocus ? Colors.white : const Color(0xFF38BDF8),
                        width: hasFocus ? 4 : 2,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: hasFocus ? Colors.white.withOpacity(0.75) : const Color(0x660284C7),
                          blurRadius: hasFocus ? 18 : 12,
                        ),
                      ],
                            ),
                            child: ClipOval(
                              child: Image.asset(
                                'assets/app_logo.jpg',
                                fit: BoxFit.cover,
                              ),
                    ),
                  );
                },
              ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Expanded(
                      child: ListView.builder(
                        itemCount: _visibleCategories.length,
                        itemBuilder: (context, index) {
                          final rawCat = _visibleCategories[index];
                              final displayCat = rawCat == 'Svi kanali' ? tr('Svi kanali', 'Alle Kanäle', 'All channels', 'Todos los canales') : _displayGroupName(rawCat);
                          final selected = rawCat == _selectedCategory;

                          return Padding(
                            padding: const EdgeInsets.only(bottom: 4),
                            child: _TvFocusableGroupTile(
                              title: displayCat,
                              selected: selected,
                              isCustom: _isCustomGroup(rawCat),
                              onTap: () =>
                                  setState(() => _selectedCategory = rawCat),
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),

              // 2. STUPAC: Sortiranje kanala i Popis kanala s rednim brojem i EPG-om
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Align(
                              alignment: Alignment.centerLeft,
                              child: StreamBuilder<DateTime>(
                                stream: Stream.periodic(const Duration(seconds: 1), (_) => DateTime.now()),
                                initialData: DateTime.now(),
                                builder: (context, snap) {
                                  final now = snap.data ?? DateTime.now();
                                  final h = now.hour.toString().padLeft(2, '0');
                                  final m = now.minute.toString().padLeft(2, '0');
                                  return Text(
                                    '$h:$m',
                                    style: const TextStyle(
                                      fontSize: 22,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.white,
                                      letterSpacing: 1.5,
                                    ),
                                  );
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          IconButton(
                            tooltip: tr('Postavke', 'Einstellungen', 'Settings', 'Ajustes'),
                            onPressed: _openSettings,
                            style: ButtonStyle(
                              backgroundColor: WidgetStateProperty.resolveWith((s) =>
                                  s.contains(WidgetState.focused) ? Colors.white : const Color(0xFF2563EB)),
                              foregroundColor: WidgetStateProperty.resolveWith((s) =>
                                  s.contains(WidgetState.focused) ? Colors.black : Colors.white),
                              side: WidgetStateProperty.resolveWith((s) =>
                                  s.contains(WidgetState.focused) ? const BorderSide(color: Colors.white, width: 2) : BorderSide.none),
                            ),
                            icon: const Icon(Icons.settings, size: 20),
                          ),
                          if (_editChannelsMode) ...[
                            const SizedBox(width: 8),
                            FilledButton.icon(
                              onPressed: () =>
                                  setState(() => _editChannelsMode = false),
                              icon: const Icon(Icons.check, size: 16),
                              label: Text(tr('Gotovo', 'Fertig', 'Done', 'Listo')),
                            ),
                          ],
                          const SizedBox(width: 6),
                          IconButton(
                            tooltip: tr('Osvježi popis', 'Liste aktualisieren', 'Refresh list', 'Actualizar lista'),
                            onPressed: () =>
                                _refreshPlaylist(silentIfCached: false),
                            icon: const Icon(Icons.refresh),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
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
                                    ? Center(
                                        child: Text(tr('Nije pronađen nijedan kanal.', 'Kein Kanal gefunden.', 'No channels found.', 'No se encontraron canales.')),
                                      )
                                    : ListView.builder(
                                        itemCount: visibleChannels.length,
                                        itemBuilder: (context, index) {
                                          final ch = visibleChannels[index];
                                          final isPlaying =
                                              _currentChannel?.url == ch.url;

                                          if (_config.isXtream &&
                                              !_epgCache.containsKey(ch.id) &&
                                              !_epgInFlight.contains(ch.id)) {
                                            Future.microtask(
                                              () => _fetchShortEpgFromApi(ch),
                                            );
                                          }

                                          final epg = _epgCache[ch.id];
                                          final epgLine = (epg != null &&
                                                  epg.nowTitle.isNotEmpty)
                                              ? (epg.nowTimeRange.isNotEmpty
                                                  ? '${epg.nowTimeRange} • ${epg.nowTitle}'
                                                  : epg.nowTitle)
                                              : tr('EPG nije dostupan', 'EPG nicht verfügbar', 'EPG not available', 'EPG no disponible');

                                          return _TvFocusableChannelCard(
                                            channelNumber: index + 1,
                                            channel: ch,
                                            epgSubtitle: epgLine,
                                            hasEpgData: epg != null &&
                                                epg.nowTitle.isNotEmpty,
                                            isPlaying: isPlaying,
                                            isMoving: _movingChannelUrl == ch.url,
                                            editMode: _editChannelsMode &&
                                                _searchQuery.trim().isEmpty,
                                            isHidden: _hiddenChannels.contains(ch.url), onToggleHide: () { setState(() { if (_hiddenChannels.contains(ch.url)) { _hiddenChannels.remove(ch.url); } else { _hiddenChannels.add(ch.url); } }); _persistCustomizations(); }, canMoveUp: index > 0,
                                            canMoveDown:
                                                index < visibleChannels.length - 1,
                                            onTap: () {
                                              if (_editChannelsMode && _searchQuery.trim().isEmpty) {
                                                setState(() {
                                                  if (_movingChannelUrl == ch.url) {
                                                    _movingChannelUrl = null;
                                                  } else {
                                                    _movingChannelUrl = ch.url;
                                                  }
                                                });
                                                return;
                                              }
                                              if (isPlaying && !_isCatchupPlayback) {
                                                setState(() {
                                                  _isFullScreen = true;
                                                });
                                                _triggerOsdBanner();
                                              } else {
                                                _playChannel(ch);
                                              }
                                            },
                                            onLongPress: () =>
                                                _openChannelCatchupDialog(ch),
                                            onAssignGroup: () =>
                                                _assignChannelToGroupsDialog(
                                              ch,
                                            ),
                                            onMoveUp: () =>
                                                _moveChannelInCurrentGroup(ch, -1),
                                            onMoveDown: () =>
                                                _moveChannelInCurrentGroup(ch, 1),
                                          );
                                        },
                                      ),
                      ),
                    ],
                  ),
                ),
              ),

              // 3. STUPAC: Lupa za pretragu na vrhu desno, Mini Player i EPG
              Expanded(
                flex: 5,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 14, 14, 14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Postavke ispred tražilice + aktivacija unosa tek nakon klika
                      Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          SizedBox(
                            width: 260,
                            height: 44,
                            child: _ClickToSearchField(
                              query: _searchQuery,
                              onChanged: (val) =>
                                  setState(() => _searchQuery = val),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                  SizedBox(
                    height: 220,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            color: Colors.black,
                            child: _currentStreamTitle == null
                                ? Center(
                                    child: Text(
                                      tr('Odaberite kanal za reprodukciju\n${tr('(Dugi pritisak OK na kanalu = Arhiva 2 dana)', '(Langes Drücken OK auf Kanal = Archiv 2 dana)', '(Long press OK on channel = Archive 2 dana)', '(Mantener OK en canal = Archivo 2 dana)')}', 'Wählen Sie einen Kanal zur Wiedergabe', 'Select a channel to play', 'Seleccione un canal para reproducir'),
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.white70),
                                    ),
                                  )
                                : Transform.scale(scaleY: 1.0, child: Video(
                                    controller: _videoController,
                                    controls: AdaptiveVideoControls,
                subtitleViewConfiguration: SubtitleViewConfiguration(style: TextStyle(fontSize: (_subtitleFontSize * 0.55).roundToDouble(), color: Colors.white, backgroundColor: const Color(0x99000000))),
                                  )),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                    Text(
                      _currentStreamTitle ?? tr('Spremno', 'Bereit', 'Ready', 'Listo'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                          if (_currentChannel != null &&
                              _currentChannel!.hasArchive) ...[
                            OutlinedButton.icon(
                              style: ButtonStyle(backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.white : null), foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.black : Colors.white)),
                              onPressed: () =>
                                  _openChannelCatchupDialog(_currentChannel!),
                              icon: const Icon(Icons.history, size: 18),
                              label: Text(tr('Arhiva / Početak', 'Archiv / Start', 'Catchup / Start', 'Archivo / Inicio')),
                            ),
                            const SizedBox(width: 6),
                          ],
                          if (_isCatchupPlayback && _currentChannel != null) ...[
                            ElevatedButton.icon(
                              onPressed: () => _playChannel(_currentChannel!),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF16A34A),
                                foregroundColor: Colors.white,
                              ),
                              icon: const Icon(Icons.live_tv, size: 18),
                              label: Text(tr('Uživo', 'Live', 'Live', 'En vivo')),
                            ),
                            const SizedBox(width: 6),
                          ],
                      if (_currentStreamTitle != null)
                        IconButton(
                          tooltip: tr('Cijeli ekran', 'Vollbild', 'Fullscreen', 'Pantalla completa'),
                          style: ButtonStyle(
                            backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.white : Theme.of(context).colorScheme.primary),
                            foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.black : Colors.white),
                          ),
                          onPressed: () {
                            setState(() => _isFullScreen = true);
                            _triggerOsdBanner();
                          },
                          icon: const Icon(Icons.fullscreen, size: 22),
                        ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: ButtonStyle(backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.white : null), foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.black : Colors.white)),
                    onPressed: _showRecentChannelsDialog,
                    icon: const Icon(Icons.history, size: 18),
                    label: Text(tr('Zadnjih 5', 'Letzte 5', 'Recent 5', 'Últimos 5')),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    style: ButtonStyle(backgroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.white : null), foregroundColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.focused) ? Colors.black : Colors.white)),
                    onPressed: _showTracksDialog,
                    icon: const Icon(Icons.subtitles, size: 18),
                    label: Text(tr('Titlovi', 'Untertitel', 'Subtitles', 'Subtítulos')),
                  ),

                        ],
                      ),
                      if (_currentEpg.hasAny) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: const Color(0xFF1E293B)),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              if (_currentEpg.nowTitle.isNotEmpty)
                                Text(
                                  '\ (${_currentEpg.nowTimeRange}): ${_currentEpg.nowTitle}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 13,
                                    color: Color(0xFF38BDF8),
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              if (_currentEpg.nextTitle.isNotEmpty) ...[
                                const SizedBox(height: 2),
                                Text(
                                  '\ (${_currentEpg.nextTimeRange}): ${_currentEpg.nextTitle}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    color: Colors.white70,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
            if (_isUpdatingEpg)
              Positioned(
                bottom: 24,
                left: 0,
                right: 0,
                child: Center(
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                      decoration: BoxDecoration(
                        color: const Color(0xE60F172A),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: const Color(0xFF38BDF8), width: 1.2),
                        boxShadow: const [BoxShadow(color: Colors.black54, blurRadius: 12, offset: Offset(0, 4))],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2.2, color: Color(0xFF38BDF8)),
                          ),
                          const SizedBox(width: 12),
                          Text(
                            tr('Ažuriranje EPG-a, molim pričekajte...', 'EPG wird aktualisiert, bitte warten...', 'Updating EPG, please wait...', 'Actualizando EPG, por favor espere...'),
                            style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w500),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Ovalni gumbi Filmovi / Serije sa svijetlo-sivom/bijelom pozadinom kad su u fokusu (zahtjev #9)
class _TvFocusableVodPillButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _TvFocusableVodPillButton({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  State<_TvFocusableVodPillButton> createState() =>
      _TvFocusableVodPillButtonState();
}

class _TvFocusableVodPillButtonState extends State<_TvFocusableVodPillButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (hasFocus) => setState(() => _focused = hasFocus),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _focused ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
            borderRadius: BorderRadius.circular(24),
            border: Border.all(
              color: _focused ? const Color(0xFF38BDF8) : Colors.white24,
              width: _focused ? 2.5 : 1.0,
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                widget.icon,
                size: 17,
                color: _focused ? const Color(0xFF0F172A) : Colors.white,
              ),
              const SizedBox(width: 6),
              Text(
                widget.label,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _focused ? const Color(0xFF0F172A) : Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvFocusableGroupTile extends StatefulWidget {
  final String title;
  final bool selected;
  final bool isCustom;
  final VoidCallback onTap;

  const _TvFocusableGroupTile({
    required this.title,
    required this.selected,
    this.isCustom = false,
    required this.onTap,
  });

  @override
  State<_TvFocusableGroupTile> createState() => _TvFocusableGroupTileState();
}

class _TvFocusableGroupTileState extends State<_TvFocusableGroupTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _focused
        ? const Color(0xFF3B82F6)
        : false
            ? const Color(0xFF1D4ED8)
            : const Color(0xFF1E293B).withValues(alpha: 0.45);

    return Focus(
      onFocusChange: (hasFocus) => setState(() => _focused = hasFocus),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: _focused
                  ? const Color(0xFF7DD3FC)
                  : false
                      ? const Color(0xFF60A5FA)
                      : Colors.transparent,
              width: _focused ? 2.5 : 1.2,
            ),
          ),
          child: Row(
            children: [
              if (widget.selected) ...[
                const Icon(Icons.play_arrow, size: 16, color: Color(0xFF7DD3FC)),
                const SizedBox(width: 6),
              ] else if (widget.isCustom) ...[
                const Icon(Icons.folder_special, size: 15, color: Colors.amber),
                const SizedBox(width: 6),
              ],
              Expanded(
                child: Text(
                  widget.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontWeight: (_focused || widget.selected)
                        ? FontWeight.bold
                        : FontWeight.normal,
                    color: Colors.white,
                    fontSize: 14,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TvFocusableChannelCard extends StatefulWidget {
  final int channelNumber;
  final Channel channel;
  final String epgSubtitle;
  final bool hasEpgData;
  final bool isPlaying;
  final bool editMode;
  final bool isMoving;
  final bool isHidden;
  final VoidCallback onToggleHide;
  final bool canMoveUp;
  final bool canMoveDown;
  final VoidCallback onTap;
  final VoidCallback onLongPress;
  final VoidCallback onAssignGroup;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  const _TvFocusableChannelCard({
    required this.channelNumber,
    required this.channel,
    required this.epgSubtitle,
    required this.hasEpgData,
    required this.isPlaying,
    required this.editMode,
    this.isMoving = false,
    this.isHidden = false,
    required this.onToggleHide,
    required this.canMoveUp,
    required this.canMoveDown,
    required this.onTap,
    required this.onLongPress,
    required this.onAssignGroup,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  @override
  State<_TvFocusableChannelCard> createState() => _TvFocusableChannelCardState();
}

class _TvFocusableChannelCardState extends State<_TvFocusableChannelCard> {
  bool _focused = false;
  DateTime? _keyDownAt;

  @override
  Widget build(BuildContext context) {
    final bgColor = _focused
        ? Colors.white
        : false
            ? const Color(0xFF1D4ED8)
            : const Color(0xFF111827);

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: _focused ? Colors.white : Colors.transparent,
          width: 2,
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: Focus(
              onFocusChange: (hasFocus) => setState(() => _focused = hasFocus),
              onKeyEvent: (_, event) {
                if (widget.isMoving && event is KeyDownEvent) {
                  if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    widget.onMoveUp?.call();
                    return KeyEventResult.handled;
                  } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                    widget.onMoveDown?.call();
                    return KeyEventResult.handled;
                  }
                }
                if (event.logicalKey == LogicalKeyboardKey.select ||
                    event.logicalKey == LogicalKeyboardKey.enter) {
                  if (event is KeyDownEvent) {
                    _keyDownAt ??= DateTime.now();
                  } else if (event is KeyUpEvent) {
                    final down = _keyDownAt;
                    _keyDownAt = null;
                    final heldMs = down == null
                        ? 0
                        : DateTime.now().difference(down).inMilliseconds;
                    if (heldMs >= 550) {
                      widget.onLongPress();
                    } else {
                      widget.onTap();
                    }
                  }
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: GestureDetector(
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
                  child: Row(
                    children: [
                      // Redni broj kanala pomaknut ulijevo radi vise EPG teksta
                      SizedBox(
                        width: 26,
                        child: Text(
                          '${widget.channelNumber}.',
                          textAlign: TextAlign.left,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _focused ? Colors.black : const Color(0xFF93C5FD),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      widget.channel.logo.isNotEmpty
                          ? Image.network(
                              widget.channel.logo,
                              width: 30,
                              height: 30,
                              fit: BoxFit.contain,
                              errorBuilder: (_, __, ___) =>
                                  const Icon(Icons.live_tv, size: 22),
                            )
                          : const Icon(Icons.live_tv, size: 22),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    widget.channel.name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14,
                                      color: _focused ? Colors.black : Colors.white,
                                    ),
                                  ),
                                ),
                                if (widget.channel.hasArchive) ...[
                                  const SizedBox(width: 6),
                                  const Icon(
                                    Icons.history,
                                    size: 16,
                                    color: Color(0xFF38BDF8),
                                  ),
                                ],
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              widget.epgSubtitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                color: widget.hasEpgData
                                    ? (_focused ? const Color(0xFF0F2942) : const Color(0xFF7DD3FC))
                                    : (_focused ? Colors.black54 : Colors.white38),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          if (widget.editMode) ...[ InkWell(borderRadius: BorderRadius.circular(20), onTap: widget.onToggleHide, child: Padding(padding: const EdgeInsets.all(6), child: Icon(widget.isHidden ? Icons.visibility_off_rounded : Icons.visibility_rounded, size: 20, color: widget.isHidden ? Colors.redAccent : const Color(0xFF4ADE80)))), ],
          if (!widget.editMode && widget.channel.hasArchive)
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: widget.onAssignGroup,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.create_new_folder_outlined,
                      size: 18,
                      color: _focused ? Colors.orange.shade800 : Colors.amber,
                    ),
                  ),
                ),
                const SizedBox(width: 2),
                InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: widget.onLongPress,
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Icon(
                      Icons.history,
                      size: 18,
                      color: _focused ? Colors.blue.shade800 : const Color(0xFF38BDF8),
                    ),
                  ),
                ),
              ],
            )
          else
            InkWell(
              borderRadius: BorderRadius.circular(6),
              onTap: widget.onAssignGroup,
              child: Padding(
                padding: const EdgeInsets.all(4),
                child: Icon(
                  Icons.create_new_folder_outlined,
                  size: 18,
                  color: _focused ? Colors.orange.shade800 : Colors.amber,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class SettingsPageOutcome {
  final IptvSourceConfig config;
  final bool configChanged;
  final GroupManagementResult groupManagement;

  const SettingsPageOutcome({
    required this.config,
    required this.configChanged,
    required this.groupManagement,
  });
}

class SettingsPage extends StatefulWidget {
  final IptvSourceConfig initialConfig;
  final List<String> allGroups;
  final Map<String, String> groupAliases;
  final ValueChanged<bool>? onEditChannelsModeChanged;
  final List<String> customGroups;
  final Set<String> hiddenGroups;
  final bool editChannelsMode;
  final List<String> movieCategoryOrder;
  final List<String> seriesCategoryOrder;

  const SettingsPage({
    super.key,
    required this.initialConfig,
    required this.allGroups,
    this.onEditChannelsModeChanged,
    required this.groupAliases,
    required this.customGroups,
    required this.hiddenGroups,
    required this.editChannelsMode,
    required this.movieCategoryOrder,
    required this.seriesCategoryOrder,
  });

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

  late List<String> _orderedGroups;
  late Map<String, String> _aliases;
  late List<String> _customGroups;
  late Set<String> _hiddenGroups;
  late bool _enableChannelReorder;

  // Kategorije filmova i serija za sortiranje u Postavkama (zahtjev #8)
  List<VodCategory> _movieCats = [];
  List<VodCategory> _seriesCats = [];
  bool _loadingVodCats = false;

  @override
  void initState() {
    super.initState();
    _isXtream = widget.initialConfig.isXtream;
    _m3uCtrl = TextEditingController(text: widget.initialConfig.m3uUrl);
    _serverCtrl = TextEditingController(text: widget.initialConfig.xtreamServer);
    _userCtrl = TextEditingController(text: widget.initialConfig.xtreamUsername);
    _passCtrl = TextEditingController(text: widget.initialConfig.xtreamPassword);
    _epgOffset = widget.initialConfig.epgOffsetMinutes;

    _orderedGroups = List<String>.from(widget.allGroups);
    _aliases = Map<String, String>.from(widget.groupAliases);
    _customGroups = List<String>.from(widget.customGroups);
    _hiddenGroups = Set<String>.from(widget.hiddenGroups);
    _enableChannelReorder = widget.editChannelsMode;

    _loadVodCategoriesForSorting();
  }

  Future<void> _loadVodCategoriesForSorting() async {
    if (!widget.initialConfig.isConfigured || !widget.initialConfig.isXtream) {
      return;
    }
    setState(() => _loadingVodCats = true);
    try {
      final svc = XtreamVodService(widget.initialConfig);
      final results = await Future.wait([
        svc.fetchVodCategories(),
        svc.fetchSeriesCategories(),
      ]);
      if (!mounted) return;
      setState(() {
        _movieCats = _sortVodCats(results[0], widget.movieCategoryOrder);
        _seriesCats = _sortVodCats(results[1], widget.seriesCategoryOrder);
      });
    } catch (_) {
    } finally {
      if (mounted) setState(() => _loadingVodCats = false);
    }
  }

  List<VodCategory> _sortVodCats(List<VodCategory> raw, List<String> orderIds) {
    if (orderIds.isEmpty) return List<VodCategory>.from(raw);
    final rank = <String, int>{};
    for (int i = 0; i < orderIds.length; i++) {
      rank[orderIds[i]] = i;
    }
    final copy = List<VodCategory>.from(raw);
    copy.sort((a, b) => (rank[a.id] ?? 999999).compareTo(rank[b.id] ?? 999999));
    return copy;
  }

  @override
  void dispose() {
    _m3uCtrl.dispose();
    _serverCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  String _displayName(String raw) {
    final a = _aliases[raw];
    return (a != null && a.trim().isNotEmpty) ? a.trim() : raw;
  }

  void _moveGroup(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _orderedGroups.length) return;
    setState(() {
      final item = _orderedGroups.removeAt(index);
      _orderedGroups.insert(target, item);
    });
  }

  void _moveMovieCat(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _movieCats.length) return;
    setState(() {
      final item = _movieCats.removeAt(index);
      _movieCats.insert(target, item);
    });
  }

  void _moveSeriesCat(int index, int delta) {
    final target = index + delta;
    if (target < 0 || target >= _seriesCats.length) return;
    setState(() {
      final item = _seriesCats.removeAt(index);
      _seriesCats.insert(target, item);
    });
  }

  Future<void> _renameGroup(String rawGroup) async {
    final ctrl = TextEditingController(text: _displayName(rawGroup));
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Preimenuj grupu'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(isDense: true, 
            labelText: 'Novi naziv grupe',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Odustani'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Spremi'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (newName != null && newName.isNotEmpty) {
      setState(() {
        _aliases[rawGroup] = newName;
      });
    }
  }

  Future<void> _addCustomGroup() async {
    final ctrl = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0F172A),
        title: const Text('Nova grupa kanala'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(isDense: true, 
            labelText: 'Naziv grupe (npr. Moji favoriti, Sport, Djeca)',
            border: OutlineInputBorder(),
          ),
          onSubmitted: (v) => Navigator.of(ctx).pop(v.trim()),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Odustani'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('Dodaj'),
          ),
        ],
      ),
    );
    ctrl.dispose();

    if (name != null && name.isNotEmpty) {
      final id = 'custom_${DateTime.now().millisecondsSinceEpoch}';
      setState(() {
        _customGroups.add(id);
        _aliases[id] = name;
        _orderedGroups.insert(0, id);
      });
    }
  }

  void _deleteCustomGroup(String id) {
    setState(() {
      _customGroups.remove(id);
      _orderedGroups.remove(id);
      _aliases.remove(id);
      _hiddenGroups.remove(id);
    });
  }

  Future<void> _openQrDialog() async {
    final result = await showDialog<IptvSourceConfig>(
      context: context,
      barrierDismissible: false,
      builder: (_) => const QrConfigDialog(),
    );
    if (result != null && mounted) {
      Navigator.of(context).pop(
        SettingsPageOutcome(
          config: result,
          configChanged: true,
          groupManagement: GroupManagementResult(
            groupOrder: _orderedGroups,
            groupAliases: _aliases,
            customGroups: _customGroups,
            hiddenGroups: _hiddenGroups,
            enableChannelReorder: _enableChannelReorder,
            movieCategoryOrder: _movieCats.isNotEmpty
                ? _movieCats.map((e) => e.id).toList()
                : widget.movieCategoryOrder,
            seriesCategoryOrder: _seriesCats.isNotEmpty
                ? _seriesCats.map((e) => e.id).toList()
                : widget.seriesCategoryOrder,
          ),
        ),
      );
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

    final changed = cfg.isXtream != widget.initialConfig.isXtream ||
        cfg.m3uUrl != widget.initialConfig.m3uUrl ||
        cfg.xtreamServer != widget.initialConfig.xtreamServer ||
        cfg.xtreamUsername != widget.initialConfig.xtreamUsername ||
        cfg.xtreamPassword != widget.initialConfig.xtreamPassword;

    Navigator.of(context).pop(
      SettingsPageOutcome(
        config: cfg,
        configChanged: changed,
        groupManagement: GroupManagementResult(
          groupOrder: _orderedGroups,
          groupAliases: _aliases,
          customGroups: _customGroups,
          hiddenGroups: _hiddenGroups,
          enableChannelReorder: _enableChannelReorder,
          movieCategoryOrder: _movieCats.isNotEmpty
              ? _movieCats.map((e) => e.id).toList()
              : widget.movieCategoryOrder,
          seriesCategoryOrder: _seriesCats.isNotEmpty
              ? _seriesCats.map((e) => e.id).toList()
              : widget.seriesCategoryOrder,
        ),
      ),
    );
  }

  @override
  int _selectedSettingsSection = -1;
  Widget build(BuildContext context) {
    return PopScope(
      canPop: _selectedSettingsSection == -1,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _selectedSettingsSection != -1) setState(() => _selectedSettingsSection = -1);
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0A0F1E),
        appBar: AppBar(
          backgroundColor: const Color(0xFF0F172A),
          elevation: 0,
          leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded, color: Colors.white),
            onPressed: () => _selectedSettingsSection != -1 ? setState(() => _selectedSettingsSection = -1) : Navigator.of(context).pop(),
          ),
          title: Text(
            _selectedSettingsSection == -1 ? tr('Postavke', 'Einstellungen', 'Settings', 'Configuración') : (_selectedSettingsSection == 0 ? tr('IPTV lista i EPG', 'IPTV-Liste & EPG', 'IPTV list & EPG', 'Lista IPTV y EPG') : (_selectedSettingsSection == 1 ? tr('TV grupe i kanali', 'TV-Gruppen & Kanäle', 'TV groups & channels', 'Grupos TV y canales') : (_selectedSettingsSection == 2 ? tr('Grupe filmova i serija', 'Film- & Seriengruppen', 'Movie & series groups', 'Grupos de cine y series') : tr('Jezik', 'Sprache', 'Language', 'Idioma')))),
            style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: FontWeight.w700),
          ),
        ),
        body: _selectedSettingsSection == -1
            ? ListView(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                children: [
                  _ModernSettingsRow(icon: Icons.dns_rounded, title: tr('IPTV lista i EPG', 'Anbieter & TV-Guide', 'Providers & TV Guide', 'Proveedores y guía TV'), subtitle: tr('Dodajte, uredite ili testirajte IPTV liste i XMLTV EPG', 'IPTV-Quellen & XMLTV-Feeds verwalten', 'Manage IPTV playlists & XMLTV feeds', 'Gestionar listas IPTV y XMLTV'), autofocus: true, onTap: () => setState(() => _selectedSettingsSection = 0)),
                  const SizedBox(height: 10),
                  _ModernSettingsRow(icon: Icons.grid_view_rounded, title: tr('TV grupe i kanali', 'Sender & TV-Gruppen', 'Channels & TV groups', 'Canales y grupos TV'), subtitle: tr('Sakrijte kanale, favorite i redoslijed grupa', 'Sender ausblenden, favorisieren & ordnen', 'Hide channels, favorites & reorder groups', 'Ocultar canales y ordenar grupos'), onTap: () => setState(() => _selectedSettingsSection = 1)),
                  const SizedBox(height: 10),
                  _ModernSettingsRow(icon: Icons.folder_rounded, title: tr('Grupe filmova i serija', 'Film- & Seriengruppen', 'Movie & series groups', 'Grupos de cine y series'), subtitle: tr('Sakrijte ili preuredite kategorije filmova i serija', 'Film- & VOD-Kategorien verwalten', 'Manage movie & VOD categories', 'Gestionar categorías VOD'), onTap: () => setState(() => _selectedSettingsSection = 2)),
                  const SizedBox(height: 10),
                  _ModernSettingsRow(icon: Icons.language_rounded, title: tr('Jezik', 'Sprache', 'Language', 'Idioma'), subtitle: tr('Odaberite jezik aplikacije (HR, DE, EN, ES)', 'App-Sprache auswählen (HR, DE, EN, ES)', 'Choose app language (HR, DE, EN, ES)', 'Elige el idioma de la app (HR, DE, EN, ES)'), onTap: () => setState(() => _selectedSettingsSection = 3)),
                  _ModernSettingsRow(
                    icon: Icons.qr_code_2,
                    title: tr('Upravljanje na laptopu / mobitelu', 'Verwalten auf Laptop / Smartphone', 'Manage on laptop / phone', 'Gestionar en portatil / movil'),
                    subtitle: tr('Sortiraj grupe i kanale, dodaj grupe, premjesti kanale (QR)', 'Gruppen und Kanale sortieren, Gruppen hinzufuegen, Kanale verschieben (QR)', 'Sort groups and channels, add groups, move channels (QR)', 'Ordenar grupos y canales, anadir grupos, mover canales (QR)'),
                    onTap: () => _HomeScreenState._current!._openWebAdminDialog(),
                  ),
                ],
              )
            : _selectedSettingsSection == 3
                ? ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
                    children: [
                      for (final lang in [
                        ('hr', 'Hrvatski / Srpski / Bosanski', 'HR'),
                        ('de', 'Deutsch', 'DE'),
                        ('en', 'English', 'EN'),
                        ('es', 'Español', 'ES'),
                      ]) ...[
                        _ModernSettingsRow(
                          icon: appLang.value == lang.$1 ? Icons.check_circle_rounded : Icons.circle_outlined,
                          title: lang.$2,
                          subtitle: appLang.value == lang.$1
                              ? tr('Trenutno odabrano', 'Aktuell ausgewählt', 'Currently selected', 'Seleccionado actualmente')
                              : lang.$3,
                          autofocus: appLang.value == lang.$1,
                          onTap: () async {
                            appLang.value = lang.$1;
                            final prefs = await SharedPreferences.getInstance();
                            await prefs.setString('cobratv_lang', lang.$1);
                            if (mounted) setState(() {});
                          },
                        ),
                        const SizedBox(height: 10),
                      ],
                    ],
                  )
                : IndexedStack(index: _selectedSettingsSection, children: [
            // KARTICA 1: IPTV izvor i EPG
            SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 680),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                          margin: const EdgeInsets.only(bottom: 16),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0F172A),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF1E293B)),
                          ),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  tr('Način prikaza:', 'Anzeigemodus:', 'Display mode:', 'Modo de pantalla:'),
                                  style: const TextStyle(fontSize: 15),
                                ),
                              ),
                              FutureBuilder<SharedPreferences>(
                                future: SharedPreferences.getInstance(),
                                builder: (ctx, snap) {
                                  final prefs = snap.data;
                                  final mode = prefs?.getString('ui_mode') ?? 'auto';
                                  return DropdownButton<String>(
                                    value: mode,
                                    dropdownColor: const Color(0xFF0F172A),
                                    underline: const SizedBox.shrink(),
                                    items: [
                                      DropdownMenuItem(value: 'auto', child: Text(tr('Automatski', 'Automatisch', 'Auto', 'Automático'))),
                                      DropdownMenuItem(value: 'tv', child: Text(tr('TV način', 'TV-Modus', 'TV mode', 'Modo TV'))),
                                      DropdownMenuItem(value: 'mobile', child: Text(tr('Mobitel način', 'Mobil-Modus', 'Mobile mode', 'Modo móvil'))),
                                    ],
                                    onChanged: (val) async {
                                      if (val == null || prefs == null) return;
                                      await prefs.setString('ui_mode', val);
                                      if (mounted) setState(() {});
                                    },
                                  );
                                },
                              ),
                              const SizedBox(height: 12),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Text(
                                    tr('Video dekoder', 'Video-Decoder', 'Video decoder', 'Decodificador de video'),
                                    style: const TextStyle(color: Colors.white, fontSize: 15),
                                  ),
                                  FutureBuilder<SharedPreferences>(
                                    future: SharedPreferences.getInstance(),
                                    builder: (ctx, snap) {
                                      final p = snap.data;
                                      final hw = p?.getString('hwdec_mode') ?? 'mediacodec-copy';
                                      return DropdownButton<String>(
                                        value: hw,
                                        dropdownColor: const Color(0xFF0F172A),
                                        underline: const SizedBox.shrink(),
                                        items: [
                                          DropdownMenuItem(value: 'mediacodec-copy', child: Text(tr('Hardware (TV)', 'Hardware (TV)', 'Hardware (TV)', 'Hardware (TV)'))),
                                          DropdownMenuItem(value: 'no', child: Text(tr('Software (CPU)', 'Software (CPU)', 'Software (CPU)', 'Software (CPU)'))),
                                          DropdownMenuItem(value: 'auto-safe', child: Text(tr('Auto', 'Auto', 'Auto', 'Auto'))),
                                        ],
                                        onChanged: (val) async {
                                          if (val == null || p == null) return;
                                          await p.setString('hwdec_mode', val);
                                          if (mounted) setState(() {});
                                        },
                                      );
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () async {
                      final prefs = await SharedPreferences.getInstance();
                      final urlCtrl = TextEditingController(
                        text: (prefs.getString('cobratv_extra_epg_url') ?? '').trim().isEmpty ? _kDefaultExtraEpgUrls : prefs.getString('cobratv_extra_epg_url')!,
                      );
                      if (!mounted) return;
                      await showDialog(
                        context: context,
                        builder: (ctx) => StatefulBuilder(
                          builder: (ctx, setDlgState) => AlertDialog(
                            backgroundColor: const Color(0xFF0F172A),
                            title: Text(
                              tr('EPG postavke', 'EPG-Einstellungen', 'EPG settings', 'Ajustes EPG'),
                            ),
                            content: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  tr('Vremenski pomak EPG vodiča:', 'EPG-Zeitverschiebung:', 'EPG time offset:', 'Desfase EPG:'),
                                  style: const TextStyle(fontSize: 14),
                                ),
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    OutlinedButton(
                                      onPressed: () {
                                        setState(() => _epgOffset -= 30);
                                        setDlgState(() {});
                                      },
                                      child: const Text('- 30 min'),
                                    ),
                                    Padding(
                                      padding: const EdgeInsets.symmetric(horizontal: 14),
                                      child: Text(
                                        _epgOffset == 0
                                            ? '0 min'
                                            : ' min',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          color: Color(0xFF38BDF8),
                                        ),
                                      ),
                                    ),
                                    OutlinedButton(
                                      onPressed: () {
                                        setState(() => _epgOffset += 30);
                                        setDlgState(() {});
                                      },
                                      child: const Text('+ 30 min'),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 16),
                                Text(
                                  tr('Dodatni EPG URL (XMLTV / .xml.gz):', 'Zusätzliche EPG-URL (XMLTV / .xml.gz):', 'Extra EPG URL (XMLTV / .xml.gz):', 'URL EPG adicional (XMLTV / .xml.gz):'),
                                  style: const TextStyle(fontSize: 14),
                                ),
                                const SizedBox(height: 8),
                                TextField(
                                  controller: urlCtrl,
                                  minLines: 2, maxLines: 5, keyboardType: TextInputType.text,
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: 'https://...',
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ],
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.pop(ctx),
                                child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
                              ),
                              ElevatedButton(
                                onPressed: () async {
                                  await prefs.setString('cobratv_extra_epg_url', urlCtrl.text.trim());
                                    final u = urlCtrl.text.trim(); if (u.isNotEmpty) { extraEpgService.loadFromMultipleUrls(u).then((_) { if (mounted) setState(() {}); }).catchError((_) {}); }
                                  if (ctx.mounted) Navigator.pop(ctx);
                                },
                                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF38BDF8), foregroundColor: const Color(0xFF0F172A)),
                                child: Text(tr('Spremi', 'Speichern', 'Save', 'Guardar')),
                              ),
                            ],
                          ),
                        ),
                      );
                      if (mounted) setState(() {});
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
                      margin: const EdgeInsets.only(bottom: 16),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0F172A),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: const Color(0xFF1E293B)),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.subtitles_outlined, color: Color(0xFF38BDF8), size: 20),
                          const SizedBox(width: 10),
                          const Expanded(
                            child: Text(
                              'EPG',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
                            ),
                          ),
                          Text(
                            _epgOffset == 0
                                ? '0 min'
                                : ' min',
                            style: const TextStyle(
                              fontWeight: FontWeight.bold,
                              color: Color(0xFF38BDF8),
                            ),
                          ),
                          const SizedBox(width: 6),
                          const Icon(Icons.chevron_right, color: Colors.white70),
                        ],
                      ),
                    ),
                  ),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                        margin: const EdgeInsets.only(bottom: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF1E293B)),
                        ),
                        child: Row(
                          children: [
                            const Icon(Icons.language, color: Color(0xFF38BDF8), size: 22),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                tr('Jezik:', 'Sprache:', 'Language:', 'Idioma:'),
                                style: const TextStyle(fontSize: 15),
                              ),
                            ),
                            for (final entry in const [
                              ('hr', 'HR'),
                              ('de', 'DE'),
                              ('en', 'EN'),
                              ('es', 'ES'),
                            ])
                              Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: ChoiceChip(
                                  label: Text(entry.$2),
                                  selected: appLang.value == entry.$1,
                                  onSelected: (_) async {
                                    appLang.value = entry.$1;
                                    final p = await SharedPreferences.getInstance();
                                    await p.setString('cobratv_lang', entry.$1);
                                    if (mounted) setState(() {});
                                  },
                                ),
                              ),
                          ],
                        ),
                      ),
                      Row(
                        children: [
                          Expanded(
                            child: ElevatedButton.icon(
                              autofocus: true,
                              onPressed: _openQrDialog,
                              icon: const Icon(Icons.qr_code_2, size: 24),
                              label: Text(tr('Unos liste s mobitela (QR kod)', 'Liste per Handy (QR-Code)', 'Add list from phone (QR)', 'Añadir lista (QR)')),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: const Color(0xFF2563EB),
                                foregroundColor: Colors.white,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 14),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            onPressed: _saveAndClose,
                            icon: const Icon(Icons.check),
                            label: Text(tr('Spremi i učitaj', 'Speichern & laden', 'Save & load', 'Guardar y cargar')),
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
        ElevatedButton.icon(
          onPressed: () => _exportCobraBackup(context),
          icon: const Icon(Icons.save_alt, size: 18),
          label: Text(tr('Backup', 'Backup', 'Backup', 'Backup')),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
        ),
        const SizedBox(width: 10),
        ElevatedButton.icon(
          onPressed: () => _importCobraBackup(context),
          icon: const Icon(Icons.restore, size: 18),
          label: Text(tr('Restore', 'Restore', 'Restore', 'Restore')),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF334155),
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          ),
        ),
                        ],
                      ),
                      const SizedBox(height: 20),
                      Row(
                        children: [
                          ChoiceChip(
                            label: Text(tr('Xtream Codes prijava', 'Xtream Codes Login', 'Xtream Codes login', 'Acceso Xtream Codes')),
                            selected: _isXtream,
                            onSelected: (_) => setState(() => _isXtream = true),
                          ),
                          const SizedBox(width: 12),
                          ChoiceChip(
                            label: Text(tr('M3U URL poveznica', 'M3U-URL-Link', 'M3U URL link', 'Enlace URL M3U')),
                            selected: !_isXtream,
                            onSelected: (_) => setState(() => _isXtream = false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      if (_isXtream) ...[
                        TextField(
                          controller: _serverCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(isDense: true, 
                            labelText:
                                tr('URL poslužitelja (npr. http://domena.com:8080)', 'Server-URL (z.B. http://domain.com:8080)', 'Server URL (e.g. http://domain.com:8080)', 'URL del servidor (ej. http://dominio.com:8080)'),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _userCtrl,
                          textInputAction: TextInputAction.next,
                          decoration: InputDecoration(isDense: true, 
                            labelText: tr('Korisničko ime', 'Benutzername', 'Username', 'Usuario'),
                            border: OutlineInputBorder(),
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextField(
                          controller: _passCtrl,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _saveAndClose(),
                          decoration: InputDecoration(isDense: true, 
                            labelText: tr('Lozinka', 'Passwort', 'Password', 'Contraseña'),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ] else ...[
                        TextField(
                          controller: _m3uCtrl,
                          textInputAction: TextInputAction.done,
                          onSubmitted: (_) => _saveAndClose(),
                          decoration: InputDecoration(isDense: true, 
                            labelText: tr('M3U URL adresa popisa', 'M3U-Playlist-URL', 'M3U playlist URL', 'URL de la lista M3U'),
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ],

                    ],
                  ),
                ),
              ),
            ),

            // KARTICA 2: TV grupe i kanali
            Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 820),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          ElevatedButton.icon(
                            onPressed: _addCustomGroup,
                            icon: const Icon(Icons.create_new_folder),
                            label: const Text('Dodaj novu grupu'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: const Color(0xFF2563EB),
                              foregroundColor: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: SwitchListTile(
                              contentPadding:
                                  const EdgeInsets.symmetric(horizontal: 12),
                              tileColor: const Color(0xFF0F172A),
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                              title: Text(
                            tr('Uključi ručno slaganje kanala u 2. stupcu', 'Manuelle Sendersortierung in Spalte 2 aktivieren', 'Enable manual channel reordering in column 2', 'Activar ordenación manual de canales en la columna 2'),
                                style: TextStyle(fontSize: 13),
                              ),
                              value: _enableChannelReorder,
                          onChanged: (v) {
                            setState(() => _enableChannelReorder = v); widget.onEditChannelsModeChanged?.call(v); },
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      const Text(
                        'Poredajte TV grupe (↑/↓), preimenujte ih (✏️) ili sakrijte grupe (npr. Adult):',
                        style: TextStyle(fontSize: 13, color: Colors.white70),
                      ),
                      const SizedBox(height: 8),
                      Expanded(
                        child: ListView.builder(
                          itemCount: _orderedGroups.length,
                          itemBuilder: (_, idx) {
                            final rawId = _orderedGroups[idx];
                            final isCustom = _customGroups.contains(rawId);
                            final isHidden = _hiddenGroups.contains(rawId);

                            return Card(
                              color: const Color(0xFF0F172A),
                              margin: const EdgeInsets.only(bottom: 6),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      isCustom
                                          ? Icons.folder_special
                                          : Icons.folder_outlined,
                                      color: isCustom
                                          ? Colors.amber
                                          : const Color(0xFF38BDF8),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Text(
                                        _displayName(rawId),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          color: isHidden
                                              ? Colors.white38
                                              : Colors.white,
                                          decoration: isHidden
                                              ? TextDecoration.lineThrough
                                              : null,
                                        ),
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: 'Pomakni grupu gore',
                                      icon: Icon(
                                        Icons.arrow_upward,
                                        color: idx > 0
                                            ? Colors.white
                                            : Colors.white24,
                                      ),
                                      onPressed: idx > 0
                                          ? () => _moveGroup(idx, -1)
                                          : null,
                                    ),
                                    IconButton(
                                      tooltip: 'Pomakni grupu dolje',
                                      icon: Icon(
                                        Icons.arrow_downward,
                                        color: idx < _orderedGroups.length - 1
                                            ? Colors.white
                                            : Colors.white24,
                                      ),
                                      onPressed: idx < _orderedGroups.length - 1
                                          ? () => _moveGroup(idx, 1)
                                          : null,
                                    ),
                                    IconButton(
                                      tooltip: 'Preimenuj grupu',
                                      icon: const Icon(
                                        Icons.edit,
                                        color: Color(0xFF38BDF8),
                                      ),
                                      onPressed: () => _renameGroup(rawId),
                                    ),
                                    IconButton(
                                      tooltip: isHidden
                                          ? 'Prikaži grupu'
                                          : 'Sakrij grupu',
                                      icon: Icon(
                                        isHidden
                                            ? Icons.visibility_off
                                            : Icons.visibility,
                                        color: isHidden
                                            ? Colors.redAccent
                                            : Colors.greenAccent,
                                      ),
                                      onPressed: () {
                                        setState(() {
                                          if (isHidden) {
                                            _hiddenGroups.remove(rawId);
                                          } else {
                                            _hiddenGroups.add(rawId);
                                          }
                                        });
                                      },
                                    ),
                                    if (isCustom)
                                      IconButton(
                                        tooltip: 'Obriši vlastitu grupu',
                                        icon: const Icon(
                                          Icons.delete_outline,
                                          color: Colors.redAccent,
                                        ),
                                        onPressed: () =>
                                            _deleteCustomGroup(rawId),
                                      ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // KARTICA 3: Sortiranje grupa Filmova i Serija pomoću strelica (zahtjev #8)
            Padding(
              padding: const EdgeInsets.all(20),
              child: _loadingVodCats
                  ? const Center(child: CircularProgressIndicator())
                  : Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'GRUPE FILMOVA (↑/↓)',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF38BDF8),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: ListView.builder(
                                  itemCount: _movieCats.length,
                                  itemBuilder: (_, idx) {
                                    final cat = _movieCats[idx];
                                    return Card(
                                      color: const Color(0xFF0F172A),
                                      margin: const EdgeInsets.only(bottom: 6),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                cat.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.arrow_upward,
                                                color: idx > 0
                                                    ? Colors.white
                                                    : Colors.white24,
                                              ),
                                              onPressed: idx > 0
                                                  ? () => _moveMovieCat(idx, -1)
                                                  : null,
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.arrow_downward,
                                                color:
                                                    idx < _movieCats.length - 1
                                                        ? Colors.white
                                                        : Colors.white24,
                                              ),
                                              onPressed:
                                                  idx < _movieCats.length - 1
                                                      ? () =>
                                                          _moveMovieCat(idx, 1)
                                                      : null,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const Text(
                                'GRUPE SERIJA (↑/↓)',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF38BDF8),
                                ),
                              ),
                              const SizedBox(height: 8),
                              Expanded(
                                child: ListView.builder(
                                  itemCount: _seriesCats.length,
                                  itemBuilder: (_, idx) {
                                    final cat = _seriesCats[idx];
                                    return Card(
                                      color: const Color(0xFF0F172A),
                                      margin: const EdgeInsets.only(bottom: 6),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                          vertical: 4,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                cat.name,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.arrow_upward,
                                                color: idx > 0
                                                    ? Colors.white
                                                    : Colors.white24,
                                              ),
                                              onPressed: idx > 0
                                                  ? () =>
                                                      _moveSeriesCat(idx, -1)
                                                  : null,
                                            ),
                                            IconButton(
                                              icon: Icon(
                                                Icons.arrow_downward,
                                                color:
                                                    idx < _seriesCats.length - 1
                                                        ? Colors.white
                                                        : Colors.white24,
                                              ),
                                              onPressed:
                                                  idx < _seriesCats.length - 1
                                                      ? () =>
                                                          _moveSeriesCat(idx, 1)
                                                      : null,
                                            ),
                                          ],
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
            ),
          ],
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
  final List<String> categoryOrder;
  final Future<void> Function(String url, String title) onPlayStream;

  const SimpleVodPage({
    super.key,
    required this.config,
    required this.section,
    this.categoryOrder = const [],
    required this.onPlayStream,
  });

  @override
  State<SimpleVodPage> createState() => _SimpleVodPageState();
}

class _SimpleVodPageState extends State<SimpleVodPage> {
  final Map<String, String> _plotTranslationCache = {};

  Future<String> _translatePlot(String text) async {
    final target = tr('hr', 'de', 'en', 'es');
    final trimmed = text.trim();
    if (trimmed.isEmpty) return text;
    final cacheKey = '$target|$trimmed';
    if (_plotTranslationCache.containsKey(cacheKey)) {
      return _plotTranslationCache[cacheKey]!;
    }
    try {
      final uri = Uri.parse(
        'https://translate.googleapis.com/translate_a/single?client=gtx&sl=auto&tl=$target&dt=t&q=${Uri.encodeComponent(trimmed)}',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 6));
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body);
        if (data is List && data.isNotEmpty && data[0] is List) {
          final sb = StringBuffer();
          for (final part in data[0]) {
            if (part is List && part.isNotEmpty && part[0] != null) {
              sb.write(part[0].toString());
            }
          }
          final translated = sb.toString().trim();
          if (translated.isNotEmpty) {
            _plotTranslationCache[cacheKey] = translated;
            return translated;
          }
        }
      }
    } catch (_) {}
    return text;
  }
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

  List<VodCategory> _applyOrder(List<VodCategory> cats) {
    if (widget.categoryOrder.isEmpty) return cats;
    final rank = <String, int>{};
    for (int i = 0; i < widget.categoryOrder.length; i++) {
      rank[widget.categoryOrder[i]] = i;
    }
    final copy = List<VodCategory>.from(cats);
    copy.sort((a, b) => (rank[a.id] ?? 999999).compareTo(rank[b.id] ?? 999999));
    return copy;
  }

  Future<void> _loadInitial() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (widget.section == VodSection.movies) {
        final cats = [VodCategory(id: '_recent10', name: switch (appLang.value) { 'de' => '10 zuletzt hinzugefügt', 'en' => '10 recently added', 'es' => '10 recién añadidos', _ => '10 zadnje ubačenih' }), VodCategory(id: '_watched', name: switch (appLang.value) { 'de' => 'Bereits gesehen', 'en' => 'Watched', 'es' => 'Vistos', _ => 'Već gledano' }), ..._applyOrder(await _service.fetchVodCategories())];
        final movies = await _service.fetchVodStreams();
        if (mounted) {
          setState(() {
            _categories = [
              VodCategory(id: 'all', name: tr('Svi filmovi', 'Alle Filme', 'All movies', 'Todas las películas')),
              ...cats,
            ];
            _movies = movies;
          });
        }
      } else {
        final cats = _applyOrder(await _service.fetchSeriesCategories());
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
        List<VodMovie> movies;
        if (catId == '_recent10') {
          final all = await _service.fetchVodStreams(categoryId: 'all');
          all.sort((a, b) => (int.tryParse(b.addedTimestamp) ?? 0).compareTo(int.tryParse(a.addedTimestamp) ?? 0));
          movies = all.take(10).toList();
        } else if (catId == '_watched') {
          final prefs = await SharedPreferences.getInstance();
          final ids = prefs.getStringList('watched_vod_ids') ?? [];
          if (ids.isEmpty) {
            movies = [];
          } else {
            final all = await _service.fetchVodStreams(categoryId: 'all');
            final byId = {for (final m in all) m.streamId: m};
            movies = ids.map((id) => byId[id]).whereType<VodMovie>().toList();
          }
        } else {
          movies = await _service.fetchVodStreams(categoryId: catId);
        }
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
                      const SizedBox(height: 7),
            if (detail.plot.isNotEmpty) ...[
              Text(
                tr('Kratak sadržaj:', 'Handlung:', 'Plot:', 'Sinopsis:'),
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF38BDF8),
                ),
              ),
              const SizedBox(height: 4),
              FutureBuilder<String>(
                future: _translatePlot(detail.plot),
                initialData: detail.plot,
                builder: (context, snap) => Text(
                  snap.data ?? detail.plot,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.4,
                    color: Colors.white70,
                  ),
                ),
              ),
              const SizedBox(height: 6),
            ],
                      if (detail.cast.isNotEmpty) ...[
                        Text(
                          tr('Glumci:', 'Besetzung:', 'Cast:', 'Reparto:'),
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
                          "${tr('Redatelj', 'Regisseur', 'Director', 'Director')}: ${detail.director}",
                          style: const TextStyle(
                            fontSize: 13,
                            color: Colors.white60,
                          ),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Row(
                        children: [
                          ElevatedButton.icon(
                            autofocus: true,
                            onPressed: () {
                              Navigator.of(ctx).pop();
                              Navigator.of(context).pop();
                        SharedPreferences.getInstance().then((prefs) { final ids = List<String>.from(prefs.getStringList('watched_vod_ids') ?? []); ids.remove(detail.movie.streamId); ids.insert(0, detail.movie.streamId); if (ids.length > 50) ids.removeRange(50, ids.length); prefs.setStringList('watched_vod_ids', ids); });
                              widget.onPlayStream(
                                detail.movie.buildStreamUrl(widget.config),
                                detail.movie.name,
                              );
                            },
                            icon: const Icon(Icons.play_arrow),
                            label: Text(tr('Reproduciraj film', 'Film abspielen', 'Play movie', 'Reproducir película')),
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
                            child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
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
        title: Text(isMovies ? tr('Filmovi', 'Filme', 'Movies', 'Películas') : tr('Serije', 'Serien', 'Series', 'Series')),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          SizedBox(
            width: 280,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              child: TextField(
                decoration: InputDecoration(isDense: true, 
                  hintText:
                      isMovies ? tr('Pretraži filmove...', 'Filme suchen...', 'Search movies...', 'Buscar películas...') : tr('Pretraži serije...', 'Serien suchen...', 'Search series...', 'Buscar series...'),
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
            width: 260,
            color: const Color(0xFF0F172A),
            padding: const EdgeInsets.all(10),
            child: ListView.builder(
              itemCount: _categories.length,
              itemBuilder: (_, idx) {
                final cat = _categories[idx];
                return Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: _TvFocusableGroupTile(
                    title: cat.name,
                    selected: cat.id == _selectedCatId,
                    onTap: () => _selectCategory(cat.id),
                  ),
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
                            return _TvFocusableVodPosterCard(
                              title: m.name,
                              posterUrl: m.posterUrl,
                              rating: m.rating,
                              fallbackIcon: Icons.movie,
                              onTap: () => _openMovieDetails(m),
                            );
                          } else {
                            final s = filteredSeries[idx];
                            return _TvFocusableVodPosterCard(
                              title: s.name,
                              posterUrl: s.posterUrl,
                              rating: s.rating,
                              fallbackIcon: Icons.tv,
                              onTap: () => _openSeriesEpisodes(s),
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

class _TvFocusableVodPosterCard extends StatefulWidget {
  final String title;
  final String posterUrl;
  final String rating;
  final IconData fallbackIcon;
  final VoidCallback onTap;

  const _TvFocusableVodPosterCard({
    required this.title,
    required this.posterUrl,
    required this.rating,
    required this.fallbackIcon,
    required this.onTap,
  });

  @override
  State<_TvFocusableVodPosterCard> createState() =>
      _TvFocusableVodPosterCardState();
}

class _TvFocusableVodPosterCardState extends State<_TvFocusableVodPosterCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      onFocusChange: (hasFocus) => setState(() => _focused = hasFocus),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent &&
            (event.logicalKey == LogicalKeyboardKey.select ||
                event.logicalKey == LogicalKeyboardKey.enter)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: _focused
                ? const Color(0xFF1E3A8A)
                : const Color(0xFF0F172A).withValues(alpha: 0.6),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused ? const Color(0xFF38BDF8) : Colors.transparent,
              width: 2.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: widget.posterUrl.isNotEmpty
                          ? Image.network(
                              widget.posterUrl,
                              fit: BoxFit.cover,
                              errorBuilder: (_, __, ___) =>
                                  Icon(widget.fallbackIcon, size: 48),
                            )
                          : Icon(widget.fallbackIcon, size: 48),
                    ),
                    if (widget.rating.isNotEmpty && widget.rating != '0')
                      Positioned(
                        top: 6,
                        right: 6,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(
                                Icons.star,
                                color: Colors.amber,
                                size: 13,
                              ),
                              const SizedBox(width: 3),
                              Text(
                                widget.rating,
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
                ),
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: _focused ? FontWeight.bold : FontWeight.normal,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}


class _ClickToSearchField extends StatefulWidget {
  final String query;
  final ValueChanged<String> onChanged;

  const _ClickToSearchField({
    required this.query,
    required this.onChanged,
  });

  @override
  State<_ClickToSearchField> createState() => _ClickToSearchFieldState();
}

class _ClickToSearchFieldState extends State<_ClickToSearchField> {
  bool _editing = false;
  late final TextEditingController _ctrl;
  final FocusNode _textFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _ctrl = TextEditingController(text: widget.query);
    _textFocus.addListener(() {
      if (!_textFocus.hasFocus && _editing && mounted) {
        setState(() => _editing = false);
      }
    });
  }

  @override
  void didUpdateWidget(covariant _ClickToSearchField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _ctrl.text && !_editing) {
      _ctrl.text = widget.query;
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _textFocus.dispose();
    super.dispose();
  }

  void _activateInput() {
    setState(() => _editing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _textFocus.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_editing) {
      return TextField(
        controller: _ctrl,
        focusNode: _textFocus,
        textInputAction: TextInputAction.search,
        onSubmitted: (_) => setState(() => _editing = false),
        decoration: InputDecoration(isDense: true, 
          hintText: tr('Traži kanal...', 'Kanal suchen...', 'Search channel...', 'Buscar canal...'),
          prefixIcon: const Icon(Icons.search, size: 20, color: Color(0xFF38BDF8)),
          suffixIcon: IconButton(
            icon: const Icon(Icons.close, size: 18),
            onPressed: () {
              _ctrl.clear();
              widget.onChanged('');
              setState(() => _editing = false);
            },
          ),
          filled: true,
          fillColor: const Color(0xFF1E293B),
          contentPadding: const EdgeInsets.symmetric(horizontal: 12),
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(10),
            borderSide: BorderSide(color: Color(0xFF38BDF8), width: 1.5),
          ),
        ),
        onChanged: widget.onChanged,
      );
    }

    return InkWell(
      onTap: _activateInput,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, size: 20, color: Colors.white70),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                widget.query.isEmpty ? tr('Traži kanal...', 'Kanal suchen...', 'Search channel...', 'Buscar canal...') : widget.query,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: widget.query.isEmpty ? Colors.white54 : Colors.white,
                  fontSize: 14,
                ),
              ),
            ),
            if (widget.query.isNotEmpty)
              GestureDetector(
                onTap: () {
                  _ctrl.clear();
                  widget.onChanged('');
                },
                child: const Icon(Icons.clear, size: 18, color: Colors.white70),
              ),
          ],
        ),
      ),
    );
  }
}

Future<File> _getCobraBackupFile() async {
  final now = DateTime.now();
  final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  final dir = Directory('/storage/emulated/0/Download/CobraTV');
      
  try {
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return File('${dir.path}/cobratv-backup-$dateStr.json');
  } catch (_) {}
  return File('${Directory.systemTemp.path}/cobratv-backup-$dateStr.json');
}

Future<void> _showCobraBackupDialog(BuildContext context) async {
  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      title: Text(
        tr('Sigurnosna kopija', 'Sichern & wiederherstellen', 'Backup & Restore', 'Copia de seguridad'),
        style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
      ),
      content: Text(
        tr(
          'Spremi sve postavke, grupe, skrivene kanale i redoslijed u JSON datoteku (po izboru ili u Download/CobraTV) ili podijeli kopiju.',
          'Speichere alle Einstellungen, Gruppen, ausgeblendeten Sender und Reihenfolgen als JSON-Datei (Dateiauswahl oder Download/CobraTV) oder teile die Sicherung.',
          'Save all settings, groups, hidden channels, and ordering to a JSON file (file picker or Download/CobraTV) or share the backup.',
          'Guarda todos los ajustes, grupos, canales ocultos y orden en un archivo JSON o comparte la copia.',
        ),
        style: const TextStyle(color: Colors.white70, fontSize: 13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(),
          child: Text(tr('Zatvori', 'Schließen', 'Close', 'Cerrar')),
        ),
        ElevatedButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            _importCobraBackup(context);
          },
          icon: const Icon(Icons.restore_rounded, size: 18),
          label: Text(tr('Vrati kopiju', 'Wiederherstellen', 'Restore', 'Restaurar')),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF334155),
            foregroundColor: Colors.white,
          ),
        ),
        ElevatedButton.icon(
          onPressed: () {
            Navigator.of(ctx).pop();
            _exportCobraBackup(context);
          },
          icon: const Icon(Icons.save_alt_rounded, size: 18),
          label: Text(tr('Spremi kopiju', 'Sicherung speichern...', 'Save backup...', 'Guardar copia...')),
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFF2563EB),
            foregroundColor: Colors.white,
          ),
        ),
      ],
    ),
  );
}

List<String> _getCobraBackupLocations() {
  final locs = <String>[
    '/storage/emulated/0/Download/CobraTV',
    '/storage/emulated/0/Download',
  ];
  final roots = <String>[
    '/storage',
    '/mnt/media_rw',
    '/mnt/usb_storage',
    '/mnt/usbdisk',
    '/mnt/removable',
    '/mnt/external_sd',
    '/mnt/sdcard',
    '/mnt/media',
    '/mnt/usb',
  ];
  for (final root in roots) {
    try {
      final d = Directory(root);
      if (!d.existsSync()) continue;
      for (final e in d.listSync()) {
        if (e is Directory) {
          final name = e.path.split('/').last;
          if (name == 'emulated' || name == 'self' || name == '0' ||
              name == 'storage' || name == 'media_rw' || name == 'media') continue;
          if (!locs.contains(e.path)) locs.add(e.path);
        }
      }
    } catch (_) {}
  }
  return locs;
}
Future<String?> _pickCobraBackupLocation(BuildContext context) async {
  final locs = _getCobraBackupLocations();
  return await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      backgroundColor: const Color(0xFF1E293B),
      title: Text(tr('Odaberi mjesto spremanja', 'Speicherort whlen', 'Choose save location', 'Elige ubicacin')),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (int i = 0; i < locs.length; i++)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: SizedBox(
                  width: double.infinity,
                  child: ElevatedButton(
                    autofocus: i == 0,
                    onPressed: () => Navigator.of(ctx).pop(locs[i]),
                    child: Text(
                      locs[i].endsWith('CobraTV')
                          ? tr('TV memorija (Download/CobraTV)', 'Interner Speicher (Download/CobraTV)', 'Internal storage (Download/CobraTV)', 'Almacenamiento interno (Download/CobraTV)')
                          : locs[i].endsWith('Download')
                              ? tr('Preuzimanja', 'Downloads', 'Downloads', 'Descargas')
                              : 'USB: ${locs[i].split('/').last}',
                    ),
                  ),
                ),
              ),
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Odustani', 'Abbrechen', 'Cancel', 'Cancelar')),
            ),
          ],
        ),
      ),
    ),
  );
}

Future<void> _exportCobraBackup(BuildContext context) async {
  try {
    final target = await _pickCobraBackupLocation(context);
    if (target == null) return;
    final prefs = await SharedPreferences.getInstance();
    final Map<String, dynamic> data = {};
    for (final key in prefs.getKeys()) {
      data[key] = prefs.get(key);
    }
    final jsonStr = jsonEncode(data);
    final now = DateTime.now();
    final dateStr = '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final dir = Directory(target);
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    final file = File('${dir.path}/cobratv-backup-$dateStr.json');
    await file.writeAsString(jsonStr);
    if (context.mounted) {
      await showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Text(
            tr('Kopija spremljena', 'Sicherung gespeichert', 'Backup saved', 'Copia guardada'),
            style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
          ),
          content: Text(
            file.path,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
          actions: [
            ElevatedButton(
              autofocus: true,
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Gotovo', 'Fertig', 'Done', 'Listo')),
            ),
          ],
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup greška: $e')),
      );
    }
  }
}
Future<void> _importCobraBackup(BuildContext context) async {
  try {
    final candidates = <File>[];
    void addFrom(Directory dir) {
      try {
        if (!dir.existsSync()) return;
        for (final e in dir.listSync()) {
          if (e is File && e.path.toLowerCase().contains('cobra') && e.path.toLowerCase().endsWith('.json')) {
            candidates.add(e);
          }
        }
      } catch (_) {}
    }
    addFrom(Directory('/storage/emulated/0/Download/CobraTV'));
    addFrom(Directory('/storage/emulated/0/Download'));
    for (final root in _getCobraBackupLocations()) {
      if (root.contains('/storage/emulated')) continue;
      addFrom(Directory(root));
      addFrom(Directory('$root/CobraTV'));
    }
    final seen = <String>{};
    final unique = <File>[];
    for (final f in candidates) {
      if (seen.add(f.path)) unique.add(f);
    }
    unique.sort((a, b) {
      try { return b.lastModifiedSync().compareTo(a.lastModifiedSync()); } catch (_) { return 0; }
    });
    if (unique.isEmpty) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr(
            'Nije pronađena nijedna JSON sigurnosna kopija (provjeri USB).',
            'Keine JSON-Sicherung gefunden (USB prüfen).',
            'No JSON backup found (check USB).',
            'No se encontró copia (revisa USB).',
          ))),
        );
      }
      return;
    }
    File? file;
    if (unique.length == 1) {
      file = unique.first;
    } else {
      file = await showDialog<File>(
        context: context,
        builder: (ctx) => AlertDialog(
          backgroundColor: const Color(0xFF1E293B),
          title: Text(tr('Odaberi kopiju', 'Sicherung wählen', 'Choose backup', 'Elige copia')),
          content: SizedBox(
            width: 520,
            height: 380,
            child: ListView.builder(
              itemCount: unique.length,
              itemBuilder: (_, i) {
                final f = unique[i];
                return ListTile(
                  autofocus: i == 0,
                  title: Text(f.path.split('/').last),
                  subtitle: Text(f.parent.path, maxLines: 1, overflow: TextOverflow.ellipsis),
                  onTap: () => Navigator.of(ctx).pop(f),
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('Odustani', 'Abbrechen', 'Cancel', 'Cancelar')),
            ),
          ],
        ),
      );
      if (file == null) return;
    }
    final content = await file.readAsString();
    final Map<String, dynamic> data = jsonDecode(content) as Map<String, dynamic>;
    final prefs = await SharedPreferences.getInstance();
    for (final entry in data.entries) {
      final v = entry.value;
      if (v is bool) {
        await prefs.setBool(entry.key, v);
      } else if (v is int) {
        await prefs.setInt(entry.key, v);
      } else if (v is double) {
        await prefs.setDouble(entry.key, v);
      } else if (v is String) {
        await prefs.setString(entry.key, v);
      } else if (v is List) {
        await prefs.setStringList(entry.key, v.map((e) => e.toString()).toList());
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(tr(
            'Kopija učitana! Ponovno pokrenite aplikaciju.',
            'Sicherung geladen! App bitte neu starten.',
            'Backup restored! Please restart the app.',
            'Copia restaurada! Reinicie la app.',
          )),
        ),
      );
    }
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Restore greška: $e')),
      );
    }
  }
}
class _HoldRepeatIconButton extends StatefulWidget {
  final String tooltip;
  final IconData icon;
  final bool enabled;
  final VoidCallback onTrigger;

  const _HoldRepeatIconButton({
    required this.tooltip,
    required this.icon,
    required this.enabled,
    required this.onTrigger,
  });

  @override
  State<_HoldRepeatIconButton> createState() => _HoldRepeatIconButtonState();
}

class _HoldRepeatIconButtonState extends State<_HoldRepeatIconButton> {
  static DateTime _lastTrigger = DateTime.fromMillisecondsSinceEpoch(0);

  void _triggerThrottled(int minMs) {
    if (!widget.enabled) return;
    final now = DateTime.now();
    if (now.difference(_lastTrigger).inMilliseconds >= minMs) {
      _lastTrigger = now;
      widget.onTrigger();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      onKeyEvent: (_, event) {
        final isOk = event.logicalKey == LogicalKeyboardKey.select ||
            event.logicalKey == LogicalKeyboardKey.enter ||
            event.logicalKey == LogicalKeyboardKey.gameButtonA;
        if (isOk && widget.enabled) {
          if (event is KeyDownEvent) {
            _triggerThrottled(0);
            return KeyEventResult.handled;
          } else if (event is KeyRepeatEvent) {
            _triggerThrottled(75);
            return KeyEventResult.handled;
          } else if (event is KeyUpEvent) {
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: IconButton(
        tooltip: widget.tooltip,
        icon: Icon(
          widget.icon,
          size: 19,
          color: widget.enabled ? Colors.white : Colors.white24,
        ),
        onPressed: widget.enabled ? () => _triggerThrottled(0) : null,
      ),
    );
  }
}












const String _kDefaultExtraEpgUrls =
    'https://epgshare01.online/epgshare01/epg_ripper_HR1.xml.gz\n'
    'https://epgshare01.online/epgshare01/epg_ripper_BA1.xml.gz\n'
    'https://epgshare01.online/epgshare01/epg_ripper_RS1.xml.gz';




class _ModernSettingsRow extends StatefulWidget {
  final IconData icon; final String title; final String subtitle; final VoidCallback onTap; final bool autofocus;
  const _ModernSettingsRow({required this.icon, required this.title, required this.subtitle, required this.onTap, this.autofocus = false});
  @override State<_ModernSettingsRow> createState() => _ModernSettingsRowState();
}
class _ModernSettingsRowState extends State<_ModernSettingsRow> {
  bool _focused = false;
  @override Widget build(BuildContext context) {
    final bg = _focused ? const Color(0xFF3B82F6) : const Color(0xFF162033);
    final fg = _focused ? Colors.white : Colors.white;
    final sub = _focused ? Colors.white70 : const Color(0xFFCBD5E1);
    final borderColor = _focused ? const Color(0xFF60A5FA) : const Color(0xFF26354F);
    final borderWidth = _focused ? 3.0 : 1.0;
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, e) => (e is KeyDownEvent && (e.logicalKey == LogicalKeyboardKey.select || e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.space)) ? (() { widget.onTap(); return KeyEventResult.handled; })() : KeyEventResult.ignored,
      child: InkWell(
        onTap: widget.onTap,
        borderRadius: BorderRadius.circular(14),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor, width: borderWidth),
            boxShadow: _focused ? [
              BoxShadow(
                color: const Color(0xFF3B82F6).withValues(alpha: 0.4),
                blurRadius: 8,
                spreadRadius: 2,
              ),
            ] : null,
          ),
          child: Row(children: [
            Icon(widget.icon, color: _focused ? Colors.white : const Color(0xFF93C5FD), size: 30),
            const SizedBox(width: 20),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(widget.title, style: TextStyle(color: fg, fontSize: 18, fontWeight: _focused ? FontWeight.bold : FontWeight.w700)),
              const SizedBox(height: 4),
              Text(widget.subtitle, style: TextStyle(color: sub, fontSize: 14)),
            ])),
            if (_focused) const Icon(Icons.chevron_right_rounded, color: Colors.white, size: 32),
            if (!_focused) Icon(Icons.chevron_right_rounded, color: fg.withValues(alpha: 0.7), size: 28),
          ]),
        ),
      ),
    );
  }
}
