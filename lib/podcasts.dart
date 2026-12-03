import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:xml/xml.dart';
import 'core/audio/playback_write_queue.dart';

const _bg=Color(0xFFD8DADB),_surface=Color(0xFFF0F2F3),_tile=Color(0xFFE8ECEE),_ink=Color(0xFF203643),_muted=Color(0xFF788991),_teal=Color(0xFF5B858B);
extension _FirstOrNull<T> on Iterable<T> { T? get firstOrNull => isEmpty ? null : first; }

bool _isSafePodcastHttpUri(Uri? uri) {
 return uri!=null&&uri.hasAuthority&&uri.host.isNotEmpty&&uri.userInfo.isEmpty&&
  (uri.scheme=='http'||uri.scheme=='https');
}

Future<HttpClientResponse> _openPodcastResponse(
 HttpClient client,Uri initialUri,{
 Duration requestTimeout=const Duration(seconds:20),
 Duration responseTimeout=const Duration(seconds:30),
}) async {
 var uri=initialUri;
 final visitedUris=<Uri>{};
 for(var redirect=0;redirect<=5;redirect++){
  if(!_isSafePodcastHttpUri(uri))throw Exception('Некорректный адрес перенаправления');
  if(!visitedUris.add(uri))throw Exception('Обнаружен цикл перенаправлений');
  final request=await client.getUrl(uri).timeout(requestTimeout);
  request.followRedirects=false;
  final response=await request.close().timeout(responseTimeout);
  const redirectCodes=<int>{301,302,303,307,308};
  if(!redirectCodes.contains(response.statusCode))return response;
  final location=response.headers.value(HttpHeaders.locationHeader);
  // Redirect bodies are irrelevant; cancel untrusted streams instead of draining them.
  await response.listen((_) {},cancelOnError:true).cancel();
  if(location==null||location.trim().isEmpty)throw Exception('Сервер вернул перенаправление без адреса');
  final nextUri=uri.resolve(location.trim());
  if(!_isSafePodcastHttpUri(nextUri))throw Exception('Сервер перенаправил на недопустимый адрес');
  if(uri.scheme=='https'&&nextUri.scheme!='https')throw Exception('Запрещено перенаправление с HTTPS на HTTP');
  if(redirect==5)throw Exception('Превышено число перенаправлений');
  uri=nextUri;
 }
 throw Exception('Не удалось открыть источник подкаста');
}

bool _isEfirPodcastMediaItem(Object? value) {
 if(value is! MediaItem)return false;
 return value.extras?['efir_source']=='podcast'||value.album=='Подкасты';
}

bool _looksLikeNonAudioPodcastPayload(List<int> bytes) {
 if(bytes.isEmpty)return false;
 // UTF-8 BOM is three bytes; latin1 decoding would turn it into "ï»¿",
 // preventing the leading HTML/JSON marker from being recognized.
 final hasUtf8Bom=bytes.length>=3&&bytes[0]==0xEF&&bytes[1]==0xBB&&bytes[2]==0xBF;
 final payload=hasUtf8Bom?bytes.skip(3).toList():bytes;
 final prefix=latin1.decode(payload,allowInvalid:true)
  .replaceFirst(String.fromCharCode(0xFEFF),'').trimLeft().toLowerCase();
 return prefix.startsWith('<')||prefix.startsWith('{')||prefix.startsWith('[');
}

class PodcastShow {
 final String title,author,feedUrl,artwork,genre;
 PodcastShow({required this.title,required this.author,required this.feedUrl,required this.artwork,required this.genre});
 Map<String,dynamic> toJson()=>{'title':title,'author':author,'feedUrl':feedUrl,'artwork':artwork,'genre':genre};
 factory PodcastShow.fromJson(Map<String,dynamic> j)=>PodcastShow(title:j['title']??'',author:j['author']??'',feedUrl:j['feedUrl']??'',artwork:j['artwork']??'',genre:j['genre']??'Подкасты');
}
class PodcastEpisode {
 final String title,audioUrl,date,description,guid,showTitle,artwork;
 PodcastEpisode({required this.title,required this.audioUrl,required this.date,required this.description,required this.guid,required this.showTitle,required this.artwork});
 Map<String,dynamic> toJson()=>{'title':title,'audioUrl':audioUrl,'date':date,'description':description,'guid':guid,'showTitle':showTitle,'artwork':artwork};
 factory PodcastEpisode.fromJson(Map<String,dynamic> j)=>PodcastEpisode(title:j['title']??'Эпизод',audioUrl:j['audioUrl']??'',date:j['date']??'',description:j['description']??'',guid:j['guid']??'',showTitle:j['showTitle']??'',artwork:j['artwork']??'');
}

List<T> _decodePodcastRecords<T>(
 Iterable<String> records,
 T Function(Map<String,dynamic>) decode,
 String label,
) {
 final restored=<T>[];
 for(final record in records){
  try{
   final value=jsonDecode(record);
   if(value is! Map)throw const FormatException('Expected a JSON object');
   restored.add(decode(Map<String,dynamic>.from(value)));
  }catch(error){
   debugPrint('Podcast $label record skipped: $error');
  }
 }
 return restored;
}

