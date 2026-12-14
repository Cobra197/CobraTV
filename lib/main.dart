import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'xtream_vod_models.dart';

import 'app_updater.dart';
import 'backup_manager.dart';
import 'catchup_service.dart';
import 'epg_service.dart';
import 'parental_control_manager.dart';
import 'tv_remote_config_server.dart';
import 'vod_browser_page.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();

  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeLeft,
    DeviceOrientation.landscapeRight,
  ]);
  await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);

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
        scaffoldBackgroundColor: const Color(0xFF0F1115),
        colorScheme: const ColorScheme.dark(
          primary: Colors.blueAccent,
          secondary: Colors.lightBlueAccent,
        ),
      ),
      home: const AndroidTvIptvPage(),
    );
  }
}

// ============================================================================
// MODELI PODATAKA I KONFIGURACIJA
// ============================================================================

enum IptvSourceType { m3u, xtream }

class IptvSourceConfig {
  static const String prefKey = 'iptv_source_config';
  static const String legacyM3uPrefKey = 'custom_m3u_url';
  static const String defaultM3uUrl =
      'https://iptv-org.github.io/iptv/index.m3u';

  final IptvSourceType type;
  final String m3uUrl;
  final String xtreamServer;
  final String xtreamUsername;
  final String xtreamPassword;
  final int epgOffsetMinutes;

  const IptvSourceConfig({
    required this.type,
    this.m3uUrl = defaultM3uUrl,
    this.xtreamServer = '',
    this.xtreamUsername = '',
    this.xtreamPassword = '',
    this.epgOffsetMinutes = 0,
  });

  Duration get epgOffset => Duration(minutes: epgOffsetMinutes);

  factory IptvSourceConfig.defaultConfig() => const IptvSourceConfig(
        type: IptvSourceType.m3u,
        m3uUrl: defaultM3uUrl,
        epgOffsetMinutes: 0,
      );

  Map<String, dynamic> toJson() => {
        'type': type.name,
        'm3uUrl': m3uUrl,
        'xtreamServer': xtreamServer,
        'xtreamUsername': xtreamUsername,
        'xtreamPassword': xtreamPassword,
        'epgOffsetMinutes': epgOffsetMinutes,
      };

  factory IptvSourceConfig.fromJson(Map<String, dynamic> json) {
    final typeStr = json['type']?.toString() ?? 'm3u';
    return IptvSourceConfig(
      type: typeStr == 'xtream' ? IptvSourceType.xtream : IptvSourceType.m3u,
      m3uUrl: json['m3uUrl']?.toString() ?? defaultM3uUrl,
      xtreamServer: json['xtreamServer']?.toString() ?? '',
      xtreamUsername: json['xtreamUsername']?.toString() ?? '',
      xtreamPassword: json['xtreamPassword']?.toString() ?? '',
      epgOffsetMinutes:
          int.tryParse(json['epgOffsetMinutes']?.toString() ?? '0') ?? 0,
    );
  }

  Future<void> save() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(prefKey, jsonEncode(toJson()));
  }

  static Future<IptvSourceConfig> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(prefKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw) as Map<String, dynamic>;
        return IptvSourceConfig.fromJson(decoded);
      } catch (_) {}
    }

    final legacyUrl = prefs.getString(legacyM3uPrefKey);
    if (legacyUrl != null && legacyUrl.trim().isNotEmpty) {
      return IptvSourceConfig(
        type: IptvSourceType.m3u,
        m3uUrl: legacyUrl.trim(),
      );
    }

    return IptvSourceConfig.defaultConfig();
  }
}

class Channel {
  final String name;
  final String url;
  final String group;
  final String logo;
  final String tvgId;

  // Catch-up / TV arhiva
  final bool hasCatchup;
  final int catchupDays;
  final String catchupType;
  final String catchupSource;
  final String streamId;

  const Channel({
    required this.name,
    required this.url,
    this.group = 'Opšte',
    this.logo = '',
    this.tvgId = '',
    this.hasCatchup = false,
    this.catchupDays = 0,
    this.catchupType = 'default',
    this.catchupSource = '',
    this.streamId = '',
  });

  String get uniqueKey =>
      tvgId.trim().isNotEmpty ? 'id:${tvgId.trim()}' : 'url:${url.trim()}';

  Map<String, dynamic> toJson() => {
        'name': name,
        'url': url,
        'group': group,
        'logo': logo,
        'tvgId': tvgId,
        'hasCatchup': hasCatchup,
        'catchupDays': catchupDays,
        'catchupType': catchupType,
        'catchupSource': catchupSource,
        'streamId': streamId,
      };

  factory Channel.fromJson(Map<String, dynamic> json) => Channel(
        name: json['name']?.toString() ?? 'Kanal',
        url: json['url']?.toString() ?? '',
        group: json['group']?.toString() ?? 'Opšte',
        logo: json['logo']?.toString() ?? '',
        tvgId: json['tvgId']?.toString() ?? '',
        hasCatchup: json['hasCatchup'] == true,
        catchupDays:
            int.tryParse(json['catchupDays']?.toString() ?? '0') ?? 0,
        catchupType: json['catchupType']?.toString() ?? 'default',
        catchupSource: json['catchupSource']?.toString() ?? '',
        streamId: json['streamId']?.toString() ?? '',
      );
}

// ============================================================================
// FAVORITI, SAKRIVENI KANALI I LOKALNI KEŠ
// ============================================================================

class TvLibraryManager extends ChangeNotifier {
  static const String _favKey = 'tv_favorite_channels';
  static const String _hiddenChannelsKey = 'tv_hidden_channels';
  static const String _hiddenGroupsKey = 'tv_hidden_groups';
  static const String _lastChannelKey = 'tv_last_channel_key';
  static const String _cachedPlaylistKey = 'tv_cached_playlist_v1';
  static const String _cachedEpgUrlKey = 'tv_cached_epg_url_v1';

  Set<String> _favorites = {};
  Set<String> _hiddenChannels = {};
  Set<String> _hiddenGroups = {};

  Set<String> get favorites => _favorites;
  int get hiddenCount => _hiddenChannels.length + _hiddenGroups.length;

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    _favorites = (prefs.getStringList(_favKey) ?? []).toSet();
    _hiddenChannels = (prefs.getStringList(_hiddenChannelsKey) ?? []).toSet();
    _hiddenGroups = (prefs.getStringList(_hiddenGroupsKey) ?? []).toSet();
    notifyListeners();
  }

  bool isFavorite(String uniqueKey) => _favorites.contains(uniqueKey);
  bool isChannelHidden(String uniqueKey) => _hiddenChannels.contains(uniqueKey);
  bool isGroupHidden(String groupName) => _hiddenGroups.contains(groupName);

  Future<void> toggleFavorite(String uniqueKey) async {
    if (_favorites.contains(uniqueKey)) {
      _favorites.remove(uniqueKey);
    } else {
      _favorites.add(uniqueKey);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_favKey, _favorites.toList());
  }

  Future<void> toggleHideChannel(String uniqueKey) async {
    if (_hiddenChannels.contains(uniqueKey)) {
      _hiddenChannels.remove(uniqueKey);
    } else {
      _hiddenChannels.add(uniqueKey);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_hiddenChannelsKey, _hiddenChannels.toList());
  }

  Future<void> toggleHideGroup(String groupName) async {
    if (_hiddenGroups.contains(groupName)) {
      _hiddenGroups.remove(groupName);
    } else {
      _hiddenGroups.add(groupName);
    }
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_hiddenGroupsKey, _hiddenGroups.toList());
  }

  Future<void> unhideAll() async {
    _hiddenChannels.clear();
    _hiddenGroups.clear();
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_hiddenChannelsKey);
    await prefs.remove(_hiddenGroupsKey);
  }

  Future<void> saveLastChannelKey(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_lastChannelKey, key);
  }

  Future<String?> loadLastChannelKey() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_lastChannelKey);
  }

  Future<void> saveCachedPlaylist(
    List<Channel> channels, {
    String? epgUrl,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(channels.map((c) => c.toJson()).toList());
      await prefs.setString(_cachedPlaylistKey, encoded);
      if (epgUrl != null && epgUrl.isNotEmpty) {
        await prefs.setString(_cachedEpgUrlKey, epgUrl);
      }
    } catch (_) {}
  }

  Future<({List<Channel> channels, String? epgUrl})> loadCachedPlaylist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachedPlaylistKey);
      final epgUrl = prefs.getString(_cachedEpgUrlKey);
      if (raw == null || raw.isEmpty) {
        return (channels: <Channel>[], epgUrl: epgUrl);
      }
         final list = jsonDecode(raw) as List<dynamic>;
   final List<Channel> channels = [];
   for (final item in list) {
     if (item is Map<String, dynamic>) {
       final ch = Channel.fromJson(item);
       if (ch.url.isNotEmpty) channels.add(ch);
     }
   }
   return (channels: channels, epgUrl: epgUrl);

    } catch (_) {
      return (channels: <Channel>[], epgUrl: null);
    }
  }
}

