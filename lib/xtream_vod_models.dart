import 'main.dart';

enum VodSection { movies, series }

class VodCategory {
  final String id;
  final String name;

  const VodCategory({
    required this.id,
    required this.name,
  });

  factory VodCategory.fromJson(Map<String, dynamic> json) {
    return VodCategory(
      id: json['category_id']?.toString() ?? '',
      name: (json['category_name']?.toString() ?? 'Ostalo').trim(),
    );
  }
}

class VodMovie {
  final String streamId;
  final String name;
  final String categoryId;
  final String posterUrl;
  final String rating;
  final String containerExtension;
  final String addedTimestamp;

  const VodMovie({
    required this.streamId,
    required this.name,
    required this.categoryId,
    this.posterUrl = '',
    this.rating = '',
    this.containerExtension = 'mp4',
    this.addedTimestamp = '',
  });

  factory VodMovie.fromJson(Map<String, dynamic> json) {
    final ext = (json['container_extension']?.toString() ?? '').trim();
    return VodMovie(
      streamId: json['stream_id']?.toString() ?? '',
      name: (json['name']?.toString() ?? 'Film').trim(),
      categoryId: json['category_id']?.toString() ?? '',
      posterUrl: (json['stream_icon']?.toString() ?? '').trim(),
      rating: (json['rating']?.toString() ?? '').trim(),
      containerExtension: ext.isNotEmpty ? ext : 'mp4',
      addedTimestamp: (json['added']?.toString() ?? '').trim(),
    );
  }

  String buildStreamUrl(IptvSourceConfig config) {
    final server = config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final user = Uri.encodeComponent(config.xtreamUsername.trim());
    final pass = Uri.encodeComponent(config.xtreamPassword.trim());
    final ext = containerExtension.isNotEmpty ? containerExtension : 'mp4';
    return '$server/movie/$user/$pass/$streamId.$ext';
  }
}

class VodMovieDetail {
  final VodMovie movie;
  final String plot;
  final String cast;
  final String director;
  final String genre;
  final String releaseDate;
  final String duration;
  final String backdropUrl;

  const VodMovieDetail({
    required this.movie,
    this.plot = '',
    this.cast = '',
    this.director = '',
    this.genre = '',
    this.releaseDate = '',
    this.duration = '',
    this.backdropUrl = '',
  });

  factory VodMovieDetail.fromJson(
    VodMovie baseMovie,
    Map<String, dynamic> json,
  ) {
    final info = json['info'] is Map<String, dynamic>
        ? json['info'] as Map<String, dynamic>
        : <String, dynamic>{};
    final movieData = json['movie_data'] is Map<String, dynamic>
        ? json['movie_data'] as Map<String, dynamic>
        : <String, dynamic>{};

    final updatedExt =
        (movieData['container_extension']?.toString() ?? '').trim();
    final resolvedMovie = updatedExt.isNotEmpty
        ? VodMovie(
            streamId: baseMovie.streamId,
            name: baseMovie.name,
            categoryId: baseMovie.categoryId,
            posterUrl: baseMovie.posterUrl,
            rating: baseMovie.rating,
            containerExtension: updatedExt,
            addedTimestamp: baseMovie.addedTimestamp,
          )
        : baseMovie;

    String backdrop = '';
    final backdropList = info['backdrop_path'];
    if (backdropList is List && backdropList.isNotEmpty) {
      backdrop = backdropList.first.toString().trim();
    } else if (backdropList is String) {
      backdrop = backdropList.trim();
    }

    return VodMovieDetail(
      movie: resolvedMovie,
      plot: (info['plot']?.toString() ?? info['description']?.toString() ?? '')
          .trim(),
      cast: (info['cast']?.toString() ?? info['actors']?.toString() ?? '').trim(),
      director: (info['director']?.toString() ?? '').trim(),
      genre: (info['genre']?.toString() ?? '').trim(),
      releaseDate:
          (info['releasedate']?.toString() ?? info['releaseDate']?.toString() ?? '')
              .trim(),
      duration: (info['duration']?.toString() ?? '').trim(),
      backdropUrl: backdrop.isNotEmpty ? backdrop : resolvedMovie.posterUrl,
    );
  }
}

class VodSeries {
  final String seriesId;
  final String name;
  final String categoryId;
  final String posterUrl;
  final String plot;
  final String cast;
  final String director;
  final String genre;
  final String releaseDate;
  final String rating;

  const VodSeries({
    required this.seriesId,
    required this.name,
    required this.categoryId,
    this.posterUrl = '',
    this.plot = '',
    this.cast = '',
    this.director = '',
    this.genre = '',
    this.releaseDate = '',
    this.rating = '',
  });

