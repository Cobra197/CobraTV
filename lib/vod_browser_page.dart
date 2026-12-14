import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'main.dart';
import 'parental_control_manager.dart';
import 'watch_progress_manager.dart';
import 'xtream_vod_models.dart';
import 'xtream_vod_service.dart';

class VodBrowserPage extends StatefulWidget {
  final IptvSourceConfig config;
  final VodSection initialSection;
  final ParentalControlManager? parental;

  const VodBrowserPage({
    super.key,
    required this.config,
    this.initialSection = VodSection.movies,
    this.parental,
  });

  @override
  State<VodBrowserPage> createState() => _VodBrowserPageState();
}

class _VodBrowserPageState extends State<VodBrowserPage> {
  static const String allCategoryId = 'all';
  static const String continueCategoryId = 'continue_watching';

  late final XtreamVodService _vodService;
  final WatchProgressManager _progressManager = WatchProgressManager();
  late final ParentalControlManager _parental;
  late final bool _ownsParental;

  final FocusNode _searchBoxFocusNode = FocusNode();
  final FocusNode _firstGridItemFocusNode = FocusNode();

  late VodSection _section;
  String _selectedCategoryId = allCategoryId;
  String _searchQuery = '';
  bool _isEditingSearch = false;

  bool _isLoading = true;
  String? _errorMessage;

  List<VodCategory> _movieCategories = [];
  List<VodMovie> _allMovies = [];
  List<VodMovie> _visibleMovies = [];

  List<VodCategory> _seriesCategories = [];
  List<VodSeries> _allSeries = [];
  List<VodSeries> _visibleSeries = [];

  @override
  void initState() {
    super.initState();
    _section = widget.initialSection;
    _vodService = XtreamVodService(widget.config);
    _ownsParental = widget.parental == null;
    _parental = widget.parental ?? ParentalControlManager();
    _initData();
  }

  @override
  void dispose() {
    _searchBoxFocusNode.dispose();
    _firstGridItemFocusNode.dispose();
    if (_ownsParental) {
      _parental.dispose();
    }
    _progressManager.dispose();
    super.dispose();
  }

  Future<void> _initData() async {
    await _progressManager.load();
    if (_ownsParental) {
      await _parental.load();
    }
    await _loadSectionData(_section);
  }

