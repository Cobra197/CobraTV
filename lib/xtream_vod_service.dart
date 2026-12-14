import 'dart:convert';
import 'package:http/http.dart' as http;
import 'main.dart';
import 'xtream_vod_models.dart';

class XtreamVodService {
  final IptvSourceConfig config;

  const XtreamVodService(this.config);

  Uri _buildApiUri(String action, [Map<String, String>? extraParams]) {
    final server = config.xtreamServer.trim().replaceAll(RegExp(r'/+$'), '');
    final baseUri = Uri.parse('$server/player_api.php');

    final params = <String, String>{
      'username': config.xtreamUsername.trim(),
      'password': config.xtreamPassword.trim(),
      'action': action,
      if (extraParams != null) ...extraParams,
    };

    return baseUri.replace(queryParameters: params);
  }

  Future<dynamic> _getJson(Uri uri) async {
    final response = await http.get(uri).timeout(const Duration(seconds: 20));
    if (response.statusCode != 200) {
      throw Exception('Xtream API greška HTTP ${response.statusCode}');
    }
    final decodedText = utf8.decode(response.bodyBytes, allowMalformed: true);
    return jsonDecode(decodedText);
  }

  Future<List<VodCategory>> fetchVodCategories() async {
    final data = await _getJson(_buildApiUri('get_vod_categories'));
    if (data is! List) return [];

    final List<VodCategory> categories = [];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        final cat = VodCategory.fromJson(item);
        if (cat.id.isNotEmpty) categories.add(cat);
      }
    }
    return categories;
  }

  Future<List<VodMovie>> fetchVodStreams({String? categoryId}) async {
    final extra =
        (categoryId != null && categoryId.isNotEmpty && categoryId != 'all')
            ? {'category_id': categoryId}
            : null;
    final data = await _getJson(_buildApiUri('get_vod_streams', extra));
    if (data is! List) return [];

    final List<VodMovie> movies = [];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        final movie = VodMovie.fromJson(item);
        if (movie.streamId.isNotEmpty) movies.add(movie);
      }
    }
    return movies;
  }

  Future<VodMovieDetail> fetchVodInfo(VodMovie movie) async {
    final data = await _getJson(
      _buildApiUri('get_vod_info', {'vod_id': movie.streamId}),
    );
    if (data is Map<String, dynamic>) {
      return VodMovieDetail.fromJson(movie, data);
    }
    return VodMovieDetail(movie: movie);
  }

  Future<List<VodCategory>> fetchSeriesCategories() async {
    final data = await _getJson(_buildApiUri('get_series_categories'));
    if (data is! List) return [];

    final List<VodCategory> categories = [];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        final cat = VodCategory.fromJson(item);
        if (cat.id.isNotEmpty) categories.add(cat);
      }
    }
    return categories;
  }

  Future<List<VodSeries>> fetchSeries({String? categoryId}) async {
    final extra =
        (categoryId != null && categoryId.isNotEmpty && categoryId != 'all')
            ? {'category_id': categoryId}
            : null;
    final data = await _getJson(_buildApiUri('get_series', extra));
    if (data is! List) return [];

    final List<VodSeries> seriesList = [];
    for (final item in data) {
      if (item is Map<String, dynamic>) {
        final series = VodSeries.fromJson(item);
        if (series.seriesId.isNotEmpty) seriesList.add(series);
      }
    }
    return seriesList;
  }

  Future<VodSeriesDetail> fetchSeriesInfo(VodSeries series) async {
    final data = await _getJson(
      _buildApiUri('get_series_info', {'series_id': series.seriesId}),
    );
    if (data is Map<String, dynamic>) {
      return VodSeriesDetail.fromJson(series, data);
    }
    return VodSeriesDetail(
      series: series,
      seasons: const [],
      episodesBySeason: const {},
    );
  }
}