class PodcastsPage extends StatefulWidget {
 final AudioPlayer player; final VoidCallback onEpisode; final ValueChanged<int> onTabChanged; final Future<void> Function()? onBeforePlayback;
 const PodcastsPage({super.key,required this.player,required this.onEpisode,required this.onTabChanged,this.onBeforePlayback});
 @override State<PodcastsPage> createState()=>_PodcastsPageState();
}
class _PodcastsPageState extends State<PodcastsPage> with WidgetsBindingObserver {
 final _search=TextEditingController();
 AudioPlayer get _player=>widget.player;
 bool get _isPodcastSource => _isEfirPodcastMediaItem(_player.sequenceState.currentSource?.tag);
 StreamSubscription<Duration>? _positionSubscription;
 StreamSubscription<PlayerState>? _playerStateSubscription;
 StreamSubscription<int?>? _indexSubscription;
 StreamSubscription<List<ConnectivityResult>>? _connectivitySubscription;
 HttpClient? _searchClient;
 final Set<HttpClient> _feedClients={};
 bool _refreshing=false;
 bool _refreshRequested=false;
 Future<void> _saveQueue=Future<void>.value();
 List<PodcastEpisode> _activeQueue=[];
 Timer? _playbackSaveTimer;
 final Map<String,List<PodcastEpisode>> _feeds={}; final Map<String,Future<List<PodcastEpisode>>> _feedRequests={}; final Map<String,String> _downloads={};
 final Set<String> _subscribed={}; final Set<String> _subscriptionChanges={}; final List<PodcastShow> _shows=[];
 final List<PodcastEpisode> _playlist=[]; final List<Map<String,dynamic>> _bookmarks=[];
 final Set<String> _bookmarkWrites={},_playlistWrites={},_downloadRemovalUrls={};
 List<PodcastShow> _results=[]; PodcastShow? _selected; PodcastEpisode? _playing;
 bool _loading=false,_auto=false,_wifi=true,_skipSilence=false,_playbackTouched=false; int _tab=0,_speedRevision=0; double _speed=1;
 int _searchRevision=0;
 int _sleepTimerRevision=0;
 int _volumeRevision=0;
 Future<void> _volumeSaveQueue=Future<void>.value();
 Timer? _sleepTimer; int? _sleepDeadlineMs; String _sleepLabel='Выкл.';
 @override void initState(){
  super.initState();
  WidgetsBinding.instance.addObserver(this);
  _connectivitySubscription=Connectivity().onConnectivityChanged.listen((results){
   if(!mounted)return;
   final online=results.any((result)=>result!=ConnectivityResult.none);
   final wifiAvailable=results.contains(ConnectivityResult.wifi);
   // Enforce Wi-Fi-only during an active transfer too, not just before the
   // next episode starts. Closing these clients aborts their partial downloads;
   // _download removes the temporary file in its normal cleanup path.
   if(_auto&&_wifi&&!wifiAvailable){
    for(final client in _autoDownloadClients.toList()){
     client.close(force:true);
    }
   }
   // Feed refresh is independent of auto-download and its Wi-Fi-only policy.
   if(online)unawaited(_refresh().catchError((Object error,StackTrace stack){debugPrint('Podcast connectivity refresh task: $error');}));
  },onError:(Object error,StackTrace stack){
   // Connectivity is an optional refresh trigger; a plugin stream failure
   // must not become an uncaught asynchronous error or interrupt playback.
   debugPrint('Podcast connectivity stream: $error');
  });
  _positionSubscription=_player.positionStream.listen((_) {if(_isPodcastSource)_schedulePlaybackSave();},onError:(Object error,StackTrace stack){
   debugPrint('Podcast player position stream: $error');
  });
  _playerStateSubscription=_player.playerStateStream.listen((_) {if(_isPodcastSource){if(_player.playing){_schedulePlaybackSave(delay:const Duration(milliseconds:250));}else{_persistPlaybackStateInBackground();}if(mounted)setState((){});}},onError:(Object error,StackTrace stack){
   debugPrint('Podcast player state stream: $error');
  });
  // Sync the visible episode with Android notification and headset skip actions.
  _indexSubscription=_player.currentIndexStream.listen((index){
   if(!_isPodcastSource)return;
   // Prefer the MediaItem currently published by the shared player. This
   // remains reliable after process restore, when _activeQueue may not yet
   // have been reconstructed, and when Android transport controls move the
   // player independently of the podcast screen.
   final tag=_player.sequenceState.currentSource?.tag;
   final media=tag is MediaItem?tag:null;
   PodcastEpisode? episode;
   if(media!=null){
    for(final candidate in _activeQueue){
     if(candidate.audioUrl==media.id||candidate.guid==media.id){episode=candidate;break;}
    }
    episode??=_playing!=null&&(_playing!.audioUrl==media.id||_playing!.guid==media.id)?_playing:null;
    episode??=PodcastEpisode(
     title:media.title,
     audioUrl:media.id,
     date:'',
     description:'',
     guid:media.id,
     showTitle:media.artist??'Подкаст',
     artwork:media.artUri?.toString()??'',
    );
   }else if(index!=null&&index>=0&&index<_activeQueue.length){
    episode=_activeQueue[index];
   }
   if(episode==null||_playing?.audioUrl==episode.audioUrl)return;
   _playing=episode;
   _persistPlaybackStateInBackground();
   if(mounted)setState((){});
  },onError:(Object error,StackTrace stack){
   debugPrint('Podcast player index stream: $error');
  });
  _restore();
 }
 void _cancelPodcastSubscription<T>(StreamSubscription<T>? subscription,String label){
  if(subscription==null)return;
  unawaited(subscription.cancel().catchError((Object error,StackTrace stack){
   debugPrint('$label: $error');
  }));
 }
 @override void dispose(){
  // Keep the sleep deadline timer alive when this page is removed: playback
  // belongs to the shared player and may continue from another screen or in
  // the background. The timer only touches the player/storage, and UI updates
  // inside its expiry handler are guarded by mounted.
  _playbackSaveTimer?.cancel();
  _searchRevision++;
  _searchClient?.close(force:true);
  _searchClient=null;
  // RSS requests are also screen-scoped. Abort their sockets on disposal so
  // a closed page does not keep network work alive until its timeout.
  for(final client in _feedClients.toList()){
   try{client.close(force:true);}catch(error){
    debugPrint('Podcast RSS cancellation: $error');
   }
  }
  // Do not leave automatic episode transfers running after this screen is
  // disposed; their normal finally blocks remove partial files and clients.
  for(final client in _autoDownloadClients.toList()){
   try{client.close(force:true);}catch(error){
    debugPrint('Podcast dispose download cancellation: $error');
   }
  }
  _cancelPodcastSubscription(_connectivitySubscription,'Podcast connectivity subscription cleanup');
  _cancelPodcastSubscription(_positionSubscription,'Podcast position subscription cleanup');
  _cancelPodcastSubscription(_playerStateSubscription,'Podcast player state subscription cleanup');
  _cancelPodcastSubscription(_indexSubscription,'Podcast player index subscription cleanup');
  WidgetsBinding.instance.removeObserver(this);
  _search.dispose();
  _persistPlaybackStateInBackground();
  super.dispose();
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  if(state==AppLifecycleState.inactive||state==AppLifecycleState.paused||state==AppLifecycleState.detached){
   _playbackSaveTimer?.cancel();
   _persistPlaybackStateInBackground();
  }
  if(state==AppLifecycleState.resumed){
   unawaited(_checkSleepDeadline().catchError((Object error,StackTrace stack){debugPrint('Podcast resume sleep deadline task: $error');}));
   // Connectivity may remain unchanged while Android suspends the app, so
   // its stream may emit nothing on return. Refresh feeds independently of
   // auto-download; that preference only controls downloading new files.
   if(mounted)unawaited(_refresh().catchError((Object error,StackTrace stack){debugPrint('Podcast resume refresh task: $error');}));
  }
  if(state==AppLifecycleState.paused){
   unawaited(() async {
    try{
     final initialEpisodeId=_playing?.audioUrl;
     final initialMediaTag=_player.sequenceState.currentSource?.tag;
     final initialMediaId=initialMediaTag is MediaItem?initialMediaTag.id:null;
     final intentRevision=efirPlaybackRestoreGuard.revision;
     final prefs=await SharedPreferences.getInstance();
     final latestEpisodeId=_playing?.audioUrl;
     final latestMediaTag=_player.sequenceState.currentSource?.tag;
     final latestMediaId=latestMediaTag is MediaItem?latestMediaTag.id:null;
     // A delayed lifecycle callback must not pause a newly selected episode
     // or override a newer playback action while preferences were loading.
     if(WidgetsBinding.instance.lifecycleState==AppLifecycleState.paused &&
        initialEpisodeId!=null&&latestEpisodeId==initialEpisodeId&&
        initialMediaId!=null&&latestMediaId==initialMediaId&&
        _isEfirPodcastMediaItem(latestMediaTag)&&
        intentRevision==efirPlaybackRestoreGuard.revision&&
        _isPodcastSource&&_player.playing&&
        !(() {
         try{return prefs.getBool('efir_podcasts_background_playback')??true;}
         catch(error){
          // A malformed setting must not escape this lifecycle callback;
          // default to allowing audio to continue in the background.
          debugPrint('Podcast background-playback preference ignored: $error');
          return true;
         }
        })()){
      efirPlaybackRestoreGuard.markUserInteraction();
      await _player.pause();
      await _persistPlaybackState();
     }
    }catch(error){
     // Lifecycle callbacks are fire-and-forget; contain storage/player errors
     // so a transient failure cannot become an unhandled async exception.
     debugPrint('Podcast background lifecycle policy: $error');
    }
   }());
  }
 }
 void _schedulePlaybackSave({Duration delay=const Duration(seconds:3)}){
  _playbackSaveTimer?.cancel();
  _playbackSaveTimer=Timer(delay,_persistPlaybackStateInBackground);
 }
 void _persistPlaybackStateInBackground(){
  // Immediate saves (pause, track change, lifecycle, dispose) supersede any
  // pending debounced position save. Cancel it to avoid a stale duplicate
  // write firing after the player has moved to another state.
  _playbackSaveTimer?.cancel();
  _playbackSaveTimer=null;
  unawaited(_persistPlaybackState().catchError((Object error,StackTrace stack){
   debugPrint('Podcast background playback save task: $error');
  }));
 }
 Future<void> _persistPlaybackState() {
  if(_playing==null||!_isPodcastSource)return Future<void>.value();
  return enqueuePlaybackStateWrite(_writePlaybackState,label:'Podcast');
 }
 Future<void> _writePlaybackState() async {
  if(_playing==null||!_isPodcastSource)return;
  try{
   final writeIntentRevision=efirPlaybackRestoreGuard.revision;
   final writeMediaTag=_player.sequenceState.currentSource?.tag;
   final writeMediaId=writeMediaTag is MediaItem?writeMediaTag.id:null;
   final prefs=await SharedPreferences.getInstance();
   Future<void> writePreference(Future<bool> result,String key) async {
    if(!await result)throw StateError('Podcast playback preference was not saved: $key');
   }
   final episode=_playing;
   final latestMediaTag=_player.sequenceState.currentSource?.tag;
   final latestMediaId=latestMediaTag is MediaItem?latestMediaTag.id:null;
   if(episode==null||!_isPodcastSource||writeMediaId==null||
      writeMediaId!=latestMediaId||!_isEfirPodcastMediaItem(latestMediaTag)||
      writeIntentRevision!=efirPlaybackRestoreGuard.revision)return;
   // Snapshot position and playback flags after storage is ready. The shared
   // player may have switched to music while preferences were initializing.
   bool rememberPosition=true;
   try{
    rememberPosition=prefs.getBool('efir_podcasts_remember_position')??true;
   }catch(error){
    // A malformed preference must not prevent the playback snapshot from
    // being saved; default to retaining the current episode position.
    debugPrint('Podcast remember-position preference ignored: $error');
   }
   final position=rememberPosition?_player.position.inMilliseconds:0;
   final wasPlaying=_player.playing;
   final speed=_speed;
   final encodedEpisode=jsonEncode(episode.toJson());
   if(!_isPodcastSource||_playing?.audioUrl!=episode.audioUrl)return;
   await writePreference(prefs.setString('efir_podcast_last_episode_v1',encodedEpisode),'efir_podcast_last_episode_v1');
   await writePreference(prefs.setInt('efir_podcast_position_ms_v1',position),'efir_podcast_position_ms_v1');
   await writePreference(prefs.setBool('efir_podcast_was_playing_v1',wasPlaying),'efir_podcast_was_playing_v1');
   // Re-check the shared player after the awaited compatibility writes.
   // A music selection or a newer user intent must not publish this snapshot.
   final latestCommitTag=_player.sequenceState.currentSource?.tag;
   final latestCommitId=latestCommitTag is MediaItem?latestCommitTag.id:null;
   if(!_isPodcastSource||_playing?.audioUrl!=episode.audioUrl||
      latestCommitId!=writeMediaId||
      writeIntentRevision!=efirPlaybackRestoreGuard.revision)return;
   final savedAt=DateTime.now().millisecondsSinceEpoch;
   await writePreference(prefs.setInt('efir_podcast_saved_at_ms_v1',savedAt),'efir_podcast_saved_at_ms_v1');
   if(!_isPodcastSource||_playing?.audioUrl!=episode.audioUrl||
      writeIntentRevision!=efirPlaybackRestoreGuard.revision)return;
   final queueSnapshot=_activeQueue.isNotEmpty?_activeQueue:<PodcastEpisode>[episode];
   await writePreference(prefs.setString('efir_podcast_playback_snapshot_v1',jsonEncode({
    'version':2,'savedAtMs':savedAt,'episode':episode.toJson(),
    'queue':queueSnapshot.map((item)=>item.toJson()).toList(),
    'positionMs':position,'wasPlaying':wasPlaying,'speed':speed,
   })),'efir_podcast_playback_snapshot_v1');
   if(!_isPodcastSource||_playing?.audioUrl!=episode.audioUrl||
      writeIntentRevision!=efirPlaybackRestoreGuard.revision)return;
   await writePreference(prefs.setDouble('efir_podcast_speed_v1',speed),'efir_podcast_speed_v1');
   final finalTag=_player.sequenceState.currentSource?.tag;
   final finalId=finalTag is MediaItem?finalTag.id:null;
   if(_isPodcastSource&&_playing?.audioUrl==episode.audioUrl&&
      finalId==writeMediaId&&
      writeIntentRevision==efirPlaybackRestoreGuard.revision){
    await writePreference(prefs.setString('efir_last_audio_type_v1','podcast'),'efir_last_audio_type_v1');
   }
  }catch(e){debugPrint('Podcast playback state save: $e');}
 }
  Future<void> _restore() async {
  final restoreRevision=efirPlaybackRestoreGuard.beginRestore();
  try {
   final p=await SharedPreferences.getInstance();
   if(!mounted)return;
   String? readPodcastString(String key){
    try{return p.getString(key);}
    catch(error){
     // A wrong-type preference must not abort restoration of other
     // podcast state such as subscriptions and offline downloads.
     debugPrint('Podcast preference $key ignored: $error');
     return null;
    }
   }
   List<String> readPodcastStringList(String key){
    try{return p.getStringList(key)??[];}
    catch(error){debugPrint('Podcast preference $key ignored: $error');return [];}
   }
   bool? readPodcastBool(String key){
    try{return p.getBool(key);}
    catch(error){debugPrint('Podcast preference $key ignored: $error');return null;}
   }
   int? readPodcastInt(String key){
    try{return p.getInt(key);}
    catch(error){debugPrint('Podcast preference $key ignored: $error');return null;}
   }
   double? readPodcastDouble(String key){
    try{return p.getDouble(key);}
    catch(error){debugPrint('Podcast preference $key ignored: $error');return null;}
   }
   // A damaged shared volume preference must not abort podcast
   // subscriptions, downloads, or playback restoration.
   try{
    final sharedVolume=p.getDouble('efir_player_volume_v1');
    if(sharedVolume!=null&&sharedVolume.isFinite){
     await _player.setVolume(sharedVolume.clamp(0.0,1.0).toDouble());
     if(!mounted)return;
    }else if(sharedVolume!=null){
     debugPrint('Podcast volume restore skipped: invalid saved value');
    }
   }catch(error){debugPrint('Podcast volume restore: $error');}
   final restoredShows=_decodePodcastRecords(
    readPodcastStringList('efir_podcast_subscriptions_v1'),
    PodcastShow.fromJson,'subscription',
   );
   for(final show in restoredShows){
    if(!_isSafePodcastHttpUri(Uri.tryParse(show.feedUrl))||
       _shows.any((saved)=>saved.feedUrl==show.feedUrl))continue;
    _shows.add(show);
    _subscribed.add(show.feedUrl);
   }
   var invalidDownloadRecords=false;
   final staleDownloads=<String>[];
   final raw=readPodcastString('efir_podcast_downloads_v1');
   if(raw!=null){
    try{
     final decoded=jsonDecode(raw);
     if(decoded is! Map)throw const FormatException('Expected a download map');
     for(final entry in decoded.entries){
      if(entry.key is String&&entry.value is String&&
         (entry.value as String).isNotEmpty&&
         _isSafePodcastHttpUri(Uri.tryParse(entry.key as String))){
       _downloads[entry.key as String]=entry.value as String;
      }else{
       invalidDownloadRecords=true;
       if(entry.key is String)staleDownloads.add(entry.key as String);
      }
     }
    }catch(error){
     invalidDownloadRecords=true;
     debugPrint('Podcast downloads restore: $error');
    }
   }
   // Only restore files from the app-owned podcast directory. A corrupt
   // preferences value must never make playback or deletion touch another
   // path inside the app's sandbox.
   final documents=await getApplicationDocumentsDirectory();
   if(!mounted)return;
   final podcastDirectory=Directory(documents.path+Platform.pathSeparator+'efir_podcasts');
   final allowedPrefix=podcastDirectory.absolute.path+Platform.pathSeparator;
   var downloadFileCheckFailed=false;
   for(final entry in _downloads.entries){
    final candidate=File(entry.value);
    final absolutePath=candidate.absolute.path;
    // Storage metadata can be slow on external or emulated volumes;
    // keep the restore path off the UI thread while still refusing symlinks.
    FileSystemEntityType entityType;
    try{
     entityType=await FileSystemEntity.type(
      absolutePath,followLinks:false,
     );
    }catch(error){
     // An inaccessible file is not proof that it is missing. Preserve the
     // index and defer all cleanup until a later restore can inspect storage.
     downloadFileCheckFailed=true;
     debugPrint('Podcast download file check: $error');
     break;
    }
    if(!mounted)return;
    if(!absolutePath.startsWith(allowedPrefix)||
       absolutePath.endsWith('.part')||
       entityType!=FileSystemEntityType.file){
     // Reject symlinks as well as missing paths: a link inside the
     // podcast folder could otherwise point at an unrelated app file.
     staleDownloads.add(entry.key);
    }
   }
   if(downloadFileCheckFailed)staleDownloads.clear();
   for(final key in staleDownloads){_downloads.remove(key);}
   var downloadIndexCleanupSaved=!downloadFileCheckFailed;
   if(!downloadFileCheckFailed&&(staleDownloads.isNotEmpty||invalidDownloadRecords)){
    // Do not delete files based on an in-memory index change unless the
    // sanitized index is durably accepted by SharedPreferences.
    try{
     final saved=await p.setString('efir_podcast_downloads_v1',jsonEncode(_downloads));
     if(!saved)throw StateError('Podcast download index cleanup was not saved');
    }catch(error){
     downloadIndexCleanupSaved=false;
     debugPrint('Podcast stale download cleanup save: $error');
    }
   }
   // A process kill can leave a partial or completed file before its
   // download mapping is committed. Remove only unreferenced regular files
   // inside the dedicated podcast directory; never follow directory links.
   // If the sanitized index could not be saved, defer all orphan cleanup so
   // a later restore can reconcile files against the persisted index.
   if(downloadIndexCleanupSaved){
    try{
     final retainedPaths=_downloads.values.map((path)=>File(path).absolute.path).toSet();
     if(await podcastDirectory.exists()){
      await for(final entity in podcastDirectory.list(followLinks:false)){
       if(entity is! File)continue;
       final path=entity.absolute.path;
       if(path.endsWith('.part')||!retainedPaths.contains(path)){
        try{await entity.delete();}catch(error){debugPrint('Podcast orphan file cleanup: $error');}
       }
      }
     }
    }catch(error){debugPrint('Podcast download directory cleanup: $error');}
   }
   final restoredPlaylist=_decodePodcastRecords(
    readPodcastStringList('efir_podcast_playlist_v1'),
    PodcastEpisode.fromJson,'playlist',
   );
   for(final episode in restoredPlaylist){
    if(!_isSafePodcastHttpUri(Uri.tryParse(episode.audioUrl))||
       _playlist.any((saved)=>saved.audioUrl==episode.audioUrl))continue;
    _playlist.add(episode);
   }
   final restoredBookmarks=_decodePodcastRecords(
    readPodcastStringList('efir_podcast_bookmarks_v1'),
    (value){
     final episode=value['episode'];
     final position=value['position'];
     if(episode is! Map||position is! num||!position.isFinite||position<0){
      throw const FormatException('Invalid bookmark structure');
     }
     final normalizedEpisode=Map<String,dynamic>.from(episode);
     final decodedEpisode=PodcastEpisode.fromJson(normalizedEpisode);
     if(!_isSafePodcastHttpUri(Uri.tryParse(decodedEpisode.audioUrl))){
      throw const FormatException('Invalid bookmark episode URL');
     }
     return <String,dynamic>{
      'episode':normalizedEpisode,
      'position':position.round(),
     };
    },'bookmark',
   );
   for(final bookmark in restoredBookmarks){
    final episode=Map<String,dynamic>.from(bookmark['episode'] as Map);
    final audioUrl=episode['audioUrl'] as String;
    if(_bookmarks.any((saved)=>(saved['episode'] as Map)['audioUrl']==audioUrl&&saved['position']==bookmark['position']))continue;
    _bookmarks.add(bookmark);
   }
   _auto=readPodcastBool('efir_podcast_auto_v1')??false;_wifi=readPodcastBool('efir_podcast_wifi_v1')??true;_skipSilence=readPodcastBool('efir_podcast_skip_v1')??false;
   final savedSleepDeadline=readPodcastInt('efir_podcast_sleep_deadline_ms_v1');
   if(savedSleepDeadline!=null){
    final nowMs=DateTime.now().millisecondsSinceEpoch;
    final latestAllowedDeadline=nowMs+const Duration(minutes:90).inMilliseconds;
    if(savedSleepDeadline>0&&savedSleepDeadline<=latestAllowedDeadline){
     // Positive past deadlines are retained so resume can expire them safely.
     _sleepDeadlineMs=savedSleepDeadline;
     _armSleepTimer();
    }else{
     // Ignore corrupt or implausibly distant deadlines rather than creating
     // an effectively unbounded Timer after a clock change or bad preference.
     try{
      final removed=await p.remove('efir_podcast_sleep_deadline_ms_v1');
      if(!removed)throw StateError('Invalid podcast sleep timer was not cleared');
     }catch(error){debugPrint('Podcast invalid sleep timer cleanup: $error');}
     if(!mounted)return;
    }
   }
   Map<String,dynamic>? playbackSnapshot;
   final snapshotRaw=readPodcastString('efir_podcast_playback_snapshot_v1');
   if(snapshotRaw!=null){
    try{
     final decoded=Map<String,dynamic>.from(jsonDecode(snapshotRaw) as Map);
     final savedAt=decoded['savedAtMs'];
     final episodeData=decoded['episode'];
     final positionMs=decoded['positionMs'];
     final speed=decoded['speed'];
     final queue=decoded['queue'];
     final now=DateTime.now().millisecondsSinceEpoch;
     var validEpisode=false;
     if(episodeData is Map){
      try{
       final episode=PodcastEpisode.fromJson(Map<String,dynamic>.from(episodeData));
       validEpisode=episode.audioUrl.trim().isNotEmpty&&
        _isSafePodcastHttpUri(Uri.tryParse(episode.audioUrl));
      }catch(_){}
     }
     final validQueue=queue==null||(queue is List&&queue.every((item){
      if(item is! Map)return false;
      try{
       final episode=PodcastEpisode.fromJson(Map<String,dynamic>.from(item));
       return episode.audioUrl.trim().isNotEmpty&&
        _isSafePodcastHttpUri(Uri.tryParse(episode.audioUrl));
      }catch(_){return false;}
     }));
     if((decoded['version']==1||decoded['version']==2)&&
        savedAt is int&&savedAt>0&&savedAt<=now+const Duration(minutes:5).inMilliseconds&&
        validEpisode&&positionMs is int&&positionMs>=0&&
        speed is num&&speed.isFinite&&speed>=0.5&&speed<=3.0&&validQueue){
      playbackSnapshot=decoded;
     }else{
      debugPrint('Podcast playback snapshot rejected: invalid fields, episode or queue');
     }
    }catch(e){debugPrint('Podcast snapshot restore: $e');}
   }
   // Playback speed is optional state. A malformed legacy preference
   // must not prevent subscriptions and the last episode from restoring.
   _speed=1.0;
   try{
    final snapshotSpeed=playbackSnapshot?['speed'];
    final savedSpeed=snapshotSpeed is num
     ?snapshotSpeed.toDouble()
     :(readPodcastDouble('efir_podcast_speed_v1')??1.0);
    if(savedSpeed.isFinite&&savedSpeed>=0.5&&savedSpeed<=3.0){
     _speed=savedSpeed;
    }else{
     debugPrint('Podcast speed restore skipped: invalid saved value');
    }
   }catch(error){debugPrint('Podcast speed restore: $error');}
   final last=playbackSnapshot!=null?jsonEncode(playbackSnapshot['episode']):readPodcastString('efir_podcast_last_episode_v1');
   final savedAt=playbackSnapshot?['savedAtMs'] as int? ?? readPodcastInt('efir_podcast_saved_at_ms_v1');
   final now=DateTime.now().millisecondsSinceEpoch;
   // Legacy podcast state without a timestamp may restore its episode,
   // but must not seek or autoplay indefinitely after an unknown idle period.
   final podcastStateIsFresh=savedAt!=null&&savedAt>0&&
    savedAt<=now+const Duration(minutes:5).inMilliseconds&&
    now-savedAt<=const Duration(days:30).inMilliseconds;
   // Do not let an asynchronous restore overwrite playback started by the user.
   if(last!=null&&!_playbackTouched&&efirPlaybackRestoreGuard.canApply(restoreRevision)&&_playing==null&&_player.sequenceState.currentSource==null){
    final episode=PodcastEpisode.fromJson(Map<String,dynamic>.from(jsonDecode(last)));
    if(!_isSafePodcastHttpUri(Uri.tryParse(episode.audioUrl))){
     throw const FormatException('Invalid saved podcast episode URL');
    }
    // A saved podcast episode is not the active item when the last session
    // belonged to music. Keep the podcast UI aligned with the shared player.
    if(readPodcastString('efir_last_audio_type_v1')=='podcast'&&mounted&&!_player.playing){
    _playing=episode;
    final rawQueue=playbackSnapshot?['queue'];
    final restoredQueue=<PodcastEpisode>[];
    final restoredQueueUrls=<String>{};
    if(rawQueue is List){
     for(final item in rawQueue){
      try{
       if(item is! Map)throw const FormatException('Expected a queue episode object');
       final candidate=PodcastEpisode.fromJson(Map<String,dynamic>.from(item));
       final audioUri=Uri.tryParse(candidate.audioUrl);
       if(candidate.audioUrl.trim().isEmpty||!_isSafePodcastHttpUri(audioUri)){
        throw const FormatException('Invalid queue episode URL');
       }
       // A damaged or older snapshot may repeat an episode. Keep the first
       // occurrence so background/notification next-track actions cannot
       // replay the same item twice after restoring the queue.
       if(!restoredQueueUrls.add(candidate.audioUrl))continue;
       restoredQueue.add(candidate);
      }catch(error){
       // A single damaged queue entry must not discard the current episode
       // or prevent the remaining queue from being restored.
       debugPrint('Podcast playback queue item skipped: $error');
      }
     }
    }
    _activeQueue=restoredQueue.any((item)=>item.audioUrl==episode.audioUrl)
     ?restoredQueue
     :<PodcastEpisode>[episode];
    final sources=<AudioSource>[];
    for(final item in _activeQueue){
     if(!_playbackTouched&&!efirPlaybackRestoreGuard.canApply(restoreRevision)){
      return;
     }
     final media=MediaItem(id:item.guid.isEmpty?item.audioUrl:item.guid,title:item.title,artist:item.showTitle,album:'Подкасты',artUri:item.artwork.isEmpty?null:Uri.tryParse(item.artwork),extras:const {'efir_source':'podcast'});
     final local=_downloads[item.audioUrl];
     var source=AudioSource.uri(Uri.parse(item.audioUrl),tag:media);
     if(local!=null){
      try{
       if(await File(local).exists()){
        if(_playbackTouched||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
        source=AudioSource.file(local,tag:media);
       }
      }catch(error){
       // A storage lookup failure should not block restoring the stream source.
       debugPrint('Podcast restore offline source check: $error');
      }
     }
     sources.add(source);
    }
    final restoredIndex=_activeQueue.indexWhere((item)=>item.audioUrl==episode.audioUrl);
    if(_playbackTouched||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
    await _player.setAudioSources(sources,initialIndex:restoredIndex<0?0:restoredIndex,preload:true);
    // A user may choose another source while setAudioSource is in flight.
    // Never let the remainder of this restore seek or resume over that choice.
    if(!_playbackTouched&&efirPlaybackRestoreGuard.canApply(restoreRevision)&&_isPodcastSource&&_playing?.audioUrl==episode.audioUrl){
     // Respect the service preference: disabling position memory always
     // starts a restored episode from the beginning.
     final rememberPosition=readPodcastBool('efir_podcasts_remember_position')??true;
     final rawSavedPosition=rememberPosition&&podcastStateIsFresh
      ?((playbackSnapshot?['positionMs'] as int?)??readPodcastInt('efir_podcast_position_ms_v1')??0)
      :0;
     // Corrupt/legacy negative positions are never valid seek targets. If
     // duration is known, clamp positions beyond the episode to its endpoint.
     final nonNegativePosition=rawSavedPosition<0?0:rawSavedPosition;
     final durationMs=_player.duration?.inMilliseconds;
     final savedPosition=durationMs!=null&&durationMs>=0
      ?nonNegativePosition.clamp(0,durationMs).toInt()
      :nonNegativePosition;
     if(savedPosition>0)await _player.seek(Duration(milliseconds:savedPosition));
     if(!_playbackTouched&&efirPlaybackRestoreGuard.canApply(restoreRevision)&&_isPodcastSource&&_playing?.audioUrl==episode.audioUrl){
      try{
       await _player.setSpeed(_speed);
      }catch(error){
       // A platform speed error must not block episode restoration or resume.
       debugPrint('Podcast player speed apply: $error');
      }
      // Resume only when the last podcast session was actively playing.
      // A session that was paused before exit remains paused after restart.
      if(!_playbackTouched&&efirPlaybackRestoreGuard.canApply(restoreRevision)&&_isPodcastSource&&_playing?.audioUrl==episode.audioUrl&&
       podcastStateIsFresh&&((playbackSnapshot?['wasPlaying'] as bool?)??readPodcastBool('efir_podcast_was_playing_v1')??false)){
       unawaited(_player.play().catchError((e){debugPrint('Podcast resume: $e');}));
      }
     }
    }
    }
   }
  }catch(e){debugPrint('Podcast restore: $e');}
  if(mounted)setState((){});
  if(mounted&&_shows.isNotEmpty)unawaited(_refresh().catchError((Object error,StackTrace stack){debugPrint('Podcast restore refresh task: $error');}));
 }
 Future<void> _save() {
  // Capture one immutable preference snapshot before queueing. Otherwise a
  // second UI change during an awaited write could mix old and new values
  // into a single persisted podcast settings/collection state.
  final subscriptions=_shows.map((show)=>jsonEncode(show.toJson())).toList();
  final downloads=jsonEncode(Map<String,String>.from(_downloads));
  final playlist=_playlist.map((episode)=>jsonEncode(episode.toJson())).toList();
  final bookmarks=_bookmarks.map((bookmark)=>jsonEncode(Map<String,dynamic>.from(bookmark))).toList();
  final auto=_auto,wifi=_wifi,skipSilence=_skipSilence,speed=_speed;
  final operation=_saveQueue.then((_) async {
   final p=await SharedPreferences.getInstance();
   Future<void> write(Future<bool> result,String key) async {
    if(!await result)throw StateError('Podcast preference was not saved: $key');
   }
   await write(p.setStringList('efir_podcast_subscriptions_v1',subscriptions),'subscriptions');
   await write(p.setString('efir_podcast_downloads_v1',downloads),'downloads');
   await write(p.setStringList('efir_podcast_playlist_v1',playlist),'playlist');
   await write(p.setStringList('efir_podcast_bookmarks_v1',bookmarks),'bookmarks');
   await write(p.setBool('efir_podcast_auto_v1',auto),'auto-download');
   await write(p.setBool('efir_podcast_wifi_v1',wifi),'Wi-Fi-only');
   await write(p.setBool('efir_podcast_skip_v1',skipSilence),'skip-silence');
   await write(p.setDouble('efir_podcast_speed_v1',speed),'playback-speed');
  });
  // Keep the queue usable after a failed write while returning that failure
  // to the caller so transactional UI operations can roll back their state.
  _saveQueue=operation.then<void>((_) {},onError:(Object error,StackTrace stack){
   debugPrint('Podcast save queue: $error');
  });
  return operation;
 }
 void _msg(String s){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(s),behavior:SnackBarBehavior.floating));}
 Future<void> _searchShows([String? query]) async {
  final q=(query??_search.text).trim();
  if(q.isEmpty){
   // Clearing the search field must invalidate and close an in-flight request;
   // otherwise its late response can repopulate results after the user cleared it.
   ++_searchRevision;
   _searchClient?.close(force:true);
   _searchClient=null;
   if(mounted)setState(() {
    _loading=false;
    _results=[];
    _tab=0;
   });
   return;
  }
  final requestId=++_searchRevision;
  // A newer query supersedes the previous network request, rather than only
  // ignoring its eventual result after the full response has downloaded.
  _searchClient?.close(force:true);
  FocusScope.of(context).unfocus();setState(()=>_loading=true);
  HttpClient? client;
  try{
   final uri=Uri.https('itunes.apple.com','/search',{'term':q,'entity':'podcast','limit':'35','country':'US'});
   client=HttpClient()..connectionTimeout=const Duration(seconds:10);
   _searchClient=client;
   final res=await _openPodcastResponse(client,uri,requestTimeout:const Duration(seconds:15),responseTimeout:const Duration(seconds:15));
   if(res.statusCode<200||res.statusCode>299)throw Exception('Каталог недоступен (HTTP ${res.statusCode})');
   final catalogMimeType=res.headers.contentType?.mimeType.toLowerCase();
   if(catalogMimeType!=null&&
      catalogMimeType!='application/json'&&
      catalogMimeType!='text/json'&&
      !catalogMimeType.endsWith('+json')){
    throw Exception('Каталог вернул неподдерживаемый тип содержимого: $catalogMimeType');
   }
   const maxCatalogBytes=5*1024*1024;
   if(res.contentLength>maxCatalogBytes)throw Exception('Ответ каталога превышает 5 МБ');
   final bytes=<int>[];
   await (() async {
    await for(final chunk in res.timeout(const Duration(minutes:2))){
     if(bytes.length+chunk.length>maxCatalogBytes)throw Exception('Ответ каталога превышает 5 МБ');
     bytes.addAll(chunk);
    }
   })().timeout(const Duration(seconds:30));
   final body=utf8.decode(bytes);
   final decoded=jsonDecode(body);
   if(decoded is! Map)throw const FormatException('Каталог вернул ответ неверного формата');
   final data=Map<String,dynamic>.from(decoded);
   final rawResults=data['results'];
   if(rawResults is! List)throw const FormatException('В ответе каталога отсутствует список результатов');
   if(!mounted||requestId!=_searchRevision)return;
   _results=rawResults.whereType<Map>().map((raw){final j=Map<String,dynamic>.from(raw);return PodcastShow(title:j['collectionName']?.toString()??'Без названия',author:j['artistName']?.toString()??'Автор неизвестен',feedUrl:j['feedUrl']?.toString()??'',artwork:j['artworkUrl600']?.toString()??j['artworkUrl100']?.toString()??'',genre:j['primaryGenreName']?.toString()??'Подкасты');}).where((s){final feed=Uri.tryParse(s.feedUrl);return _isSafePodcastHttpUri(feed);}).toList();
   _tab=0;
  }catch(e){if(mounted&&requestId==_searchRevision)_msg('Ошибка поиска: '+e.toString());}
  finally{
   client?.close(force:true);
   if(identical(_searchClient,client))_searchClient=null;
   if(mounted&&requestId==_searchRevision)setState(()=>_loading=false);
  }
 }
 Future<List<PodcastEpisode>> _readFeed(PodcastShow show) async {
  final uri=Uri.tryParse(show.feedUrl);
  if(!_isSafePodcastHttpUri(uri))throw Exception('Некорректная RSS-ссылка');
  final client=HttpClient()..connectionTimeout=const Duration(seconds:10);
  _feedClients.add(client);
  try{
   final res=await _openPodcastResponse(client,uri!,requestTimeout:const Duration(seconds:15),responseTimeout:const Duration(seconds:20));
   if(res.statusCode<200||res.statusCode>299)throw Exception('RSS недоступен (HTTP ${res.statusCode})');
   final mimeType=res.headers.contentType?.mimeType.toLowerCase();
   if(mimeType!=null&&(
      mimeType=='text/html'||mimeType=='application/xhtml+xml'||
      mimeType=='application/json'||mimeType=='text/json'||
      mimeType.endsWith('+json'))){
    throw Exception('Сервер вернул не RSS/XML, а $mimeType');
   }
   const maxFeedBytes=5*1024*1024;
   if(res.contentLength>maxFeedBytes)throw Exception('RSS-фид превышает допустимый размер 5 МБ');
   // Enforce the limit while streaming too: some servers omit Content-Length.
   final bytes=<int>[];
   await (() async {
    await for(final chunk in res){
     if(bytes.length+chunk.length>maxFeedBytes)throw Exception('RSS-фид превышает допустимый размер 5 МБ');
     bytes.addAll(chunk);
    }
   })().timeout(const Duration(seconds:30));
   // RSS feeds may start with a UTF-8 BOM. Remove only the leading marker
   // before XML parsing so otherwise valid feeds are accepted consistently.
   final body=utf8.decode(bytes).replaceFirst('\uFEFF','');
   final doc=XmlDocument.parse(body);
   final rootName=doc.rootElement.name.local.toLowerCase();
   if(rootName!='rss'&&rootName!='rdf'){
    throw FormatException('Неподдерживаемый корневой элемент RSS: $rootName');
   }
   final channel=doc.findAllElements('channel').firstOrNull;
   final items=channel?.findElements('item').toList()??doc.findAllElements('item').toList();
   if(channel==null&&items.isEmpty){
    throw const FormatException('Документ не содержит RSS-канал или выпусков');
   }
   final out=<PodcastEpisode>[];
   final seenAudioUrls=<String>{};
   for(final item in items){
    final enc=item.findElements('enclosure').firstOrNull;final url=enc?.getAttribute('url')?.trim()??'';
    final mediaUri=Uri.tryParse(url);
    if(!_isSafePodcastHttpUri(mediaUri)||!seenAudioUrls.add(url))continue;
    final title=item.getElement('title')?.innerText.trim()??'Новый выпуск';
    out.add(PodcastEpisode(title:title,audioUrl:url,date:item.getElement('pubDate')?.innerText??'',description:item.getElement('description')?.innerText??'',guid:item.getElement('guid')?.innerText??url,showTitle:show.title,artwork:show.artwork));
   }
   return out;
  }finally{
   _feedClients.remove(client);
   client.close(force:true);
  }
 }
 Future<List<PodcastEpisode>> _loadFeed(PodcastShow show) {
  final existing=_feedRequests[show.feedUrl];
  if(existing!=null)return existing;
  late final Future<List<PodcastEpisode>> request;
  request=_readFeed(show).whenComplete((){
   if(identical(_feedRequests[show.feedUrl],request)){
    _feedRequests.remove(show.feedUrl);
   }
  });
  _feedRequests[show.feedUrl]=request;
  return request;
 }
 int _showSelectionRevision=0;
 Future<void> _openShow(PodcastShow s) async {
  final selectionRevision=++_showSelectionRevision;
  setState(()=>_selected=s);
  if(_feeds.containsKey(s.feedUrl))return;
  try{
   final episodes=await _loadFeed(s);
   if(!mounted||selectionRevision!=_showSelectionRevision)return;
   _feeds[s.feedUrl]=episodes;
  }catch(e){
   if(mounted&&selectionRevision==_showSelectionRevision){
    _msg('Не удалось загрузить RSS: '+e.toString());
   }
  }
  if(mounted&&selectionRevision==_showSelectionRevision)setState((){});
 }
 Future<void> _subscribe(PodcastShow s) async {
  // Ignore repeated taps for the same feed while its preference write is in flight.
  if(!_subscriptionChanges.add(s.feedUrl))return;
  try{
   final wasSubscribed=_subscribed.contains(s.feedUrl);
   final previousIndex=_shows.indexWhere((x)=>x.feedUrl==s.feedUrl);
   if(wasSubscribed){_shows.removeWhere((x)=>x.feedUrl==s.feedUrl);_subscribed.remove(s.feedUrl);}
   else{_shows.insert(0,s);_subscribed.add(s.feedUrl);}
   try{
    await _save();
   }catch(err){
    if(wasSubscribed){
     _subscribed.add(s.feedUrl);
     if(previousIndex>=0&&previousIndex<=_shows.length){_shows.insert(previousIndex,s);}else{_shows.add(s);}
    }else{
     _shows.removeWhere((x)=>x.feedUrl==s.feedUrl);
     _subscribed.remove(s.feedUrl);
    }
    debugPrint('Podcast subscription save: $err');
    if(mounted)setState((){});
    _msg('Не удалось сохранить изменение подписки');
    return;
   }
   if(mounted)setState((){});
   _msg(wasSubscribed?'Подписка отменена':'Подписка оформлена');
   if(_auto)unawaited(_refresh().catchError((Object error,StackTrace stack){debugPrint('Podcast subscription refresh task: $error');}));
  }finally{
   _subscriptionChanges.remove(s.feedUrl);
  }
 }
 Future<void> _refresh() async {
  if(!mounted)return;
  if(_refreshing){_refreshRequested=true;return;}
  if(_shows.isEmpty)return;
  _refreshing=true;
  try{
   for(final s in List<PodcastShow>.from(_shows)){
    // Do not start another RSS request if the page was closed during a
    // previous feed refresh or its automatic download.
    if(!mounted)return;
    if(!_subscribed.contains(s.feedUrl))continue;
    try{
     final episodes=await _loadFeed(s);
     // The screen may be disposed while the RSS request is in flight.
     if(!mounted)return;
     // A subscription may be removed while its network request is in flight.
     if(!_subscribed.contains(s.feedUrl))continue;
     _feeds[s.feedUrl]=episodes;
     if(_auto)await _autoDownload(s);
    }catch(e){debugPrint('RSS refresh: $e');}
   }
  }finally{
   _refreshing=false;
   final refreshAgain=_refreshRequested;
   _refreshRequested=false;
   if(mounted)setState((){});
   // A follow-up refresh is fire-and-forget because connectivity and lifecycle
   // callbacks do not await it. Contain any unexpected failure at this boundary.
   if(refreshAgain&&mounted){
    unawaited(_refresh().catchError((Object error,StackTrace stack){
     debugPrint('Podcast queued RSS refresh: $error');
    }));
   }
  }
 }
 Future<void> _autoDownload(PodcastShow s) async {
  if(!mounted||!_auto||!_subscribed.contains(s.feedUrl))return;
  for(final e in (_feeds[s.feedUrl]??[]).take(3)){
   if(!mounted||!_auto||!_subscribed.contains(s.feedUrl))break;
   // Re-check before every episode: the connection may switch from Wi-Fi
   // to mobile data while a previous download is running.
   if(_wifi){
    try{
     final connectivity=await Connectivity().checkConnectivity();
     if(!mounted||!_auto||!_subscribed.contains(s.feedUrl)||
        !connectivity.contains(ConnectivityResult.wifi))return;
    }catch(error,stack){
     // A connectivity plugin failure must stop Wi-Fi-only downloads, but
     // retain a diagnostic so background auto-download failures are traceable.
     debugPrint('Podcast auto-download connectivity check: $error');
     return;
    }
   }
   final savedPath=_downloads[e.audioUrl];
   if(savedPath!=null){
    bool savedFileExists;
    try{
     savedFileExists=await File(savedPath).exists();
    }catch(error){
     // If storage cannot confirm the file state, keep its index intact and
     // stop this feed's automatic pass rather than risk a duplicate download.
     debugPrint('Podcast auto-download file check: $error');
     return;
    }
    // File-system checks and preference writes yield to the event loop. The
    // user may disable auto-download or unsubscribe while either is pending.
    if(!mounted||!_auto||!_subscribed.contains(s.feedUrl))return;
    // A manual download or restore may have replaced this path while the
    // filesystem check was pending. Never remove the newer mapping.
    if(_downloads[e.audioUrl]!=savedPath)continue;
    if(savedFileExists)continue;
    // A file can disappear after restore (for example, storage cleanup).
    // Remove its stale index before attempting a fresh automatic download.
    _downloads.remove(e.audioUrl);
    try{
     await _save();
    }catch(error){
     // Restore the old entry only if no newer operation has populated it.
     if(!_downloads.containsKey(e.audioUrl))_downloads[e.audioUrl]=savedPath;
     debugPrint('Podcast stale download cleanup: $error');
     continue;
    }
    if(!mounted||!_auto||!_subscribed.contains(s.feedUrl))return;
   }
   // File checks and index cleanup above can yield for a while. Reconfirm
   // Wi-Fi immediately before starting the transfer so a network change
   // during that work cannot briefly start an auto-download over mobile data.
   if(_wifi){
    try{
     final connectivity=await Connectivity().checkConnectivity();
     if(!mounted||!_auto||!_subscribed.contains(s.feedUrl)||
        !connectivity.contains(ConnectivityResult.wifi))return;
    }catch(error){
     debugPrint('Podcast auto-download preflight connectivity check: $error');
     return;
    }
   }
   await _download(e,silent:true,shouldCancel:()=>!mounted||!_auto||!_subscribed.contains(s.feedUrl));
  }
 }
 final Set<String> _downloadingUrls={};
 final Set<HttpClient> _autoDownloadClients={};
 Future<void> _download(PodcastEpisode e,{bool silent=false,bool Function()? shouldCancel}) async {
  bool cancelled()=>shouldCancel?.call()??false;
  if(cancelled())return;
  final old=_downloads[e.audioUrl];
  if(old!=null){
   try{
    final oldFileExists=await File(old).exists();
    if(cancelled())return;
    // Another download/restore may have repaired this URL while the
    // filesystem lookup was pending. Never act on the stale path result.
    final latestPath=_downloads[e.audioUrl];
    if(latestPath!=old){
     if(latestPath!=null)return;
    }else if(oldFileExists){
     if(!silent&&mounted)_msg('Уже скачано');
     return;
    }
   }catch(error){
    debugPrint('Podcast existing download check: $error');
    if(!silent&&mounted)_msg('Не удалось проверить сохранённый выпуск');
    return;
   }
  }
  if(!_downloadingUrls.add(e.audioUrl))return;
  File? partial;File? completedFile;HttpClient? client;bool saved=false;
  try{
   // A previous download can finish after the initial existence check but
   // before this URL is claimed. Re-check the current mapping under the
   // per-URL download lock so we do not create a duplicate offline file.
   final claimedPath=_downloads[e.audioUrl];
   if(claimedPath!=null&&claimedPath!=old){
    try{
     final claimedFileExists=await File(claimedPath).exists();
     if(cancelled())return;
     // The path can be replaced while the filesystem lookup is pending.
     // Do not report or act on a file that this download no longer owns.
     if(_downloads[e.audioUrl]!=claimedPath)return;
     if(claimedFileExists){
      if(!silent&&mounted)_msg('Уже скачано');
      return;
     }
    }catch(error){
     debugPrint('Podcast claimed download check: $error');
     if(!silent&&mounted)_msg('Не удалось проверить сохранённый выпуск');
     return;
    }
   }
   final uri=Uri.tryParse(e.audioUrl);
   if(!_isSafePodcastHttpUri(uri))throw Exception('Некорректная ссылка на аудио');
   final dir=await getApplicationDocumentsDirectory();
   if(cancelled())return;
   final folder=Directory(dir.path+Platform.pathSeparator+'efir_podcasts');await folder.create(recursive:true);
   if(cancelled())return;
   final sourceExt=uri!.path.toLowerCase().split('.').last;final ext=<String>{'mp3','m4a','aac','ogg','opus','flac','wav'}.contains(sourceExt)?'.'+sourceExt:'.audio';
   final stem=DateTime.now().microsecondsSinceEpoch.toString();final file=File(folder.path+Platform.pathSeparator+stem+ext);partial=File(file.path+'.part');
   client=HttpClient()..connectionTimeout=const Duration(seconds:15);
   if(shouldCancel!=null)_autoDownloadClients.add(client);
   final res=await _openPodcastResponse(client!,uri!,requestTimeout:const Duration(seconds:20),responseTimeout:const Duration(seconds:30));
   if(cancelled()){await res.listen((_) {},cancelOnError:true).cancel();return;}
   if(res.statusCode<200||res.statusCode>299)throw Exception('Ошибка загрузки (HTTP ${res.statusCode})');
   final mimeType=res.headers.contentType?.mimeType.toLowerCase();
   const genericAudioTypes=<String>{
    'application/octet-stream','application/ogg','application/mp4',
    'video/mp4','video/ogg',
   };
   if(mimeType!=null&&!mimeType.startsWith('audio/')&&!genericAudioTypes.contains(mimeType)){
    throw Exception('Сервер вернул неподдерживаемый тип содержимого: $mimeType');
   }
   const maxEpisodeBytes=500*1024*1024;
   if(res.contentLength==0)throw Exception('Сервер вернул пустой файл');
   if(res.contentLength>maxEpisodeBytes)throw Exception('Выпуск превышает допустимый размер 500 МБ');
   final sink=partial.openWrite();
   var receivedBytes=0;
   final headerBytes=<int>[];
   try{
    await (() async {
     await for(final chunk in res.timeout(const Duration(minutes:2))){
      if(cancelled())throw StateError('Automatic podcast download cancelled');
      if(receivedBytes+chunk.length>maxEpisodeBytes)throw Exception('Выпуск превышает допустимый размер 500 МБ');
      // Some podcast hosts omit Content-Type. Inspect the beginning of the
      // payload as well, so an HTML/JSON error page is not saved as audio.
      if(headerBytes.length<512){
       final remaining=512-headerBytes.length;
       headerBytes.addAll(chunk.take(remaining));
      }
      sink.add(chunk);
      receivedBytes+=chunk.length;
     }
     if(res.contentLength>0&&receivedBytes!=res.contentLength){
      throw Exception('Загрузка прервана: ожидалось ${res.contentLength} байт, получено $receivedBytes');
     }
     if(_looksLikeNonAudioPodcastPayload(headerBytes)){
      throw Exception('Сервер вернул страницу или данные вместо аудио');
     }
     await sink.flush();
    })().timeout(const Duration(minutes:30));
   }finally{await sink.close();}
   if(cancelled())throw StateError('Automatic podcast download cancelled');
   if(receivedBytes==0||!await partial.exists()||await partial.length()==0)throw Exception('Загруженный файл пуст');
   final storedBytes=await partial.length();
   if(storedBytes!=receivedBytes){
    throw Exception('Ошибка сохранения: записано $storedBytes байт из $receivedBytes полученных');
   }
   if(cancelled())throw StateError('Automatic podcast download cancelled');
   completedFile=await partial.rename(file.path);
   if(cancelled())throw StateError('Automatic podcast download cancelled');
   _downloads[e.audioUrl]=completedFile!.path;
   await _save();
   saved=true;
   if(!silent&&mounted)_msg('Эпизод скачан для офлайн-прослушивания');if(mounted)setState((){});
  }catch(err,stack){
   if(!saved){
    if(completedFile!=null){
     // Remove only this operation's mapping. If another operation has already
     // installed a different path, this completed file is otherwise orphaned.
     if(_downloads[e.audioUrl]==completedFile!.path){
      _downloads.remove(e.audioUrl);
     }
     try{
      final fileStillExists=await completedFile!.exists();
      // File I/O yields to other downloads. Re-check ownership immediately
      // before deletion in case a concurrent save adopted this same path.
      if(fileStillExists&&_downloads[e.audioUrl]!=completedFile!.path){
       await completedFile!.delete();
      }else if(fileStillExists){
       debugPrint('Podcast completed download cleanup skipped: file was adopted by another operation');
      }
     }catch(cleanupError){
      debugPrint('Podcast completed download cleanup: $cleanupError');
     }
    }
    if(partial!=null){
     try{if(await partial.exists())await partial.delete();}catch(cleanupError){
      debugPrint('Podcast partial download cleanup: $cleanupError');
     }
    }
   }
   // Suppress only the explicit cancellation raised by our stream loop.
   // A socket/storage failure can race with page disposal or unsubscribe and
   // must still be retained in diagnostics instead of being mistaken for it.
   final expectedCancellation=err is StateError&&
    err.message=='Automatic podcast download cancelled'&&cancelled();
   if(!expectedCancellation){
    debugPrint('Podcast download: $err\n$stack');
    if(!silent&&mounted)_msg('Не удалось скачать: '+err.toString());
   }
  }finally{
   if(client!=null)_autoDownloadClients.remove(client);
   client?.close(force:true);_downloadingUrls.remove(e.audioUrl);
  }
 }
 Future<void> _play(PodcastEpisode e) async {
  if(!_isSafePodcastHttpUri(Uri.tryParse(e.audioUrl))){
   _msg('Невозможно воспроизвести выпуск: некорректная ссылка');
   return;
  }
  // Mark the user's intent before awaiting the music-to-podcast handoff.
  // Startup restore must never replace a track selected during that handoff.
  efirPlaybackRestoreGuard.markUserInteraction();
  _playbackTouched=true;
  final playIntentRevision=efirPlaybackRestoreGuard.revision;
  bool stillOwnsPlayIntent()=>efirPlaybackRestoreGuard.revision==playIntentRevision;
  try{
   await widget.onBeforePlayback?.call();
   if(!stillOwnsPlayIntent())return;
   final sameEpisode=_isPodcastSource&&_playing?.guid==e.guid&&_playing?.audioUrl==e.audioUrl;
   final prefs=await SharedPreferences.getInstance();
   if(!stillOwnsPlayIntent())return;
   bool autoNext=false;
   try{autoNext=prefs.getBool('efir_podcasts_auto_next_episode')??false;}
   catch(error){
    // Keep playback available when an outdated or malformed preference has
    // the wrong stored type; automatic queue extension remains opt-in.
    debugPrint('Podcast auto-next preference ignored: $error');
   }
   List<PodcastEpisode> queue=[e];
   if(autoNext){
    final feed=_selected==null?null:_feeds[_selected!.feedUrl];
    final candidates=feed!=null&&feed.any((item)=>item.audioUrl==e.audioUrl)?feed:(_playlist.any((item)=>item.audioUrl==e.audioUrl)?_playlist:<PodcastEpisode>[]);
    final safeCandidates=candidates.where((item)=>_isSafePodcastHttpUri(Uri.tryParse(item.audioUrl))).toList();
    if(safeCandidates.isNotEmpty){final start=safeCandidates.indexWhere((item)=>item.audioUrl==e.audioUrl);if(start>=0)queue=safeCandidates.sublist(start);}
   }
   final initialIndex=queue.indexWhere((item)=>item.audioUrl==e.audioUrl);
   final sources=<AudioSource>[];
   for(final episode in queue){
    if(!stillOwnsPlayIntent())return;
    final media=MediaItem(id:episode.guid.isEmpty?episode.audioUrl:episode.guid,title:episode.title,artist:episode.showTitle,album:'Подкасты',artUri:episode.artwork.isEmpty?null:Uri.tryParse(episode.artwork),extras:const {'efir_source':'podcast'});
    final path=_downloads[episode.audioUrl];
    var source=AudioSource.uri(Uri.parse(episode.audioUrl),tag:media);
    if(path!=null){
     try{
      // Check offline files asynchronously so slow storage never blocks the UI.
      final offlineFileExists=await File(path).exists();
      if(!stillOwnsPlayIntent())return;
      // A newer download may replace this mapping while File.exists()
      // is awaiting storage. Never bind playback to the stale path result.
      if(offlineFileExists&&_downloads[episode.audioUrl]==path){
       source=AudioSource.file(path,tag:media);
      }else if(!offlineFileExists&&_downloads[episode.audioUrl]==path){
       // A stale offline index must not keep presenting a missing file as
       // downloaded. Fall back to streaming and repair the saved index.
       _downloads.remove(episode.audioUrl);
       unawaited(_save().catchError((Object error,StackTrace stack){
        debugPrint('Podcast missing offline file index cleanup: $error');
       }));
      }
     }catch(error){
      // A file-system lookup failure should not prevent streaming the episode.
      debugPrint('Podcast offline source check: $error');
     }
    }
    if(!stillOwnsPlayIntent())return;
    sources.add(source);
   }
   // Re-check immediately before taking ownership of the shared player:
   // another screen may have started playback during feed/prefs preparation.
   if(!stillOwnsPlayIntent())return;
   // Podcasts use chronological episode order and must not inherit the
   // music player's shuffle/repeat settings from the shared AudioPlayer.
   // Music restores its own persisted modes when music playback starts again.
   await _player.setShuffleModeEnabled(false);
   if(!stillOwnsPlayIntent())return;
   await _player.setLoopMode(LoopMode.off);
   if(!stillOwnsPlayIntent())return;
   final sameQueue=_activeQueue.length==queue.length&&
    List.generate(queue.length,(index)=>_activeQueue[index].audioUrl==queue[index].audioUrl).every((matches)=>matches);
   if(!sameEpisode||!sameQueue){
    // Rebuild when auto-next or the feed queue changed, even if the selected
    // episode is unchanged. Otherwise the shared player keeps a stale tail.
    // Publish the new in-memory queue only after source replacement succeeds.
    await _player.setAudioSources(sources,initialIndex:initialIndex<0?0:initialIndex,preload:true);
    if(!stillOwnsPlayIntent())return;
    _activeQueue=queue;
   }
   if(!stillOwnsPlayIntent())return;
   await _player.setSpeed(_speed);
   if(!stillOwnsPlayIntent())return;
   _playing=e;
   await _persistPlaybackState();
   if(!stillOwnsPlayIntent())return;
   if(mounted)setState((){});
   unawaited(_player.play().catchError((err){
    // A newer music/podcast selection owns the shared player now. Do not
    // show an obsolete failure over the playback the user just requested.
    if(!stillOwnsPlayIntent())return;
    final message='Воспроизведение остановлено: '+err.toString();
    if(mounted){_msg(message);}else{debugPrint('Podcast playback after screen disposal: $err');}
   }));
   _schedulePlaybackSave();
  }catch(err){
   // Ignore stale setup failures after another playback request supersedes us.
   if(!stillOwnsPlayIntent())return;
   debugPrint('Podcast playback setup: $err');
   if(mounted)_msg('Не удалось воспроизвести: '+err.toString());
  }
 }
 Future<void> _bookmark() async {
  final episode=_playing;
  if(episode==null||!_isPodcastSource||!_bookmarkWrites.add(episode.audioUrl))return;
  try{
  final position=_player.position.inMilliseconds;
  final duplicate=_bookmarks.any((saved){
   final savedEpisode=saved['episode'];
   return savedEpisode is Map&&savedEpisode['audioUrl']==episode.audioUrl&&
    saved['position'] is int&&((saved['position'] as int)-position).abs()<=2000;
  });
  if(duplicate){if(mounted)_msg('Закладка для этого момента уже есть');return;}
  final bookmark=<String,dynamic>{'episode':episode.toJson(),'position':position};
  _bookmarks.add(bookmark);
  try{
   await _save();
  }catch(err){
   _bookmarks.remove(bookmark);
   debugPrint('Podcast bookmark save: $err');
   // A later concurrent save may already have captured this bookmark before
   // the failed write rolled it back. Queue a fresh snapshot without it.
   try{await _save();}catch(rollbackError){
    debugPrint('Podcast bookmark rollback persistence: $rollbackError');
   }
   if(mounted){setState((){});_msg('Не удалось сохранить закладку');}
   return;
  }
  if(mounted){setState((){});_msg('Закладка сохранена');}
  }finally{_bookmarkWrites.remove(episode.audioUrl);}
 }
 Future<void> _speedDialog() async {
  final v=await showModalBottomSheet<double>(context:context,backgroundColor:_surface,builder:(c)=>SafeArea(child:Wrap(children:[const ListTile(title:Text('Скорость воспроизведения')),for(final n in [0.5,0.75,1.0,1.25,1.5,1.75,2.0,2.5,3.0])ListTile(title:Text(n.toString()+'x'),onTap:()=>Navigator.pop(c,n))])));
  if(!mounted||v==null||!v.isFinite||v<=0)return;
  final previousSpeed=_speed;
  final speedRevision=++_speedRevision;
  final applyToPlayer=_isPodcastSource;
  efirPlaybackRestoreGuard.markUserInteraction();
  final speedIntentRevision=efirPlaybackRestoreGuard.revision;
  final speedMediaTag=_player.sequenceState.currentSource?.tag;
  final speedMediaId=speedMediaTag is MediaItem?speedMediaTag.id:null;
  bool stillOwnsPodcastSpeed() {
   final currentTag=_player.sequenceState.currentSource?.tag;
   final currentId=currentTag is MediaItem?currentTag.id:null;
   return applyToPlayer&&speedIntentRevision==efirPlaybackRestoreGuard.revision&&
    _isPodcastSource&&speedMediaId!=null&&currentId==speedMediaId;
  }
  _speed=v;
  try{
   if(stillOwnsPodcastSpeed())await _player.setSpeed(v);
   await _save();
  }catch(err){
   // A slower failed save must not overwrite a speed selected in a newer dialog.
   if(speedRevision==_speedRevision){
    _speed=previousSpeed;
    // Do not roll back a newer track's playback speed after an async save.
    if(stillOwnsPodcastSpeed()){
     try{await _player.setSpeed(previousSpeed);}catch(rollbackError){debugPrint('Podcast speed rollback: $rollbackError');}
    }
    if(mounted){setState((){});_msg('Не удалось сохранить скорость воспроизведения');}
   }
   debugPrint('Podcast speed save: $err');
   return;
  }
  if(mounted)setState((){});
 }
 void _armSleepTimer(){
  _sleepTimer?.cancel();
  final revision=++_sleepTimerRevision;
  final deadline=_sleepDeadlineMs;
  if(deadline==null){_sleepLabel='Выкл.';return;}
  final remaining=deadline-DateTime.now().millisecondsSinceEpoch;
  if(remaining<=0){unawaited(_expireSleepTimer(expectedRevision:revision).catchError((Object error,StackTrace stack){debugPrint('Podcast sleep timer expiry task: $error');}));return;}
  _sleepLabel='${(remaining/60000).ceil()} мин';
  _sleepTimer=Timer(Duration(milliseconds:remaining),()=>unawaited(_expireSleepTimer(expectedRevision:revision).catchError((Object error,StackTrace stack){debugPrint('Podcast sleep timer expiry task: $error');})));
 }
 Future<void> _expireSleepTimer({int? expectedRevision}) async {
  if(expectedRevision!=null&&expectedRevision!=_sleepTimerRevision)return;
  final expiryRevision=++_sleepTimerRevision;
  final expiredDeadline=_sleepDeadlineMs;
  _sleepTimer?.cancel();_sleepTimer=null;_sleepDeadlineMs=null;_sleepLabel='Выкл.';
  // Do not discard an expired deadline if the audio service could not pause.
  // Keep the deadline persisted and retry while the process remains alive.
  try{
   if(_isPodcastSource&&_player.playing)await _player.pause();
   // Commit the final paused position before clearing the persisted deadline.
   // This avoids relying only on a player-state stream event during shutdown.
   if(expiryRevision==_sleepTimerRevision)await _persistPlaybackState();
  }catch(error){
   debugPrint('Podcast sleep timer pause: $error');
   if(expiryRevision!=_sleepTimerRevision)return;
   _sleepDeadlineMs=expiredDeadline;
   _sleepLabel='Повтор';
   final retryRevision=++_sleepTimerRevision;
   _sleepTimer=Timer(const Duration(seconds:5),()=>unawaited(_expireSleepTimer(expectedRevision:retryRevision).catchError((Object error,StackTrace stack){debugPrint('Podcast sleep timer retry task: $error');})));
   if(mounted)setState((){});
   return;
  }
  // A replacement timer may have been saved while pause() was awaiting.
  if(expiryRevision!=_sleepTimerRevision)return;
  try{
   final prefs=await SharedPreferences.getInstance();
   if(expiryRevision!=_sleepTimerRevision)return;
   final removed=await prefs.remove('efir_podcast_sleep_deadline_ms_v1');
   if(!removed)throw StateError('Expired podcast sleep timer was not cleared');
  }catch(error){
   debugPrint('Podcast sleep timer cleanup: $error');
   if(expiryRevision!=_sleepTimerRevision)return;
   // Playback has already stopped. Retry only the persisted-key cleanup;
   // never route this retry through expiry again, as a new episode may start.
   final retryRevision=++_sleepTimerRevision;
   _sleepLabel='Очистка';
   _sleepTimer=Timer(const Duration(seconds:5),()=>unawaited(_retryExpiredSleepTimerCleanup(retryRevision).catchError((Object error,StackTrace stack){debugPrint('Podcast sleep timer cleanup task: $error');})));
  }
  if(mounted)setState((){});
 }
 Future<void> _retryExpiredSleepTimerCleanup(int expectedRevision) async {
  if(expectedRevision!=_sleepTimerRevision)return;
  try{
   final prefs=await SharedPreferences.getInstance();
   if(expectedRevision!=_sleepTimerRevision)return;
   final removed=await prefs.remove('efir_podcast_sleep_deadline_ms_v1');
   if(!removed)throw StateError('Expired podcast sleep timer was not cleared');
   if(expectedRevision!=_sleepTimerRevision)return;
   _sleepTimer=null;
   _sleepLabel='Выкл.';
   if(mounted)setState((){});
  }catch(error){
   debugPrint('Podcast sleep timer cleanup retry: $error');
   if(expectedRevision!=_sleepTimerRevision)return;
   final retryRevision=++_sleepTimerRevision;
   _sleepTimer=Timer(const Duration(seconds:5),()=>unawaited(_retryExpiredSleepTimerCleanup(retryRevision).catchError((Object retryError,StackTrace stack){debugPrint('Podcast sleep timer cleanup retry task: $retryError');})));
  }
 }
 Future<void> _checkSleepDeadline() async {
  try{
   final deadline=_sleepDeadlineMs;
   if(deadline!=null&&DateTime.now().millisecondsSinceEpoch>=deadline){
    await _expireSleepTimer(expectedRevision:_sleepTimerRevision);
   }else if(deadline!=null&&mounted){
    _armSleepTimer();
    setState((){});
   }
  }catch(error){
   // Lifecycle resume invokes this method without awaiting it. Contain any
   // unexpected storage/timer failure rather than leaking an async exception.
   debugPrint('Podcast sleep deadline check: $error');
  }
 }
 Future<void> _sleepDialog() async {
  final n=await showModalBottomSheet<int>(context:context,backgroundColor:_surface,builder:(c)=>SafeArea(child:Wrap(children:[const ListTile(title:Text('Таймер сна')),for(final m in [15,30,45,60,90])ListTile(title:Text('$m минут'),onTap:()=>Navigator.pop(c,m)),ListTile(title:const Text('Отключить'),onTap:()=>Navigator.pop(c,0))])));
  if(!mounted||n==null)return;
  final nextDeadline=n==0?null:DateTime.now().add(Duration(minutes:n)).millisecondsSinceEpoch;
  // Invalidate the previous callback before awaiting storage. Otherwise an
  // almost-expired timer could pause playback while its replacement is saved.
  final requestRevision=++_sleepTimerRevision;
  _sleepTimer?.cancel();
  _sleepTimer=null;
  try{
   final prefs=await SharedPreferences.getInstance();
   // A newer timer selection may have completed while preferences were
   // loading. Do not let this older dialog overwrite it.
   if(requestRevision!=_sleepTimerRevision)return;
   final saved=n==0
    ?await prefs.remove('efir_podcast_sleep_deadline_ms_v1')
    :await prefs.setInt('efir_podcast_sleep_deadline_ms_v1',nextDeadline!);
   if(requestRevision!=_sleepTimerRevision)return;
   if(!saved)throw StateError('Sleep timer preference was not saved');
  }catch(error){
   // A failed older request must not re-arm a timer after a newer selection.
   if(requestRevision!=_sleepTimerRevision)return;
   debugPrint('Podcast sleep timer save: $error');
   // Keep the previous deadline active if the replacement could not be saved.
   _armSleepTimer();
   if(mounted){setState((){});_msg('Не удалось сохранить таймер сна');}
   return;
  }
  _sleepDeadlineMs=nextDeadline;
  _armSleepTimer();
  if(mounted)setState((){});
 }
 Future<void> _removeDownload(PodcastEpisode e) async {
  if(!_downloadRemovalUrls.add(e.audioUrl))return;
  try{
  final path=_downloads[e.audioUrl];if(path==null)return;
  if(_isPodcastSource&&_playing?.audioUrl==e.audioUrl){_msg('Нельзя удалить файл текущего выпуска во время воспроизведения');return;}
  _downloads.remove(e.audioUrl);
  try{
   await _save();
  }catch(err){
   // A concurrent download may have installed a newer path while this
   // removal was waiting for the serialized preference write.
   if(!_downloads.containsKey(e.audioUrl))_downloads[e.audioUrl]=path;
   debugPrint('Podcast download state save: $err');
   if(mounted)setState((){});
   _msg('Не удалось сохранить удаление загрузки');
   return;
  }
  // Playback may have switched to this local file while preferences
  // were being saved. Re-check immediately before deleting the media source.
  if(_isPodcastSource&&_playing?.audioUrl==e.audioUrl){
   if(!_downloads.containsKey(e.audioUrl))_downloads[e.audioUrl]=path;
   try{await _save();}catch(rollbackErr){debugPrint('Podcast active download restore: $rollbackErr');}
   if(mounted)setState((){});
   _msg('Нельзя удалить файл текущего выпуска во время воспроизведения');
   return;
  }
  try{
   final file=File(path);
   if(await file.exists()){
    // The mapping or active playback can change while the filesystem lookup
    // is pending. Re-check both immediately before deleting the audio file.
    if(_downloads[e.audioUrl]!=path){
     if(mounted)setState((){});
     return;
    }
    if(_isPodcastSource&&_playing?.audioUrl==e.audioUrl){
     _downloads[e.audioUrl]=path;
     try{await _save();}catch(restoreError){debugPrint('Podcast active download restore after file check: $restoreError');}
     if(mounted)setState((){});
     _msg('Нельзя удалить файл текущего выпуска во время воспроизведения');
     return;
    }
    await file.delete();
   }
  }catch(err){
   if(!_downloads.containsKey(e.audioUrl))_downloads[e.audioUrl]=path;
   try{await _save();}catch(rollbackErr){debugPrint('Podcast download rollback: $rollbackErr');}
   debugPrint('Podcast download delete: $err');
   if(mounted)setState((){});
   _msg('Не удалось удалить файл; загрузка восстановлена в списке');
   return;
  }
  if(mounted)setState((){});
  _msg('Загрузка удалена');
  }finally{_downloadRemovalUrls.remove(e.audioUrl);}
 }
 Future<void> _addPlaylist(PodcastEpisode e) async {
  if(!_isSafePodcastHttpUri(Uri.tryParse(e.audioUrl))||!_playlistWrites.add(e.audioUrl))return;
  try{
  // RSS GUIDs are only unique within a feed; different shows can reuse them.
  // The audio URL is the stable cross-feed identity used during queue restore.
  if(_playlist.any((x)=>x.audioUrl==e.audioUrl)){
   if(mounted)_msg('Уже есть в плейлисте');
   return;
  }
  _playlist.add(e);
  try{
   await _save();
  }catch(err){
   _playlist.removeWhere((x)=>identical(x,e));
   debugPrint('Podcast playlist save: $err');
   // A concurrent save may have captured the episode before this failed
   // write rolled the in-memory playlist back. Persist the corrected snapshot.
   try{await _save();}catch(rollbackError){
    debugPrint('Podcast playlist rollback persistence: $rollbackError');
   }
   if(mounted){setState((){});_msg('Не удалось сохранить плейлист');}
   return;
  }
  if(mounted){setState((){});_msg('Добавлено в плейлист');}
  }finally{_playlistWrites.remove(e.audioUrl);}
 }
 String _time(Duration d)=>d.inMinutes.toString().padLeft(2,'0')+':'+d.inSeconds.remainder(60).toString().padLeft(2,'0');
 Widget _cover(String url,{double size=54})=>ClipRRect(borderRadius:BorderRadius.circular(9),child:url.isEmpty?Container(width:size,height:size,color:_tile,child:Icon(Icons.podcasts,color:_teal,size:24)):Image.network(url,width:size,height:size,fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(width:size,height:size,color:_tile,child:Icon(Icons.podcasts,color:_teal))));
 Widget _head(String t)=>Padding(padding:const EdgeInsets.fromLTRB(17,17,17,7),child:Text(t,style:const TextStyle(color:_ink,fontSize:14,fontWeight:FontWeight.w700)));
 Widget _showTile(PodcastShow s)=>ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:16,vertical:2),leading:_cover(s.artwork),title:Text(s.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_ink,fontSize:12,fontWeight:FontWeight.w700)),subtitle:Text(s.author+' · '+s.genre,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_muted,fontSize:10)),trailing:Icon(_subscribed.contains(s.feedUrl)?Icons.check_circle:Icons.chevron_right,color:_teal),onTap:()=>_openShow(s));
 Widget _episodeTile(PodcastEpisode e){
  final local=_downloads[e.audioUrl];final done=local!=null;
  return Container(margin:const EdgeInsets.symmetric(horizontal:14,vertical:4),decoration:BoxDecoration(color:_surface,borderRadius:BorderRadius.circular(12)),child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:9,vertical:2),leading:_cover(e.artwork,size:43),title:Text(e.title,maxLines:2,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text(e.showTitle+(done?' · Офлайн':'') ,maxLines:1,style:const TextStyle(color:_muted,fontSize:9)),trailing:PopupMenuButton<String>(onSelected:(v){if(v=='play')_play(e);if(v=='download')_download(e);if(v=='remove')_removeDownload(e);if(v=='queue')_addPlaylist(e);if(v=='bookmark'){_play(e).then((_)=>_bookmark());}},itemBuilder:(_)=>[const PopupMenuItem(value:'play',child:Text('Воспроизвести')),PopupMenuItem(value:'download',child:Text(done?'Скачать заново':'Скачать')),if(done)const PopupMenuItem(value:'remove',child:Text('Удалить загрузку')),const PopupMenuItem(value:'queue',child:Text('В плейлист')),const PopupMenuItem(value:'bookmark',child:Text('Закладка'))],child:IconButton(onPressed:()=>_play(e),icon:const Icon(Icons.play_circle_fill,color:_teal,size:25)))));
 }
 Future<void> _seekPodcast(Duration position) async {
  if(!_isPodcastSource)return;
  try{
   final duration=_player.duration;
   var target=position<Duration.zero?Duration.zero:position;
   if(duration!=null&&duration>Duration.zero&&target>duration)target=duration;
   if(!_isPodcastSource)return;
   await _player.seek(target);
  }catch(error){
   debugPrint('Podcast seek: $error');
   if(mounted)_msg('Не удалось изменить позицию выпуска');
  }
 }
 Future<void> _setPodcastVolume(double value) async {
  if(!value.isFinite)return;
  value=value.clamp(0.0,1.0).toDouble();
  final revision=++_volumeRevision;
  final previous=_player.volume;
  try{
   await _player.setVolume(value);
   // Serialize preference writes. A slower earlier slider event must never
   // finish after, and overwrite, a newer volume choice.
   final save=_volumeSaveQueue.then((_) async {
    if(revision!=_volumeRevision)return;
    final prefs=await SharedPreferences.getInstance();
    if(revision!=_volumeRevision)return;
    final saved=await prefs.setDouble('efir_player_volume_v1',value);
    if(!saved)throw StateError('Player volume preference was not saved');
   });
   _volumeSaveQueue=save.catchError((Object error){
    debugPrint('Podcast volume queue: $error');
   });
   await save;
  }catch(error){
   debugPrint('Podcast volume update: $error');
   // Do not roll back a newer slider movement if this write completed late.
   if(revision!=_volumeRevision)return;
   try{await _player.setVolume(previous);}catch(rollbackError){
    debugPrint('Podcast volume rollback: $rollbackError');
   }
   if(mounted){setState((){});_msg('Не удалось сохранить громкость');}
  }
 }
 Widget _playerBar(){
  if(_playing==null||!_isPodcastSource)return const SizedBox.shrink();
  return Container(margin:const EdgeInsets.fromLTRB(10,4,10,7),padding:const EdgeInsets.all(7),decoration:BoxDecoration(color:_surface,borderRadius:BorderRadius.circular(12)),child:Column(children:[
   Row(children:[_cover(_playing!.artwork,size:35),const SizedBox(width:8),Expanded(child:Text(_playing!.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_ink,fontSize:10,fontWeight:FontWeight.w700))),IconButton(onPressed:(){efirPlaybackRestoreGuard.markUserInteraction();unawaited(_seekPodcast(_player.position-Duration(seconds:15)));},icon:const Icon(Icons.replay_10,color:_muted,size:18)),IconButton(onPressed:(){efirPlaybackRestoreGuard.markUserInteraction();if(_player.playing){_player.pause();}else{_player.play();}},icon:Icon(_player.playing?Icons.pause:Icons.play_arrow,color:_teal)),IconButton(onPressed:(){efirPlaybackRestoreGuard.markUserInteraction();unawaited(_seekPodcast(_player.position+Duration(seconds:30)));},icon:const Icon(Icons.forward_30,color:_muted,size:18))]),
   StreamBuilder<Duration>(stream:_player.positionStream,builder:(c,s){final pos=s.data??Duration.zero;final dur=_player.duration??Duration.zero;final max=dur.inMilliseconds.toDouble().clamp(1,double.infinity).toDouble();return Row(children:[Text(_time(pos),style:const TextStyle(color:_muted,fontSize:8)),Expanded(child:Slider(value:pos.inMilliseconds.toDouble().clamp(0,max).toDouble(),max:max,onChanged:(v){efirPlaybackRestoreGuard.markUserInteraction();unawaited(_seekPodcast(Duration(milliseconds:v.round())));},activeColor:_teal,inactiveColor:_tile)),Text(_time(dur),style:const TextStyle(color:_muted,fontSize:8))]);}),
   Row(children:[const Icon(Icons.volume_down_rounded,color:_muted,size:14),Expanded(child:StreamBuilder<double>(stream:_player.volumeStream,builder:(c,s)=>Slider(value:(s.data??1.0).clamp(0.0,1.0).toDouble(),onChanged:_setPodcastVolume,activeColor:_teal,inactiveColor:_tile))),const Icon(Icons.volume_up_rounded,color:_muted,size:14)]),
   Row(mainAxisAlignment:MainAxisAlignment.end,children:[TextButton(onPressed:_speedDialog,child:Text(_speed.toString()+'x')),TextButton(onPressed:_bookmark,child:const Text('Закладка')),TextButton(onPressed:_sleepDialog,child:Text('Сон: '+_sleepLabel))])
  ]));
 }
 Widget _searchPage()=>Column(children:[
  Padding(padding:const EdgeInsets.fromLTRB(15,8,15,7),child:TextField(controller:_search,onSubmitted:_searchShows,style:const TextStyle(color:_ink,fontSize:12),decoration:InputDecoration(hintText:'Название, тема или жанр',hintStyle:const TextStyle(color:_muted,fontSize:11),prefixIcon:const Icon(Icons.search,color:_muted),suffixIcon:IconButton(onPressed:()=>_searchShows(),icon:const Icon(Icons.arrow_forward,color:_teal)),filled:true,fillColor:_tile,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none)))),
  SingleChildScrollView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:['Бизнес','Наука','Технологии','История','Психология','Здоровье','Комедия','Новости','Образование'].map((g)=>Padding(padding:const EdgeInsets.only(right:5),child:ActionChip(label:Text(g,style:const TextStyle(fontSize:10)),backgroundColor:_surface,side:BorderSide.none,onPressed:()=>_searchShows(g)))).toList())),
  Expanded(child:_loading?const Center(child:CircularProgressIndicator(color:_teal)):ListView(children:[if(_results.isNotEmpty)_head('Результаты поиска'),..._results.map(_showTile),if(_results.isEmpty)...[_head('Ваши подписки'),..._shows.map(_showTile),const Padding(padding:EdgeInsets.all(18),child:Text('Ищите подкасты по названию, автору или теме. Каталог подключён к Apple Podcasts Search.',style:TextStyle(color:_muted,fontSize:10)))]]))
 ]);
 Widget _subsPage()=>RefreshIndicator(color:_teal,onRefresh:_refresh,child:ListView(children:[Padding(padding:const EdgeInsets.fromLTRB(16,8,10,4),child:Row(children:[const Expanded(child:Text('Мои подписки',style:TextStyle(color:_ink,fontSize:15,fontWeight:FontWeight.w700))),IconButton(onPressed:_refresh,icon:const Icon(Icons.refresh,color:_teal))])),if(_shows.isEmpty)const Padding(padding:EdgeInsets.all(20),child:Text('Найдите шоу в поиске и подпишитесь — новые выпуски появятся здесь.',style:TextStyle(color:_muted,fontSize:11))),..._shows.map(_showTile),_head('Последние выпуски'),..._shows.expand((s)=>(_feeds[s.feedUrl]??[]).take(4)).map(_episodeTile)]));
 Widget _downloadsPage()=>ListView(children:[_head('Скачанные выпуски'),..._downloads.entries.map((entry){PodcastEpisode? ep;for(final list in _feeds.values){for(final e in list){if(e.audioUrl==entry.key)ep=e;}}ep??=PodcastEpisode(title:Uri.parse(entry.key).pathSegments.last,audioUrl:entry.key,date:'',description:'',guid:entry.key,showTitle:'Подкаст',artwork:'');return _episodeTile(ep!);}),if(_downloads.isEmpty)const Padding(padding:EdgeInsets.all(18),child:Text('Скачанных эпизодов пока нет.',style:TextStyle(color:_muted,fontSize:11)))]);
 Widget _savedPage()=>ListView(children:[_head('Плейлист'),..._playlist.map(_episodeTile),if(_playlist.isEmpty)const Padding(padding:EdgeInsets.all(16),child:Text('Добавляйте выпуски в плейлист через меню эпизода.',style:TextStyle(color:_muted,fontSize:10))),_head('Закладки'),..._bookmarks.map((b){final ep=PodcastEpisode.fromJson(Map<String,dynamic>.from(b['episode']));return ListTile(leading:_cover(ep.artwork,size:40),title:Text(ep.title,style:const TextStyle(color:_ink,fontSize:10)),subtitle:Text('Момент '+_time(Duration(milliseconds:b['position']??0)),style:const TextStyle(color:_muted,fontSize:9)),onTap:()=>_play(ep));})]);
 Widget _settingsPage()=>ListView(padding:const EdgeInsets.all(15),children:[
  const Text('Автозагрузка',style:TextStyle(color:_ink,fontWeight:FontWeight.w700,fontSize:14)),
  SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Скачивать новые выпуски автоматически',style:TextStyle(color:_ink,fontSize:11)),subtitle:const Text('Проверка при открытии раздела и обновлении подписок',style:TextStyle(color:_muted,fontSize:9)),value:_auto,activeColor:_teal,onChanged:(v)async{
   final previous=_auto;setState(()=>_auto=v);
   if(!v){
    // Stop in-flight automatic transfers immediately when the user disables them.
    for(final client in _autoDownloadClients.toList()){client.close(force:true);}
   }
   try{await _save();}catch(error){_auto=previous;debugPrint('Podcast auto-download preference: $error');if(mounted){setState((){});_msg('Не удалось сохранить настройку автозагрузки');}return;}
   if(v)unawaited(_refresh().catchError((Object error,StackTrace stack){debugPrint('Podcast auto-download refresh task: $error');}));
  }),
  SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Только по Wi-Fi',style:TextStyle(color:_ink,fontSize:11)),value:_wifi,activeColor:_teal,onChanged:(v)async{
   final previous=_wifi;setState(()=>_wifi=v);
   try{await _save();}catch(error){_wifi=previous;debugPrint('Podcast Wi-Fi preference: $error');if(mounted){setState((){});_msg('Не удалось сохранить настройку Wi-Fi');}return;}
   // Enabling Wi-Fi-only must also stop transfers already running on mobile
   // data; the connectivity listener alone only reacts to network changes.
   if(v){
    bool wifiAvailable=false;
    try{wifiAvailable=(await Connectivity().checkConnectivity()).contains(ConnectivityResult.wifi);}
    catch(error){debugPrint('Podcast Wi-Fi policy check: $error');}
    if(!wifiAvailable){
     for(final client in _autoDownloadClients.toList()){client.close(force:true);}
    }
   }
  }),
  const Divider(),const Text('Воспроизведение',style:TextStyle(color:_ink,fontWeight:FontWeight.w700,fontSize:14)),
  ListTile(contentPadding:EdgeInsets.zero,title:const Text('Скорость воспроизведения',style:TextStyle(color:_ink,fontSize:11)),subtitle:Text(_speed.toString()+'x',style:const TextStyle(color:_muted,fontSize:9)),onTap:_speedDialog),
  ListTile(contentPadding:EdgeInsets.zero,title:const Text('Таймер сна',style:TextStyle(color:_ink,fontSize:11)),subtitle:Text(_sleepLabel,style:const TextStyle(color:_muted,fontSize:9)),onTap:_sleepDialog),
  SwitchListTile(contentPadding:EdgeInsets.zero,title:const Text('Пропуск тишины',style:TextStyle(color:_ink,fontSize:11)),subtitle:const Text('Для автоматического удаления пауз нужен отдельный DSP-аудиомодуль; настройка пока сохраняется.',style:TextStyle(color:_muted,fontSize:9)),value:_skipSilence,activeColor:_teal,onChanged:(v)async{
   final previous=_skipSilence;setState(()=>_skipSilence=v);
   try{await _save();}catch(error){_skipSilence=previous;debugPrint('Podcast silence preference: $error');if(mounted){setState((){});_msg('Не удалось сохранить предпочтение');}return;}
   _msg('Предпочтение сохранено; DSP-модуль ещё не подключён.');
  }),
  const Divider(),const Text('Синхронизация, транскрипции и трансляция',style:TextStyle(color:_ink,fontWeight:FontWeight.w700,fontSize:13)),
  const Text('Для синхронизации нужен аккаунт и сервер. Поиск по расшифровкам требует сервиса транскрипции, а Chromecast, AirPlay и Sonos — отдельных интеграций. Эти функции пока не заявлены как работающие.',style:TextStyle(color:_muted,fontSize:10,height:1.45))
 ]);
 Widget _showDetail(){
  final s=_selected!;final eps=_feeds[s.feedUrl]??[];
  return Column(children:[Padding(padding:const EdgeInsets.fromLTRB(8,4,12,4),child:Row(children:[IconButton(onPressed:()=>setState(()=>_selected=null),icon:const Icon(Icons.arrow_back,color:_ink)),Expanded(child:Text(s.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:_ink,fontSize:14,fontWeight:FontWeight.w700))),TextButton(onPressed:()=>_subscribe(s),child:Text(_subscribed.contains(s.feedUrl)?'Отписаться':'Подписаться',style:const TextStyle(color:_teal,fontSize:10)))])),Padding(padding:const EdgeInsets.all(12),child:Row(children:[_cover(s.artwork,size:82),const SizedBox(width:12),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(s.author,style:const TextStyle(color:_muted,fontSize:10)),Text(s.genre,style:const TextStyle(color:_muted,fontSize:10)),Text(eps.length.toString()+' выпусков',style:const TextStyle(color:_ink,fontSize:10))]))])),Expanded(child:ListView(children:eps.map(_episodeTile).toList()))]);
 }
 @override Widget build(BuildContext context){
  final labels=['Поиск','Подписки','Загрузки','Моё','Настройки'];
  return Scaffold(backgroundColor:_bg,body:SafeArea(child:Column(children:[
   if(_selected!=null)Expanded(child:_showDetail()) else ...[
    Padding(padding:const EdgeInsets.fromLTRB(16,12,16,7),child:Row(children:[const Expanded(child:Text('Подкасты',style:TextStyle(color:_ink,fontSize:20,fontWeight:FontWeight.w700))),IconButton(onPressed:()=>setState(()=>_tab=4),icon:const Icon(Icons.tune,color:_muted))])),
    SizedBox(height:35,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:10),children:List.generate(labels.length,(i)=>Padding(padding:const EdgeInsets.symmetric(horizontal:3),child:ChoiceChip(label:Text(labels[i],style:const TextStyle(fontSize:10)),selected:_tab==i,onSelected:(_)=>setState(()=>_tab=i),selectedColor:const Color(0xFFC9D8DA),backgroundColor:_surface,side:BorderSide.none))))),
    Expanded(child:IndexedStack(index:_tab,children:[_searchPage(),_subsPage(),_downloadsPage(),_savedPage(),_settingsPage()]))
   ],
   _playerBar()
  ])));
 }
}