  factory VodSeries.fromJson(Map<String, dynamic> json) {
    return VodSeries(
      seriesId: json['series_id']?.toString() ?? '',
      name: (json['name']?.toString() ?? 'Serija').trim(),
      categoryId: json['category_id']?.toString() ?? '',
      posterUrl: (json['cover']?.toString() ?? '').trim(),
      plot: (json['plot']?.toString() ?? '').trim(),
      cast: (json['cast']?.toString() ?? '').trim(),
      director: (json['director']?.toString() ?? '').trim(),
      genre: (json['genre']?.toString() ?? '').trim(),
      releaseDate:
          (json['releaseDate']?.toString() ?? json['releasedate']?.toString() ?? '')
              .trim(),
      rating: (json['rating']?.toString() ?? '').trim(),
    );
  }
}

class VodEpisode {
  final String id;
  final int seasonNumber;
  final int episodeNumber;
  final String title;
  final String containerExtension;
  final String plot;
  final String duration;
  final String stillUrl;

  const VodEpisode({
    required this.id,
    required this.seasonNumber,
    required this.episodeNumber,
    required this.title,
    this.containerExtension = 'mp4',
    this.plot = '',
    this.duration = '',
    this.stillUrl = '',
  });

  factory VodEpisode.fromJson(
    Map<String, dynamic> json, {
    int fallbackSeason = 1,
  }) {
    final info = json['info'] is Map<String, dynamic>
        ? json['info'] as Map<String, dynamic>
        : <String, dynamic>{};

    final ext = (json['container_extension']?.toString() ?? '').trim();
    final seasonNum =
        int.tryParse(json['season']?.toString() ?? '') ?? fallbackSeason;
    final epNum = int.tryParse(json['episode_num']?.toString() ?? '') ?? 1;
    final rawTitle = (json['title']?.toString() ?? '').trim();

    return VodEpisode(
      id: json['id']?.toString() ?? '',
      seasonNumber: seasonNum,
      episodeNumber: epNum,
      title: rawTitle.isNotEmpty ? rawTitle : 'Epizoda $epNum',
      containerExtension: ext.isNotEmpty ? ext : 'mp4',
      plot: (info['plot']?.toString() ?? '').trim(),
      duration: (info['duration']?.toString() ?? '').trim(),
      stillUrl: (info['movie_image']?.toString() ?? '').trim(),
    );
  }

  String buildStreamUrl(IptvSourceConfig config) {
    final server = config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final user = Uri.encodeComponent(config.xtreamUsername.trim());
    final pass = Uri.encodeComponent(config.xtreamPassword.trim());
    final ext = containerExtension.isNotEmpty ? containerExtension : 'mp4';
    return '$server/series/$user/$pass/$id.$ext';
  }
}

        if (listVal is List) {
          final List<VodEpisode> eps = [];
          for (final item in listVal) {
            if (item is Map<String, dynamic>) {
              final ep = VodEpisode.fromJson(item, fallbackSeason: sNum);
              if (ep.id.isNotEmpty) eps.add(ep);
            }
          }
          eps.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
          if (eps.isNotEmpty) {
            grouped[sNum] = eps;
          }
        }

  final VodSeries series;
  final List<int> seasons;
  final Map<int, List<VodEpisode>> episodesBySeason;

  const VodSeriesDetail({
    required this.series,
    required this.seasons,
    required this.episodesBySeason,
  });

  factory VodSeriesDetail.fromJson(
    VodSeries baseSeries,
    Map<String, dynamic> json,
  ) {
    final Map<int, List<VodEpisode>> grouped = {};
    final rawEpisodes = json['episodes'];

    if (rawEpisodes is Map<String, dynamic>) {
      rawEpisodes.forEach((seasonKey, listVal) {
        final sNum = int.tryParse(seasonKey) ?? 1;
        if (listVal is List) {
          final eps = listVal
              .whereType>()
              .map((e) => VodEpisode.fromJson(e, fallbackSeason: sNum))
              .where((e) => e.id.isNotEmpty)
              .toList()
            ..sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
          if (eps.isNotEmpty) {
            grouped[sNum] = eps;
          }
        }
      });
    } else if (rawEpisodes is List) {
      for (final item in rawEpisodes) {
        if (item is Map<String, dynamic>) {
          final ep = VodEpisode.fromJson(item);
          if (ep.id.isNotEmpty) {
            grouped.putIfAbsent(ep.seasonNumber, () => []).add(ep);
          }
        }
      }
      for (final list in grouped.values) {
        list.sort((a, b) => a.episodeNumber.compareTo(b.episodeNumber));
      }
    }

    final sortedSeasons = grouped.keys.toList()..sort();

    return VodSeriesDetail(
      series: baseSeries,
      seasons: sortedSeasons,
      episodesBySeason: grouped,
    );
  }
}
