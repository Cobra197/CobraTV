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
  static const String _prefsGroupOrderKey = 'cobratv_group_order_v1';
  static const String _prefsGroupAliasesKey = 'cobratv_group_aliases_v1';
  static const String _prefsCustomGroupsKey = 'cobratv_custom_groups_v1';
  static const String _prefsCustomGroupMembersKey = 'cobratv_custom_group_members_v1';
  static const String _prefsHiddenGroupsKey = 'cobratv_hidden_groups_v1';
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
  String? _errorMessage;

  List<String> _customGroupOrder = [];
  Map<String, String> _groupAliases = {};
  List<String> _customGroups = [];
  Map<String, List<String>> _customGroupMembers = {};
  Set<String> _hiddenGroups = {};
  Map<String, List<String>> _customChannelOrder = {};
  List<String> _movieCategoryOrder = [];
  List<String> _seriesCategoryOrder = [];
  ChannelSortMode _sortMode = ChannelSortMode.custom;
  bool _editChannelsMode = false;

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
  bool _isCatchupPlayback = false;
  String? _expDateText;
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
        bufferSize: 16 * 1024 * 1024,
        logLevel: MPVLogLevel.warn,
      ),
    );
    _videoController = VideoController(_player);

    if (_player.platform is NativePlayer) {
      final native = _player.platform as NativePlayer;
      await native.setProperty('hwdec', 'auto-safe');
      await native.setProperty('vd-lavc-dr', 'no');
      await native.setProperty('framedrop', 'vo');
      await native.setProperty('cache', 'yes');
      await native.setProperty('cache-secs', '6');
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
      await _stopPlayback();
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
                        return CheckboxListTile(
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
                        );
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

    if (diffDays == 0) return 'Danas $hm';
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
                    'Vrati trenutnu emisiju na početak (${_formatLocalHm(runningNow.startUtc)} – ${runningNow.title})',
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
              const Text(
                'Emisije iz zadnja 2 dana (odaberite za reprodukciju):',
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
                                '${_formatLocalDayAndHm(entry.startUtc)} – ${_formatLocalHm(entry.endUtc)} (${entry.fullDurationMinutes} min)${isCurrent ? ' • TRENUTNO IDE' : ''}',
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

  Future<void> _playChannel(Channel channel, {bool fullScreen = false}) async {
    final reqId = ++_playRequestId;
    setState(() {
      _currentChannel = channel;
      _currentStreamTitle = channel.name;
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
      await (_player.platform as NativePlayer).setProperty('cache-secs', '6');
    }
    await Future.delayed(const Duration(milliseconds: 150));
    try { await _player.open(Media(channel.url), play: true); } catch (_) {}
  }

  Future<void> _playVodUrl(String url, String title) async {
    final reqId = ++_playRequestId;
    setState(() {
      _currentChannel = null;
      _currentStreamTitle = title;
      _currentEpg = const ShortEpgInfo();
      _isVodPlayback = true;
      _isCatchupPlayback = false;
      _isFullScreen = true;
    });
    _triggerOsdBanner();
    await _player.stop();
    if (reqId != _playRequestId) return;
    await Future.delayed(const Duration(milliseconds: 150));
    try { await _player.open(Media(url), play: true); } catch (_) {}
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
                            'Sada (${_currentEpg.nowTimeRange}): ${_currentEpg.nowTitle}',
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
                            'Slijedi (${_currentEpg.nextTimeRange}): ${_currentEpg.nextTitle}',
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
                    Text(
                      clockText,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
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
            focusNode: FocusNode()..requestFocus(),
            autofocus: true,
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
              if (event.logicalKey == LogicalKeyboardKey.escape ||
                  event.logicalKey == LogicalKeyboardKey.goBack) {
                _exitFullScreen();
              } else if (event.logicalKey == LogicalKeyboardKey.info) {
                _triggerOsdBanner(toggleIfVisible: true);
              } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                _seekRelativeSeconds(-30);
              } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                _seekRelativeSeconds(30);
              } else if (event.logicalKey == LogicalKeyboardKey.channelUp ||
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                _switchChannelRelative(-1);
              } else if (event.logicalKey == LogicalKeyboardKey.channelDown ||
                  event.logicalKey == LogicalKeyboardKey.arrowDown) {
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
                    child: Transform.scale(scaleY: -1, child: Video(
                      controller: _videoController,
                      controls: NoVideoControls,
                    )),
                  ),
                  _buildFullScreenOsdBanner(),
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
          _confirmExitApp();
        }
      },
      child: Scaffold(
        body: SafeArea(
          child: Row(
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
                          child: Container(
                            width: 92,
                            height: 92,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: const Color(0xFF38BDF8),
                                width: 2,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0x660284C7),
                                  blurRadius: 12,
                                ),
                              ],
                            ),
                            child: ClipOval(
                              child: Image.asset(
                                'assets/app_logo.jpg',
                                fit: BoxFit.cover,
                              ),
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
                              label: const Text('Gotovo'),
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
                                            editMode: _editChannelsMode &&
                                                _searchQuery.trim().isEmpty,
                                            canMoveUp: index > 0,
                                            canMoveDown:
                                                index < visibleChannels.length - 1,
                                            onTap: () {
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
                      const SizedBox(height: 10),
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            color: Colors.black,
                            child: _currentStreamTitle == null
                                ? const Center(
                                    child: Text(
                                      'Odaberite kanal za reprodukciju\n(Dugi pritisak OK na kanalu = Arhiva 2 dana)',
                                      textAlign: TextAlign.center,
                                      style: TextStyle(color: Colors.white70),
                                    ),
                                  )
                                : Transform.scale(scaleY: -1, child: Video(
                                    controller: _videoController,
                                    controls: AdaptiveVideoControls,
                                  )),
                          ),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              _currentStreamTitle ?? tr('Spremno', 'Bereit', 'Ready', 'Listo'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                          if (_currentChannel != null &&
                              _currentChannel!.hasArchive) ...[
                            OutlinedButton.icon(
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
                            ElevatedButton.icon(
                              onPressed: () {
                                setState(() => _isFullScreen = true);
                                _triggerOsdBanner();
                              },
                              icon: const Icon(Icons.fullscreen, size: 18),
                              label: Text(tr('Cijeli ekran', 'Vollbild', 'Fullscreen', 'Pantalla completa')),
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
                                  'Sada (${_currentEpg.nowTimeRange}): ${_currentEpg.nowTitle}',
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
                                  'Slijedi (${_currentEpg.nextTimeRange}): ${_currentEpg.nextTitle}',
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
        : widget.selected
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
                  : widget.selected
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
        : widget.isPlaying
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
                                    ? const Color(0xFF7DD3FC)
                                    : Colors.white38,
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
          if (widget.editMode) ...[
            IconButton(
              tooltip: 'Pomakni gore',
              icon: Icon(
                Icons.arrow_upward,
                size: 19,
                color: widget.canMoveUp ? Colors.white : Colors.white24,
              ),
              onPressed: widget.canMoveUp ? widget.onMoveUp : null,
            ),
            IconButton(
              tooltip: 'Pomakni dolje',
              icon: Icon(
                Icons.arrow_downward,
                size: 19,
                color: widget.canMoveDown ? Colors.white : Colors.white24,
              ),
              onPressed: widget.canMoveDown ? widget.onMoveDown : null,
            ),
          ],
          if (!widget.editMode && widget.channel.hasArchive)
            Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Dodaj u grupu',
                  padding: const EdgeInsets.all(2),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                  icon: Icon(
                    Icons.create_new_folder_outlined,
                    size: 17,
                    color: _focused ? Colors.orange.shade800 : Colors.amber,
                  ),
                  onPressed: widget.onAssignGroup,
                ),
                IconButton(
                  tooltip: 'Arhiva / Vrati na početak',
                  padding: const EdgeInsets.all(2),
                  constraints: const BoxConstraints(minWidth: 28, minHeight: 24),
                  icon: Icon(
                    Icons.history,
                    size: 17,
                    color: _focused ? Colors.blue.shade800 : const Color(0xFF38BDF8),
                  ),
                  onPressed: widget.onLongPress,
                ),
              ],
            )
          else
            IconButton(
              tooltip: 'Dodaj u grupu',
              padding: const EdgeInsets.all(4),
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              icon: Icon(
                Icons.create_new_folder_outlined,
                size: 18,
                color: _focused ? Colors.orange.shade800 : Colors.amber,
              ),
              onPressed: widget.onAssignGroup,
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
  final List<String> customGroups;
  final Set<String> hiddenGroups;
  final bool editChannelsMode;
  final List<String> movieCategoryOrder;
  final List<String> seriesCategoryOrder;

  const SettingsPage({
    super.key,
    required this.initialConfig,
    required this.allGroups,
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
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 3,
      child: Scaffold(
        appBar: AppBar(
          title: Text(tr('Postavke CobraTV', 'CobraTV Einstellungen', 'CobraTV Settings', 'Ajustes CobraTV')),
          backgroundColor: Color(0xFF0F172A),
          bottom: TabBar(
            indicatorColor: Color(0xFF38BDF8),
            tabs: [
              Tab(icon: Icon(Icons.live_tv), text: tr('IPTV lista i EPG', 'IPTV-Liste & EPG', 'IPTV list & EPG', 'Lista IPTV y EPG')),
              Tab(
                icon: Icon(Icons.folder_copy_outlined),
                text: tr('TV grupe i kanali', 'TV-Gruppen & Kanäle', 'TV groups & channels', 'Grupos TV y canales'),
              ),
              Tab(
                icon: Icon(Icons.movie_filter_outlined),
                text: tr('Grupe filmova i serija', 'Film- & Seriengruppen', 'Movie & series groups', 'Grupos de cine y series'),
              ),
            ],
          ),
          actions: [
            Padding(
              padding: const EdgeInsets.only(right: 16),
              child: ElevatedButton.icon(
                onPressed: _saveAndClose,
                icon: const Icon(Icons.check),
                label: Text(tr('Spremi promjene', 'Änderungen speichern', 'Save changes', 'Guardar cambios')),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white,
                ),
              ),
            ),
          ],
        ),
        body: TabBarView(
          children: [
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
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                        margin: const EdgeInsets.only(bottom: 16),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0F172A),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF1E293B)),
                        ),
                        child: Row(
                          children: [
                            Expanded(child: Text(tr('Vremenski pomak EPG vodiča:', 'EPG-Zeitverschiebung:', 'EPG time offset:', 'Desfase EPG:'),
                                style: TextStyle(fontSize: 15),
                              ),
                            ),
                            OutlinedButton(
                              onPressed: () => setState(() => _epgOffset -= 30),
                              child: const Text('- 30 min'),
                            ),
                            Padding(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 14),
                              child: Text(
                                _epgOffset == 0
                                    ? '0 min'
                                    : '${_epgOffset > 0 ? '+' : ''}$_epgOffset min',
                                style: const TextStyle(
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF38BDF8),
                                ),
                              ),
                            ),
                            OutlinedButton(
                              onPressed: () => setState(() => _epgOffset += 30),
                              child: const Text('+ 30 min'),
                            ),
                          ],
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
                              title: const Text(
                                'Uključi strelice za ručno slaganje kanala u 2. stupcu',
                                style: TextStyle(fontSize: 13),
                              ),
                              value: _enableChannelReorder,
                              onChanged: (v) =>
                                  setState(() => _enableChannelReorder = v),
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
        final cats = _applyOrder(await _service.fetchVodCategories());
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
                      const SizedBox(height: 7),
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
                        const SizedBox(height: 6),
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
                        const SizedBox(height: 8),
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
        title: Text(isMovies ? 'Filmovi' : 'Serije'),
        backgroundColor: const Color(0xFF0F172A),
        actions: [
          SizedBox(
            width: 280,
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 16),
              child: TextField(
                decoration: InputDecoration(isDense: true, 
                  hintText:
                      isMovies ? 'Pretraži filmove...' : 'Pretraži serije...',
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
  final downloadFile = File('/storage/emulated/0/Download/cobra71tv_backup.json');
  try {
    final parent = downloadFile.parent;
    if (await parent.exists()) {
      // Testiramo imamo li pravo pisanja
      final testFile = File('${parent.path}/.cobra_test');
      await testFile.writeAsString('ok');
      await testFile.delete();
      return downloadFile;
    }
  } catch (_) {}
  // Fallback u internu mapu aplikacije ako Android blokira Download
  return File('${Directory.systemTemp.path}/cobra71tv_backup.json');
}

Future<void> _exportCobraBackup(BuildContext context) async {
  try {
    final prefs = await SharedPreferences.getInstance();
    final Map<String, dynamic> data = {};
    for (final k in prefs.getKeys()) {
      data[k] = prefs.get(k);
    }
    final file = await _getCobraBackupFile();
    await file.writeAsString(jsonEncode(data));
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Backup spremljen: ${file.path}')),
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
    File file = File('/storage/emulated/0/Download/cobra71tv_backup.json');
    if (!await file.exists()) {
      file = File('${Directory.systemTemp.path}/cobra71tv_backup.json');
    }
    if (!await file.exists()) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('Datoteka cobra71tv_backup.json nije pronađena.', 'Datei cobra71tv_backup.json nicht gefunden.', 'File cobra71tv_backup.json not found.', 'Archivo cobra71tv_backup.json no encontrado.'))),
        );
      }
      return;
    }
    final raw = await file.readAsString();
    final Map<String, dynamic> data = jsonDecode(raw);
    final prefs = await SharedPreferences.getInstance();
    for (final entry in data.entries) {
      final v = entry.value;
      if (v is String) {
        await prefs.setString(entry.key, v);
      } else if (v is bool) {
        await prefs.setBool(entry.key, v);
      } else if (v is int) {
        await prefs.setInt(entry.key, v);
      } else if (v is double) {
        await prefs.setDouble(entry.key, v);
      } else if (v is List) {
        await prefs.setStringList(entry.key, v.map((e) => e.toString()).toList());
      }
    }
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('Backup učitan! Ponovno pokrenite aplikaciju.', 'Backup geladen! App bitte neu starten.', 'Backup restored! Please restart the app.', '¡Backup restaurado! Reinicie la app.'))),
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