  Future<void> _loadSectionData(VodSection targetSection) async {
    setState(() {
      _section = targetSection;
      _selectedCategoryId = allCategoryId;
      _searchQuery = '';
      _isEditingSearch = false;
      _isLoading = true;
      _errorMessage = null;
    });

    try {
      if (targetSection == VodSection.movies) {
        if (_allMovies.isEmpty) {
          final results = await Future.wait([
            _vodService.fetchVodCategories(),
            _vodService.fetchVodStreams(),
          ]);
          _movieCategories = results[0] as List<VodCategory>;
          _allMovies = results[1] as List<VodMovie>;
        }
      } else {
        if (_allSeries.isEmpty) {
          final results = await Future.wait([
            _vodService.fetchSeriesCategories(),
            _vodService.fetchSeries(),
          ]);
          _seriesCategories = results[0] as List<VodCategory>;
          _allSeries = results[1] as List<VodSeries>;
        }
      }

      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _applyVodFilter();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _errorMessage = 'Greška pri učitavanju VOD sadržaja: $e';
      });
    }
  }

  void _applyVodFilter() {
    final q = _searchQuery.trim().toLowerCase();

    if (_section == VodSection.movies) {
      if (q.isNotEmpty) {
        _visibleMovies = _allMovies
            .where((m) =>
                !_parental.isVodContentRestricted(m.categoryId) &&
                m.name.toLowerCase().contains(q))
            .toList();
      } else if (_selectedCategoryId == allCategoryId) {
        _visibleMovies = _allMovies
            .where((m) => !_parental.isVodContentRestricted(m.categoryId))
            .toList();
      } else if (_parental.isVodContentRestricted(_selectedCategoryId)) {
        _visibleMovies = [];
      } else {
        _visibleMovies = _allMovies
            .where((m) => m.categoryId == _selectedCategoryId)
            .toList();
      }
    } else {
      if (q.isNotEmpty) {
        _visibleSeries = _allSeries
            .where((s) =>
                !_parental.isVodContentRestricted(s.categoryId) &&
                s.name.toLowerCase().contains(q))
            .toList();
      } else if (_selectedCategoryId == allCategoryId) {
        _visibleSeries = _allSeries
            .where((s) => !_parental.isVodContentRestricted(s.categoryId))
            .toList();
      } else if (_parental.isVodContentRestricted(_selectedCategoryId)) {
        _visibleSeries = [];
      } else {
        _visibleSeries = _allSeries
            .where((s) => s.categoryId == _selectedCategoryId)
            .toList();
      }
    }
  }

  List<WatchProgressEntry> get _sectionContinueWatching {
    return _progressManager.continueWatching
        .where((e) =>
            e.section == _section &&
            !_parental.isVodContentRestricted(e.categoryId))
        .toList();
  }

  Future<void> _selectCategory(VodCategory cat) async {
    if (cat.id != allCategoryId &&
        cat.id != continueCategoryId &&
        _parental.isVodContentRestricted(cat.id)) {
      final unlocked = await _parental.requestUnlock(
        context,
        categoryLabel: cat.name,
      );
      if (!unlocked || !mounted) return;
    }

    setState(() {
      _selectedCategoryId = cat.id;
      _searchQuery = '';
      _isEditingSearch = false;
      _applyVodFilter();
    });
  }

  Future<void> _toggleCategoryLock(VodCategory cat) async {
    if (cat.id == allCategoryId || cat.id == continueCategoryId) return;

    final hasPin = await _parental.ensurePinSetup(context);
    if (!hasPin || !mounted) return;

    if (_parental.isVodContentRestricted(cat.id)) {
      final unlocked = await _parental.requestUnlock(
        context,
        categoryLabel: cat.name,
      );
      if (!unlocked || !mounted) return;
    }

    await _parental.toggleVodCategoryLock(cat.id);
    setState(_applyVodFilter);
  }

  Future<void> _openMovieDetail(VodMovie movie) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodMovieDetailPage(
          config: widget.config,
          vodService: _vodService,
          movie: movie,
          progressManager: _progressManager,
        ),
      ),
    );
    if (mounted) setState(_applyVodFilter);
  }

  Future<void> _openSeriesDetail(VodSeries series) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodSeriesDetailPage(
          config: widget.config,
          vodService: _vodService,
          series: series,
          progressManager: _progressManager,
        ),
      ),
    );
    if (mounted) setState(_applyVodFilter);
  }

  Future<void> _resumeWatchEntry(WatchProgressEntry entry) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodFullscreenPlayerPage(
          title: entry.title,
          subtitle: entry.subtitle,
          streamUrl: entry.streamUrl,
          initialPosition: Duration(seconds: entry.positionSeconds),
          progressTemplate: entry,
          progressManager: _progressManager,
        ),
      ),
    );
    if (mounted) setState(_applyVodFilter);
  }

  @override
  Widget build(BuildContext context) {
    final rawCategories =
        _section == VodSection.movies ? _movieCategories : _seriesCategories;
    final continueList = _sectionContinueWatching;

    final categories = <VodCategory>[
      if (continueList.isNotEmpty)
        const VodCategory(id: continueCategoryId, name: '▶ Nastavi gledati'),
      const VodCategory(id: allCategoryId, name: 'Svi naslovi'),
      ...rawCategories,
    ];

    if (!categories.any((c) => c.id == _selectedCategoryId)) {
      _selectedCategoryId = allCategoryId;
    }

    return PopScope(
      canPop: !_isEditingSearch && _searchQuery.isEmpty,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_isEditingSearch) {
          setState(() => _isEditingSearch = false);
        } else if (_searchQuery.isNotEmpty) {
          setState(() {
            _searchQuery = '';
            _applyVodFilter();
          });
        }
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF0F1115),
        body: Row(
          children: [
            // LIJEVA KOLONA: PREBACIVANJE FILMOVI/SERIJE I KATEGORIJE
            SizedBox(
              width: 275,
              child: Container(
                color: const Color(0xFF13161D),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        TvFocusableButton(
                          icon: Icons.arrow_back,
                          label: 'Live TV',
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: TvFocusableButton(
                            isSelected: _section == VodSection.movies,
                            icon: Icons.movie_outlined,
                            label: 'Filmovi',
                            onPressed: () =>
                                _loadSectionData(VodSection.movies),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: TvFocusableButton(
                            isSelected: _section == VodSection.series,
                            icon: Icons.video_library_outlined,
                            label: 'Serije',
                            onPressed: () =>
                                _loadSectionData(VodSection.series),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    const Divider(height: 1, color: Colors.white12),
                    const SizedBox(height: 10),
                    Expanded(
                      child: ListView.builder(
                        itemCount: categories.length,
                        itemBuilder: (_, index) {
                          final cat = categories[index];
                          final isSelected = cat.id == _selectedCategoryId;
                          final isLocked =
                              _parental.isVodCategoryLocked(cat.id);
                          return _VodCategoryTile(
                            title: cat.name,
                            isSelected: isSelected,
                            isLocked: isLocked,
                            isSessionUnlocked: _parental.isSessionUnlocked,
                            onShortPress: () => _selectCategory(cat),
                            onLongPress: () => _toggleCategoryLock(cat),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // DESNA STRANA: PRETRAGA I MREŽA POSTERA
            Expanded(
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TvSearchBar(
                            query: _searchQuery,
                            isEditing: _isEditingSearch,
                            boxFocusNode: _searchBoxFocusNode,
                            onEditingChanged: (editing) =>
                                setState(() => _isEditingSearch = editing),
                            onQueryChanged: (val) {
                              setState(() {
                                _searchQuery = val;
                                _applyVodFilter();
                              });
                            },
                            onClear: () {
                              setState(() {
                                _searchQuery = '';
                                _isEditingSearch = false;
                                _applyVodFilter();
                              });
                              _searchBoxFocusNode.requestFocus();
                            },
                            onSubmitToResults: () {
                              WidgetsBinding.instance.addPostFrameCallback((_) {
                                if (_firstGridItemFocusNode.context != null) {
                                  _firstGridItemFocusNode.requestFocus();
                                }
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Expanded(
                      child: _buildContentArea(continueList),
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

  Widget _buildContentArea(List<WatchProgressEntry> continueList) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_errorMessage != null) {
      return Center(
        child: Text(
          _errorMessage!,
          textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.redAccent, fontSize: 16),
        ),
      );
    }

    if (_selectedCategoryId == continueCategoryId && _searchQuery.isEmpty) {
      if (continueList.isEmpty) {
        return const Center(
          child: Text(
            'Nema započetih naslova za nastavak gledanja.',
            style: TextStyle(color: Colors.white54, fontSize: 16),
          ),
        );
      }

      return GridView.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          childAspectRatio: 0.64,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: continueList.length,
        itemBuilder: (_, index) {
          final entry = continueList[index];
          return _VodPosterCard(
            focusNode: index == 0 ? _firstGridItemFocusNode : null,
            autofocus: index == 0,
            title: entry.title,
            subtitle: entry.subtitle,
            posterUrl: entry.posterUrl,
            progressFraction: entry.progressFraction,
            onPressed: () => _resumeWatchEntry(entry),
            onLongPress: () async {
              await _progressManager.removeEntry(entry.key);
              if (mounted) setState(_applyVodFilter);
            },
          );
        },
      );
    }

    if (_section == VodSection.movies) {
      if (_visibleMovies.isEmpty) {
        return const Center(
          child: Text(
            'Nema pronađenih filmova.',
            style: TextStyle(color: Colors.white54, fontSize: 16),
          ),
        );
      }

      return GridView.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          childAspectRatio: 0.64,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: _visibleMovies.length,
        itemBuilder: (_, index) {
          final movie = _visibleMovies[index];
          final saved = _progressManager
              .getEntry(WatchProgressManager.movieKey(movie.streamId));
          return _VodPosterCard(
            focusNode: index == 0 ? _firstGridItemFocusNode : null,
            autofocus: index == 0,
            title: movie.name,
            badgeText: movie.rating,
            posterUrl: movie.posterUrl,
            progressFraction: saved?.progressFraction,
            onPressed: () => _openMovieDetail(movie),
          );
        },
      );
    } else {
      if (_visibleSeries.isEmpty) {
        return const Center(
          child: Text(
            'Nema pronađenih serija.',
            style: TextStyle(color: Colors.white54, fontSize: 16),
          ),
        );
      }

      return GridView.builder(
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 5,
          childAspectRatio: 0.64,
          crossAxisSpacing: 14,
          mainAxisSpacing: 14,
        ),
        itemCount: _visibleSeries.length,
        itemBuilder: (_, index) {
          final series = _visibleSeries[index];
          return _VodPosterCard(
            focusNode: index == 0 ? _firstGridItemFocusNode : null,
            autofocus: index == 0,
            title: series.name,
            badgeText: series.rating,
            posterUrl: series.posterUrl,
            onPressed: () => _openSeriesDetail(series),
          );
        },
      );
    }
  }
}

class _VodCategoryTile extends StatefulWidget {
  final String title;
  final bool isSelected;
  final bool isLocked;
  final bool isSessionUnlocked;
  final VoidCallback onShortPress;
  final VoidCallback onLongPress;

  const _VodCategoryTile({
    required this.title,
    required this.isSelected,
    required this.isLocked,
    required this.isSessionUnlocked,
    required this.onShortPress,
    required this.onLongPress,
  });

  @override
  State<_VodCategoryTile> createState() => _VodCategoryTileState();
}

class _VodCategoryTileState extends State<_VodCategoryTile> {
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

class _VodPosterCard extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final String title;
  final String subtitle;
  final String badgeText;
  final String posterUrl;
  final double? progressFraction;
  final VoidCallback onPressed;
  final VoidCallback? onLongPress;

  const _VodPosterCard({
    this.focusNode,
    this.autofocus = false,
    required this.title,
    this.subtitle = '',
    this.badgeText = '',
    required this.posterUrl,
    this.progressFraction,
    required this.onPressed,
    this.onLongPress,
  });

  @override
  State<_VodPosterCard> createState() => _VodPosterCardState();
}

class _VodPosterCardState extends State<_VodPosterCard> {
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
            duration: const Duration(milliseconds: 130),
          );
        }
      },
      onShortPress: widget.onPressed,
      onLongPress: widget.onLongPress ?? () {},
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        decoration: BoxDecoration(
          color: const Color(0xFF161920),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _isFocused ? Colors.white : Colors.white12,
            width: _isFocused ? 2.6 : 1.0,
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (widget.posterUrl.isNotEmpty)
                      Image.network(
                        widget.posterUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Center(
                          child: Icon(Icons.movie, size: 42, color: Colors.white24),
                        ),
                      )
                    else
                      const Center(
                        child: Icon(Icons.movie, size: 42, color: Colors.white24),
                      ),
                    if (widget.badgeText.isNotEmpty && widget.badgeText != '0')
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.78),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            '★ ${widget.badgeText}',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: Colors.amberAccent,
                            ),
                          ),
                        ),
                      ),
                    if (widget.progressFraction != null &&
                        widget.progressFraction! > 0)
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 0,
                        child: LinearProgressIndicator(
                          value: widget.progressFraction!,
                          minHeight: 5,
                          backgroundColor: Colors.black54,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.blueAccent,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (widget.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 11,
                          color: Colors.white60,
                        ),
                      ),
                    ],
                  ],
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
// DETALJI FILMA
// ============================================================================

class VodMovieDetailPage extends StatefulWidget {
  final IptvSourceConfig config;
  final XtreamVodService vodService;
  final VodMovie movie;
  final WatchProgressManager progressManager;

  const VodMovieDetailPage({
    super.key,
    required this.config,
    required this.vodService,
    required this.movie,
    required this.progressManager,
  });

  @override
  State<VodMovieDetailPage> createState() => _VodMovieDetailPageState();
}

class _VodMovieDetailPageState extends State<VodMovieDetailPage> {
  VodMovieDetail? _detail;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadInfo();
  }

  Future<void> _loadInfo() async {
    try {
      final info = await widget.vodService.fetchVodInfo(widget.movie);
      if (!mounted) return;
      setState(() {
        _detail = info;
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _detail = VodMovieDetail(movie: widget.movie);
        _isLoading = false;
      });
    }
  }

  Future<void> _playMovie({Duration startAt = Duration.zero}) async {
    final resolvedMovie = _detail?.movie ?? widget.movie;
    final key = WatchProgressManager.movieKey(resolvedMovie.streamId);
    final template = WatchProgressEntry(
      key: key,
      section: VodSection.movies,
      itemId: resolvedMovie.streamId,
      title: resolvedMovie.name,
      posterUrl: resolvedMovie.posterUrl,
      streamUrl: resolvedMovie.buildStreamUrl(widget.config),
      categoryId: resolvedMovie.categoryId,
      containerExtension: resolvedMovie.containerExtension,
      positionSeconds: startAt.inSeconds,
      durationSeconds: 0,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodFullscreenPlayerPage(
          title: resolvedMovie.name,
          streamUrl: template.streamUrl,
          initialPosition: startAt,
          progressTemplate: template,
          progressManager: widget.progressManager,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final detail = _detail ?? VodMovieDetail(movie: widget.movie);
    final saved = widget.progressManager
        .getEntry(WatchProgressManager.movieKey(widget.movie.streamId));

    return Scaffold(
      backgroundColor: const Color(0xFF0F1115),
      body: Padding(
        padding: const EdgeInsets.all(32),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Container(
                width: 260,
                height: 390,
                color: const Color(0xFF161920),
                child: widget.movie.posterUrl.isNotEmpty
                    ? Image.network(
                        widget.movie.posterUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const Icon(
                          Icons.movie,
                          size: 64,
                          color: Colors.white24,
                        ),
                      )
                    : const Icon(Icons.movie, size: 64, color: Colors.white24),
              ),
            ),
            const SizedBox(width: 28),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TvFocusableButton(
                    icon: Icons.arrow_back,
                    label: 'Nazad',
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                  const SizedBox(height: 18),
                  Text(
                    widget.movie.name,
                    style: const TextStyle(
                      fontSize: 28,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 14,
                    children: [
                      if (detail.releaseDate.isNotEmpty)
                        Text(
                          detail.releaseDate,
                          style: const TextStyle(color: Colors.white60),
                        ),
                      if (detail.duration.isNotEmpty)
                        Text(
                          detail.duration,
                          style: const TextStyle(color: Colors.white60),
                        ),
                      if (detail.genre.isNotEmpty)
                        Text(
                          detail.genre,
                          style: const TextStyle(color: Colors.blueAccent),
                        ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  if (_isLoading)
                    const CircularProgressIndicator()
                  else ...[
                    if (detail.plot.isNotEmpty)
                      Text(
                        detail.plot,
                        maxLines: 5,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 15,
                          height: 1.45,
                          color: Colors.white70,
                        ),
                      ),
                    if (detail.cast.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(
                        'Uloge: ${detail.cast}',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white54,
                        ),
                      ),
                    ],
                  ],
                  const Spacer(),
                  Wrap(
                    spacing: 14,
                    runSpacing: 12,
                    children: [
                      if (saved != null && saved.positionSeconds >= 15) ...[
                        TvFocusableButton(
                          autofocus: true,
                          isPrimary: true,
                          icon: Icons.play_arrow,
                          label:
                              'Nastavi (${_formatSeconds(saved.positionSeconds)})',
                          onPressed: () => _playMovie(
                            startAt: Duration(seconds: saved.positionSeconds),
                          ),
                        ),
                        TvFocusableButton(
                          icon: Icons.replay,
                          label: 'Gledaj ispočetka',
                          onPressed: () => _playMovie(startAt: Duration.zero),
                        ),
                      ] else
                        TvFocusableButton(
                          autofocus: true,
                          isPrimary: true,
                          icon: Icons.play_arrow,
                          label: 'Pusti film',
                          onPressed: () => _playMovie(startAt: Duration.zero),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  String _formatSeconds(int totalSeconds) {
    final h = totalSeconds ~/ 3600;
    final m = (totalSeconds % 3600) ~/ 60;
    final s = totalSeconds % 60;
    if (h > 0) {
      return '${h}h ${m.toString().padLeft(2, '0')}m';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }
}

// ============================================================================
// DETALJI SERIJE (SEZONE I EPIZODE)
// ============================================================================

class VodSeriesDetailPage extends StatefulWidget {
  final IptvSourceConfig config;
  final XtreamVodService vodService;
  final VodSeries series;
  final WatchProgressManager progressManager;

  const VodSeriesDetailPage({
    super.key,
    required this.config,
    required this.vodService,
    required this.series,
    required this.progressManager,
  });

  @override
  State<VodSeriesDetailPage> createState() => _VodSeriesDetailPageState();
}

class _VodSeriesDetailPageState extends State<VodSeriesDetailPage> {
  VodSeriesDetail? _detail;
  int _selectedSeason = 1;
  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadSeriesInfo();
  }

  Future<void> _loadSeriesInfo() async {
    try {
      final info = await widget.vodService.fetchSeriesInfo(widget.series);
      if (!mounted) return;
      setState(() {
        _detail = info;
        if (info.seasons.isNotEmpty) {
          _selectedSeason = info.seasons.first;
        }
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _detail = VodSeriesDetail(
          series: widget.series,
          seasons: const [],
          episodesBySeason: const {},
        );
        _isLoading = false;
      });
    }
  }

  Future<void> _playEpisode(
    VodEpisode episode,
    List<VodEpisode> seasonEpisodes,
  ) async {
    final epIndex = seasonEpisodes.indexWhere((e) => e.id == episode.id);
    final remainingEpisodes = epIndex >= 0 && epIndex + 1 < seasonEpisodes.length
        ? seasonEpisodes.sublist(epIndex + 1)
        : const <VodEpisode>[];

    final saved = widget.progressManager
        .getEntry(WatchProgressManager.episodeKey(episode.id));
    final startPos = (saved != null && saved.positionSeconds >= 15)
        ? Duration(seconds: saved.positionSeconds)
        : Duration.zero;

    final template = _buildEpisodeProgressEntry(episode, startPos.inSeconds);
    final nextQueue = remainingEpisodes
        .map(
          (nextEp) => VodPlaylistItem(
            title:
                '${widget.series.name} • S${nextEp.seasonNumber}E${nextEp.episodeNumber}',
            subtitle: nextEp.title,
            streamUrl: nextEp.buildStreamUrl(widget.config),
            progressTemplate: _buildEpisodeProgressEntry(nextEp, 0),
          ),
        )
        .toList();

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => VodFullscreenPlayerPage(
          title:
              '${widget.series.name} • S${episode.seasonNumber}E${episode.episodeNumber}',
          subtitle: episode.title,
          streamUrl: episode.buildStreamUrl(widget.config),
          initialPosition: startPos,
          progressTemplate: template,
          progressManager: widget.progressManager,
          nextQueue: nextQueue,
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  WatchProgressEntry _buildEpisodeProgressEntry(
    VodEpisode ep,
    int positionSeconds,
  ) {
    return WatchProgressEntry(
      key: WatchProgressManager.episodeKey(ep.id),
      section: VodSection.series,
      itemId: ep.id,
      seriesId: widget.series.seriesId,
      title: widget.series.name,
      subtitle: 'S${ep.seasonNumber} • E${ep.episodeNumber}: ${ep.title}',
      posterUrl:
          ep.stillUrl.isNotEmpty ? ep.stillUrl : widget.series.posterUrl,
      streamUrl: ep.buildStreamUrl(widget.config),
      categoryId: widget.series.categoryId,
      containerExtension: ep.containerExtension,
      seasonNumber: ep.seasonNumber,
      episodeNumber: ep.episodeNumber,
      positionSeconds: positionSeconds,
      durationSeconds: 0,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  @override
  Widget build(BuildContext context) {
    final episodes = _detail?.episodesBySeason[_selectedSeason] ?? [];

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
                  onPressed: () => Navigator.of(context).pop(),
                ),
                const SizedBox(width: 18),
                Expanded(
                  child: Text(
                    widget.series.name,
                    style: const TextStyle(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            if (widget.series.plot.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                widget.series.plot,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 14, color: Colors.white60),
              ),
            ],
            const SizedBox(height: 16),
            if (_isLoading)
              const Expanded(child: Center(child: CircularProgressIndicator()))
            else if (_detail == null || _detail!.seasons.isEmpty)
              const Expanded(
                child: Center(
                  child: Text(
                    'Nema dostupnih epizoda za ovu seriju.',
                    style: TextStyle(color: Colors.white54),
                  ),
                ),
              )
            else ...[
              SizedBox(
                height: 44,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: _detail!.seasons.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 10),
                  itemBuilder: (_, index) {
                    final sNum = _detail!.seasons[index];
                    return TvFocusableButton(
                      isSelected: sNum == _selectedSeason,
                      label: 'Sezona $sNum',
                      onPressed: () => setState(() => _selectedSeason = sNum),
                    );
                  },
                ),
              ),
              const SizedBox(height: 16),
              Expanded(
                child: ListView.builder(
                  itemCount: episodes.length,
                  itemBuilder: (_, index) {
                    final ep = episodes[index];
                    final saved = widget.progressManager
                        .getEntry(WatchProgressManager.episodeKey(ep.id));
                    return _EpisodeTile(
                      autofocus: index == 0,
                      episode: ep,
                      progressFraction: saved?.progressFraction,
                      onPressed: () => _playEpisode(ep, episodes),
                    );
                  },
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _EpisodeTile extends StatefulWidget {
  final bool autofocus;
  final VodEpisode episode;
  final double? progressFraction;
  final VoidCallback onPressed;

  const _EpisodeTile({
    this.autofocus = false,
    required this.episode,
    this.progressFraction,
    required this.onPressed,
  });

  @override
  State<_EpisodeTile> createState() => _EpisodeTileState();
}

class _EpisodeTileState extends State<_EpisodeTile> {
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
            duration: const Duration(milliseconds: 120),
          );
        }
      },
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
        child: Container(
          margin: const EdgeInsets.only(bottom: 8),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _isFocused
                ? Colors.blueAccent.withValues(alpha: 0.3)
                : const Color(0xFF161920),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _isFocused ? Colors.white : Colors.white12,
              width: _isFocused ? 2.2 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 46,
                height: 46,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: Colors.blueAccent.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'E${widget.episode.episodeNumber}',
                  style: const TextStyle(
                    fontWeight: FontWeight.bold,
                    color: Colors.blueAccent,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      widget.episode.title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    if (widget.episode.plot.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.episode.plot,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontSize: 13,
                          color: Colors.white60,
                        ),
                      ),
                    ],
                    if (widget.progressFraction != null &&
                        widget.progressFraction! > 0) ...[
                      const SizedBox(height: 6),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: widget.progressFraction!,
                          minHeight: 4,
                          backgroundColor: Colors.white12,
                          valueColor: const AlwaysStoppedAnimation<Color>(
                            Colors.blueAccent,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(width: 10),
              const Icon(Icons.play_circle_outline, size: 28),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// VOD FULLSCREEN PLAYER (FILMOVI & SERIJE + AUTO-NEXT EPIZODA)
// ============================================================================

class VodPlaylistItem {
  final String title;
  final String subtitle;
  final String streamUrl;
  final WatchProgressEntry progressTemplate;

  const VodPlaylistItem({
    required this.title,
    this.subtitle = '',
    required this.streamUrl,
    required this.progressTemplate,
  });
}

class VodFullscreenPlayerPage extends StatefulWidget {
  final String title;
  final String subtitle;
  final String streamUrl;
  final Duration initialPosition;
  final WatchProgressEntry progressTemplate;
  final WatchProgressManager progressManager;
  final List<VodPlaylistItem> nextQueue;

  const VodFullscreenPlayerPage({
    super.key,
    required this.title,
    this.subtitle = '',
    required this.streamUrl,
    this.initialPosition = Duration.zero,
    required this.progressTemplate,
    required this.progressManager,
    this.nextQueue = const [],
  });

  @override
  State<VodFullscreenPlayerPage> createState() =>
      _VodFullscreenPlayerPageState();
}

class _VodFullscreenPlayerPageState extends State<VodFullscreenPlayerPage> {
  late final Player _player;
  late final VideoController _controller;

  late String _currentTitle;
  late String _currentSubtitle;
  late WatchProgressEntry _currentTemplate;
  late List<VodPlaylistItem> _remainingQueue;

  bool _showOsd = true;
  bool _appliedInitialSeek = false;
  Timer? _osdTimer;
  Timer? _saveTimer;
  StreamSubscription<bool>? _completedSub;
  StreamSubscription<Duration>? _durationSub;

  @override
  void initState() {
    super.initState();
    _currentTitle = widget.title;
    _currentSubtitle = widget.subtitle;
    _currentTemplate = widget.progressTemplate;
    _remainingQueue = List<VodPlaylistItem>.from(widget.nextQueue);

    _player = Player();
    _controller = VideoController(_player);

    _durationSub = _player.stream.duration.listen((dur) {
      if (!_appliedInitialSeek &&
          widget.initialPosition > Duration.zero &&
          dur > widget.initialPosition) {
        _appliedInitialSeek = true;
        _player.seek(widget.initialPosition);
      }
    });

    _completedSub = _player.stream.completed.listen((completed) {
      if (completed) {
        _handlePlaybackCompleted();
      }
    });

    _player.open(Media(widget.streamUrl));
    _triggerOsd();

    _saveTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => _persistCurrentProgress(),
    );
  }

  @override
  void dispose() {
    _osdTimer?.cancel();
    _saveTimer?.cancel();
    _completedSub?.cancel();
    _durationSub?.cancel();
    _persistCurrentProgress();
    _player.dispose();
    super.dispose();
  }

  Future<void> _persistCurrentProgress() async {
    final posSec = _player.state.position.inSeconds;
    final durSec = _player.state.duration.inSeconds;
    if (posSec < 10) return;

    await widget.progressManager.saveProgress(
      WatchProgressEntry(
        key: _currentTemplate.key,
        section: _currentTemplate.section,
        itemId: _currentTemplate.itemId,
        seriesId: _currentTemplate.seriesId,
        title: _currentTemplate.title,
        subtitle: _currentTemplate.subtitle,
        posterUrl: _currentTemplate.posterUrl,
        streamUrl: _currentTemplate.streamUrl,
        categoryId: _currentTemplate.categoryId,
        containerExtension: _currentTemplate.containerExtension,
        seasonNumber: _currentTemplate.seasonNumber,
        episodeNumber: _currentTemplate.episodeNumber,
        positionSeconds: posSec,
        durationSeconds: durSec,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      ),
    );
  }

  Future<void> _handlePlaybackCompleted() async {
    await _persistCurrentProgress();
    if (!mounted) return;

    if (_remainingQueue.isNotEmpty) {
      _playNextFromQueue();
    } else {
      Navigator.of(context).pop();
    }
  }

  void _playNextFromQueue() {
    if (_remainingQueue.isEmpty) return;
    final nextItem = _remainingQueue.removeAt(0);
    setState(() {
      _currentTitle = nextItem.title;
      _currentSubtitle = nextItem.subtitle;
      _currentTemplate = nextItem.progressTemplate;
      _appliedInitialSeek = true;
    });
    _player.open(Media(nextItem.streamUrl));
    _triggerOsd();
  }

  void _triggerOsd() {
    _osdTimer?.cancel();
    setState(() => _showOsd = true);
    _osdTimer = Timer(const Duration(seconds: 5), () {
      if (mounted) setState(() => _showOsd = false);
    });
  }

  void _seekBy(Duration delta) {
    final current = _player.state.position;
    final maxDur = _player.state.duration;
    var target = current + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (maxDur > Duration.zero && target > maxDur) target = maxDur;
    _player.seek(target);
    _triggerOsd();
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      _seekBy(const Duration(seconds: -20));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      _seekBy(const Duration(seconds: 20));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.mediaPlayPause) {
      _player.playOrPause();
      _triggerOsd();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      _triggerOsd();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _formatDuration(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final s = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    return h > 0 ? '$h:$m:$s' : '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Focus(
        autofocus: true,
        onKeyEvent: _handleKey,
        child: Stack(
          children: [
            Positioned.fill(
              child: Video(controller: _controller, controls: NoVideoControls),
            ),
            if (_showOsd)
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
                  child: StreamBuilder<Duration>(
                    stream: _player.stream.position,
                    initialData: _player.state.position,
                    builder: (_, snapshot) {
                      final pos = snapshot.data ?? Duration.zero;
                      final total = _player.state.duration;
                      final progress = total.inSeconds > 0
                          ? (pos.inSeconds / total.inSeconds).clamp(0.0, 1.0)
                          : 0.0;

                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      _currentTitle,
                                      style: const TextStyle(
                                        fontSize: 20,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                    if (_currentSubtitle.isNotEmpty)
                                      Text(
                                        _currentSubtitle,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          color: Colors.white70,
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                              if (_remainingQueue.isNotEmpty)
                                Padding(
                                  padding: const EdgeInsets.only(right: 16),
                                  child: TvFocusableButton(
                                    icon: Icons.skip_next,
                                    label: 'Sljedeća epizoda',
                                    onPressed: _playNextFromQueue,
                                  ),
                                ),
                              Text(
                                '${_formatDuration(pos)} / ${_formatDuration(total)}',
                                style: const TextStyle(
                                  fontSize: 14,
                                  color: Colors.white70,
                                ),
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
                              valueColor: const AlwaysStoppedAnimation<Color>(
                                Colors.blueAccent,
                              ),
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            '◄ -20s  •  OK Pauza/Nastavak  •  ► +20s  •  Back za izlaz',
                            style: TextStyle(
                              fontSize: 12,
                              color: Colors.white54,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