// ============================================================================
// ANDROID TV D-PAD KOMPONENTE
// ============================================================================

class TvFocusableButton extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final bool isPrimary;
  final bool isSelected;
  final IconData? icon;
  final String label;
  final VoidCallback onPressed;

  const TvFocusableButton({
    super.key,
    this.focusNode,
    this.autofocus = false,
    this.isPrimary = false,
    this.isSelected = false,
    this.icon,
    required this.label,
    required this.onPressed,
  });

  @override
  State<TvFocusableButton> createState() => _TvFocusableButtonState();
}

class _TvFocusableButtonState extends State<TvFocusableButton> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    final bgColor = _isFocused
        ? Colors.blueAccent
        : (widget.isPrimary
            ? Colors.blueAccent.withValues(alpha: 0.75)
            : (widget.isSelected
                ? Colors.white.withValues(alpha: 0.16)
                : Colors.white.withValues(alpha: 0.08)));

    return FocusableActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onShowFocusHighlight: (focused) => setState(() => _isFocused = focused),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onPressed();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isFocused
                  ? Colors.white
                  : (widget.isSelected ? Colors.blueAccent : Colors.white12),
              width: _isFocused ? 2.2 : 1.2,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 18, color: Colors.white),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: (_isFocused || widget.isSelected || widget.isPrimary)
                        ? FontWeight.bold
                        : FontWeight.w500,
                    color: Colors.white,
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

/// Prepoznaje kratki i dugi pritisak tipke OK na daljinskom upravljaču
class TvRemoteActionDetector extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final ValueChanged<bool>? onFocusChange;
  final VoidCallback onShortPress;
  final VoidCallback onLongPress;
  final Widget child;

  const TvRemoteActionDetector({
    super.key,
    this.focusNode,
    this.autofocus = false,
    this.onFocusChange,
    required this.onShortPress,
    required this.onLongPress,
    required this.child,
  });

  @override
  State<TvRemoteActionDetector> createState() => _TvRemoteActionDetectorState();
}

class _TvRemoteActionDetectorState extends State<TvRemoteActionDetector> {
  Timer? _longPressTimer;
  bool _longPressTriggered = false;
  bool _isKeyDown = false;

  bool _isSelectKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.gameButtonA;
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (!_isSelectKey(event.logicalKey)) return KeyEventResult.ignored;

    if (event is KeyDownEvent) {
      if (_isKeyDown) return KeyEventResult.handled;
      _isKeyDown = true;
      _longPressTriggered = false;
      _longPressTimer?.cancel();
      _longPressTimer = Timer(const Duration(milliseconds: 550), () {
        _longPressTriggered = true;
        widget.onLongPress();
      });
      return KeyEventResult.handled;
    }

    if (event is KeyUpEvent) {
      _isKeyDown = false;
      _longPressTimer?.cancel();
      if (!_longPressTriggered) {
        widget.onShortPress();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: widget.onFocusChange,
      onKeyEvent: _handleKey,
      child: GestureDetector(
        onTap: widget.onShortPress,
        onLongPress: widget.onLongPress,
        child: widget.child,
      ),
    );
  }
}

/// D-pad traka za pretragu (otvara tastaturu tek nakon pritiska na OK)
class TvSearchBar extends StatefulWidget {
  final String query;
  final bool isEditing;
  final FocusNode boxFocusNode;
  final ValueChanged<bool> onEditingChanged;
  final ValueChanged<String> onQueryChanged;
  final VoidCallback onClear;
  final VoidCallback onSubmitToResults;

  const TvSearchBar({
    super.key,
    required this.query,
    required this.isEditing,
    required this.boxFocusNode,
    required this.onEditingChanged,
    required this.onQueryChanged,
    required this.onClear,
    required this.onSubmitToResults,
  });

  @override
  State<TvSearchBar> createState() => _TvSearchBarState();
}

class _TvSearchBarState extends State<TvSearchBar> {
  late final TextEditingController _controller;
  bool _isBoxFocused = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.query);
  }

  @override
  void didUpdateWidget(covariant TvSearchBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.query != _controller.text) {
      _controller.text = widget.query;
      _controller.selection =
          TextSelection.collapsed(offset: _controller.text.length);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.isEditing) {
      return Container(
        height: 44,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: const Color(0xFF1A1E27),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Colors.blueAccent, width: 2),
        ),
        child: Row(
          children: [
            const Icon(Icons.search, size: 18, color: Colors.blueAccent),
            const SizedBox(width: 8),
            Expanded(
              child: TextField(
                controller: _controller,
                autofocus: true,
                textInputAction: TextInputAction.search,
                style: const TextStyle(fontSize: 15),
                decoration: const InputDecoration(
                  hintText: 'Upišite naziv...',
                  border: InputBorder.none,
                  isDense: true,
                ),
                onChanged: widget.onQueryChanged,
                onSubmitted: (_) {
                  widget.onEditingChanged(false);
                  widget.onSubmitToResults();
                },
              ),
            ),
            if (widget.query.isNotEmpty)
              IconButton(
                icon: const Icon(Icons.close, size: 18),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(),
                onPressed: widget.onClear,
              ),
          ],
        ),
      );
    }

    return FocusableActionDetector(
      focusNode: widget.boxFocusNode,
      onShowFocusHighlight: (focused) => setState(() => _isBoxFocused = focused),
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onEditingChanged(true);
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: () => widget.onEditingChanged(true),
        child: Container(
          height: 44,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: const Color(0xFF1A1E27),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isBoxFocused ? Colors.white : Colors.white12,
              width: _isBoxFocused ? 2.2 : 1.0,
            ),
          ),
          child: Row(
            children: [
              const Icon(Icons.search, size: 18, color: Colors.white54),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.query.isEmpty
                      ? 'Pretraži (pritisni OK)...'
                      : widget.query,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 14,
                    color: widget.query.isEmpty ? Colors.white54 : Colors.white,
                  ),
                ),
              ),
              if (widget.query.isNotEmpty)
                GestureDetector(
                  onTap: widget.onClear,
                  child: const Icon(Icons.close, size: 18, color: Colors.white70),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// EPG PRIKAZ I DNEVNI TV VODIČ
// ============================================================================

String _formatHhMm(DateTime utcTime) {
  final local = utcTime.toLocal();
  final h = local.hour.toString().padLeft(2, '0');
  final m = local.minute.toString().padLeft(2, '0');
  return '$h:$m';
}

class EpgNowNextPanel extends StatelessWidget {
  final Channel channel;
  final EpgService epgService;

  const EpgNowNextPanel({
    super.key,
    required this.channel,
    required this.epgService,
  });

  @override
  Widget build(BuildContext context) {
    final nowNext = epgService.getNowAndNext(
      tvgId: channel.tvgId,
      channelName: channel.name,
    );

    if (nowNext.current == null && nowNext.next == null) {
      return const Text(
        'EPG vodič nije dostupan za ovaj kanal.',
        style: TextStyle(fontSize: 14, color: Colors.white54),
      );
    }

    final current = nowNext.current;
    final next = nowNext.next;
    final nowUtc = DateTime.now().toUtc();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (current != null) ...[
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.blueAccent,
                  borderRadius: BorderRadius.circular(5),
                ),
                child: const Text(
                  'SADA',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${_formatHhMm(current.start)} - ${_formatHhMm(current.stop)}',
                style: const TextStyle(fontSize: 13, color: Colors.white70),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  current.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: current.progressAt(nowUtc),
              minHeight: 4,
              backgroundColor: Colors.white12,
              valueColor:
                  const AlwaysStoppedAnimation<Color>(Colors.blueAccent),
            ),
          ),
        ],
        if (next != null) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              const Text(
                'SLEDEĆE:',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Colors.white54,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                _formatHhMm(next.start),
                style: const TextStyle(fontSize: 13, color: Colors.white60),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  next.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ),
            ],
          ),
        ],
      ],
    );
  }
}

