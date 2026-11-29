/// Core contracts for the Efir hybrid music catalog.
///
/// This file deliberately contains provider interfaces only. A source must not
/// be presented as playable until its provider implements playback resolution
/// under its own licensing and SDK rules.
enum MusicSourceType { efir, partner, device }

enum MusicItemType { track, album, artist, playlist }

enum PlaybackMode { nativeStream, providerSdk, externalOnly, unavailable }

class MusicItem {
  const MusicItem({
    required this.id,
    required this.sourceId,
    required this.sourceType,
    required this.type,
    required this.title,
    this.artistName,
    this.albumTitle,
    this.artworkUrl,
    this.duration,
    this.genre,
    this.description,
    this.isExplicit = false,
    this.isAvailable = true,
  });

  /// Stable identifier scoped by [sourceId].
  final String id;
  final String sourceId;
  final MusicSourceType sourceType;
  final MusicItemType type;
  final String title;
  final String? artistName;
  final String? albumTitle;
  final Uri? artworkUrl;
  final Duration? duration;
  final String? genre;
  final String? description;
  final bool isExplicit;
  final bool isAvailable;

  String get qualifiedId => '$sourceId:$id';
}

class MusicArtist {
  const MusicArtist({
    required this.id,
    required this.sourceId,
    required this.name,
    this.artworkUrl,
    this.biography,
  });

  final String id;
  final String sourceId;
  final String name;
  final Uri? artworkUrl;
  final String? biography;

  String get qualifiedId => '$sourceId:$id';
}

class MusicAlbum {
  const MusicAlbum({
    required this.id,
    required this.sourceId,
    required this.title,
    required this.artistName,
    this.artworkUrl,
    this.releaseDate,
    this.trackCount,
  });

  final String id;
  final String sourceId;
  final String title;
  final String artistName;
  final Uri? artworkUrl;
  final DateTime? releaseDate;
  final int? trackCount;

  String get qualifiedId => '$sourceId:$id';
}

class MusicPlayback {
  const MusicPlayback({
    required this.mode,
    required this.item,
    this.streamUri,
    this.providerPayload,
    this.expiresAt,
  });

  final PlaybackMode mode;
  final MusicItem item;

  /// Used only when the provider explicitly permits native stream playback.
  final Uri? streamUri;

  /// Opaque SDK/session data owned by the provider adapter.
  final Object? providerPayload;
  final DateTime? expiresAt;
}

class MusicDownloadPolicy {
  const MusicDownloadPolicy({
    required this.canCacheInApp,
    required this.canExportToDevice,
    this.requiresSubscription = false,
    this.explanation,
  });

  final bool canCacheInApp;
  final bool canExportToDevice;
  final bool requiresSubscription;
  final String? explanation;
}

class MusicSearchQuery {
  const MusicSearchQuery({
    required this.text,
    this.genre,
    this.types = const {MusicItemType.track},
    this.limit = 30,
  });

  final String text;
  final String? genre;
  final Set<MusicItemType> types;
  final int limit;
}

/// Every online source must implement this contract and enforce its own
/// authentication, territory, subscription, playback and caching rules.
abstract interface class MusicSource {
  String get id;
  String get displayName;
  MusicSourceType get sourceType;

  Future<List<MusicItem>> search(MusicSearchQuery query);
  Future<List<MusicItem>> featured({int limit = 20});
  Future<List<MusicItem>> newReleases({int limit = 20});
  Future<List<MusicItem>> byGenre(String genre, {int limit = 20});
  Future<MusicArtist?> artist(String artistId);
  Future<List<MusicAlbum>> artistAlbums(String artistId);
  Future<List<MusicItem>> albumTracks(String albumId);

  /// Returns a playable session only when the source authorizes playback
  /// inside Efir. Do not silently fall back to launching another app.
  Future<MusicPlayback> resolvePlayback(MusicItem item);

  Future<MusicDownloadPolicy> downloadPolicy(MusicItem item);
}

/// Registry/repository for the hybrid catalog. Device files are intentionally
/// excluded: they remain in Efir's existing local-library flow.
class MusicCatalogRepository {
  MusicCatalogRepository({Iterable<MusicSource> sources = const []}) {
    for (final source in sources) {
      register(source);
    }
  }

  final Map<String, MusicSource> _sources = {};

  List<MusicSource> get sources =>
      List<MusicSource>.unmodifiable(_sources.values);

  void register(MusicSource source) {
    if (source.sourceType == MusicSourceType.device) {
      throw ArgumentError('Device files belong to the local library.');
    }
    _sources[source.id] = source;
  }

  void unregister(String sourceId) => _sources.remove(sourceId);

  Future<List<MusicItem>> search(
    MusicSearchQuery query, {
    Set<String>? sourceIds,
  }) async {
    final selected = _sources.values.where(
      (source) => sourceIds == null || sourceIds.contains(source.id),
    );
    final results = await Future.wait(
      selected.map((source) async {
        try {
          return await source.search(query);
        } catch (_) {
          // A disconnected provider must not break results from other sources.
          return const <MusicItem>[];
        }
      }),
    );
    return results.expand((items) => items).take(query.limit).toList();
  }

  Future<List<MusicItem>> featured({int limit = 20}) =>
      _collect((source) => source.featured(limit: limit), limit);

  Future<List<MusicItem>> newReleases({int limit = 20}) =>
      _collect((source) => source.newReleases(limit: limit), limit);

  Future<List<MusicItem>> byGenre(String genre, {int limit = 20}) =>
      _collect((source) => source.byGenre(genre, limit: limit), limit);

  Future<List<MusicItem>> _collect(
    Future<List<MusicItem>> Function(MusicSource source) request,
    int limit,
  ) async {
    final results = await Future.wait(
      _sources.values.map((source) async {
        try {
          return await request(source);
        } catch (_) {
          return const <MusicItem>[];
        }
      }),
    );
    return results.expand((items) => items).take(limit).toList();
  }

  Future<MusicPlayback> resolvePlayback(MusicItem item) async {
    final source = _sources[item.sourceId];
    if (source == null) {
      throw StateError('Music source is not connected: ${item.sourceId}');
    }
    if (item.sourceType == MusicSourceType.device) {
      throw StateError('Device tracks use the local playback queue.');
    }
    final playback = await source.resolvePlayback(item);
    if (playback.mode == PlaybackMode.externalOnly ||
        playback.mode == PlaybackMode.unavailable) {
      throw StateError('This track cannot play inside Efir.');
    }
    if (playback.mode == PlaybackMode.nativeStream &&
        playback.streamUri == null) {
      throw StateError('Provider returned an empty stream URI.');
    }
    return playback;
  }

  Future<MusicDownloadPolicy> downloadPolicy(MusicItem item) async {
    final source = _sources[item.sourceId];
    if (source == null) {
      throw StateError('Music source is not connected: ${item.sourceId}');
    }
    return source.downloadPolicy(item);
  }
}