class ChannelSchedulePage extends StatefulWidget {
  final Channel channel;
  final EpgService epgService;

  const ChannelSchedulePage({
    super.key,
    required this.channel,
    required this.epgService,
  });

  @override
  State<ChannelSchedulePage> createState() => _ChannelSchedulePageState();
}

class _ChannelSchedulePageState extends State<ChannelSchedulePage> {
  late List<DateTime> _days;
  late DateTime _selectedDay;

  @override
  void initState() {
    super.initState();
    _days = widget.epgService.getAvailableDates(
      tvgId: widget.channel.tvgId,
      channelName: widget.channel.name,
    );
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    if (_days.isEmpty) {
      _days = [today];
      _selectedDay = today;
    } else {
      _selectedDay = _days.firstWhere(
        (d) =>
            d.year == today.year &&
            d.month == today.month &&
            d.day == today.day,
        orElse: () => _days.first,
      );
    }
  }

  String _formatDayLabel(DateTime d) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final diff = d.difference(today).inDays;
    if (diff == 0) return 'Danas';
    if (diff == -1) return 'Juče';
    if (diff == 1) return 'Sutra';
    return '${d.day.toString().padLeft(2, '0')}.${d.month.toString().padLeft(2, '0')}.';
  }

  @override
  Widget build(BuildContext context) {
    final programs = widget.epgService.getProgramsForDay(
      tvgId: widget.channel.tvgId,
      channelName: widget.channel.name,
      localDate: _selectedDay,
    );
    final nowUtc = DateTime.now().toUtc();

    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      body: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                TvFocusableButton(
                  icon: Icons.arrow_back,
                  label: 'Nazad',
                  onPressed: () => Navigator.of(context).pop(null),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Text(
                    'TV Vodič • ${widget.channel.name}',
                    style: const TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (widget.channel.hasCatchup)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amberAccent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: Colors.amberAccent),
                    ),
                    child: Text(
                      'TV Arhiva (${widget.channel.catchupDays} dana)',
                      style: const TextStyle(
                        color: Colors.amberAccent,
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),
            SizedBox(
              height: 44,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: _days.length,
                separatorBuilder: (_, __) => const SizedBox(width: 10),
                itemBuilder: (_, index) {
                  final day = _days[index];
                  final isSelected = day == _selectedDay;
                  return TvFocusableButton(
                    isSelected: isSelected,
                    label: _formatDayLabel(day),
                    onPressed: () => setState(() => _selectedDay = day),
                  );
                },
              ),
            ),
            const SizedBox(height: 18),
            Expanded(
              child: programs.isEmpty
                  ? const Center(
                      child: Text(
                        'Nema dostupnog rasporeda za izabrani dan.',
                        style: TextStyle(color: Colors.white54, fontSize: 16),
                      ),
                    )
                  : ListView.builder(
                      itemCount: programs.length,
                      itemBuilder: (_, index) {
                        final p = programs[index];
                        final isLive =
                            !p.start.isAfter(nowUtc) && p.stop.isAfter(nowUtc);
                        final canPlayCatchup =
                            CatchupService.isAvailable(widget.channel, p);
                        return _TvProgramTile(
                          autofocus: isLive || (index == 0),
                          program: p,
                          isLive: isLive,
                          canPlayCatchup: canPlayCatchup,
                          onActivate: () {
                            if (canPlayCatchup) {
                              Navigator.of(context).pop(p);
                            }
                          },
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TvProgramTile extends StatefulWidget {
  final bool autofocus;
  final EpgProgram program;
  final bool isLive;
  final bool canPlayCatchup;
  final VoidCallback onActivate;

  const _TvProgramTile({
    this.autofocus = false,
    required this.program,
    required this.isLive,
    required this.canPlayCatchup,
    required this.onActivate,
  });

  @override
  State<_TvProgramTile> createState() => _TvProgramTileState();
}

class _TvProgramTileState extends State<_TvProgramTile> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return FocusableActionDetector(
      autofocus: widget.autofocus,
      onShowFocusHighlight: (focused) {
        setState(() => _isFocused = focused);
        if (focused) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 140),
          );
        }
      },
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            widget.onActivate();
            return null;
          },
        ),
      },
      child: GestureDetector(
        onTap: widget.onActivate,
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _isFocused
                ? Colors.blueAccent.withValues(alpha: 0.28)
                : (widget.isLive
                    ? Colors.white.withValues(alpha: 0.1)
                    : const Color(0xFF161920)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isFocused
                  ? Colors.white
                  : (widget.isLive ? Colors.blueAccent : Colors.white12),
              width: _isFocused ? 2.2 : 1.0,
            ),
          ),
          child: Row(
            children: [
              SizedBox(
                width: 115,
                child: Text(
                  '${_formatHhMm(widget.program.start)} - ${_formatHhMm(widget.program.stop)}',
                  style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Colors.white70,
                  ),
                ),
              ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.program.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (widget.program.description.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.program.description,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white60,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.canPlayCatchup)
                const Padding(
                  padding: EdgeInsets.only(left: 10),
                  child: Icon(
                    Icons.history,
                    color: Colors.amberAccent,
                    size: 22,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// GLAVNI EKRAN: ANDROID TV LIVE IPTV PLAYER
// ============================================================================

class AndroidTvIptvPage extends StatefulWidget {
  const AndroidTvIptvPage({super.key});

  @override
  State<AndroidTvIptvPage> createState() => _AndroidTvIptvPageState();
}

class _AndroidTvIptvPageState extends State<AndroidTvIptvPage> {
  static const String favoritesCategoryLabel = '★ Favoriti';
  static const String allCategoriesLabel = 'Svi kanali';

  late final Player _player;
  late final VideoController _controller;

  final TvLibraryManager _library = TvLibraryManager();
  final ParentalControlManager _parental = ParentalControlManager();
  final EpgService _epgService = EpgService();

  final FocusNode _fullscreenFocusNode = FocusNode();
  final FocusNode _searchBoxFocusNode = FocusNode();
  final FocusNode _firstChannelFocusNode = FocusNode();

  IptvSourceConfig _sourceConfig = IptvSourceConfig.defaultConfig();

  List<Channel> _allChannels = [];
  List<String> _categories = [allCategoriesLabel];
  List<Channel> _visibleChannels = [];

  String _selectedCategory = allCategoriesLabel;
  String _searchQuery = '';
  bool _isEditingSearch = false;

  Channel? _playingChannel;
  EpgProgram? _activeCatchupProgram;
  bool _isFullscreen = false;
  bool _showFullscreenOsd = false;
  Timer? _osdHideTimer;

  bool _isLoading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _player = Player();
    _controller = VideoController(_player);
    _initApp();
  }

  Future<void> _initApp() async {
    await _library.load();
    await _parental.load();
    await _initSavedPlaylist();

    AppUpdater.cleanupOldApks();
    Future.delayed(const Duration(seconds: 3), () {
      if (mounted) AppUpdater.checkAndPrompt(context);
    });
  }

  @override
  void dispose() {
    _osdHideTimer?.cancel();
    _fullscreenFocusNode.dispose();
    _searchBoxFocusNode.dispose();
    _firstChannelFocusNode.dispose();
    _player.dispose();
    super.dispose();
  }

  Future<void> _initSavedPlaylist() async {
    final config = await IptvSourceConfig.load();
    _sourceConfig = config;
    _epgService.timeOffset = config.epgOffset;

    final cached = await _library.loadCachedPlaylist();
    final lastKey = await _library.loadLastChannelKey();

    if (cached.channels.isNotEmpty && mounted) {
      setState(() {
        _allChannels = cached.channels;
        _rebuildCategoriesAndFilter();
        _isLoading = false;
      });

      final initialChannel = _visibleChannels.firstWhere(
        (c) => c.uniqueKey == lastKey,
        orElse: () => _visibleChannels.isNotEmpty
            ? _visibleChannels.first
            : cached.channels.first,
      );
      _playLiveChannel(initialChannel, goFullscreen: false);
    }

    await _loadPlaylistFromSource(config, autoPlayFirst: cached.channels.isEmpty);
  }

  Future<void> _loadPlaylistFromSource(
    IptvSourceConfig config, {
    bool autoPlayFirst = true,
  }) async {
    if (_allChannels.isEmpty) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    }

    try {
      late List<Channel> fetchedChannels;
      String? detectedEpgUrl;

      if (config.type == IptvSourceType.xtream) {
        final server =
            config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
        final user = Uri.encodeComponent(config.xtreamUsername.trim());
        final pass = Uri.encodeComponent(config.xtreamPassword.trim());

        fetchedChannels = await _fetchXtreamChannels(server, user, pass);
        detectedEpgUrl = '$server/xmltv.php?username=$user&password=$pass';
      } else {
        final parsed = await _fetchAndParseM3u(config.m3uUrl.trim());
        fetchedChannels = parsed.channels;
        detectedEpgUrl = parsed.epgUrl;
      }

      if (!mounted) return;
      final lastKey = await _library.loadLastChannelKey();

      setState(() {
        _allChannels = fetchedChannels;
        _rebuildCategoriesAndFilter();
        _isLoading = false;
        _errorMessage = null;
      });

      await _library.saveCachedPlaylist(
        fetchedChannels,
        epgUrl: detectedEpgUrl,
      );

      if (autoPlayFirst && _visibleChannels.isNotEmpty) {
        final target = _visibleChannels.firstWhere(
          (c) => c.uniqueKey == lastKey,
          orElse: () => _visibleChannels.first,
        );
        _playLiveChannel(target, goFullscreen: false);
      }

      if (detectedEpgUrl != null && detectedEpgUrl.isNotEmpty) {
        _epgService.loadFromUrl(detectedEpgUrl).then((_) {
          if (mounted) setState(() {});
        }).catchError((_) {});
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        if (_allChannels.isEmpty) {
          _errorMessage = 'Greška pri učitavanju liste: $e';
        }
      });
    }
  }

  Future<({List<Channel> channels, String? epgUrl})> _fetchAndParseM3u(
    String url,
  ) async {
    final response =
        await http.get(Uri.parse(url)).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('HTTP ${response.statusCode}');
    }

    final text = utf8.decode(response.bodyBytes, allowMalformed: true);
    final lines = const LineSplitter().convert(text);

    String? epgUrl;
    if (lines.isNotEmpty && lines.first.startsWith('#EXTM3U')) {
      final epgMatch =
          RegExp(r'(?:url-tvg|x-tvg-url)="([^"]+)"').firstMatch(lines.first);
      epgUrl = epgMatch?.group(1);
    }

    final tvgIdRegex = RegExp(r'tvg-id="([^"]*)"');
    final logoRegex = RegExp(r'tvg-logo="([^"]*)"');
    final groupRegex = RegExp(r'group-title="([^"]*)"');
    final catchupTypeRegex = RegExp(r'catchup="([^"]*)"');
    final catchupDaysRegex = RegExp(r'(?:catchup-days|timeshift)="(\d+)"');
    final catchupSourceRegex = RegExp(r'catchup-source="([^"]*)"');

    final List<Channel> channels = [];
    String? pendingName;
    String pendingGroup = 'Opšte';
    String pendingLogo = '';
    String pendingTvgId = '';
    String pendingCatchupType = '';
    int pendingCatchupDays = 0;
    String pendingCatchupSource = '';

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF:')) {
        pendingTvgId = tvgIdRegex.firstMatch(line)?.group(1) ?? '';
        pendingLogo = logoRegex.firstMatch(line)?.group(1) ?? '';
        final rawGroup = groupRegex.firstMatch(line)?.group(1) ?? '';
        pendingGroup = rawGroup.trim().isEmpty ? 'Opšte' : rawGroup.trim();

        pendingCatchupType = catchupTypeRegex.firstMatch(line)?.group(1) ?? '';
        pendingCatchupDays =
            int.tryParse(catchupDaysRegex.firstMatch(line)?.group(1) ?? '') ??
                0;
        pendingCatchupSource =
            catchupSourceRegex.firstMatch(line)?.group(1) ?? '';

        final commaIdx = line.lastIndexOf(',');
        pendingName = commaIdx != -1
            ? line.substring(commaIdx + 1).trim()
            : 'Nepoznat kanal';
      } else if (!line.startsWith('#') && pendingName != null) {
        final hasCatchup = pendingCatchupDays > 0 ||
            pendingCatchupType.isNotEmpty ||
            pendingCatchupSource.isNotEmpty;

        channels.add(
          Channel(
            name: pendingName,
            url: line,
            group: pendingGroup,
            logo: pendingLogo,
            tvgId: pendingTvgId,
            hasCatchup: hasCatchup,
            catchupDays: pendingCatchupDays,
            catchupType:
                pendingCatchupType.isNotEmpty ? pendingCatchupType : 'default',
            catchupSource: pendingCatchupSource,
          ),
        );
        pendingName = null;
      }
    }

    return (channels: channels, epgUrl: epgUrl);
  }

  Future<List<Channel>> _fetchXtreamChannels(
    String server,
    String user,
    String pass,
  ) async {
    final baseApi = '$server/player_api.php?username=$user&password=$pass';

    final catRes =
        await http.get(Uri.parse('$baseApi&action=get_live_categories'));
    final Map<String, String> categoryMap = {};
    if (catRes.statusCode == 200) {
      final catList = jsonDecode(
        utf8.decode(catRes.bodyBytes, allowMalformed: true),
      );
      if (catList is List) {
        for (final item in catList) {
          if (item is Map<String, dynamic>) {
            final id = item['category_id']?.toString() ?? '';
            final name = item['category_name']?.toString().trim() ?? '';
            if (id.isNotEmpty && name.isNotEmpty) {
              categoryMap[id] = name;
            }
          }
        }
      }
    }

    final streamsRes =
        await http.get(Uri.parse('$baseApi&action=get_live_streams'));
    if (streamsRes.statusCode != 200) {
      throw Exception('Xtream API greška HTTP ${streamsRes.statusCode}');
    }

    final streamsList = jsonDecode(
      utf8.decode(streamsRes.bodyBytes, allowMalformed: true),
    );
    if (streamsList is! List) return [];

    final List<Channel> channels = [];
    for (final item in streamsList) {
      if (item is! Map<String, dynamic>) continue;
      final streamId = item['stream_id']?.toString() ?? '';
      if (streamId.isEmpty) continue;

      final name = item['name']?.toString().trim() ?? 'Kanal';
      final categoryId = item['category_id']?.toString() ?? '';
      final logo = item['stream_icon']?.toString() ?? '';
      final tvgId = item['epg_channel_id']?.toString() ?? '';
      final tvArchive = item['tv_archive']?.toString() == '1';
      final archiveDays =
          int.tryParse(item['tv_archive_duration']?.toString() ?? '0') ?? 0;

      channels.add(
        Channel(
          name: name,
          url: '$server/live/$user/$pass/$streamId.ts',
          group: categoryMap[categoryId] ?? 'Opšte',
          logo: logo,
          tvgId: tvgId,
          hasCatchup: tvArchive && archiveDays > 0,
          catchupDays: archiveDays,
          catchupType: 'xc',
          streamId: streamId,
        ),
      );
    }
    return channels;
  }

  void _rebuildCategoriesAndFilter() {
    final Set<String> groups = {};
    for (final c in _allChannels) {
      final g = c.group.trim().isEmpty ? 'Opšte' : c.group.trim();
      if (!_library.isGroupHidden(g)) {
        groups.add(g);
      }
    }

    final sortedGroups = groups.toList()..sort();
    _categories = [
      if (_library.favorites.isNotEmpty) favoritesCategoryLabel,
      allCategoriesLabel,
      ...sortedGroups,
    ];

    if (!_categories.contains(_selectedCategory)) {
      _selectedCategory = allCategoriesLabel;
    }

    final q = _searchQuery.trim().toLowerCase();

    _visibleChannels = _allChannels.where((c) {
      final group = c.group.trim().isEmpty ? 'Opšte' : c.group.trim();
      if (_library.isChannelHidden(c.uniqueKey) ||
          _library.isGroupHidden(group)) {
        return false;
      }

      if (_selectedCategory != group &&
          _parental.isLiveContentRestricted(group)) {
        return false;
      }

      if (q.isNotEmpty) {
        return c.name.toLowerCase().contains(q) ||
            group.toLowerCase().contains(q);
      }

      if (_selectedCategory == favoritesCategoryLabel) {
        return _library.isFavorite(c.uniqueKey);
      }
      if (_selectedCategory == allCategoriesLabel) {
        return true;
      }
      return group == _selectedCategory;
    }).toList();
  }

  void _playLiveChannel(Channel channel, {bool goFullscreen = true}) {
    setState(() {
      _playingChannel = channel;
      _activeCatchupProgram = null;
      if (goFullscreen) {
        _isFullscreen = true;
      }
    });

    _player.open(Media(channel.url));
    _library.saveLastChannelKey(channel.uniqueKey);

    if (goFullscreen) {
      _fullscreenFocusNode.requestFocus();
      _triggerFullscreenOsd();
    }
  }

  void _playCatchupProgram(Channel channel, EpgProgram program) {
    final archiveUrl = CatchupService.buildCatchupUrl(
      channel: channel,
      program: program,
      config: _sourceConfig,
    );

    setState(() {
      _playingChannel = channel;
      _activeCatchupProgram = program;
      _isFullscreen = true;
    });

    _player.open(Media(archiveUrl));
    _fullscreenFocusNode.requestFocus();
    _triggerFullscreenOsd();
  }

  void _seekCatchup(Duration offset) {
    if (_activeCatchupProgram == null) return;
    final currentPos = _player.state.position;
    final maxDur = _player.state.duration;

    var target = currentPos + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (maxDur > Duration.zero && target > maxDur) target = maxDur;

    _player.seek(target);
    _triggerFullscreenOsd();
  }

  void _triggerFullscreenOsd() {
    _osdHideTimer?.cancel();
    setState(() => _showFullscreenOsd = true);
    _osdHideTimer = Timer(const Duration(seconds: 5), () {
      if (mounted && _isFullscreen) {
        setState(() => _showFullscreenOsd = false);
      }
    });
  }

  void _switchChannelByDelta(int delta) {
    if (_visibleChannels.isEmpty) return;
    final currentIndex = _playingChannel != null
        ? _visibleChannels
            .indexWhere((c) => c.uniqueKey == _playingChannel!.uniqueKey)
        : -1;
    final nextIndex = (currentIndex + delta) % _visibleChannels.length;
    final wrappedIndex =
        nextIndex < 0 ? _visibleChannels.length - 1 : nextIndex;
    _playLiveChannel(_visibleChannels[wrappedIndex], goFullscreen: true);
  }

  KeyEventResult _handleFullscreenKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;

    if (_activeCatchupProgram != null) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        _seekCatchup(const Duration(seconds: -30));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        _seekCatchup(const Duration(seconds: 30));
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.mediaPlayPause) {
        _player.playOrPause();
        _triggerFullscreenOsd();
        return KeyEventResult.handled;
      }
    }

    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.channelUp) {
      _switchChannelByDelta(-1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.channelDown) {
      _switchChannelByDelta(1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight && _playingChannel != null) {
      _openChannelSchedule(_playingChannel!);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter) {
      if (_showFullscreenOsd) {
        setState(() => _showFullscreenOsd = false);
      } else {
        _triggerFullscreenOsd();
      }
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  Future<void> _openChannelSchedule(Channel channel) async {
    final selectedProgram = await Navigator.of(context).push<EpgProgram>(
      MaterialPageRoute(
        builder: (_) => ChannelSchedulePage(
          channel: channel,
          epgService: _epgService,
        ),
      ),
    );

    if (selectedProgram != null &&
        CatchupService.isAvailable(channel, selectedProgram)) {
      _playCatchupProgram(channel, selectedProgram);
    }
  }

  Future<void> _openChannelContextMenu(Channel channel) async {
    final isFav = _library.isFavorite(channel.uniqueKey);
    await showDialog<void>(
      context: context,
      builder: (dialogContext) {
        return Dialog(
          backgroundColor: const Color(0xFF161920),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: Colors.white12),
          ),
          child: Container(
            width: 440,
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  channel.name,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                const SizedBox(height: 18),
                SizedBox(
                  width: double.infinity,
                  child: TvFocusableButton(
                    autofocus: true,
                    icon: isFav ? Icons.star : Icons.star_border,
                    label: isFav ? 'Ukloni iz favorita' : 'Dodaj u favorite',
                    onPressed: () async {
                      await _library.toggleFavorite(channel.uniqueKey);
                      setState(_rebuildCategoriesAndFilter);
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop();
                      }
                    },
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TvFocusableButton(
                    icon: Icons.calendar_month,
                    label: channel.hasCatchup
                        ? 'TV vodič i Arhiva (Catch-up)'
                        : 'Dnevni TV vodič (EPG)',
                    onPressed: () {
                      Navigator.of(dialogContext).pop();
                      _openChannelSchedule(channel);
                    },
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TvFocusableButton(
                    icon: Icons.visibility_off_outlined,
                    label: 'Sakrij ovaj kanal',
                    onPressed: () async {
                      await _library.toggleHideChannel(channel.uniqueKey);
                      setState(_rebuildCategoriesAndFilter);
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop();
                      }
                    },
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: double.infinity,
                  child: TvFocusableButton(
                    icon: Icons.folder_off_outlined,
                    label: 'Sakrij celu grupu "${channel.group}"',
                    onPressed: () async {
                      await _library.toggleHideGroup(channel.group);
                      setState(_rebuildCategoriesAndFilter);
                      if (dialogContext.mounted) {
                        Navigator.of(dialogContext).pop();
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<void> _handleCategorySelect(String category) async {
    if (_parental.isLiveContentRestricted(category)) {
      final unlocked = await _parental.requestUnlock(
        context,
        categoryLabel: category,
      );
      if (!unlocked || !mounted) return;
    }

    setState(() {
      _selectedCategory = category;
      _searchQuery = '';
      _isEditingSearch = false;
      _rebuildCategoriesAndFilter();
    });
  }

  Future<void> _toggleCategoryLock(String category) async {
    if (category == favoritesCategoryLabel || category == allCategoriesLabel) {
      return;
    }
    final hasPin = await _parental.ensurePinSetup(context);
    if (!hasPin || !mounted) return;

    if (_parental.isLiveContentRestricted(category)) {
      final unlocked = await _parental.requestUnlock(
        context,
        categoryLabel: category,
      );
      if (!unlocked || !mounted) return;
    }

    await _parental.toggleLiveCategoryLock(category);
    setState(_rebuildCategoriesAndFilter);
  }

  Future<void> _openSettings() async {
    final updatedConfig = await Navigator.of(context).push<IptvSourceConfig>(
      MaterialPageRoute(
        builder: (_) => SettingsPage(
          initialConfig: _sourceConfig,
          library: _library,
          parental: _parental,
        ),
      ),
    );

    if (!mounted) return;
    setState(_rebuildCategoriesAndFilter);

    if (updatedConfig != null) {
      _epgService.timeOffset = updatedConfig.epgOffset;
      setState(() {
        _sourceConfig = updatedConfig;
        _allChannels = [];
        _playingChannel = null;
      });
      await _loadPlaylistFromSource(updatedConfig, autoPlayFirst: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_isFullscreen && !_isEditingSearch && _searchQuery.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isFullscreen) {
          setState(() {
            _isFullscreen = false;
            _showFullscreenOsd = false;
          });
        } else if (_isEditingSearch) {
          setState(() => _isEditingSearch = false);
        } else if (_searchQuery.isNotEmpty) {
          setState(() {
            _searchQuery = '';
            _rebuildCategoriesAndFilter();
          });
        }
      },
      child: Scaffold(
        body: _isFullscreen ? _buildFullscreenView() : _buildSplitBrowserView(),
      ),
    );
  }

  Widget _buildFullscreenView() {
    return Focus(
      focusNode: _fullscreenFocusNode,
      autofocus: true,
      onKeyEvent: _handleFullscreenKey,
      child: Stack(
        children: [
          Positioned.fill(
            child: Video(controller: _controller, controls: NoVideoControls),
          ),
          if (_showFullscreenOsd && _playingChannel != null)
            Positioned(
              left: 36,
              right: 36,
              bottom: 30,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.85),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white12),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _playingChannel!.name,
                      style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 10),
                    if (_activeCatchupProgram != null)
                      CatchupOsdBar(
                        player: _player,
                        program: _activeCatchupProgram!,
                      )
                    else ...[
                      EpgNowNextPanel(
                        channel: _playingChannel!,
                        epgService: _epgService,
                      ),
                      const SizedBox(height: 8),
                      const Text(
                        '▲/▼ Promena kanala  •  ► TV Vodič / Arhiva  •  Back za listu',
                        style: TextStyle(fontSize: 12, color: Colors.white54),
                      ),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSplitBrowserView() {
    return Row(
      children: [
        // 1. LEVA KOLONA: KATEGORIJE I NAVIGACIJA
        SizedBox(
          width: 265,
          child: Container(
            color: const Color(0xFF13161D),
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.tv, color: Colors.blueAccent, size: 26),
                    const SizedBox(width: 10),
                    const Expanded(
                      child: Text(
                        'CobraTV',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    TvFocusableButton(
                      icon: Icons.settings,
                      label: 'Postavke',
                      onPressed: _openSettings,
                    ),
                  ],
                ),
                if (_sourceConfig.type == IptvSourceType.xtream) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: TvFocusableButton(
                          icon: Icons.movie_outlined,
                          label: 'Filmovi',
                          onPressed: () async {
                            await _player.pause();
                            if (!mounted) return;
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => VodBrowserPage(
                                  config: _sourceConfig,
                                  initialSection: VodSection.movies,
                                ),
                              ),
                            );
                            _player.play();
                          },
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TvFocusableButton(
                          icon: Icons.video_library_outlined,
                          label: 'Serije',
                          onPressed: () async {
                            await _player.pause();
                            if (!mounted) return;
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (_) => VodBrowserPage(
                                  config: _sourceConfig,
                                  initialSection: VodSection.series,
                                ),
                              ),
                            );
                            _player.play();
                          },
                        ),
                      ),
                    ],
                  ),
                ],
                if (_parental.isPinConfigured &&
                    _parental.isSessionUnlocked) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: TvFocusableButton(
                      icon: Icons.lock,
                      label: 'Zaključaj zaštitu',
                      onPressed: () {
                        _parental.lockSession();
                        setState(_rebuildCategoriesAndFilter);
                      },
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                const Divider(height: 1, color: Colors.white12),
                const SizedBox(height: 10),
                Expanded(
                  child: ListView.builder(
                    itemCount: _categories.length,
                    itemBuilder: (_, index) {
                      final cat = _categories[index];
                      final isSelected = cat == _selectedCategory;
                      final isLocked = _parental.isLiveCategoryLocked(cat);
                      return _CategoryListTile(
                        title: cat,
                        isSelected: isSelected,
                        isLocked: isLocked,
                        isSessionUnlocked: _parental.isSessionUnlocked,
                        onShortPress: () => _handleCategorySelect(cat),
                        onLongPress: () => _toggleCategoryLock(cat),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),

        // 2. SREDNJA KOLONA: PRETRAGA I LISTA KANALA
        SizedBox(
          width: 390,
          child: Container(
            color: const Color(0xFF0F1115),
            padding: const EdgeInsets.all(14),
            child: Column(
              children: [
                TvSearchBar(
                  query: _searchQuery,
                  isEditing: _isEditingSearch,
                  boxFocusNode: _searchBoxFocusNode,
                  onEditingChanged: (editing) =>
                      setState(() => _isEditingSearch = editing),
                  onQueryChanged: (val) {
                    setState(() {
                      _searchQuery = val;
                      _rebuildCategoriesAndFilter();
                    });
                  },
                  onClear: () {
                    setState(() {
                      _searchQuery = '';
                      _isEditingSearch = false;
                      _rebuildCategoriesAndFilter();
                    });
                    _searchBoxFocusNode.requestFocus();
                  },
                  onSubmitToResults: () {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (_firstChannelFocusNode.context != null) {
                        _firstChannelFocusNode.requestFocus();
                      }
                    });
                  },
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: _isLoading
                      ? const Center(child: CircularProgressIndicator())
                      : _errorMessage != null
                          ? Center(
                              child: Text(
                                _errorMessage!,
                                textAlign: TextAlign.center,
                                style: const TextStyle(color: Colors.redAccent),
                              ),
                            )
                          : _visibleChannels.isEmpty
                              ? const Center(
                                  child: Text(
                                    'Nema kanala u izabranoj grupi.',
                                    style: TextStyle(color: Colors.white54),
                                  ),
                                )
                              : ListView.builder(
                                  itemCount: _visibleChannels.length,
                                  itemBuilder: (_, index) {
                                    final ch = _visibleChannels[index];
                                    final isPlaying =
                                        _playingChannel?.uniqueKey ==
                                            ch.uniqueKey;
                                    final nowNext = _epgService.getNowAndNext(
                                      tvgId: ch.tvgId,
                                      channelName: ch.name,
                                    );
                                    return _ChannelListTile(
                                      focusNode: index == 0
                                          ? _firstChannelFocusNode
                                          : null,
                                      autofocus: index == 0,
                                      index: index + 1,
                                      channel: ch,
                                      isPlaying: isPlaying,
                                      isFavorite:
                                          _library.isFavorite(ch.uniqueKey),
                                      currentProgramTitle:
                                          nowNext.current?.title,
                                      onShortPress: () {
                                        if (isPlaying) {
                                          setState(() => _isFullscreen = true);
                                          _fullscreenFocusNode.requestFocus();
                                          _triggerFullscreenOsd();
                                        } else {
                                          _playLiveChannel(
                                            ch,
                                            goFullscreen: false,
                                          );
                                        }
                                      },
                                      onLongPress: () =>
                                          _openChannelContextMenu(ch),
                                    );
                                  },
                                ),
                ),
              ],
            ),
          ),
        ),

        // 3. DESNA KOLONA: VIDEO PREVIEW I EPG DETALJI
        Expanded(
          child: Container(
            color: const Color(0xFF0A0C0F),
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: Container(
                      color: Colors.black,
                      child: Video(
                        controller: _controller,
                        controls: NoVideoControls,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                if (_playingChannel != null) ...[
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _playingChannel!.name,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      TvFocusableButton(
                        icon: Icons.calendar_month,
                        label: 'TV Vodič',
                        onPressed: () =>
                            _openChannelSchedule(_playingChannel!),
                      ),
                      const SizedBox(width: 10),
                      TvFocusableButton(
                        isPrimary: true,
                        icon: Icons.fullscreen,
                        label: 'Puni ekran',
                        onPressed: () {
                          setState(() => _isFullscreen = true);
                          _fullscreenFocusNode.requestFocus();
                          _triggerFullscreenOsd();
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  EpgNowNextPanel(
                    channel: _playingChannel!,
                    epgService: _epgService,
                  ),
                ] else
                  const Text(
                    'Izaberite kanal sa liste za reprodukciju.',
                    style: TextStyle(color: Colors.white54),
                  ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class _CategoryListTile extends StatefulWidget {
  final String title;
  final bool isSelected;
  final bool isLocked;
  final bool isSessionUnlocked;
  final VoidCallback onShortPress;
  final VoidCallback onLongPress;

  const _CategoryListTile({
    required this.title,
    required this.isSelected,
    required this.isLocked,
    required this.isSessionUnlocked,
    required this.onShortPress,
    required this.onLongPress,
  });

  @override
  State<_CategoryListTile> createState() => _CategoryListTileState();
}

class _CategoryListTileState extends State<_CategoryListTile> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return TvRemoteActionDetector(
      onFocusChange: (focused) {
        setState(() => _isFocused = focused);
        if (focused) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 120),
          );
        }
      },
      onShortPress: widget.onShortPress,
      onLongPress: widget.onLongPress,
      child: Container(
        margin: const EdgeInsets.symmetric(vertical: 3),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _isFocused
              ? Colors.blueAccent.withValues(alpha: 0.35)
              : (widget.isSelected
                  ? Colors.white.withValues(alpha: 0.12)
                  : Colors.transparent),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(
            color: _isFocused
                ? Colors.white
                : (widget.isSelected ? Colors.blueAccent : Colors.transparent),
            width: 2,
          ),
        ),
        child: Row(
          children: [
            if (widget.isLocked)
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: Icon(
                  widget.isSessionUnlocked ? Icons.lock_open : Icons.lock,
                  size: 16,
                  color: widget.isSessionUnlocked
                      ? Colors.greenAccent
                      : Colors.amber,
                ),
              ),
            Expanded(
              child: Text(
                widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: (_isFocused || widget.isSelected)
                      ? FontWeight.bold
                      : FontWeight.normal,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ChannelListTile extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final int index;
  final Channel channel;
  final bool isPlaying;
  final bool isFavorite;
  final String? currentProgramTitle;
  final VoidCallback onShortPress;
  final VoidCallback onLongPress;

  const _ChannelListTile({
    this.focusNode,
    this.autofocus = false,
    required this.index,
    required this.channel,
    required this.isPlaying,
    required this.isFavorite,
    this.currentProgramTitle,
    required this.onShortPress,
    required this.onLongPress,
  });

  @override
  State<_ChannelListTile> createState() => _ChannelListTileState();
}

class _ChannelListTileState extends State<_ChannelListTile> {
  bool _isFocused = false;

  @override
  Widget build(BuildContext context) {
    return TvRemoteActionDetector(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        setState(() => _isFocused = focused);
        if (focused) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.5,
            duration: const Duration(milliseconds: 120),
          );
        }
      },
      onShortPress: widget.onShortPress,
      onLongPress: widget.onLongPress,
      child: Container(
        margin: const EdgeInsets.only(bottom: 6),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: _isFocused
              ? Colors.blueAccent.withValues(alpha: 0.35)
              : (widget.isPlaying
                  ? Colors.white.withValues(alpha: 0.1)
                  : const Color(0xFF161920)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: _isFocused
                ? Colors.white
                : (widget.isPlaying ? Colors.blueAccent : Colors.transparent),
            width: 2,
          ),
        ),
        child: Row(
          children: [
            SizedBox(
              width: 34,
              child: Text(
                '${widget.index}',
                style: const TextStyle(fontSize: 13, color: Colors.white54),
              ),
            ),
            if (widget.channel.logo.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(right: 10),
                child: Image.network(
                  widget.channel.logo,
                  width: 34,
                  height: 34,
                  fit: BoxFit.contain,
                  errorBuilder: (_, __, ___) =>
                      const Icon(Icons.tv, size: 24, color: Colors.white24),
                ),
              ),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    widget.channel.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  if (widget.currentProgramTitle != null &&
                      widget.currentProgramTitle!.isNotEmpty)
                    Text(
                      widget.currentProgramTitle!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 12,
                        color: Colors.white60,
                      ),
                    ),
                ],
              ),
            ),
            if (widget.channel.hasCatchup)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.history, size: 16, color: Colors.amberAccent),
              ),
            if (widget.isFavorite)
              const Padding(
                padding: EdgeInsets.only(left: 6),
                child: Icon(Icons.star, size: 17, color: Colors.amber),
              ),
          ],
        ),
      ),
    );
  }
}

class CatchupOsdBar extends StatelessWidget {
  final Player player;
  final EpgProgram program;

  const CatchupOsdBar({
    super.key,
    required this.player,
    required this.program,
  });

  String _formatDuration(Duration d) {
    final hours = d.inHours;
    final minutes = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final seconds = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Duration>(
      stream: player.stream.position,
      initialData: player.state.position,
      builder: (_, snapshot) {
        final pos = snapshot.data ?? Duration.zero;
        final total = player.state.duration > Duration.zero
            ? player.state.duration
            : program.stop.difference(program.start);
        final progress = total.inSeconds > 0
            ? (pos.inSeconds / total.inSeconds).clamp(0.0, 1.0)
            : 0.0;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: Colors.amberAccent,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Text(
                    'TV ARHIVA',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.bold,
                      color: Colors.black,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    program.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                Text(
                  '${_formatDuration(pos)} / ${_formatDuration(total)}',
                  style: const TextStyle(fontSize: 14, color: Colors.white70),
                ),
              ],
            ),
            const SizedBox(height: 10),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 6,
                backgroundColor: Colors.white12,
                valueColor:
                    const AlwaysStoppedAnimation<Color>(Colors.amberAccent),
              ),
            ),
            const SizedBox(height: 6),
            const Text(
              '◄ -30s   •   ► +30s   •   Back za povratak na listu',
              style: TextStyle(fontSize: 13, color: Colors.white54),
            ),
          ],
        );
      },
    );
  }
}

// ============================================================================
// PODEŠAVANJA (M3U / XTREAM / EPG POMAK / PIN / QR / BACKUP)
// ============================================================================

class SettingsPage extends StatefulWidget {
  final IptvSourceConfig initialConfig;
  final TvLibraryManager library;
  final ParentalControlManager parental;

  const SettingsPage({
    super.key,
    required this.initialConfig,
    required this.library,
    required this.parental,
  });

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  late IptvSourceType _selectedType;
  late int _epgOffsetMinutes;

  late final TextEditingController _m3uController;
  late final TextEditingController _serverController;
  late final TextEditingController _usernameController;
  late final TextEditingController _passwordController;

  @override
  void initState() {
    super.initState();
    _selectedType = widget.initialConfig.type;
    _epgOffsetMinutes = widget.initialConfig.epgOffsetMinutes;
    _m3uController = TextEditingController(text: widget.initialConfig.m3uUrl);
    _serverController =
        TextEditingController(text: widget.initialConfig.xtreamServer);
    _usernameController =
        TextEditingController(text: widget.initialConfig.xtreamUsername);
    _passwordController =
        TextEditingController(text: widget.initialConfig.xtreamPassword);
  }

  @override
  void dispose() {
    _m3uController.dispose();
    _serverController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  void _changeEpgOffset(int deltaMinutes) {
    setState(() {
      _epgOffsetMinutes = (_epgOffsetMinutes + deltaMinutes).clamp(-720, 720);
    });
  }

  String _formatEpgOffset(int minutes) {
    if (minutes == 0) return '0 h (Podrazumevano)';
    final sign = minutes > 0 ? '+' : '-';
    final absMin = minutes.abs();
    final h = absMin ~/ 60;
    final m = absMin % 60;
    if (m == 0) return '$sign$h h';
    if (h == 0) return '$sign$m min';
    return '$sign$h h $m min';
  }

  Future<void> _saveSettings() async {
    final newConfig = IptvSourceConfig(
      type: _selectedType,
      m3uUrl: _m3uController.text.trim(),
      xtreamServer:
          _serverController.text.trim().replaceAll(RegExp(r'/+$'), ''),
      xtreamUsername: _usernameController.text.trim(),
      xtreamPassword: _passwordController.text.trim(),
      epgOffsetMinutes: _epgOffsetMinutes,
    );
    await newConfig.save();
    if (mounted) {
      Navigator.of(context).pop(newConfig);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(32),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 820),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    TvFocusableButton(
                      icon: Icons.arrow_back,
                      label: 'Nazad',
                      onPressed: () => Navigator.of(context).pop(null),
                    ),
                    const SizedBox(width: 18),
                    const Text(
                      'Podešavanja IPTV plejera',
                      style: TextStyle(
                        fontSize: 26,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 22),

                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    TvFocusableButton(
                      autofocus: true,
                      isPrimary: true,
                      icon: Icons.qr_code_2,
                      label: 'Unos sa telefona (QR kod)',
                      onPressed: () async {
                        final received = await showDialog<IptvSourceConfig>(
                          context: context,
                          barrierDismissible: false,
                          builder: (_) => TvQrTransferDialog(
                            library: widget.library,
                            parental: widget.parental,
                          ),
                        );
                        if (received != null && context.mounted) {
                          Navigator.of(context).pop(received);
                        }
                      },
                    ),
                    TvFocusableButton(
                      icon: Icons.import_export,
                      label: 'Rezervna kopija (Export / Import)',
                      onPressed: () async {
                        final restored = await showDialog<IptvSourceConfig>(
                          context: context,
                          builder: (_) => TvBackupRestoreDialog(
                            library: widget.library,
                            parental: widget.parental,
                          ),
                        );
                        if (restored != null && context.mounted) {
                          Navigator.of(context).pop(restored);
                        }
                      },
                    ),
                    TvFocusableButton(
                      icon: Icons.system_update,
                      label: 'Proveri ažuriranja',
                      onPressed: () => AppUpdater.checkAndPrompt(
                        context,
                        notifyIfUpToDate: true,
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 24),
                const Divider(height: 1, color: Colors.white12),
                const SizedBox(height: 20),

                const Text(
                  'Izvor IPTV liste',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    TvFocusableButton(
                      isSelected: _selectedType == IptvSourceType.m3u,
                      icon: Icons.link,
                      label: 'M3U URL lista',
                      onPressed: () =>
                          setState(() => _selectedType = IptvSourceType.m3u),
                    ),
                    const SizedBox(width: 12),
                    TvFocusableButton(
                      isSelected: _selectedType == IptvSourceType.xtream,
                      icon: Icons.dns_outlined,
                      label: 'Xtream Codes API',
                      onPressed: () =>
                          setState(() => _selectedType = IptvSourceType.xtream),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                if (_selectedType == IptvSourceType.m3u)
                  TextField(
                    controller: _m3uController,
                    decoration: const InputDecoration(
                      labelText: 'M3U / M3U8 URL',
                      border: OutlineInputBorder(),
                    ),
                  )
                else ...[
                  TextField(
                    controller: _serverController,
                    decoration: const InputDecoration(
                      labelText: 'Server URL (npr. http://primer.com:8080)',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _usernameController,
                          decoration: const InputDecoration(
                            labelText: 'Korisničko ime (Username)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: _passwordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Lozinka (Password)',
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],

                const SizedBox(height: 24),
                const Divider(height: 1, color: Colors.white12),
                const SizedBox(height: 20),

                const Text(
                  'Vremenski pomak EPG vodiča (Time Offset)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    TvFocusableButton(
                      icon: Icons.remove,
                      label: '- 30 min',
                      onPressed: () => _changeEpgOffset(-30),
                    ),
                    const SizedBox(width: 12),
                    Container(
                      constraints: const BoxConstraints(minWidth: 150),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF161920),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _epgOffsetMinutes != 0
                              ? Colors.blueAccent
                              : Colors.white12,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        _formatEpgOffset(_epgOffsetMinutes),
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(width: 12),
                    TvFocusableButton(
                      icon: Icons.add,
                      label: '+ 30 min',
                      onPressed: () => _changeEpgOffset(30),
                    ),
                    if (_epgOffsetMinutes != 0) ...[
                      const SizedBox(width: 12),
                      TvFocusableButton(
                        icon: Icons.restart_alt,
                        label: 'Resetuj',
                        onPressed: () => setState(() => _epgOffsetMinutes = 0),
                      ),
                    ],
                  ],
                ),

                const SizedBox(height: 24),
                const Divider(height: 1, color: Colors.white12),
                const SizedBox(height: 20),

                const Text(
                  'Roditeljska zaštita (4-cifreni PIN)',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    TvFocusableButton(
                      icon: widget.parental.isPinConfigured
                          ? Icons.password
                          : Icons.lock_outline,
                      label: widget.parental.isPinConfigured
                          ? 'Promeni PIN'
                          : 'Postavi PIN',
                      onPressed: () async {
                        if (widget.parental.isPinConfigured) {
                          final verified = await showDialog<String>(
                            context: context,
                            builder: (_) => TvPinPadDialog(
                              mode: PinDialogMode.verify,
                              title: 'Unesite trenutni PIN',
                              subtitle: 'Potvrdite postojeći PIN',
                              validator: widget.parental.checkPin,
                            ),
                          );
                          if (verified == null || !context.mounted) return;
                        }
                        final newPin = await showDialog<String>(
                          context: context,
                          builder: (_) => const TvPinPadDialog(
                            mode: PinDialogMode.setup,
                            title: 'Novi roditeljski PIN',
                            subtitle: 'Unesite 4 cifre',
                          ),
                        );
                        if (newPin != null) {
                          await widget.parental.setNewPin(newPin);
                          setState(() {});
                        }
                      },
                    ),
                    if (widget.parental.isPinConfigured)
                      TvFocusableButton(
                        icon: Icons.lock_open,
                        label: 'Ukloni PIN i otključaj sve',
                        onPressed: () async {
                          final verified = await showDialog<String>(
                            context: context,
                            builder: (_) => TvPinPadDialog(
                              mode: PinDialogMode.verify,
                              title: 'Uklanjanje zaštite',
                              subtitle: 'Unesite trenutni PIN za potvrdu',
                              validator: widget.parental.checkPin,
                            ),
                          );
                          if (verified != null) {
                            await widget.parental.removePinAndLocks();
                            setState(() {});
                          }
                        },
                      ),
                    if (widget.library.hiddenCount > 0)
                      TvFocusableButton(
                        icon: Icons.visibility,
                        label:
                            'Vrati sakrivene kanale/grupe (${widget.library.hiddenCount})',
                        onPressed: () async {
                          await widget.library.unhideAll();
                          setState(() {});
                        },
                      ),
                  ],
                ),

                const SizedBox(height: 28),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    TvFocusableButton(
                      icon: Icons.close,
                      label: 'Otkaži',
                      onPressed: () => Navigator.of(context).pop(null),
                    ),
                    const SizedBox(width: 14),
                    TvFocusableButton(
                      isPrimary: true,
                      icon: Icons.check,
                      label: 'Sačuvaj i poveži',
                      onPressed: _saveSettings,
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
}

