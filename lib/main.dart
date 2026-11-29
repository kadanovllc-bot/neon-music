import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/material.dart' as material;
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shorebird_updater/shorebird_updater.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'podcasts.dart';
import 'music_catalog.dart';

final GlobalKey<NavigatorState> efirNavigatorKey = GlobalKey<NavigatorState>();
const MethodChannel efirPlatformChannel=MethodChannel('ru.efir/app');

Color bg=Color(0xFFD8DADB), surface=Color(0xFFF0F2F3), tile=Color(0xFFE8ECEE);
Color ink=Color(0xFF203643), muted=Color(0xFF788991), teal=Color(0xFF5B858B), line=Color(0xFFD0D6D9);
final ValueNotifier<int> themeRevision=ValueNotifier<int>(0);
String? wallpaperPath;
double wallpaperDim=0.28;
double interfaceTextScale=1.0;
double cardCornerRadius=12.0;
Timer? efirSleepTimer;
String catalogHeroTitle='Лучшая музыка\\nдля тебя';
bool showCatalogGenres=true, showCatalogPlaylists=true, showCatalogLocalMusic=true;
const String efirRemoteConfigUrl='https://raw.githubusercontent.com/kadanovllc-bot/neon-music/main/config/efir_remote_config.json';
String efirSleepLabel='Выключен';
int efirStartTab=0;
int selectedTheme=0, selectedAccent=0;
const themeNames=['Soft Graphite','Midnight','Warm Sand','Forest','Silver Mist','Dark Slate'];
const themePalettes=[
 [Color(0xFFD8DADB),Color(0xFFF0F2F3),Color(0xFFE8ECEE),Color(0xFF203643),Color(0xFF788991),Color(0xFFD0D6D9)],
 [Color(0xFF171D22),Color(0xFF242D34),Color(0xFF303B43),Color(0xFFE8EFF2),Color(0xFFA8B5BC),Color(0xFF3B4850)],
 [Color(0xFFE8E0D5),Color(0xFFF7F2EA),Color(0xFFEDE4D8),Color(0xFF40372F),Color(0xFF897C70),Color(0xFFD9CFC2)],
 [Color(0xFFDCE5DF),Color(0xFFF0F5F1),Color(0xFFE3ECE5),Color(0xFF263B30),Color(0xFF71877A),Color(0xFFCCD9D0)],
 [Color(0xFFE0E6E8),Color(0xFFF4F7F8),Color(0xFFE8EEF0),Color(0xFF24343A),Color(0xFF7C9299),Color(0xFFD4DEE1)],
 [Color(0xFF22282C),Color(0xFF2D353A),Color(0xFF384248),Color(0xFFEAF0F2),Color(0xFFAAB6BB),Color(0xFF424D52)]
];
const accentColors=[Color(0xFF5B858B),Color(0xFF4F86C6),Color(0xFFB36B83),Color(0xFFB27B43),Color(0xFF648D62),Color(0xFF8A72B0)];
void applyPalette(int theme,int accent){
 selectedTheme=theme.clamp(0,themePalettes.length-1).toInt();
 selectedAccent=accent.clamp(0,accentColors.length-1).toInt();
 final p=themePalettes[selectedTheme];
 bg=p[0];surface=p[1];tile=p[2];ink=p[3];muted=p[4];line=p[5];teal=accentColors[selectedAccent];
 themeRevision.value++;
}
Future<void> savePalette() async {
 final prefs=await SharedPreferences.getInstance();
 await prefs.setInt('efir_theme',selectedTheme);
 await prefs.setInt('efir_accent',selectedAccent);
}
Future<void> saveAppearance() async {
 final prefs=await SharedPreferences.getInstance();
 await prefs.setString('efir_wallpaper',wallpaperPath??'');
 await prefs.setDouble('efir_wallpaper_dim',wallpaperDim);
 await prefs.setDouble('efir_text_scale',interfaceTextScale);
 await prefs.setDouble('efir_card_radius',cardCornerRadius);
}

Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();
 // Initialize the media service before creating AudioPlayer. This order is
 // required by just_audio_background for its foreground service integration.
 try {
  await JustAudioBackground.init(
   androidNotificationChannelId:'ru.efir.music.playback',
   androidNotificationChannelName:'Эфир',
   androidNotificationChannelDescription:'Музыка и подкасты',
   androidNotificationOngoing:true,
   androidStopForegroundOnPause:true,
  );
 } catch(e) {
  debugPrint('Audio service initialization failed: $e');
 }
 efirEqualizer=AndroidEqualizer();
 efirAudioPlayer=AudioPlayer(handleInterruptions:true,audioPipeline:AudioPipeline(androidAudioEffects:[efirEqualizer]));
 try { final prefs=await SharedPreferences.getInstance(); applyPalette(prefs.getInt('efir_theme')??0,prefs.getInt('efir_accent')??0); efirStartTab=(prefs.getInt('efir_start_tab')??0).clamp(0,4).toInt(); final wp=prefs.getString('efir_wallpaper')??''; wallpaperPath=wp.isEmpty?null:wp; wallpaperDim=prefs.getDouble('efir_wallpaper_dim')??0.28; interfaceTextScale=prefs.getDouble('efir_text_scale')??1.0; cardCornerRadius=prefs.getDouble('efir_card_radius')??12.0; } catch (_) {}
 await ShorebirdUpdater.initialize(
  navigatorKey: efirNavigatorKey,
  config: const UpdaterConfig(
   autoCheckOnLaunch: false,
   forceUpdate: false,
   updateMessage: 'Доступно обновление Эфира.',
   downloadingMessage: 'Загружаем обновление. Музыка продолжит играть.',
   restartMessage: 'Обновление загружено. Перезапустите Эфир, чтобы применить его.',
   updateButtonText: 'Загрузить',
   laterButtonText: 'Позже',
   restartButtonText: 'Перезапустить',
  ),
 );
 runApp(EfirApp());
 unawaited(loadEfirRemoteConfig());
}
Future<void> loadEfirRemoteConfig() async {
 final prefs=await SharedPreferences.getInstance();
 try {
  final client=HttpClient()..connectionTimeout=const Duration(seconds:4);
  final request=await client.getUrl(Uri.parse(efirRemoteConfigUrl));
  final response=await request.close().timeout(const Duration(seconds:5));
  if(response.statusCode==200){
   final body=await response.transform(utf8.decoder).join();
   final data=jsonDecode(body) as Map<String,dynamic>;
   if(!prefs.containsKey('editor_hero_title') && data['heroTitle'] is String) catalogHeroTitle=data['heroTitle'];
   if(!prefs.containsKey('editor_genres') && data['showGenres'] is bool) showCatalogGenres=data['showGenres'];
   if(!prefs.containsKey('editor_playlists') && data['showPlaylists'] is bool) showCatalogPlaylists=data['showPlaylists'];
   if(!prefs.containsKey('editor_local_music') && data['showLocalMusic'] is bool) showCatalogLocalMusic=data['showLocalMusic'];
  }
  client.close(force:true);
 } catch(e){debugPrint('Эфир remote config: $e');}
 catalogHeroTitle=prefs.getString('editor_hero_title')??catalogHeroTitle;
 showCatalogGenres=prefs.getBool('editor_genres')??showCatalogGenres;
 showCatalogPlaylists=prefs.getBool('editor_playlists')??showCatalogPlaylists;
 showCatalogLocalMusic=prefs.getBool('editor_local_music')??showCatalogLocalMusic;
 themeRevision.value++;
}
Future<void> saveEditorConfig() async {
 final p=await SharedPreferences.getInstance();
 await p.setString('editor_hero_title',catalogHeroTitle);
 await p.setBool('editor_genres',showCatalogGenres);
 await p.setBool('editor_playlists',showCatalogPlaylists);
 await p.setBool('editor_local_music',showCatalogLocalMusic);
}
class Track { final String title,path; Track(this.title,this.path); }

late final AndroidEqualizer efirEqualizer;
late final AudioPlayer efirAudioPlayer;
class EfirApp extends StatelessWidget {
 EfirApp({super.key});
 @override Widget build(BuildContext c)=>AnimatedBuilder(animation:themeRevision,builder:(context,_)=>
  MaterialApp(navigatorKey:efirNavigatorKey,title:'Эфир',debugShowCheckedModeBanner:false,
   theme:ThemeData(useMaterial3:true,scaffoldBackgroundColor:Colors.transparent,colorScheme:ColorScheme.fromSeed(seedColor:teal,brightness:selectedTheme==1?Brightness.dark:Brightness.light),visualDensity:VisualDensity(horizontal:.4,vertical:.4),fontFamily:'Roboto'),
   builder:(context,child){final media=MediaQuery.of(context);return Stack(fit:StackFit.expand,children:[ColoredBox(color:bg),if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())Image.file(File(wallpaperPath!),fit:BoxFit.cover),if(wallpaperPath!=null)ColoredBox(color:bg.withOpacity(wallpaperDim)),MediaQuery(data:media.copyWith(textScaler:TextScaler.linear(interfaceTextScale)),child:child??Container())]);},
   home:SplashGate()));
 }
class SplashGate extends StatefulWidget {
  SplashGate({super.key});
  @override
  State<SplashGate> createState() => _SplashGateState();
}
class _SplashGateState extends State<SplashGate> {
  int phase = 0;
  @override
  void initState() {
    super.initState();
    _showBranding();
  }
  Future<void> _showBranding() async {
    await Future.delayed(Duration(milliseconds: 900));
    if (!mounted) return;
    setState(() => phase = 1);
    await Future.delayed(Duration(milliseconds: 750));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => EfirHome()));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: Stack(
      fit: StackFit.expand,
      children: [
        material.Positioned(left: -125, top: -135, child: Container(
          width: 360, height: 360,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Color(0x66FFFFFF), width: 28)),
        )),
        material.Positioned(right: -150, bottom: -180, child: Container(
          width: 410, height: 410,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Color(0x55FFFFFF), width: 34)),
        )),
        SafeArea(child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            material.Spacer(),
            Glyph('eq', color: teal, size: 43),
            material.SizedBox(height: 17),
            material.Text('Э Ф И Р', style: TextStyle(color: ink, fontSize: 27, letterSpacing: 7, fontWeight: FontWeight.w400)),
            material.SizedBox(height: 10),
            material.Text(
              phase == 0 ? 'Музыка. Подкасты. Shorts.' : 'СЛУШАЙ. ДУМАЙ. ЖИВИ.',
              style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.1),
            ),
            material.Spacer(),
            Container(width: 56, height: 2, decoration: BoxDecoration(color: teal.withOpacity(.55), borderRadius: BorderRadius.circular(2))),
            material.SizedBox(height: 38),
          ],
        )),
      ],
    ),
  );
}

class EfirHome extends StatefulWidget { EfirHome({super.key}); @override State<EfirHome> createState()=>_EfirHomeState(); }
class _EfirHomeState extends State<EfirHome>{
 final audio=efirAudioPlayer; final tracks=<Track>[]; final favorites=<String>{};
 final musicCatalog=MusicCatalogRepository();
 final playlists=<String,List<String>>{}; final recentHistory=<String>[];
 int tab=efirStartTab,current=0; bool shuffle=false,miniPlayerVisible=true; LoopMode loop=LoopMode.off;
 Timer? _persistTimer;
 StreamSubscription<int?>? _indexSubscription;
 StreamSubscription<Duration>? _positionSubscription;
 Track? get active=>tracks.isEmpty?null:tracks[current.clamp(0,tracks.length-1).toInt()];
 bool get _isPodcastActive {
  final tag=audio.sequenceState?.currentSource?.tag;
  return tag is MediaItem && tag.album=='Подкасты';
 }
 @override void initState(){
  super.initState();
  _indexSubscription=audio.currentIndexStream.listen((i){if(i!=null&&!_isPodcastActive){current=i;_schedulePlaybackSave();if(mounted)setState((){});}});
  _positionSubscription=audio.positionStream.listen((_) {if(!_isPodcastActive)_schedulePlaybackSave();});
  unawaited(_restoreLibrary());
 }
 @override void dispose(){
  _persistTimer?.cancel();
  unawaited(_persistPlaybackState());
  _indexSubscription?.cancel();_positionSubscription?.cancel();
  // Keep the process-wide player alive for background playback.
  super.dispose();
 }
 Future<void> _restoreLibrary() async {
  try {
   final p=await SharedPreferences.getInstance();
   final paths=(p.getStringList('efir_track_paths')??[]).where((path)=>File(path).existsSync()).toList();
   tracks.addAll(paths.map((path)=>Track(path.split(Platform.pathSeparator).last,path)));
   favorites.addAll(p.getStringList('efir_favorites')??[]);
   final savedPlaylists=p.getString('efir_playlists_v1');
   if(savedPlaylists!=null){final decoded=jsonDecode(savedPlaylists) as Map<String,dynamic>;playlists.addAll(decoded.map((k,v)=>MapEntry(k,List<String>.from(v as List))));}
   recentHistory.addAll(p.getStringList('efir_recent_history')??[]);
   shuffle=p.getBool('efir_shuffle')??false;
   final savedLoop=p.getInt('efir_loop_mode');
   loop=savedLoop!=null?LoopMode.values[savedLoop.clamp(0,LoopMode.values.length-1).toInt()]:((p.getBool('efir_loop_one')??false)?LoopMode.one:LoopMode.off);
   if(tracks.isNotEmpty){
    current=(p.getInt('efir_current_index')??0).clamp(0,tracks.length-1).toInt();
    final sources=tracks.map((t)=>AudioSource.uri(Uri.file(t.path),tag:MediaItem(id:t.path,title:t.title,artist:'Локальный файл',album:'Эфир'))).toList();
    await audio.setAudioSources(sources,initialIndex:current,initialPosition:Duration(milliseconds:p.getInt('efir_position_ms')??0));
    await audio.setShuffleModeEnabled(shuffle);await audio.setLoopMode(loop); await audio.setSpeed(p.getDouble('efir_playback_speed')??1.0);
    if(p.getBool('efir_was_playing')??false){unawaited(audio.play().catchError((e){debugPrint('Resume playback: $e');}));}
   }
  } catch(e){debugPrint('Library restore: $e');}
  if(mounted)setState((){});
 }
 Future<void> _persistLibrary() async {
  try {final p=await SharedPreferences.getInstance();await p.setStringList('efir_track_paths',tracks.map((t)=>t.path).toList());await p.setStringList('efir_favorites',favorites.toList());await p.setString('efir_playlists_v1',jsonEncode(playlists));await p.setStringList('efir_recent_history',recentHistory);await p.setBool('efir_shuffle',shuffle);await p.setInt('efir_loop_mode',loop.index);await p.setBool('efir_loop_one',loop==LoopMode.one);} catch(e){debugPrint('Library save: $e');}
 }
 void _schedulePlaybackSave(){
  _persistTimer?.cancel();
  _persistTimer=Timer(const Duration(seconds:2),()=>unawaited(_persistPlaybackState()));
 }
 Future<void> _persistPlaybackState() async {
  if(_isPodcastActive)return;
  final index=current;final position=audio.position.inMilliseconds;
  try {final p=await SharedPreferences.getInstance();await p.setInt('efir_current_index',index);await p.setInt('efir_position_ms',position);await p.setBool('efir_was_playing',audio.playing);await p.setBool('efir_shuffle',shuffle);await p.setInt('efir_loop_mode',loop.index);await p.setBool('efir_loop_one',loop==LoopMode.one);await p.setStringList('efir_track_paths',tracks.map((t)=>t.path).toList());await p.setStringList('efir_favorites',favorites.toList());} catch(e){debugPrint('Playback state save: $e');}
 }
 void open(Widget w)=>Navigator.push(context,MaterialPageRoute(builder:(_)=>w));
 void switchTab(int value){Navigator.of(context).pop();setState(()=>tab=value);}
 Future<void> add() async {
  try {
   final result=await FilePicker.platform.pickFiles(type:FileType.audio,allowMultiple:true,withReadStream:true,withData:false);
   if(result==null)return;
   final directory=await getApplicationDocumentsDirectory();
   final musicDirectory=Directory('${directory.path}${Platform.pathSeparator}efir_music');
   await musicDirectory.create(recursive:true);
   final known=tracks.map((e)=>e.path).toSet();
   final added=<Track>[];
   for(var i=0;i<result.files.length;i++){
    final picked=result.files[i];
    final safeName=picked.name.replaceAll(RegExp(r'[^A-Za-z0-9А-Яа-яЁё._ -]'),'_');
    final destination='${musicDirectory.path}${Platform.pathSeparator}${DateTime.now().microsecondsSinceEpoch}_${i}_$safeName';
    final target=File(destination);
    try {
     final stream=picked.readStream;
     if(picked.bytes!=null && picked.bytes!.isNotEmpty){
      await target.writeAsBytes(picked.bytes!,flush:true);
     } else if(stream!=null){
      final output=target.openWrite();
      try { await for(final chunk in stream){output.add(chunk);} await output.flush(); }
      finally { await output.close(); }
     } else if(picked.path!=null) {
      await File(picked.path!).copy(destination);
     } else {
      throw StateError('Android не передал данные выбранного файла');
     }
     if(!await target.exists()||await target.length()==0)throw StateError('Выбранный файл пуст или недоступен');
     if(!known.contains(destination))added.add(Track(picked.name,destination));
    } catch(e) {
     if(await target.exists())await target.delete();
     debugPrint('Import audio ${picked.name}: $e');
    }
   }
   if(added.isEmpty){
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Не удалось импортировать аудио. Попробуйте выбрать один файл и проверьте, что это MP3, M4A, AAC, WAV или FLAC.')));
    return;
   }
   setState(()=>tracks.addAll(added));
   await _persistLibrary();
   if(tracks.length==added.length)await play(0);
  } catch(e) {
   debugPrint('File picker error: $e');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Не удалось открыть аудиофайл. Попробуйте выбрать его ещё раз.')));
  }
 }
 Future<void> play(int i) async {
  if(tracks.isEmpty)return; current=(i+tracks.length)%tracks.length; final path=tracks[current].path;recentHistory.remove(path);recentHistory.insert(0,path);if(recentHistory.length>100)recentHistory.removeLast();unawaited(_persistLibrary());setState((){});
  try {
   final sources=tracks.map((t)=>AudioSource.uri(Uri.file(t.path),tag:MediaItem(id:t.path,title:t.title,artist:'Локальный файл',album:'Эфир'))).toList();
   await audio.setAudioSources(sources,initialIndex:current,preload:true);
   await audio.setShuffleModeEnabled(shuffle);
   await audio.setLoopMode(loop);
   unawaited(audio.play().catchError((e){debugPrint('Playback start error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось запустить музыку: $e')));}));
   _schedulePlaybackSave();
  } catch(e){debugPrint('Playback error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Ошибка воспроизведения: $e')));}
  if(mounted)setState((){});
 }
 Future<void> toggle() async {
  if(active==null){await add();return;}
  try{
   if(audio.playing){await audio.pause();}
   else{unawaited(audio.play().catchError((e){debugPrint('Toggle playback error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось запустить музыку: $e')));}));}
   _schedulePlaybackSave();
  }catch(e){debugPrint('Playback toggle error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Ошибка управления плеером: $e')));}
  if(mounted)setState((){});
 }
 Future<void> skip(int d)=>tracks.isEmpty?Future<void>.value():play(current+d);
 void favorite(){final t=active;if(t==null)return;setState(()=>favorites.contains(t.path)?favorites.remove(t.path):favorites.add(t.path));unawaited(_persistLibrary());}
 Future<void> createPlaylist(String name) async {final n=name.trim();if(n.isEmpty||playlists.containsKey(n))return;playlists[n]=[];await _persistLibrary();if(mounted)setState((){});}
 Future<void> addToPlaylist(String name,int index) async {if(index<0||index>=tracks.length)return;final path=tracks[index].path;final list=playlists.putIfAbsent(name,()=>[]);if(!list.contains(path))list.add(path);await _persistLibrary();if(mounted){setState((){});ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Добавлено в «$name»')));}}
 void player()=>open(PlayerPage(audio:audio,equalizer:efirEqualizer,track:active,favorites:favorites,onToggle:toggle,onSkip:skip,onFavorite:favorite,onAdd:add,shuffle:shuffle,loop:loop,
  onShuffle:()async{
   final next=!shuffle;
   try{await audio.setShuffleModeEnabled(next);shuffle=next;await _persistLibrary();if(mounted)setState((){});}
   catch(e){debugPrint('Shuffle mode error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось изменить перемешивание: $e')));}
  },
  onQueue:()=>open(QueuePage(tracks:tracks,currentIndex:current,onPlay:play,onAdd:add)),
  onLoop:()async{
   final next=loop==LoopMode.off?LoopMode.all:(loop==LoopMode.all?LoopMode.one:LoopMode.off);
   try{await audio.setLoopMode(next);loop=next;await _persistLibrary();if(mounted)setState((){});}
   catch(e){debugPrint('Loop mode error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось изменить повтор: $e')));}
  },
  onEqualizer:()=>open(EqualizerPage(equalizer:efirEqualizer))));
 @override Widget build(BuildContext c){
  final pages=<Widget>[
   CatalogPage(tracks:tracks,onlineSourceCount:musicCatalog.sources.length,onAdd:add,onPlay:play,onPlayer:player,miniPlayerHidden:!miniPlayerVisible,onShowMiniPlayer:()=>setState(()=>miniPlayerVisible=true),onSearch:()=>open(SearchPage(tracks:tracks,favorites:favorites,recentHistory:recentHistory,onPlay:play,onTabChanged:switchTab))),
   PodcastsPage(audio:audio,onEpisode:()=>open(EpisodePage(onTabChanged:switchTab)),onTabChanged:switchTab,backgroundColor:bg,surfaceColor:surface,tileColor:tile,textColor:ink,mutedColor:muted,accentColor:teal),ShortsPage(),ChatsPage(),
   ProfilePage(trackCount:tracks.length,favoriteCount:favorites.length,onSettings:()=>open(SettingsPage(audio:audio,onTabChanged:switchTab)),onAccountSettings:()=>open(const EfirAccountSecurityHubPage()),onShortsSettings:()=>open(const ShortsSettingsPage()),onStudio:()=>open(const EfirStudioPage()),onAuthors:()=>open(const EfirBusinessCenterPage(kind:EfirBusinessKind.author)),onCompanies:()=>open(const EfirBusinessCenterPage(kind:EfirBusinessKind.company)),onFinance:()=>open(const EfirFinanceCenterPage()),onPlaylists:()=>open(PlaylistsPage(tracks:tracks,playlists:playlists,onPlay:play,onCreate:createPlaylist,onAddTrack:addToPlaylist,onTabChanged:switchTab))),
  ];
  return WillPopScope(onWillPop:() async { try { await efirPlatformChannel.invokeMethod<bool>('moveTaskToBack'); } catch(e) { debugPrint('Move app to background failed; keeping the app open: $e'); } return false; },child:Scaffold(body:SafeArea(child:Column(children:[
   material.Expanded(child:IndexedStack(index:tab,children:pages)),
   if(active!=null&&miniPlayerVisible&&!_isPodcastActive)MiniPlayer(track:active!,audio:audio,onTap:player,onToggle:toggle,onPrevious:()=>skip(-1),onNext:()=>skip(1),onDismiss:()=>setState(()=>miniPlayerVisible=false)),
   BottomBar(index:tab,onChange:(v)=>setState(()=>tab=v)),
  ]))));
 }
}

class Glyph extends StatelessWidget {
 final String name;final Color? color;final double size;
 Glyph(this.name,{super.key,this.color,this.size=18});
 @override Widget build(BuildContext c)=>CustomPaint(size:Size.square(size*1.1),painter:_GlyphPainter(name,(color??ink)));
}
class _GlyphPainter extends CustomPainter {
 final String n;final Color c;_GlyphPainter(this.n,this.c);
 @override void paint(Canvas canvas,Size s){
  final p=Paint()..color=c..style=PaintingStyle.stroke..strokeWidth=1.6..strokeCap=StrokeCap.round..strokeJoin=StrokeJoin.round;
  final f=Paint()..color=c;final w=s.width,h=s.height;final a=Path();
  switch(n){
   case 'music':a.moveTo(w*.4,h*.75);a.lineTo(w*.4,h*.23);a.lineTo(w*.78,h*.15);a.lineTo(w*.78,h*.65);canvas.drawPath(a,p);canvas.drawOval(Rect.fromCenter(center:Offset(w*.27,h*.77),width:w*.28,height:h*.18),f);canvas.drawOval(Rect.fromCenter(center:Offset(w*.66,h*.68),width:w*.28,height:h*.18),f);break;
   case 'mic':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.36,h*.1,w*.28,h*.54),Radius.circular(w*.15)),p);a.moveTo(w*.2,h*.42);a.quadraticBezierTo(w*.2,h*.8,w*.5,h*.8);a.quadraticBezierTo(w*.8,h*.8,w*.8,h*.42);a.moveTo(w*.5,h*.8);a.lineTo(w*.5,h*.95);canvas.drawPath(a,p);break;
   case 'shorts':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.2,h*.1,w*.6,h*.8),Radius.circular(3)),p);a.moveTo(w*.42,h*.32);a.lineTo(w*.68,h*.5);a.lineTo(w*.42,h*.68);a.close();canvas.drawPath(a,p);break;
   case 'chat':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.12,h*.13,w*.76,h*.62),Radius.circular(3)),p);a.moveTo(w*.3,h*.75);a.lineTo(w*.22,h*.9);a.lineTo(w*.5,h*.75);canvas.drawPath(a,p);break;
   case 'user':canvas.drawCircle(Offset(w*.5,h*.3),w*.18,p);a.moveTo(w*.14,h*.9);a.quadraticBezierTo(w*.16,h*.58,w*.5,h*.58);a.quadraticBezierTo(w*.84,h*.58,w*.86,h*.9);canvas.drawPath(a,p);break;
   case 'search':canvas.drawCircle(Offset(w*.42,h*.42),w*.27,p);a.moveTo(w*.62,h*.62);a.lineTo(w*.9,h*.9);canvas.drawPath(a,p);break;
   case 'back':a.moveTo(w*.72,h*.14);a.lineTo(w*.3,h*.5);a.lineTo(w*.72,h*.86);canvas.drawPath(a,p);break;
   case 'play':a.moveTo(w*.34,h*.18);a.lineTo(w*.8,h*.5);a.lineTo(w*.34,h*.82);a.close();canvas.drawPath(a,f);break;
   case 'pause':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.25,h*.18,w*.17,h*.64),Radius.circular(1)),f);canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.58,h*.18,w*.17,h*.64),Radius.circular(1)),f);break;
   case 'heart':a.moveTo(w*.5,h*.86);a.cubicTo(w*.27,h*.68,w*.08,h*.49,w*.12,h*.3);a.cubicTo(w*.17,h*.08,w*.43,h*.1,w*.5,h*.3);a.cubicTo(w*.63,h*.08,w*.88,h*.1,w*.9,h*.3);a.cubicTo(w*.94,h*.51,w*.7,h*.7,w*.5,h*.86);canvas.drawPath(a,p);break;
   case 'download':a.moveTo(w*.5,h*.12);a.lineTo(w*.5,h*.68);a.moveTo(w*.28,h*.47);a.lineTo(w*.5,h*.7);a.lineTo(w*.72,h*.47);a.moveTo(w*.17,h*.86);a.lineTo(w*.83,h*.86);canvas.drawPath(a,p);break;
   case 'share':for(final o in [Offset(w*.76,h*.2),Offset(w*.24,h*.5),Offset(w*.76,h*.8)])canvas.drawCircle(o,w*.1,p);a.moveTo(w*.34,h*.45);a.lineTo(w*.65,h*.25);a.moveTo(w*.34,h*.55);a.lineTo(w*.65,h*.75);canvas.drawPath(a,p);break;
   case 'list':for(int i=0;i<3;i++){canvas.drawCircle(Offset(w*.16,h*(.25+i*.25)),w*.04,f);canvas.drawLine(Offset(w*.32,h*(.25+i*.25)),Offset(w*.88,h*(.25+i*.25)),p);}break;
   case 'eq':for(int i=0;i<4;i++){final x=w*(.2+i*.2);canvas.drawLine(Offset(x,h*.75),Offset(x,h*(.25+(i%2)*.2)),p);}break;
   case 'check':a.moveTo(w*.18,h*.52);a.lineTo(w*.4,h*.73);a.lineTo(w*.83,h*.25);canvas.drawPath(a,p);break;
   case 'settings':canvas.drawCircle(Offset(w*.5,h*.5),w*.33,p);canvas.drawCircle(Offset(w*.5,h*.5),w*.12,p);for(int i=0;i<8;i++){final angle=i*3.14159/4;canvas.drawCircle(Offset(w*.5+_cos(angle)*w*.4,h*.5+_sin(angle)*h*.4),w*.035,f);}break;
   case 'plus':a.moveTo(w*.5,h*.18);a.lineTo(w*.5,h*.82);a.moveTo(w*.18,h*.5);a.lineTo(w*.82,h*.5);canvas.drawPath(a,p);break;
   case 'chevron':a.moveTo(w*.34,h*.18);a.lineTo(w*.67,h*.5);a.lineTo(w*.34,h*.82);canvas.drawPath(a,p);break;
   case 'previous':a.moveTo(w*.72,h*.18);a.lineTo(w*.38,h*.5);a.lineTo(w*.72,h*.82);a.moveTo(w*.22,h*.18);a.lineTo(w*.22,h*.82);canvas.drawPath(a,p);break;
   case 'next':a.moveTo(w*.28,h*.18);a.lineTo(w*.62,h*.5);a.lineTo(w*.28,h*.82);a.moveTo(w*.78,h*.18);a.lineTo(w*.78,h*.82);canvas.drawPath(a,p);break;
   case 'close':a.moveTo(w*.22,h*.22);a.lineTo(w*.78,h*.78);a.moveTo(w*.78,h*.22);a.lineTo(w*.22,h*.78);canvas.drawPath(a,p);break;
   case 'shuffle':a.moveTo(w*.14,h*.28);a.lineTo(w*.32,h*.28);a.quadraticBezierTo(w*.43,h*.28,w*.56,h*.7);a.quadraticBezierTo(w*.68,h*.86,w*.82,h*.72);a.moveTo(w*.67,h*.57);a.lineTo(w*.84,h*.72);a.lineTo(w*.67,h*.86);a.moveTo(w*.14,h*.72);a.lineTo(w*.32,h*.72);a.quadraticBezierTo(w*.43,h*.72,w*.56,h*.3);a.quadraticBezierTo(w*.68,h*.14,w*.82,h*.28);a.moveTo(w*.67,h*.13);a.lineTo(w*.84,h*.28);a.lineTo(w*.67,h*.43);canvas.drawPath(a,p);break;
   case 'repeat':a.moveTo(w*.18,h*.38);a.lineTo(w*.18,h*.25);a.lineTo(w*.8,h*.25);a.lineTo(w*.8,h*.45);a.moveTo(w*.68,h*.34);a.lineTo(w*.8,h*.46);a.lineTo(w*.92,h*.34);a.moveTo(w*.82,h*.62);a.lineTo(w*.82,h*.75);a.lineTo(w*.2,h*.75);a.lineTo(w*.2,h*.55);a.moveTo(w*.32,h*.66);a.lineTo(w*.2,h*.54);a.lineTo(w*.08,h*.66);canvas.drawPath(a,p);break;
   case 'repeat_one':a.moveTo(w*.18,h*.38);a.lineTo(w*.18,h*.25);a.lineTo(w*.8,h*.25);a.lineTo(w*.8,h*.45);a.moveTo(w*.68,h*.34);a.lineTo(w*.8,h*.46);a.lineTo(w*.92,h*.34);a.moveTo(w*.82,h*.62);a.lineTo(w*.82,h*.75);a.lineTo(w*.2,h*.75);a.lineTo(w*.2,h*.55);a.moveTo(w*.32,h*.66);a.lineTo(w*.2,h*.54);a.lineTo(w*.08,h*.66);canvas.drawPath(a,p);canvas.drawLine(Offset(w*.5,h*.4),Offset(w*.5,h*.62),p);break;
   case 'bell':a.moveTo(w*.2,h*.73);a.quadraticBezierTo(w*.31,h*.6,w*.31,h*.38);a.quadraticBezierTo(w*.5,h*.02,w*.69,h*.38);a.quadraticBezierTo(w*.69,h*.6,w*.8,h*.73);a.close();canvas.drawPath(a,p);break;
   case 'lock':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.2,h*.42,w*.6,h*.46),Radius.circular(3)),p);canvas.drawArc(Rect.fromLTWH(w*.31,h*.1,w*.38,h*.58),3.14,3.14,false,p);break;
   case 'info':canvas.drawCircle(Offset(w*.5,h*.5),w*.37,p);canvas.drawCircle(Offset(w*.5,h*.29),w*.035,f);canvas.drawLine(Offset(w*.5,h*.43),Offset(w*.5,h*.72),p);break;
   case 'group':canvas.drawCircle(Offset(w*.36,h*.32),w*.14,p);canvas.drawCircle(Offset(w*.7,h*.38),w*.11,p);a.moveTo(w*.1,h*.86);a.quadraticBezierTo(w*.13,h*.57,w*.39,h*.57);a.quadraticBezierTo(w*.64,h*.57,w*.68,h*.86);canvas.drawPath(a,p);break;
   case 'clock':canvas.drawCircle(Offset(w*.5,h*.5),w*.36,p);a.moveTo(w*.5,h*.25);a.lineTo(w*.5,h*.5);a.lineTo(w*.68,h*.62);canvas.drawPath(a,p);break;
   case 'compose':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.12,h*.12,w*.76,h*.76),Radius.circular(3)),p);a.moveTo(w*.35,h*.65);a.lineTo(w*.68,h*.32);canvas.drawPath(a,p);break;
   case 'send':a.moveTo(w*.12,h*.5);a.lineTo(w*.88,h*.14);a.lineTo(w*.68,h*.88);a.lineTo(w*.48,h*.57);a.close();a.moveTo(w*.48,h*.57);a.lineTo(w*.88,h*.14);canvas.drawPath(a,p);break;
   default:canvas.drawCircle(Offset(w*.5,h*.5),w*.3,p);
  }
 }
 @override bool shouldRepaint(covariant _GlyphPainter old)=>old.n!=n||old.c!=c;
}
double _cos(double x){const pi=3.141592653589793;x=x%(2*pi);double t=1,s=1;for(int i=1;i<=8;i++){t*=-x*x/((2*i-1)*(2*i));s+=t;}return s;}
double _sin(double x)=>_cos(1.5707963267948966-x);

class Header extends StatelessWidget{
 final String title;final VoidCallback? search,back;final Widget? action;
 Header(this.title,{super.key,this.search,this.back,this.action});
 @override Widget build(BuildContext c)=>material.Padding(padding:EdgeInsets.fromLTRB(19,12,17,11),child:Row(children:[
  if(back!=null)...[GestureDetector(onTap:back,child:Glyph('back',size:18)),material.SizedBox(width:13)],
  material.Expanded(child:material.Text(title,style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w700))),
  if(search!=null)GestureDetector(onTap:search,child:Glyph('search',size:18)),if(action!=null)action!,
 ]));
}
class Cover extends StatelessWidget{
 final String asset;final double size;final double radius;
 Cover(this.asset,{super.key,this.size=50,this.radius=9});
 @override Widget build(BuildContext c)=>ClipRRect(borderRadius:BorderRadius.circular(radius),child:Image.asset(asset,width:size*1.1,height:size*1.1,fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(width:size,height:size,color:tile,child:Center(child:Glyph('music',color:teal)))));
}
class CardSurface extends StatelessWidget{
 final Widget child;final EdgeInsets padding;
 CardSurface({super.key,required this.child,this.padding=const EdgeInsets.all(9)});
 @override Widget build(BuildContext c)=>Container(padding:padding,decoration:BoxDecoration(color:surface.withOpacity(wallpaperPath==null?1:.94),borderRadius:BorderRadius.circular(cardCornerRadius),border:Border.all(color:Color(0xFFF7F8F8),width:.5),boxShadow:[BoxShadow(color:ink.withOpacity(.04),blurRadius:8,offset:Offset(0,3))]),child:child);
}
class Section extends StatelessWidget{
 final String title;final String? right;
 Section(this.title,{super.key,this.right});
 @override Widget build(BuildContext c)=>material.Padding(padding:EdgeInsets.fromLTRB(19,14,19,7),child:Row(children:[material.Expanded(child:material.Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),if(right!=null)material.Text(right!,style:TextStyle(color:muted,fontSize:9))]));
}
class BottomBar extends StatelessWidget{
 final int index;final ValueChanged<int> onChange;BottomBar({super.key,required this.index,required this.onChange});
 static const labels=['Музыка','Подкаст','Shorts','Чаты','Профиль'],icons=['music','mic','shorts','chat','user'];
 @override Widget build(BuildContext c)=>Container(height:58.3,decoration:BoxDecoration(color:surface,border:Border(top:BorderSide(color:line,width:.7))),child:Row(children:List.generate(5,(i)=>material.Expanded(child:InkWell(onTap:()=>onChange(i),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(icons[i],size:16,color:index==i?teal:muted),material.SizedBox(height:3),material.Text(labels[i],style:TextStyle(fontSize:8.5,color:index==i?teal:muted))]))))));
}
class CatalogPage extends StatelessWidget{
 final List<Track> tracks;final int onlineSourceCount;final VoidCallback onAdd,onPlayer,onSearch,onShowMiniPlayer;final ValueChanged<int> onPlay;final bool miniPlayerHidden;
 CatalogPage({super.key,required this.tracks,required this.onlineSourceCount,required this.onAdd,required this.onPlayer,required this.onSearch,required this.onPlay,required this.miniPlayerHidden,required this.onShowMiniPlayer});
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.zero,children:[
  Header('Эфир',search:onSearch),
  if(miniPlayerHidden)material.Padding(padding:EdgeInsets.fromLTRB(18,0,18,8),child:Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:onShowMiniPlayer,icon:Glyph('music',color:teal,size:14),label:material.Text('Сейчас играет · показать плеер',style:TextStyle(color:teal,fontSize:10))))),
  material.Padding(padding:EdgeInsets.symmetric(horizontal:17),child:GestureDetector(onTap:onPlayer,child:ClipRRect(borderRadius:BorderRadius.circular(12),child:material.SizedBox(height:153,child:Stack(fit:StackFit.expand,children:[
   Image.asset('assets/deep_vibes.jpg',fit:BoxFit.cover),
   DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Colors.transparent,Color(0x990D2028)]))),
   material.Positioned(left:13,bottom:12,child:material.Text(catalogHeroTitle,style:TextStyle(color:Colors.white,fontSize:14,height:1.12,fontWeight:FontWeight.w700))),
   material.Positioned(right:10,bottom:10,child:Container(width:25,height:25,decoration:BoxDecoration(color:Color(0xFFF7F8F8),shape:BoxShape.circle),child:Center(child:Glyph('play',color:teal,size:11)))),
  ]))))),
  Section('Онлайн-каталог'),
  material.Padding(padding:EdgeInsets.symmetric(horizontal:17),child:CardSurface(padding:EdgeInsets.all(13),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Container(width:38,height:38,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph('music',color:teal,size:19))),material.SizedBox(width:10),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Каталог Эфира',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),material.Text('Подборки, новые релизы, альбомы и исполнители',style:TextStyle(color:muted,fontSize:9))]))]),
   material.SizedBox(height:10),Container(height:1,color:line),material.SizedBox(height:9),
   Row(children:[Glyph('cloud',color:muted,size:14),material.SizedBox(width:7),material.Expanded(child:material.Text('Собственный каталог: источник ещё не настроен',style:TextStyle(color:muted,fontSize:9))),material.Text('Ожидает',style:TextStyle(color:muted,fontSize:8,fontWeight:FontWeight.w700))]),
   material.SizedBox(height:7),Row(children:[Glyph('headphones',color:muted,size:14),material.SizedBox(width:7),material.Expanded(child:material.Text('Сторонние сервисы: подключено $onlineSourceCount',style:TextStyle(color:muted,fontSize:9))),material.Text('Ожидает',style:TextStyle(color:muted,fontSize:8,fontWeight:FontWeight.w700))]),
  ]))),
  if(showCatalogGenres) Section('Жанры',right:'Все ›'),
  if(showCatalogGenres) material.Padding(padding:EdgeInsets.symmetric(horizontal:17),child:LayoutBuilder(builder:(c,b)=>Wrap(spacing:7,runSpacing:7,children:[
   _genre('Поп','music',b.maxWidth),_genre('Рок','eq',b.maxWidth),_genre('Электроника','eq',b.maxWidth),_genre('Хип-хоп','music',b.maxWidth),_genre('Джаз','music',b.maxWidth),_genre('Relax','eq',b.maxWidth),
  ]))),
  if(showCatalogPlaylists) Section('Плейлисты',right:'Все ›'),
  if(showCatalogPlaylists) material.Padding(padding:EdgeInsets.symmetric(horizontal:17),child:Row(children:[
   material.Expanded(child:_playlist('Top-100','Эфир','assets/mountain_cover.jpg',onPlayer)),material.SizedBox(width:8),material.Expanded(child:_playlist('Dreamer','NEON MUSIC','assets/chill_morning.jpg',onPlayer)),
  ])),
  if(showCatalogLocalMusic) Section('Музыка с телефона'),
  if(showCatalogLocalMusic && tracks.isEmpty)material.Padding(padding:EdgeInsets.fromLTRB(17,0,17,12),child:CardSurface(child:ListTile(contentPadding:EdgeInsets.zero,leading:Glyph('music',color:teal),title:material.Text('Музыка с телефона',style:TextStyle(fontSize:11,color:ink)),subtitle:material.Text('Файлы хранятся отдельно внутри приложения',style:TextStyle(fontSize:9,color:muted)),trailing:TextButton(onPressed:onAdd,child:material.Text('Добавить',style:TextStyle(fontSize:10,color:teal))))))
  else if(showCatalogLocalMusic)material.Padding(padding:EdgeInsets.symmetric(horizontal:17),child:CardSurface(padding:EdgeInsets.symmetric(vertical:4),child:Column(children:tracks.asMap().entries.map((e)=>ListTile(dense:true,contentPadding:EdgeInsets.symmetric(horizontal:7),leading:Cover('assets/mountain_cover.jpg',size:39),title:material.Text(e.value.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:ink,fontWeight:FontWeight.w600)),subtitle:material.Text('Файл телефона · локальная библиотека',style:TextStyle(fontSize:9,color:muted)),trailing:GestureDetector(onTap:()=>onPlay(e.key),child:Glyph('play',color:teal,size:16)))).toList()))),
  material.SizedBox(height:10),
 ]);
 Widget _genre(String label,String glyph,double width)=>Container(width:(width-14)/3,height:47,decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(10)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(glyph,color:teal,size:14),material.SizedBox(height:3),material.Text(label,style:TextStyle(color:ink,fontSize:9))]));
 Widget _playlist(String title,String sub,String image,VoidCallback tap)=>GestureDetector(onTap:tap,child:CardSurface(padding:EdgeInsets.all(6),child:Row(children:[Cover(image,size:36,radius:7),material.SizedBox(width:6),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(title,style:TextStyle(fontSize:10,color:ink,fontWeight:FontWeight.w700)),material.Text(sub,style:TextStyle(fontSize:8,color:muted))])),Glyph('play',color:teal,size:13)])));
}
class MiniPlayer extends StatelessWidget{
 final Track track;final AudioPlayer audio;final VoidCallback onTap,onToggle,onPrevious,onNext,onDismiss;
 MiniPlayer({super.key,required this.track,required this.audio,required this.onTap,required this.onToggle,required this.onPrevious,required this.onNext,required this.onDismiss});
 @override Widget build(BuildContext c)=>GestureDetector(
  onTap:onTap,
  onHorizontalDragEnd:(details){if((details.primaryVelocity??0)<-250)onDismiss();},
  child:Container(height:58,color:surface,padding:EdgeInsets.symmetric(horizontal:9),child:Row(children:[
   Cover('assets/chill_morning.jpg',size:36,radius:6),material.SizedBox(width:8),
   material.Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(track.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),material.Text('Локальный файл',style:TextStyle(color:muted,fontSize:8))])),
   IconButton(tooltip:'Предыдущий трек',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:34,height:42),padding:EdgeInsets.zero,onPressed:onPrevious,icon:Glyph('previous',color:ink,size:15)),
   StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>IconButton(tooltip:s.data?.playing==true?'Пауза':'Воспроизвести',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:38,height:42),padding:EdgeInsets.zero,onPressed:onToggle,icon:Glyph(s.data?.playing==true?'pause':'play',color:teal,size:18))),
   IconButton(tooltip:'Следующий трек',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:34,height:42),padding:EdgeInsets.zero,onPressed:onNext,icon:Glyph('next',color:ink,size:15)),
   IconButton(tooltip:'Скрыть мини-плеер',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:28,height:42),padding:EdgeInsets.zero,onPressed:onDismiss,icon:Glyph('close',color:muted,size:13)),
  ])));
}
class PlayerPage extends StatelessWidget{
 final AudioPlayer audio;final AndroidEqualizer equalizer;final Track? track;final Set<String> favorites;final VoidCallback onToggle,onFavorite,onAdd,onShuffle,onLoop,onQueue,onEqualizer;final ValueChanged<int> onSkip;final bool shuffle;final LoopMode loop;
 PlayerPage({super.key,required this.audio,required this.equalizer,required this.track,required this.favorites,required this.onToggle,required this.onFavorite,required this.onAdd,required this.onShuffle,required this.onLoop,required this.onQueue,required this.onEqualizer,required this.onSkip,required this.shuffle,required this.loop});
 String _time(Duration d)=>d.inMinutes.toString()+':'+(d.inSeconds%60).toString().padLeft(2,'0');
 @override Widget build(BuildContext c){
  final fav=track!=null&&favorites.contains(track!.path);
  return Scaffold(backgroundColor:Colors.transparent,body:SafeArea(child:Column(children:[
   Header('',back:()=>Navigator.pop(c),action:Row(mainAxisSize:MainAxisSize.min,children:[GestureDetector(onTap:onQueue,child:material.Padding(padding:EdgeInsets.symmetric(horizontal:10,vertical:6),child:Glyph('list',color:teal,size:18))),GestureDetector(onTap:onAdd,child:Glyph('compose',size:17))])),
   material.Expanded(child:LayoutBuilder(builder:(c,b){
    final art=(b.maxWidth-38).clamp(210.0,340.0).toDouble();
    return ListView(padding:EdgeInsets.fromLTRB(19,0,19,8),children:[
     Center(child:Cover('assets/mountain_cover.jpg',size:art,radius:14)),material.SizedBox(height:14),
     Center(child:material.Text(track?.title??'Bequem_-_Sit_Back...',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
     material.SizedBox(height:3),Center(child:material.Text('Локальный файл',style:TextStyle(color:muted,fontSize:10))),material.SizedBox(height:12),
     StreamBuilder<Duration>(stream:audio.positionStream,builder:(c,s){
      final pos=s.data??Duration.zero;final dur=audio.duration??Duration.zero;final max=dur.inMilliseconds.toDouble();
      final v=max<=0?0.0:pos.inMilliseconds.clamp(0,dur.inMilliseconds).toDouble();
      return Column(children:[
       SliderTheme(data:SliderTheme.of(c).copyWith(trackHeight:2,thumbShape:RoundSliderThumbShape(enabledThumbRadius:3.5),overlayShape:RoundSliderOverlayShape(overlayRadius:8)),child:Slider(value:v,max:max<=0?1:max,onChanged:max<=0?null:(x)=>audio.seek(Duration(milliseconds:x.round())),activeColor:teal,inactiveColor:line)),
       Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[material.Text(_time(pos),style:TextStyle(fontSize:9,color:ink)),material.Text(_time(dur),style:TextStyle(fontSize:9,color:ink))]),
      ]);
     }),
     material.SizedBox(height:10),Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
      StreamBuilder<bool>(stream:audio.shuffleModeEnabledStream,initialData:shuffle,builder:(c,s)=>GestureDetector(onTap:onShuffle,child:Glyph('shuffle',color:(s.data??shuffle)?teal:muted,size:17))),GestureDetector(onTap:()=>onSkip(-1),child:Glyph('back',size:20)),
      StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>GestureDetector(onTap:onToggle,child:Container(width:43,height:43,decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:Center(child:Glyph(s.data?.playing==true?'pause':'play',color:Colors.white,size:18))))),
      GestureDetector(onTap:()=>onSkip(1),child:Transform.rotate(angle:3.14159,child:Glyph('back',size:20))),StreamBuilder<LoopMode>(stream:audio.loopModeStream,initialData:loop,builder:(c,s){final mode=s.data??loop;return GestureDetector(onTap:onLoop,child:Glyph(mode==LoopMode.one?'repeat_one':'repeat',color:mode==LoopMode.off?muted:teal,size:17));}),
     ]),
     material.SizedBox(height:12),
     CardSurface(padding:EdgeInsets.symmetric(horizontal:10,vertical:7),child:Row(children:[
      material.Expanded(child:InkWell(onTap:()async{final p=audio.position;await audio.seek(p-Duration(seconds:10)<Duration.zero?Duration.zero:p-Duration(seconds:10));},child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.replay_10_rounded,color:teal,size:19),material.SizedBox(width:4),material.Text('−10 сек',style:TextStyle(color:ink,fontSize:9))]))),
      Container(width:1,height:23,color:line),
      material.Expanded(child:Center(child:PopupMenuButton<double>(tooltip:'Скорость воспроизведения',initialValue:audio.speed,onSelected:(v)async{await audio.setSpeed(v);final p=await SharedPreferences.getInstance();await p.setDouble('efir_playback_speed',v);},itemBuilder:(_)=>[0.75,1.0,1.25,1.5,1.75,2.0].map((v)=>PopupMenuItem<double>(value:v,child:material.Text('${v}×',style:TextStyle(color:ink,fontSize:11)))).toList(),child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph('eq',color:teal,size:14),material.SizedBox(width:5),material.Text('${audio.speed}×',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),Icon(Icons.expand_more,color:muted,size:15)])))),
      Container(width:1,height:23,color:line),
      material.Expanded(child:InkWell(onTap:()async{final d=audio.duration;final p=audio.position+Duration(seconds:10);await audio.seek(d!=null&&p>d?d:p);},child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.forward_10_rounded,color:teal,size:19),material.SizedBox(width:4),material.Text('+10 сек',style:TextStyle(color:ink,fontSize:9))]))),
     ])),
     material.SizedBox(height:12),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[
      GestureDetector(onTap:onFavorite,child:Glyph('heart',color:fav?teal:muted,size:17)),
      if(track!=null)GestureDetector(onTap:()=>Share.shareXFiles([XFile(track!.path)],text:'Слушай музыку вместе с Эфиром'),child:Glyph('share',color:muted,size:17)),
      GestureDetector(onTap:()=>ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:material.Text('Этот трек уже сохранён на устройстве'),duration:Duration(seconds:2))),child:Glyph('download',color:muted,size:17)),
      GestureDetector(onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(ctx)=>SafeArea(child:material.Padding(padding:EdgeInsets.fromLTRB(20,18,20,28),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Текст песни',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),material.SizedBox(height:8),material.Text(track?.title??'Нет выбранного трека',style:TextStyle(color:muted,fontSize:10)),material.SizedBox(height:18),Center(child:material.Text('Текст песни пока не добавлен',style:TextStyle(color:muted,fontSize:11))),material.SizedBox(height:8)])))),child:material.Text('Текст',style:TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w600))),
     ]),
     material.SizedBox(height:12),Row(children:[Glyph('music',color:muted,size:14),material.Expanded(child:StreamBuilder<double>(stream:audio.volumeStream,builder:(c,s)=>Slider(value:(s.data??.7).clamp(0,1).toDouble(),onChanged:(v)=>audio.setVolume(v),activeColor:teal,inactiveColor:line))),IconButton(tooltip:'Эквалайзер',onPressed:onEqualizer,icon:Glyph('eq',color:teal,size:18))]),
    ]);
   })),
  ])));
 }
}

class EqualizerPage extends StatefulWidget {
 final AndroidEqualizer equalizer;
 const EqualizerPage({super.key,required this.equalizer});
 @override State<EqualizerPage> createState()=>_EqualizerPageState();
}
class _EqualizerPageState extends State<EqualizerPage> {
 late final Future<AndroidEqualizerParameters> _parameters;
 @override void initState(){super.initState();_parameters=widget.equalizer.parameters.timeout(const Duration(seconds:6));unawaited(_restoreEqualizer());}
 Future<void> _restoreEqualizer() async {
  try {
   final params=await _parameters;
   final prefs=await SharedPreferences.getInstance();
   final gains=prefs.getStringList('efir_equalizer_gains_v1')??<String>[];
   for(var i=0;i<params.bands.length&&i<gains.length;i++){
    final value=double.tryParse(gains[i]);
    if(value!=null)await params.bands[i].setGain(value.clamp(params.minDecibels,params.maxDecibels).toDouble());
   }
   await widget.equalizer.setEnabled(prefs.getBool('efir_equalizer_enabled')??false);
  }catch(e){debugPrint('Equalizer restore: $e');}
 }
 Future<void> _saveEnabled(bool value) async {
  await widget.equalizer.setEnabled(value);
  final prefs=await SharedPreferences.getInstance();
  await prefs.setBool('efir_equalizer_enabled',value);
 }
 Future<void> _saveGain(int index,AndroidEqualizerBand band,AndroidEqualizerParameters params,double value) async {
  await widget.equalizer.setEnabled(true);
  await band.setGain(value);
  final prefs=await SharedPreferences.getInstance();
  final gains=List<String>.from(prefs.getStringList('efir_equalizer_gains_v1')??<String>[]);
  while(gains.length<params.bands.length){gains.add('0');}
  gains[index]=value.toString();
  await prefs.setStringList('efir_equalizer_gains_v1',gains);
  await prefs.setBool('efir_equalizer_enabled',true);
 }
 @override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,body:SafeArea(child:Column(children:[
  Header('Эквалайзер',back:()=>Navigator.pop(context)),
  material.Expanded(child:FutureBuilder<AndroidEqualizerParameters>(future:_parameters,builder:(context,snapshot){
   if(snapshot.hasError)return Center(child:material.Padding(padding:const EdgeInsets.all(22),child:material.Text('Эквалайзер недоступен на этом устройстве: ${snapshot.error}',style:TextStyle(color:muted,fontSize:11),textAlign:TextAlign.center)));
   if(!snapshot.hasData)return Center(child:CircularProgressIndicator(color:teal));
   final params=snapshot.data!;
   return ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
    CardSurface(child:Row(children:[material.Expanded(child:material.Text('Влияние на звук',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),StreamBuilder<bool>(stream:widget.equalizer.enabledStream,initialData:widget.equalizer.enabled,builder:(c,s)=>Switch(value:s.data??false,activeColor:teal,onChanged:_saveEnabled)) ])),
    material.SizedBox(height:12),
    ...params.bands.asMap().entries.map((entry){final index=entry.key;final band=entry.value;return CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),child:Column(children:[
     Row(children:[material.Expanded(child:material.Text(band.centerFrequency>=1000?'${(band.centerFrequency/1000).toStringAsFixed(1)} kHz':'${band.centerFrequency.round()} Hz',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),StreamBuilder<double>(stream:band.gainStream,initialData:band.gain,builder:(c,s)=>material.Text('${(s.data??band.gain).toStringAsFixed(1)} dB',style:TextStyle(color:teal,fontSize:9,fontWeight:FontWeight.w700)))]),
     StreamBuilder<double>(stream:band.gainStream,initialData:band.gain,builder:(c,s)=>Slider(value:(s.data??band.gain).clamp(params.minDecibels,params.maxDecibels).toDouble(),min:params.minDecibels,max:params.maxDecibels,activeColor:teal,inactiveColor:line,onChanged:(v)=>_saveGain(index,band,params,v)))
    ]));}),
    material.Text('Ползунки изменяют частотные полосы аудиосигнала плеера на Android.',style:TextStyle(color:muted,fontSize:9)),
   ]);
  }))
 ])));
}

class QueuePage extends StatelessWidget{
 final List<Track> tracks;final int currentIndex;final ValueChanged<int> onPlay;final VoidCallback onAdd;
 QueuePage({super.key,required this.tracks,required this.currentIndex,required this.onPlay,required this.onAdd});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Очередь воспроизведения',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),actions:[IconButton(onPressed:onAdd,icon:Glyph('plus',color:teal,size:18))]),body:ListView(padding:EdgeInsets.fromLTRB(14,8,14,20),children:[
 Section('СЕЙЧАС ИГРАЕТ'),if(tracks.isEmpty)material.Padding(padding:EdgeInsets.all(18),child:material.Text('Добавь музыку, чтобы наполнить очередь.',style:TextStyle(color:muted,fontSize:10))) else ...tracks.asMap().entries.map((e)=>ListTile(dense:true,contentPadding:EdgeInsets.symmetric(horizontal:5),leading:material.Text('${e.key+1}'.padLeft(2,'0'),style:TextStyle(color:e.key==currentIndex?teal:muted,fontSize:10,fontWeight:FontWeight.w700)),title:material.Text(e.value.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:10,fontWeight:e.key==currentIndex?FontWeight.w700:FontWeight.w400)),subtitle:material.Text(e.key==currentIndex?'Воспроизводится сейчас':'Локальная библиотека',style:TextStyle(color:muted,fontSize:8)),trailing:Glyph(e.key==currentIndex?'eq':'play',color:e.key==currentIndex?teal:muted,size:15),onTap:()=>onPlay(e.key))),
 ]));
}
class ShortsPage extends StatefulWidget{ShortsPage({super.key});@override State<ShortsPage> createState()=>_ShortsPageState();}
class _ShortsPageState extends State<ShortsPage>{
 int index=0;
 bool shortsMuted=true, seekingForward=false, seekingBackward=false;
 final liked=<int>{},saved=<int>{},viewed=<int>{};
 final comments=<int,List<Map<String,dynamic>>>{};
 final List<String> videoPaths=[];
 VideoPlayerController? _video;
 Timer? _seekTimer;
 static const images=['assets/mountain_cover.jpg','assets/deep_vibes.jpg','assets/chill_morning.jpg'];
 static const captions=['В каждом мгновении\nсвоя музыка ♫','Открой новые ощущения','Музыка для твоего дня'];
 int get _count=>images.length+videoPaths.length;
 bool get _isVideo=>index>=images.length;
 String get _caption=>_isVideo?'Моё видео':captions[index];
 @override void initState(){super.initState();_restoreVideos();}
 Future<void> _restoreVideos() async{
  final prefs=await SharedPreferences.getInstance();
  final paths=prefs.getStringList('efir_shorts_local_videos_v1')??[];
  liked.addAll((prefs.getStringList('efir_shorts_liked_v1')??[]).map((v)=>int.tryParse(v)).whereType<int>());
  saved.addAll((prefs.getStringList('efir_shorts_saved_v1')??[]).map((v)=>int.tryParse(v)).whereType<int>());
  viewed.addAll((prefs.getStringList('efir_shorts_viewed_v1')??[]).map((v)=>int.tryParse(v)).whereType<int>());
  final rawComments=prefs.getString('efir_shorts_comments_v2');
  if(rawComments!=null){
   try{
    final decoded=jsonDecode(rawComments) as Map<String,dynamic>;
    for(final entry in decoded.entries){
     final key=int.tryParse(entry.key);
     if(key!=null&&entry.value is List){
      comments[key]=List<Map<String,dynamic>>.from((entry.value as List).map((v)=>Map<String,dynamic>.from(v as Map)));
     }
    }
   }catch(e){debugPrint('Shorts comments restore: $e');}
  }
  if(!mounted)return;
  setState(()=>videoPaths.addAll(paths.where((p)=>File(p).existsSync())));
 }
 Future<void> _saveComments() async{
  try{
   final prefs=await SharedPreferences.getInstance();
   await prefs.setString('efir_shorts_comments_v2',jsonEncode(comments.map((k,v)=>MapEntry(k.toString(),v))));
  }catch(e){debugPrint('Shorts comments save: $e');}
 }
 String _commentTime(dynamic value){
  final date=DateTime.tryParse(value?.toString()??'');
  if(date==null)return '';
  final diff=DateTime.now().difference(date);
  if(diff.inSeconds<60)return 'только что';
  if(diff.inMinutes<60)return '${diff.inMinutes} мин. назад';
  if(diff.inHours<24)return '${diff.inHours} ч. назад';
  if(diff.inDays<7)return '${diff.inDays} дн. назад';
  final local=date.toLocal();
  return '${local.day.toString().padLeft(2,'0')}.${local.month.toString().padLeft(2,'0')}.${local.year}';
 }
 void _voteComment(Map<String,dynamic> item,String vote){
  final currentVote=(item['vote']??'').toString();
  if(currentVote==vote){
   final key=vote=='like'?'likes':'dislikes';
   item[key]=((item[key] as num?)?.toInt()??0)-1;
   item['vote']='';
  }else{
   if(currentVote=='like')item['likes']=((item['likes'] as num?)?.toInt()??0)-1;
   if(currentVote=='dislike')item['dislikes']=((item['dislikes'] as num?)?.toInt()??0)-1;
   final key=vote=='like'?'likes':'dislikes';
   item[key]=((item[key] as num?)?.toInt()??0)+1;
   item['vote']=vote;
  }
  _saveComments();
 }
 void _addComment(TextEditingController input,{Map<String,dynamic>? parent,required StateSetter refresh}){
  final value=input.text.trim();
  if(value.isEmpty)return;
  final item=<String,dynamic>{
   'id':DateTime.now().microsecondsSinceEpoch.toString(),
   'text':value,
   'time':DateTime.now().toIso8601String(),
   'likes':0,'dislikes':0,'vote':'',
   'replies':<Map<String,dynamic>>[],
  };
  setState((){
   if(parent==null){comments.putIfAbsent(index,()=>[]).add(item);}
   else{(parent['replies'] as List).add(item);}
  });
  input.clear();
  _saveComments();
  refresh((){});
 }
 Future<void> _pickVideo() async{
  try{
   final result=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);
   if(result==null||result.files.single.path==null)return;
   final source=File(result.files.single.path!);
   final dir=await getApplicationDocumentsDirectory();
   final targetDir=Directory('${dir.path}/efir_shorts');
   if(!await targetDir.exists())await targetDir.create(recursive:true);
   final safeName='short_${DateTime.now().millisecondsSinceEpoch}_${result.files.single.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'),'_')}';
   final copied=await source.copy('${targetDir.path}/$safeName');
   final prefs=await SharedPreferences.getInstance();
   setState(()=>videoPaths.add(copied.path));
   await prefs.setStringList('efir_shorts_local_videos_v1',videoPaths);
   await _changeIndex(_count-1);
  }catch(e){
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось добавить видео: $e')));
  }
 }
 Future<void> _changeIndex(int next) async{
  if(_count==0)return;
  _stopSeeking();
  final normalized=(next%_count+_count)%_count;
  final old=_video;
  _video=null;
  if(old!=null){await old.pause();await old.dispose();}
  if(!mounted)return;
  setState(()=>{index=normalized;viewed.add(normalized);});
  unawaited(_saveShortsState());
  if(index>=images.length){
   final path=videoPaths[index-images.length];
   final controller=VideoPlayerController.file(File(path));
   _video=controller;
   try{
    await controller.initialize();
    await controller.setLooping(true);
    await controller.setVolume(shortsMuted?0:1);
    final prefs=await SharedPreferences.getInstance();
    final autoplay=prefs.getBool('efir_shorts_autoplay')??true;
    if(autoplay&&mounted&&identical(_video,controller)){await controller.play();setState((){});}
   }catch(e){
    if(identical(_video,controller)){_video=null;await controller.dispose();}
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Не удалось воспроизвести видео: $e')));
   }
  }
 }
 Future<void> _toggleSound() async{
  setState(()=>shortsMuted=!shortsMuted);
  final controller=_video;
  if(controller!=null&&controller.value.isInitialized)await controller.setVolume(shortsMuted?0:1);
 }
 void _startSeeking(LongPressStartDetails details,Size areaSize){
  final controller=_video;
  if(controller==null||!controller.value.isInitialized)return;
  final width=areaSize.width;
  final x=details.localPosition.dx;
  final forward=x>=width/2;
  setState(() { seekingForward=forward; seekingBackward=!forward; });
  _seekTimer?.cancel();
  _seekTimer=Timer.periodic(const Duration(milliseconds:250),(_){
   final c=_video;
   if(c==null||!c.value.isInitialized)return;
   final current=c.value.position;
   final duration=c.value.duration;
   final delta=Duration(milliseconds:forward?1500:-1500);
   final target=current+delta;
   final bounded=target<Duration.zero?Duration.zero:(target>duration?duration:target);
   c.seekTo(bounded);
  });
 }
 void _stopSeeking(){
  _seekTimer?.cancel();_seekTimer=null;
  if(seekingForward||seekingBackward){
   if(mounted)setState(() { seekingForward=false; seekingBackward=false; });
  }
 }
 Future<void> _showComments() async {
  final prefs=await SharedPreferences.getInstance();
  if(!(prefs.getBool('efir_shorts_comments')??true)){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Комментарии отключены в настройках Shorts.')));return;}
  final input=TextEditingController();
  Map<String,dynamic>? replyTarget;
  await showModalBottomSheet(context:context,isScrollControlled:true,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>StatefulBuilder(builder:(context,refresh){
   final list=comments[index]??<Map<String,dynamic>>[];
   Widget voteButton(Map<String,dynamic> item,String vote,IconData icon){
    final selected=(item['vote']??'')==vote;
    final count=(item[vote=='like'?'likes':'dislikes'] as num?)?.toInt()??0;
    return InkWell(onTap:(){_voteComment(item,vote);refresh((){});},borderRadius:BorderRadius.circular(14),child:material.Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:5),child:Row(mainAxisSize:MainAxisSize.min,children:[
     Icon(icon,size:14,color:selected?teal:muted),const material.SizedBox(width:4),material.Text('$count',style:TextStyle(color:selected?teal:muted,fontSize:9))
    ])));
   }
   Widget commentTile(Map<String,dynamic> item,{bool isReply=false}){
    final replies=List<Map<String,dynamic>>.from((item['replies'] as List? ?? const []).map((v)=>Map<String,dynamic>.from(v as Map)));
    return material.Padding(padding:EdgeInsets.only(left:isReply?34:0,bottom:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      CircleAvatar(radius:isReply?12:15,backgroundColor:tile,child:Glyph('user',color:teal,size:isReply?11:13)),
      const material.SizedBox(width:9),
      material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
       Row(children:[
        material.Text(isReply?'Участник':'Автор',style:TextStyle(color:ink,fontSize:9,fontWeight:FontWeight.w700)),
        const material.SizedBox(width:7),
        material.Text(_commentTime(item['time']),style:TextStyle(color:muted,fontSize:8)),
       ]),
       const material.SizedBox(height:4),
       material.Text((item['text']??'').toString(),style:TextStyle(color:ink,fontSize:10,height:1.35)),
       const material.SizedBox(height:4),
       Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:2,children:[
        voteButton(item,'like',Icons.thumb_up_alt_outlined),
        voteButton(item,'dislike',Icons.thumb_down_alt_outlined),
        if(!isReply)TextButton(onPressed:(){replyTarget=item;input.clear();refresh((){});},style:TextButton.styleFrom(minimumSize:Size.zero,padding:const EdgeInsets.symmetric(horizontal:7,vertical:5),tapTargetSize:MaterialTapTargetSize.shrinkWrap),child:material.Text('Ответить',style:TextStyle(color:teal,fontSize:9))),
       ]),
      ])),
     ]),
     if(replies.isNotEmpty)...[
      const material.SizedBox(height:4),
      ...replies.map((reply)=>commentTile(reply,isReply:true)),
     ],
    ]));
   }
   return SafeArea(child:material.Padding(padding:EdgeInsets.fromLTRB(16,14,16,MediaQuery.of(context).viewInsets.bottom+12),child:material.SizedBox(height:MediaQuery.of(context).size.height*.72,child:Column(children:[
    Row(children:[
     material.Expanded(child:material.Text('Комментарии · ${list.length}',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),
     IconButton(onPressed:()=>Navigator.pop(sheet),icon:Icon(Icons.close,color:muted,size:18)),
    ]),
    Divider(color:line,height:1),
    material.Expanded(child:list.isEmpty?Center(child:material.Text('Пока нет комментариев. Будь первым!',style:TextStyle(color:muted,fontSize:10))):ListView(padding:const EdgeInsets.only(top:12),children:list.map((item)=>commentTile(item)).toList())),
    if(replyTarget!=null)Container(margin:const EdgeInsets.only(bottom:7),padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(10)),child:Row(children:[
     material.Expanded(child:material.Text('Ответ для: ${(replyTarget!['text']??'').toString()}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:9))),
     InkWell(onTap:(){replyTarget=null;refresh((){});},child:Icon(Icons.close,color:muted,size:15)),
    ])),
    Row(children:[
     material.Expanded(child:TextField(controller:input,autofocus:true,minLines:1,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(hintText:replyTarget==null?'Написать комментарий...':'Написать ответ...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:11),border:OutlineInputBorder(borderRadius:BorderRadius.circular(20),borderSide:BorderSide.none)))),
     const material.SizedBox(width:5),
     IconButton(onPressed:(){final target=replyTarget;_addComment(input,parent:target,refresh:refresh);if(target!=null)replyTarget=null;},icon:Glyph('send',color:teal,size:18)),
    ]),
   ]))));
  }));
  input.dispose();
 }
 Future<void> _openCreator() async {
  await Navigator.push(context,MaterialPageRoute(builder:(_)=>EfirShortsCreatorPage(name:_isVideo?'Автор видео':'Эфир',description:_isVideo?'Автор локальной публикации':'Официальный канал Эфира')));
 }
 Future<void> _showAudioInfo() async {
  if(_isVideo){
   try{final path=videoPaths[index-images.length];await efirAudioPlayer.setAudioSource(AudioSource.uri(Uri.file(path),tag:MediaItem(id:path,title:'Звук из Shorts',artist:'Эфир',album:'Shorts')));await efirAudioPlayer.play();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Звук видео запущен в аудиоплеере.')));}
   catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Не удалось извлечь звуковую дорожку этого видео.')));debugPrint('Shorts audio: $e');}
   return;
  }
  await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(c)=>SafeArea(child:material.Padding(padding:EdgeInsets.all(18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
   material.Text('Аудиодорожка',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   material.SizedBox(height:8),material.Text('У этого демонстрационного ролика нет отдельного аудиофайла.',style:TextStyle(color:muted,fontSize:11)),
   material.SizedBox(height:12),material.Text('Для привязки музыки к роликам потребуется подключить каталог аудиодорожек.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
  ]))));
 }
 Future<void> _showCollection(String title,Set<int> values) async {
  final items=values.toList()..sort((a,b)=>b.compareTo(a));
  await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>SafeArea(child:material.SizedBox(height:MediaQuery.of(sheet).size.height*.62,child:Column(children:[
   material.Padding(padding:EdgeInsets.all(16),child:Row(children:[material.Expanded(child:material.Text(title,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),IconButton(onPressed:()=>Navigator.pop(sheet),icon:Icon(Icons.close,color:muted))])),
   material.Expanded(child:items.isEmpty?Center(child:material.Text('Здесь пока пусто',style:TextStyle(color:muted,fontSize:11))):ListView(children:items.map((i)=>ListTile(leading:ClipRRect(borderRadius:BorderRadius.circular(7),child:material.SizedBox(width:48,height:48,child:_shortThumb(i))),title:material.Text(i>=images.length?'Моё видео':captions[i],maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:11)),trailing:Icon(Icons.play_circle_outline,color:teal),onTap:(){Navigator.pop(sheet);_changeIndex(i);})).toList()))
  ]))));
 }
 Widget _shortThumb(int i)=>i>=images.length?Image.file(File(videoPaths[i-images.length]),fit:BoxFit.cover):Image.asset(images[i],fit:BoxFit.cover);
 Future<void> _searchShorts() async {
  final controller=TextEditingController();
  await showModalBottomSheet<void>(context:context,isScrollControlled:true,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>SafeArea(child:material.Padding(padding:EdgeInsets.fromLTRB(16,16,16,MediaQuery.of(sheet).viewInsets.bottom+16),child:Column(mainAxisSize:MainAxisSize.min,children:[
   TextField(controller:controller,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Поиск по описанию Shorts',hintStyle:TextStyle(color:muted,fontSize:10),prefixIcon:Icon(Icons.search,color:teal))),
   material.SizedBox(height:10),FilledButton(onPressed:(){final q=controller.text.trim().toLowerCase();Navigator.pop(sheet);if(q.isNotEmpty){final matches=List.generate(_count,(i)=>i).where((i)=>(i>=images.length?'моё видео':captions[i]).toLowerCase().contains(q)).toList();if(matches.isNotEmpty)_changeIndex(matches.first);else ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Ничего не найдено')));}},child:material.Text('Найти')),
  ]))));
  controller.dispose();
 }
 Future<void> _share() async {
  try{if(_isVideo){await Share.shareXFiles([XFile(videoPaths[index-images.length])],text:'Эфир — Shorts: ${_caption.replaceAll('\n',' ')}');}else{await Share.share('Эфир — Shorts: ${_caption.replaceAll('\n',' ')}');}}
  catch(e){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Не удалось открыть меню отправки.')));}
 }
 Future<void> _saveShortsState()async{final p=await SharedPreferences.getInstance();await p.setStringList('efir_shorts_liked_v1',liked.map((v)=>v.toString()).toList());await p.setStringList('efir_shorts_saved_v1',saved.map((v)=>v.toString()).toList());await p.setStringList('efir_shorts_viewed_v1',viewed.map((v)=>v.toString()).toList());}
 void _save(){
  setState(()=>saved.contains(index)?saved.remove(index):saved.add(index));
  unawaited(_saveShortsState());
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text(saved.contains(index)?'Добавлено в сохранённое':'Удалено из сохранённого')));
 }
 @override void dispose(){_stopSeeking();_video?.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>GestureDetector(onVerticalDragEnd:(d)=>_changeIndex(index+((d.primaryVelocity??0)<0?1:-1)),child:Stack(fit:StackFit.expand,children:[
  if(_isVideo&&_video!=null&&_video!.value.isInitialized)FittedBox(fit:BoxFit.cover,child:material.SizedBox(width:_video!.value.size.width,height:_video!.value.size.height,child:VideoPlayer(_video!)))
  else if(_isVideo)Container(color:Color(0xFF18252B),child:Center(child:CircularProgressIndicator(color:teal)))
  else Image.asset(images[index],fit:BoxFit.cover),
  DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0x660D2833),Colors.transparent,Color(0xCC0D2833)]))),
  Positioned.fill(child:LayoutBuilder(builder:(context,box)=>GestureDetector(behavior:HitTestBehavior.translucent,onLongPressStart:(d)=>_startSeeking(d,box.biggest),onLongPressEnd:(_)=>_stopSeeking(),child:const SizedBox.expand()))),
  if(_video!=null&&_video!.value.isInitialized)Center(child:GestureDetector(onTap:(){final v=_video!;setState(()=>v.value.isPlaying?v.pause():v.play());},child:Container(width:54,height:54,decoration:BoxDecoration(color:Color(0x55000000),shape:BoxShape.circle),child:Icon(_video!.value.isPlaying?Icons.pause_rounded:Icons.play_arrow_rounded,color:Colors.white,size:34)))),
  if(seekingForward||seekingBackward)Center(child:Container(padding:EdgeInsets.symmetric(horizontal:18,vertical:12),decoration:BoxDecoration(color:Color(0xAA000000),borderRadius:BorderRadius.circular(24)),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(seekingForward?Icons.fast_forward:Icons.fast_rewind,color:Colors.white),material.SizedBox(width:8),material.Text(seekingForward?'Перемотка вперёд':'Перемотка назад',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w700))]))),
  material.Positioned(left:14,top:7,child:Row(children:[
   material.Text('Shorts',style:TextStyle(color:Colors.white,fontSize:18,fontWeight:FontWeight.w700)),
   material.SizedBox(width:8),
   _topButton(Icons.history_rounded,'История',()=>_showCollection('История',viewed)),
   material.SizedBox(width:4),
   _topButton(Icons.bookmark_border_rounded,'Сохранённое',()=>_showCollection('Сохранённое',saved)),
  ])),
  material.Positioned(right:10,top:7,child:Row(children:[
   _topButton(Icons.search_rounded,'Поиск Shorts',_searchShorts),
   material.SizedBox(width:5),
   _topButton(shortsMuted?Icons.volume_off_rounded:Icons.volume_up_rounded,shortsMuted?'Включить звук':'Выключить звук',_toggleSound),
   material.SizedBox(width:5),
   _topButton(Icons.add_rounded,'Добавить видео',_pickVideo),
   material.SizedBox(width:5),
   _topButton(Icons.tune_rounded,'Настройки Shorts',()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>const ShortsSettingsPage()))),
  ])),
  material.Positioned(right:12,bottom:105,child:Column(children:[
   _social('heart',liked.contains(index)?'Нравится':'Лайк',(){setState(()=>liked.contains(index)?liked.remove(index):liked.add(index));unawaited(_saveShortsState());},liked.contains(index)),
   _social('chat',(comments[index]?.fold<int>(0,(n,item)=>n+1+((item['replies'] as List?)?.length??0))??0).toString()+' комм.',_showComments,false),
   _social('share','Поделиться',_share,false),
   _social('download',saved.contains(index)?'Сохранено':'Сохранить',_save,saved.contains(index)),
   _social('music','Аудио',_showAudioInfo,false),
  ])),
  material.Positioned(left:18,bottom:23,right:68,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   InkWell(onTap:_openCreator,borderRadius:BorderRadius.circular(20),child:material.Padding(padding:EdgeInsets.symmetric(vertical:5,horizontal:2),child:Row(mainAxisSize:MainAxisSize.min,children:[CircleAvatar(radius:13,backgroundColor:Colors.white,child:Icon(Icons.person,color:teal,size:16)),material.SizedBox(width:7),material.Text(_isVideo?'Автор видео  ·  Открыть канал':'Эфир  ·  Открыть канал',style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700)),Icon(Icons.chevron_right,color:Colors.white,size:15)]))),material.SizedBox(height:5),
   material.Text(_caption,style:TextStyle(color:Colors.white,fontSize:12,height:1.3)),material.SizedBox(height:7),
   InkWell(onTap:()=>_showAudioInfo(),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(Icons.music_note,color:Colors.white,size:13),material.SizedBox(width:4),material.Text(_isVideo?'Оригинальный звук · Локальное видео':'Подборка Эфир · Открыть аудио',style:TextStyle(color:Colors.white,fontSize:9))])),
  ])),
 ]));
 Widget _topButton(IconData icon,String label,VoidCallback tap)=>Material(color:Color(0xCCFFFFFF),shape:CircleBorder(),child:Tooltip(message:label,child:InkWell(customBorder:CircleBorder(),onTap:tap,child:material.Padding(padding:EdgeInsets.all(10),child:Icon(icon,color:Color(0xFF203643),size:21)))));
 Widget _social(String icon,String label,VoidCallback tap,bool on)=>material.Padding(padding:EdgeInsets.only(bottom:15),child:GestureDetector(onTap:tap,child:Column(children:[Glyph(icon,color:on?Color(0xFFFFE3E3):Colors.white,size:20),material.SizedBox(height:3),material.Text(label,style:TextStyle(color:Colors.white,fontSize:8,fontWeight:FontWeight.w600))])));
}
class EfirShortsCreatorPage extends StatefulWidget {
 final String name,description; const EfirShortsCreatorPage({super.key,required this.name,required this.description});
 @override State<EfirShortsCreatorPage> createState()=>_EfirShortsCreatorPageState();
}
class _EfirShortsCreatorPageState extends State<EfirShortsCreatorPage>{bool subscribed=false;@override void initState(){super.initState();SharedPreferences.getInstance().then((p){if(mounted)setState(()=>subscribed=p.getBool('efir_shorts_creator_subscribed_v1')??false);});}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Канал автора',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:EdgeInsets.all(20),children:[Center(child:CircleAvatar(radius:42,backgroundColor:tile,child:Glyph('user',color:teal,size:38))),material.SizedBox(height:12),Center(child:material.Text(widget.name,style:TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w700))),Center(child:material.Text(widget.description,style:TextStyle(color:muted,fontSize:10))),material.SizedBox(height:15),FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:()async{final p=await SharedPreferences.getInstance();setState(()=>subscribed=!subscribed);await p.setBool('efir_shorts_creator_subscribed_v1',subscribed);},icon:Icon(subscribed?Icons.check:Icons.person_add_alt_1),label:material.Text(subscribed?'Вы подписаны':'Подписаться')),material.SizedBox(height:18),Section('ПУБЛИКАЦИИ'),CardSurface(child:material.Padding(padding:EdgeInsets.all(14),child:material.Text('Видео автора будут отображаться здесь после подключения профилей и серверной ленты Shorts.',style:TextStyle(color:muted,fontSize:10,height:1.4))))]));}

class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  int filter = 0;
  final searchController = TextEditingController();
  String query = '';
  final chats = <String, List<String>>{
    'Анна Смирнова': ['Отличная песня! ♫'],
    'Музыкальный чат': ['Давайте обсудим новинки! 🔊'],
    'Друзья': ['Фото'],
    'Иван Петров': ['Хорошо, увидимся!'],
    'Relax Music': ['Отправил трек ♫'],
  };
  final unreadCounts=<String,int>{};
  final groupMembers=<String,List<String>>{};
  final selectedChats=<String>{};
  final pinnedChats=<String>{};
  String? myStoryPath;

  @override
  void initState() {
    super.initState();
    _loadChats();
  }

  Future<void> _loadChats() async {
    final prefs = await SharedPreferences.getInstance();
    myStoryPath=prefs.getString('efir_my_story_path_v1');
    final raw = prefs.getString('efir_local_chats_v1');
    if (raw == null) return;
    try {
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      if (!mounted) return;
      final unreadRaw=prefs.getString('efir_chat_unread_v1');
      final groupsRaw=prefs.getString('efir_group_members_v1');
      final pinnedRaw=prefs.getStringList('efir_pinned_chats_v1')??<String>[];
      setState(() {
        chats..clear()..addAll(decoded.map((key, value) => MapEntry(key, List<String>.from(value as List))));
        if(unreadRaw!=null){final data=jsonDecode(unreadRaw) as Map<String,dynamic>;unreadCounts..clear()..addAll(data.map((k,v)=>MapEntry(k,(v as num).toInt())));}
        else{for(final entry in chats.entries){unreadCounts[entry.key]=entry.value.where((m)=>!m.startsWith('Вы: ')).length;}}
        if(groupsRaw!=null){final data=jsonDecode(groupsRaw) as Map<String,dynamic>;groupMembers..clear()..addAll(data.map((k,v)=>MapEntry(k,List<String>.from(v as List))));}
        pinnedChats..clear()..addAll(pinnedRaw);
      });
    } catch (e) {
      debugPrint('Эфир chat history read: $e');
    }
  }

  Future<void> _saveChats() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('efir_local_chats_v1', jsonEncode(chats));
    await prefs.setString('efir_chat_unread_v1',jsonEncode(unreadCounts));
    await prefs.setString('efir_group_members_v1',jsonEncode(groupMembers));
    await prefs.setStringList('efir_pinned_chats_v1',pinnedChats.toList());
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  void _toggleChatSelection(String name){setState(()=>selectedChats.contains(name)?selectedChats.remove(name):selectedChats.add(name));}

  Future<void> _deleteSelectedChats() async {
    if(selectedChats.isEmpty)return;
    final count=selectedChats.length;
    final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Удалить чаты?',style:TextStyle(color:ink,fontSize:14)),content:material.Text('Будет удалено чатов: $count. Переписки удалятся с этого устройства.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:material.Text('Удалить',style:TextStyle(color:Colors.redAccent)))]));
    if(ok!=true)return;
    setState((){for(final name in selectedChats){chats.remove(name);unreadCounts.remove(name);groupMembers.remove(name);pinnedChats.remove(name);}selectedChats.clear();});
    await _saveChats();
  }

  Future<void> _clearSelectedHistories() async {
    if(selectedChats.isEmpty)return;
    final count=selectedChats.length;
    final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Очистить историю?',style:TextStyle(color:ink,fontSize:14)),content:material.Text('История выбранных чатов ($count) будет очищена. Сами чаты останутся в списке.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:material.Text('Очистить',style:TextStyle(color:teal)))]));
    if(ok!=true)return;
    setState((){for(final name in selectedChats){chats[name]?.clear();unreadCounts[name]=0;}});
    await _saveChats();
  }

  Future<void> _setSelectedRead(bool read) async {
    for(final name in selectedChats){unreadCounts[name]=read?0:((chats[name]??<String>[]).where((m)=>!m.startsWith('Вы: ')).length.clamp(1,9999).toInt());}
    await _saveChats();if(mounted)setState((){});
  }

  Future<void> _toggleSelectedPin() async {
    if(selectedChats.isEmpty)return;
    final shouldPin=selectedChats.any((name)=>!pinnedChats.contains(name));
    setState((){for(final name in selectedChats){if(shouldPin){pinnedChats.add(name);}else{pinnedChats.remove(name);}}});
    await _saveChats();
  }

  void openChat(String name) {
    setState(()=>unreadCounts[name]=0);
    _saveChats();
    Navigator.push(context, MaterialPageRoute(
      builder: (_) => ChatPage(
        name: name,
        messages: chats[name]!,
        onSend: (value) {
          setState(() => chats[name]!.add(value));
          _saveChats();
        },
        onChanged: _saveChats,
      ),
    ));
  }

  Future<void> _newChat() async {
    final input = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: material.Text('Новый чат', style: TextStyle(color: ink, fontSize: 14)),
        content: TextField(
          controller: input,
          autofocus: true,
          style: TextStyle(color: ink, fontSize: 12),
          decoration: InputDecoration(
            hintText: 'Имя собеседника или группы',
            hintStyle: TextStyle(color: muted, fontSize: 10),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: material.Text('Отмена', style: TextStyle(color: muted))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, input.text.trim()), child: material.Text('Создать', style: TextStyle(color: teal))),
        ],
      ),
    );
    input.dispose();
    if (name != null && name.isNotEmpty) {
      if (!chats.containsKey(name)) setState(() => chats[name] = []);
      await _saveChats();
      openChat(name);
    }
  }

  Future<void> _createGroup() async {
    final nameController=TextEditingController();
    final selected=<String>{};
    final result=await showDialog<Map<String,dynamic>>(context:context,builder:(dialog)=>StatefulBuilder(builder:(dialog,refresh)=>AlertDialog(
      backgroundColor:surface,title:material.Text('Новая группа',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
      content:material.SizedBox(width:double.maxFinite,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:nameController,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(hintText:'Название группы',hintStyle:TextStyle(color:muted,fontSize:10))),
        const material.SizedBox(height:10),Align(alignment:Alignment.centerLeft,child:material.Text('Добавить участников',style:TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w700))),
        material.SizedBox(height:220,child:ListView(children:chats.keys.map((person)=>CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,activeColor:teal,value:selected.contains(person),title:material.Text(person,style:TextStyle(color:ink,fontSize:10)),onChanged:(v)=>refresh((){if(v==true)selected.add(person);else selected.remove(person);}))).toList())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,{'name':nameController.text.trim(),'members':selected.toList()}),child:material.Text('Создать',style:TextStyle(color:teal)))],
    )));
    nameController.dispose();
    if(result==null)return;
    final groupName=(result['name'] as String).trim();
    final members=List<String>.from(result['members'] as List);
    if(groupName.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Укажите название группы.')));return;}
    if(chats.containsKey(groupName)){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Чат с таким названием уже существует.')));return;}
    setState((){chats[groupName]=['Группа создана на этом устройстве.'];groupMembers[groupName]=members;});
    await _saveChats();if(mounted)openChat(groupName);
  }
  Future<void> _shareStory() async {
    final kind=await showModalBottomSheet<String>(
      context:context,backgroundColor:surface,
      shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),
      builder:(sheet)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
        material.Padding(padding:const EdgeInsets.all(14),child:material.Text('Добавить историю',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),
        ListTile(leading:Icon(Icons.photo_outlined,color:teal),title:material.Text('Фото',style:TextStyle(color:ink,fontSize:11)),onTap:()=>Navigator.pop(sheet,'photo')),
        ListTile(leading:Icon(Icons.videocam_outlined,color:teal),title:material.Text('Видео',style:TextStyle(color:ink,fontSize:11)),onTap:()=>Navigator.pop(sheet,'video')),
        ListTile(leading:Icon(Icons.wifi_tethering,color:teal),title:material.Text('Прямая трансляция',style:TextStyle(color:ink,fontSize:11)),onTap:()=>Navigator.pop(sheet,'live')),
      ])),
    );
    if(kind==null)return;
    if(kind=='live'){
      await showDialog<void>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Прямая трансляция',style:TextStyle(color:ink,fontSize:14)),content:material.Text('Для настоящего эфира и зрителей нужен сервер видеотрансляций. Он пока не подключён.',style:TextStyle(color:muted,fontSize:11)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Понятно',style:TextStyle(color:teal)))]));
      return;
    }
    try{
      final result=await FilePicker.platform.pickFiles(type:kind=='video'?FileType.video:FileType.image,allowMultiple:false);
      if(result==null||result.files.single.path==null)return;
      final source=File(result.files.single.path!);
      final dir=await getApplicationDocumentsDirectory();
      final folder=Directory('${dir.path}/efir_stories');
      await folder.create(recursive:true);
      final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):(kind=='video'?'.mp4':'.jpg');
      final target=File('${folder.path}/my_story_${DateTime.now().millisecondsSinceEpoch}$ext');
      await source.copy(target.path);
      final prefs=await SharedPreferences.getInstance();
      await prefs.setString('efir_my_story_path_v1',target.path);
      if(!mounted)return;
      setState(()=>myStoryPath=target.path);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('История добавлена на этом устройстве. Публикация для других пользователей появится после подключения сервера.')));
    }catch(e){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Не удалось добавить историю.')));
      debugPrint('Story save: $e');
    }
  }

  Future<void> _inviteFriend() async {
    try {
      await Share.share(
        'Привет! Приглашаю тебя в «Эфир» — приложение для музыки, подкастов и общения. Будем на связи! 🎵',
        subject: 'Приглашение в Эфир',
      );
    } catch (e) {
      debugPrint('Эфир invite: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: material.Text('Не удалось открыть меню отправки приглашения.')),
      );
    }
  }

  Future<void> _openPhoneContacts() async {
    try {
      final granted = await FlutterContacts.requestPermission(readonly: true);
      if (!granted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: material.Text('Разрешите доступ к контактам, чтобы выбрать знакомых.')),
        );
        return;
      }
      final phoneContacts = await FlutterContacts.getContacts(withProperties: true);
      if (!mounted) return;
      String contactQuery = '';
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: surface,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
        builder: (sheetContext) => StatefulBuilder(
          builder: (sheetContext, refresh) {
            final q = contactQuery.trim().toLowerCase();
            final visible = phoneContacts.where((contact) {
              final name = contact.displayName.toLowerCase();
              final phone = contact.phones.map((p) => p.number).join(' ').toLowerCase();
              return q.isEmpty || name.contains(q) || phone.contains(q);
            }).toList();
            return SafeArea(
              child: material.SizedBox(
                height: MediaQuery.of(sheetContext).size.height * .78,
                child: Column(children: [
                  material.Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                    child: Row(children: [
                      material.Expanded(child: material.Text('Контакты телефона', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700))),
                      IconButton(onPressed: () => Navigator.pop(sheetContext), icon: Icon(Icons.close, color: muted, size: 19)),
                    ]),
                  ),
                  material.Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                    child: TextField(
                      onChanged: (value) => refresh(() => contactQuery = value),
                      style: TextStyle(color: ink, fontSize: 11),
                      decoration: InputDecoration(
                        prefixIcon: Icon(Icons.search, color: muted, size: 17),
                        hintText: 'Поиск по имени или номеру',
                        hintStyle: TextStyle(color: muted, fontSize: 10),
                        filled: true, fillColor: tile, isDense: true,
                        border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                      ),
                    ),
                  ),
                  material.Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                    child: material.Text('Выберите контакт, чтобы добавить его в список чатов.', style: TextStyle(color: muted, fontSize: 9)),
                  ),
                  material.Expanded(
                    child: visible.isEmpty
                      ? Center(child: material.Text(phoneContacts.isEmpty ? 'В телефонной книге нет контактов.' : 'Ничего не найдено.', style: TextStyle(color: muted, fontSize: 11)))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final contact = visible[index];
                            final name = contact.displayName.trim().isEmpty ? 'Контакт' : contact.displayName.trim();
                            final phone = contact.phones.isNotEmpty ? contact.phones.first.number : '';
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(radius: 19, backgroundColor: tile, child: Glyph('user', color: teal, size: 17)),
                              title: material.Text(name, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600)),
                              subtitle: material.Text(phone.isEmpty ? 'Номер не указан' : phone, style: TextStyle(color: muted, fontSize: 9)),
                              trailing: TextButton(
                                onPressed: () {
                                  final chatName = chats.containsKey(name) && phone.isNotEmpty ? '$name · $phone' : name;
                                  setState(() => chats.putIfAbsent(chatName, () => ['Контакт добавлен из телефонной книги. Переписка пока доступна только на этом устройстве.']));
                                  _saveChats();
                                  Navigator.pop(sheetContext);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: material.Text('Контакт добавлен. Для переписки с другом понадобится подключить сервер.')),
                                  );
                                },
                                child: material.Text('Добавить', style: TextStyle(color: teal, fontSize: 10, fontWeight: FontWeight.w700)),
                              ),
                            );
                          },
                        ),
                  ),
                ]),
              ),
            );
          },
        ),
      );
    } catch (e) {
      debugPrint('Эфир contacts: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: material.Text('Не удалось открыть контакты телефона.')),
      );
    }
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'contact': _openPhoneContacts(); break;
      case 'invite': _inviteFriend(); break;
      case 'new': _newChat(); break;
    }
  }

  Widget _filter(String label, int value) => GestureDetector(
    onTap: () => setState(() => filter = value),
    child: Container(
      margin: const EdgeInsets.only(right: 7),
      padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
      decoration: BoxDecoration(
        color: filter == value ? const Color(0xFFD0D9DD) : tile,
        borderRadius: BorderRadius.circular(18),
      ),
      child: material.Text(label, style: TextStyle(color: ink, fontSize: 9)),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final visibleChats = chats.keys.where((name) {
      final isGroup=groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music';
      if (filter == 1 && isGroup) return false;
      if (filter == 2 && !isGroup) return false;
      final last = chats[name]!.isEmpty ? '' : chats[name]!.last;
      return q.isEmpty || name.toLowerCase().contains(q) || last.toLowerCase().contains(q);
    }).toList()..sort((a,b){final ap=pinnedChats.contains(a),bp=pinnedChats.contains(b);return ap==bp?0:(ap?-1:1);});

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 84),
          children: [
            material.Padding(padding:const EdgeInsets.fromLTRB(18,10,14,12),child:Row(children:[
              if(selectedChats.isEmpty)material.Padding(padding:EdgeInsets.only(right:10),child(InkWell(onTap:_shareStory,borderRadius:BorderRadius.circular(28),child:Column(mainAxisSize:MainAxisSize.min,children:[Container(width:42,height:42,decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:teal,width:2),color:tile),child:myStoryPath!=null&&File(myStoryPath!).existsSync()&&!RegExp(r'\.(mp4|mov|m4v|webm)$',caseSensitive:false).hasMatch(myStoryPath!)?ClipOval(child:Image.file(File(myStoryPath!),fit:BoxFit.cover,width:42,height:42)):Icon(myStoryPath!=null?Icons.play_arrow_rounded:Icons.add_a_photo_outlined,color:teal,size:20),material.SizedBox(height:3),material.Text('История',style:TextStyle(color:teal,fontSize:8,fontWeight:FontWeight.w700))]))))
              else IconButton(tooltip:'Снять выделение',onPressed:()=>setState(()=>selectedChats.clear()),icon:Icon(Icons.close,color:muted,size:21)),
              material.Expanded(child:material.Text(selectedChats.isEmpty?'Чаты':'Выбрано: ${selectedChats.length}',style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w700))),
              if(selectedChats.isNotEmpty)...[
                IconButton(tooltip:'Прочитано',onPressed:()=>_setSelectedRead(true),icon:Icon(Icons.mark_email_read_outlined,color:teal,size:21)),
                IconButton(tooltip:'Закрепить / открепить',onPressed:_toggleSelectedPin,icon:Icon(Icons.push_pin_outlined,color:teal,size:21)),
                IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedChats,icon:Icon(Icons.delete_outline,color:Colors.redAccent,size:21)),
                PopupMenuButton<String>(onSelected:(v){if(v=='all')setState(()=>selectedChats.addAll(visibleChats));if(v=='unread')_setSelectedRead(false);if(v=='clear')_clearSelectedHistories();},itemBuilder:(_)=>[PopupMenuItem(value:'all',child:material.Text('Выбрать все')),PopupMenuItem(value:'unread',child:material.Text('Отметить непрочитанным')),PopupMenuItem(value:'clear',child:material.Text('Очистить историю'))]),
              ]else ...[
                IconButton(tooltip:'Создать группу',onPressed:_createGroup,icon:Icon(Icons.group_add_outlined,color:teal,size:22)),
              ],
            ])),
            material.Padding(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
              child: TextField(
                controller: searchController,
                onChanged: (value) => setState(() => query = value),
                style: TextStyle(color: ink, fontSize: 11),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, color: muted, size: 18),
                  hintText: 'Поиск по чатам',
                  hintStyle: TextStyle(color: muted, fontSize: 10),
                  filled: true,
                  fillColor: surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    icon: Icon(Icons.close, color: muted, size: 16),
                    onPressed: () { searchController.clear(); setState(() => query = ''); },
                  ),
                ),
              ),
            ),
            material.Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Row(children: [_filter('Все', 0), _filter('Личные', 1), _filter('Группы', 2)]),
            ),
            if (visibleChats.isEmpty)
              material.Padding(
                padding: const EdgeInsets.only(top: 42),
                child: Center(child: material.Text('Чаты не найдены', style: TextStyle(color: muted, fontSize: 11))),
              )
            else
              ...visibleChats.map((name) {
                final isSelected=selectedChats.contains(name);
                return InkWell(
                  onLongPress:()=>_toggleChatSelection(name),
                  onTap: () => selectedChats.isNotEmpty?_toggleChatSelection(name):openChat(name),
                  child: Container(
                    decoration:BoxDecoration(color:isSelected?teal.withOpacity(.12):Colors.transparent,border:Border(bottom:BorderSide(color:line.withOpacity(.45),width:.5))),
                    child:material.Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 9),
                    child: Row(children: [
                      if(selectedChats.isNotEmpty)material.Padding(padding:const EdgeInsets.only(right:8),child:Icon(isSelected?Icons.check_circle:Icons.radio_button_unchecked,color:isSelected?teal:muted,size:20)),
                      ClipOval(child:material.SizedBox(width:42,height:42,child:Stack(fit:StackFit.expand,children:[Image.asset(['assets/mountain_cover.jpg','assets/chill_morning.jpg','assets/deep_vibes.jpg'][name.hashCode.abs()%3],fit:BoxFit.cover,errorBuilder:(_,__,___)=>ColoredBox(color:tile,child:Icon((groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music')?Icons.groups_rounded:Icons.person,color:teal))),if(groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music')Align(alignment:Alignment.bottomRight,child:Container(padding:EdgeInsets.all(2),decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:Icon(Icons.groups_rounded,color:Colors.white,size:10)))]))),
                      const material.SizedBox(width: 11),
                      material.Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children:[if(pinnedChats.contains(name))material.Padding(padding:const EdgeInsets.only(right:5),child:Icon(Icons.push_pin,color:teal,size:11)),material.Expanded(child:material.Text(name,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700),maxLines:1,overflow:TextOverflow.ellipsis))]),
                          const material.SizedBox(height: 4),
                          material.Text(chats[name]!.isEmpty ? '' : chats[name]!.last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 9)),
                        ],
                      )),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        material.Text(chats[name]!.isEmpty?'':'Сейчас', style: TextStyle(color: muted, fontSize: 8)),
                        if ((unreadCounts[name]??0)>0) Container(
                          margin: const EdgeInsets.only(top: 5),padding:const EdgeInsets.symmetric(horizontal:5,vertical:2),
                          decoration: BoxDecoration(color: teal, borderRadius:BorderRadius.circular(10)),
                          child: material.Text((unreadCounts[name]??0).toString(), style: const TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ]),
                    ]),
                  ),
                  ),
                );
              }),
          ],
        ),
        material.Positioned(
          right: 18,
          bottom: 14,
          child: PopupMenuButton<String>(
            onSelected: _onMenuSelected,
            color: surface,
            elevation: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            offset: const Offset(0, -8),
            itemBuilder: (context) => [
              PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.chat_bubble_outline, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Новый чат', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'contact', child: Row(children: [Icon(Icons.contacts_outlined, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Добавить контакт', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'invite', child: Row(children: [Icon(Icons.person_add_alt_1_outlined, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Пригласить друга', style: TextStyle(color: ink, fontSize: 11))])),
            ],
            child: Container(
              width: 54, height: 54,
              decoration: BoxDecoration(color: teal, shape: BoxShape.circle, boxShadow: [
                BoxShadow(color: ink.withOpacity(.18), blurRadius: 12, offset: const Offset(0, 5)),
              ]),
              child: const Icon(Icons.add_rounded, color: Colors.white, size: 27),
            ),
          ),
        ),
      ],
    );
  }
}

class ChatPage extends StatefulWidget {
  final String name;
  final List<String> messages;
  final ValueChanged<String> onSend;
  final VoidCallback? onChanged;
  const ChatPage({super.key, required this.name, required this.messages, required this.onSend, this.onChanged});
  @override
  State<ChatPage> createState() => _ChatPageState2();
}

class _ChatPageState2 extends State<ChatPage> {
  final input = TextEditingController();
  final Map<int, String> reactions = {};
  String? replyTo;
  int? pinnedIndex;
  bool mutedChat = false, compactMode = false;
  final Set<int> selectedMessages=<int>{};

  String get _settingsKey => 'efir_chat_settings_' + widget.name.hashCode.toString();

  @override
  void initState() { super.initState(); _loadSettings(); }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      pinnedIndex = prefs.getInt(_settingsKey + '_pin');
      mutedChat = prefs.getBool(_settingsKey + '_muted') ?? false;
      compactMode = prefs.getBool(_settingsKey + '_compact') ?? false;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (pinnedIndex == null) { await prefs.remove(_settingsKey + '_pin'); }
    else { await prefs.setInt(_settingsKey + '_pin', pinnedIndex!); }
    await prefs.setBool(_settingsKey + '_muted', mutedChat);
    await prefs.setBool(_settingsKey + '_compact', compactMode);
  }

  @override
  void dispose() { input.dispose(); super.dispose(); }

  void _changed() => widget.onChanged?.call();

  Future<void> _comingSoon(String title, String description) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: material.Text(title, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text(description, style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
          const material.SizedBox(height: 12),
          Row(children: [Icon(Icons.info_outline, color: teal, size: 16), const material.SizedBox(width: 7), material.Text('Функция появится после подключения сервера.', style: TextStyle(color: teal, fontSize: 9))]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: material.Text('Понятно', style: TextStyle(color: teal)))],
      ),
    );
  }

  Future<void> _openChatTools() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(15), child: material.Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'search', Icons.search, 'Поиск по переписке'),
        _actionTile(sheet, 'archive', Icons.archive_outlined, 'Архивировать чат'),
        _actionTile(sheet, 'group', Icons.group_add_outlined, 'Добавить участников'),
        _actionTile(sheet, 'media', Icons.photo_library_outlined, 'Общие фото и файлы'),
        _actionTile(sheet, 'privacy', Icons.lock_outline, 'Приватность и безопасность'),
        _actionTile(sheet, 'export', Icons.ios_share, 'Экспорт переписки'),
      ])),
    );
    if (!mounted || choice == null) return;
    const descriptions = {
      'search': ['Поиск по переписке', 'Здесь будет поиск сообщений, ссылок и файлов внутри этого чата.'],
      'archive': ['Архив чатов', 'Архивирование и восстановление чатов появится в следующем этапе. Пока переписка остаётся в общем списке.'],
      'group': ['Участники чата', 'Добавление участников и управление группой требует серверной авторизации.'],
      'media': ['Общие медиафайлы', 'Здесь будут собраны отправленные фотографии, видео, документы и ссылки.'],
      'privacy': ['Приватность и безопасность', 'Настройки блокировки, шифрования, скрытия статуса и управления сеансами подключатся вместе с сервером.'],
      'export': ['Экспорт переписки', 'Экспорт истории чата будет доступен после завершения формата хранения сообщений.'],
    };
    final data = descriptions[choice]!;
    await _comingSoon(data[0], data[1]);
  }

  Future<void> _voiceMessagePlaceholder() async {
    await _comingSoon('Голосовые сообщения', 'Кнопка записи будет находиться здесь. Для полноценной отправки голосовых сообщений нужны запись аудио, разрешение микрофона и серверная доставка собеседнику.');
  }

  Future<void> _callPlaceholder(bool video) async {
    await _comingSoon(video ? 'Видеозвонок' : 'Аудиозвонок', 'Интерфейс звонка предусмотрен, но соединение между пользователями требует сигнального сервера и WebRTC. Сейчас звонок не будет инициирован.');
  }

  Future<void> _attachmentOptions() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(14), child: material.Text('Прикрепить', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'file', Icons.insert_drive_file_outlined, 'Документ'),
        _actionTile(sheet, 'photo', Icons.photo_outlined, 'Фото'),
        _actionTile(sheet, 'video', Icons.videocam_outlined, 'Видео'),
        _actionTile(sheet, 'location', Icons.location_on_outlined, 'Геопозиция'),
        _actionTile(sheet, 'music', Icons.music_note_outlined, 'Музыка'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'file') { await _attachFile(); return; }
    final labels = {'photo':'Отправка фото', 'video':'Отправка видео', 'location':'Геопозиция', 'music':'Отправка музыки'};
    await _comingSoon(labels[choice]!, 'Этот тип вложений появится после подключения загрузки медиа. Пока можно прикрепить документ с устройства.');
  }

  void _send() {
    final value = input.text.trim();
    if (value.isEmpty) return;
    widget.onSend('Вы: ' + (replyTo == null ? value : '↪ Ответ на: ' + replyTo! + '\n' + value));
    input.clear();
    setState(() => replyTo = null);
    _changed();
  }

  Future<void> _attachFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(withData: false);
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final size = file.size > 0 ? ' · ' + (file.size / 1024).toStringAsFixed(0) + ' КБ' : '';
      final path = file.path == null ? '' : '\n' + file.path!;
      widget.onSend('Вы: 📎 ' + file.name + size + path);
      _changed();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: material.Text('Не удалось прикрепить файл.')));
      debugPrint('Эфир chat attachment: $e');
    }
  }

  Widget _actionTile(BuildContext sheet, String value, IconData icon, String title) => ListTile(
    dense: true, leading: Icon(icon, color: teal, size: 19),
    title: material.Text(title, style: TextStyle(color: ink, fontSize: 11)),
    onTap: () => Navigator.pop(sheet, value),
  );

  void _toggleMessageSelection(int index){
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final count=selectedMessages.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:material.Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:material.Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true){
      final indices=selectedMessages.toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final i in indices){if(i>=0&&i<widget.messages.length)widget.messages.removeAt(i);}
        selectedMessages.clear();reactions.clear();pinnedIndex=null;
      });
      await _saveSettings();_changed();
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(14), child: material.Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
        _actionTile(sheet, 'forward', Icons.forward_rounded, 'Переслать'),
        _actionTile(sheet, 'react', Icons.add_reaction_outlined, 'Поставить реакцию'),
        _actionTile(sheet, 'pin', Icons.push_pin_outlined, pinnedIndex == index ? 'Открепить' : 'Закрепить'),
        _actionTile(sheet, 'delete', Icons.delete_outline, 'Удалить'),
      ])),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'reply': setState(() => replyTo = message.split('\n').last); break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: message));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: material.Text('Текст скопирован')));
        break;
      case 'edit':
        final controller = TextEditingController(text: message);
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: material.Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: material.Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: material.Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty) { setState(() => widget.messages[index] = edited); _changed(); }
        break;
      case 'forward': await Share.share(message, subject: 'Сообщение из Эфира'); break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: material.Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: material.Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null) setState(() => reactions[index] = emoji);
        break;
      case 'pin': setState(() => pinnedIndex = pinnedIndex == index ? null : index); await _saveSettings(); break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: material.Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: material.Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const material.Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true) {
          setState(() {
            widget.messages.removeAt(index); reactions.remove(index);
            if (pinnedIndex == index) pinnedIndex = null;
            else if (pinnedIndex != null && pinnedIndex! > index) pinnedIndex = pinnedIndex! - 1;
          });
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: material.Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: material.Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) { setState(() => mutedChat = v); refresh(() {}); _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: material.Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) { setState(() => compactMode = v); refresh(() {}); _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const material.Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: material.Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: material.Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: material.Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const material.Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true) { setState(() { widget.messages.clear(); pinnedIndex = null; reactions.clear(); }); await _saveSettings(); _changed(); if (mounted) Navigator.pop(sheet); }
          }),
          const Divider(height: 18),
          material.Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: material.Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: material.Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: material.Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: material.Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          material.Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(backgroundColor: bg, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text(widget.name, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
          material.Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:material.Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages.addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.toList()..sort();await Clipboard.setData(ClipboardData(text:ids.map((i)=>widget.messages[i]).join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Выбранные сообщения скопированы')));},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:(){final ids=selectedMessages.toList()..sort();Share.share(ids.map((i)=>widget.messages[i]).join('\\n'));},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск', onPressed: () => _comingSoon('Поиск по переписке', 'Здесь появится поиск сообщений по тексту, датам и вложениям.'), icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: material.Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: material.Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Column(children: [
        if (pinned != null) Material(color: tile, child: material.Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const material.SizedBox(width: 8),
          material.Expanded(child: material.Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        material.Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),material.SizedBox(width:7),material.Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_){setState((){widget.messages.removeAt(index);selectedMessages.clear();reactions.clear();pinnedIndex=null;});_saveSettings();_changed();},
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index):null,
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Container(
                  constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.78),
                  margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                  decoration:BoxDecoration(color:selected?teal.withOpacity(.22):tile,borderRadius:BorderRadius.circular(13),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null)),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                    Align(alignment:Alignment.centerLeft,child:material.Text(message,style:TextStyle(color:ink,fontSize:compactMode?10:11))),
                    if(reactions.containsKey(index))material.Padding(padding:const EdgeInsets.only(top:4),child:material.Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                  ]),
                ),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const material.SizedBox(width:8),material.Expanded(child:material.Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:material.Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const material.SizedBox(width: 8),
          material.Expanded(child: material.Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        material.Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          material.Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, style: TextStyle(color: ink, fontSize: 11),
            decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
            onSubmitted: (_) => _send())),
          const material.SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onAccountSettings,onAuthors,onCompanies,onFinance;
 ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onAccountSettings,required this.onAuthors,required this.onCompanies,required this.onFinance});
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.fromLTRB(18,12,18,24),children:[
  Center(child:ClipOval(child:Cover('assets/mountain_cover.jpg',size:76,radius:50))),material.SizedBox(height:8),
  Center(child:material.Text('Eugeni Che',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Center(child:material.Text('● В сети',style:TextStyle(color:teal,fontSize:9))),
  material.SizedBox(height:20),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[_stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей')]),
  Section('МОЯ БИБЛИОТЕКА'),
  _menu('list','Мои плейлисты',onPlaylists),
  _menu('heart','Избранное',onPlaylists),
  Section('МОЙ КОНТЕНТ'),
  _menu('shorts','Мои Shorts',onStudio),
  _menu('music','Моя музыка',onStudio),
  _menu('mic','Мои подкасты',onStudio),
  _menu('group','Мои группы и чаты',onStudio),
  Section('АВТОРЫ'),
  _menu('mic','Кабинет автора',onAuthors),
  Section('КОМПАНИИ'),
  _menu('business','Кабинет компании',onCompanies),
  Section('ФИНАНСЫ И ЗАРАБОТОК'),
  _menu('wallet','Доходы и выплаты',onFinance),
  Section('СТУДИЯ'),
  _menu('compose','Общие инструменты студии',onStudio),
  Section('НАСТРОЙКИ'),
  _menu('settings','Настройки сервисов',onSettings),
  _menu('lock','Аккаунт и безопасность',onAccountSettings),
  _menu('shorts','Настройки Shorts',onShortsSettings),
  Section('О ПРИЛОЖЕНИИ'),
  _menu('info','О приложении',onSettings),
 ]);
 Widget _stat(String n,String t)=>Column(children:[material.Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700)),material.Text(t,style:TextStyle(color:muted,fontSize:9))]);
 Widget _menu(String i,String t,VoidCallback f)=>InkWell(onTap:f,child:material.Padding(padding:EdgeInsets.symmetric(vertical:10,horizontal:3),child:Row(children:[Glyph(i,color:teal,size:16),material.SizedBox(width:13),material.Expanded(child:material.Text(t,style:TextStyle(color:ink,fontSize:10.5))),Glyph('chevron',color:muted,size:13)])));
}

class EfirStudioPage extends StatefulWidget{
 const EfirStudioPage({super.key});
 @override State<EfirStudioPage> createState()=>_EfirStudioPageState();
}
class _EfirStudioPageState extends State<EfirStudioPage>{
 final List<Map<String,dynamic>> drafts=[];
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try{
   final p=await SharedPreferences.getInstance();
   final raw=p.getString('efir_studio_drafts_v1');
   if(raw!=null){final data=jsonDecode(raw) as List;drafts.addAll(data.map((e)=>Map<String,dynamic>.from(e as Map)));}
  }catch(e){debugPrint('Studio drafts read: $e');}
  if(mounted)setState((){});
 }
 Future<void> _saveDraft(Map<String,dynamic> draft) async {
  drafts.insert(0,draft);
  final p=await SharedPreferences.getInstance();
  await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
  if(mounted)setState((){});
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:material.Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')material.Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:material.Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)material.Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:material.Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:material.Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>material.Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  material.SizedBox(width:10),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),material.SizedBox(height:3),material.Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  material.Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)material.Padding(padding:EdgeInsets.only(top:20),child:material.Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:material.Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:material.Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    material.Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    material.SizedBox(height:5),material.Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
   ])),
   Section('ИНСТРУМЕНТЫ АВТОРА'),
   _tile('shorts','Создать Shorts','Выбрать видео и сохранить черновик',()=>_createDraft('Shorts')),
   _tile('music','Продвижение музыки','Релизы, треки и плейлисты',()=>_createDraft('Музыка')),
   _tile('mic','Продвижение подкаста','Выпуски и спонсорские интеграции',()=>_createDraft('Подкасты')),
   _tile('group','Группы и чаты','Сообщества и рекламные размещения',()=>_createDraft('Группы и чаты')),
   Section('КАБИНЕТ РЕКЛАМОДАТЕЛЯ'),
   _tile('compose','Создать рекламную кампанию','Подготовить размещение и бюджет',()=>_createDraft('Реклама',advertiser:true)),
   _tile('list','Мои кампании','Черновики и подготовленные заявки',_showDrafts),
   Section('ПЛАТЕЖИ И МОНЕТИЗАЦИЯ'),
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Glyph('info',color:teal,size:17),material.SizedBox(width:8),material.Expanded(child:material.Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    material.SizedBox(height:5),material.Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
   ])),
  ]),
 );
}

class ShortsSettingsPage extends StatefulWidget{
 const ShortsSettingsPage({super.key});
 @override State<ShortsSettingsPage> createState()=>_ShortsSettingsPageState();
}
class _ShortsSettingsPageState extends State<ShortsSettingsPage>{
 final Map<String,bool> values={'shorts_autoplay':true,'shorts_wifi_only':false,'shorts_data_saver':false,'shorts_recommendations':true,'shorts_comments':true,'shorts_notifications':true};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  setState(()=>values[key]=v);
  final p=await SharedPreferences.getInstance();
  await p.setBool('efir_'+key,v);
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:material.Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    _toggle('shorts_autoplay','Автоматическое воспроизведение','Для будущей видеоленты'),
    _toggle('shorts_wifi_only','Только по Wi-Fi','Не загружать видео через мобильную сеть'),
    _toggle('shorts_data_saver','Экономия трафика','Предпочитать уменьшенное качество видео'),
   ])),
   Section('ЛЕНТА И РЕКОМЕНДАЦИИ'),
   CardSurface(child:_toggle('shorts_recommendations','Персональные рекомендации','Учитывать интересы при подборе видео')),
   Section('ОБЩЕНИЕ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    _toggle('shorts_comments','Разрешить комментарии','Настройка для будущих публикаций'),
    _toggle('shorts_notifications','Уведомления Shorts','Новые реакции и комментарии'),
   ])),
   material.Padding(padding:EdgeInsets.only(top:12),child:material.Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
  ]),
 );
}

class SettingsPage extends StatefulWidget{
 final ValueChanged<int> onTabChanged;
 final AudioPlayer audio;
 SettingsPage({super.key,required this.audio,required this.onTabChanged});
 @override State<SettingsPage> createState()=>_SettingsPageState();
}
class _SettingsPageState extends State<SettingsPage>{
  bool _checkingUpdates=false;
  Future<void> _checkUpdates() async {
    if(_checkingUpdates)return;
    setState(()=>_checkingUpdates=true);
    try {
      await ShorebirdUpdater.checkForUpdates();
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:material.Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
  }
  Future<void> _chooseStartTab() async {
    const labels=['Музыка','Подкасты','Shorts','Чаты','Профиль'];
    final choice=await showDialog<int>(context:context,builder:(d)=>SimpleDialog(backgroundColor:surface,title:material.Text('Главный экран при запуске',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),children:List.generate(labels.length,(i)=>SimpleDialogOption(onPressed:()=>Navigator.pop(d,i),child:Row(children:[Icon(efirStartTab==i?Icons.radio_button_checked:Icons.radio_button_off,color:efirStartTab==i?teal:muted,size:18),material.SizedBox(width:10),material.Text(labels[i],style:TextStyle(color:ink,fontSize:11))])))));
    if(choice==null)return;
    final p=await SharedPreferences.getInstance();await p.setInt('efir_start_tab',choice);efirStartTab=choice;
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('При следующем запуске откроется раздел «${labels[choice]}»')));
  }
  Future<void> chooseTheme(int i) async {applyPalette(i,selectedAccent);await savePalette();if(mounted)setState((){});}
  Future<void> chooseAccent(int i) async {applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});}
  Future<void> chooseWallpaper() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
    if(result==null||result.files.single.path==null)return;
    final source=File(result.files.single.path!);
    final directory=await getApplicationDocumentsDirectory();
    final folder=Directory('${directory.path}/wallpapers');
    await folder.create(recursive:true);
    final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
    final saved=await source.copy('${folder.path}/efir_wallpaper$ext');
    setState(()=>wallpaperPath=saved.path);
    await saveAppearance();
  }
  Future<void> setSleepTimer(Duration? duration) async {
    efirSleepTimer?.cancel();efirSleepTimer=null;
    if(duration==null){efirSleepLabel='Выключен';}else{
      efirSleepLabel='Через ${duration.inMinutes} мин.';
      efirSleepTimer=Timer(duration,()async{await widget.audio.pause();efirSleepTimer=null;efirSleepLabel='Выключен';if(mounted)setState((){});});
    }
    if(mounted)setState((){});
  }
  Future<void> resetAppearance() async {
    applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;interfaceTextScale=1.0;cardCornerRadius=12;
    await savePalette();await saveAppearance();if(mounted)setState((){});
  }
  Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged){
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[material.Expanded(child:material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),material.Text(value,style:TextStyle(color:muted,fontSize:9))]),
      Slider(value:v.clamp(min,max).toDouble(),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
    ]);
  }
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки и оформление',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Row(children:[CircleAvatar(radius:22,backgroundColor:tile,child:Glyph('user',color:teal,size:19)),material.SizedBox(width:10),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Эфир',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),material.Text('Настрой приложение под себя',style:TextStyle(color:muted,fontSize:9))])),Glyph('settings',color:teal,size:18)])),

   Section('НАСТРОЙКА ЗАПУСКА'),
   CardSurface(child:ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('music',color:teal,size:18),title:material.Text('Главный экран при входе',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text('Сейчас: '+['Музыка','Подкасты','Shorts','Чаты','Профиль'][efirStartTab],style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseStartTab)),
   Section('СЕРВИСЫ ЭФИРА'),
   _settingsLink(c,'music','Музыка и подкасты','Настройки музыкального сервиса',EfirPlaybackSettingsPage(audio:widget.audio)),
   _settingsLink(c,'shorts','Shorts','Просмотр, лента и комментарии',const ShortsSettingsPage()),
   _settingsLink(c,'chat','Чаты','Настройки общения и сообщений',const EfirChatServiceSettingsPage()),
   _settingsLink(c,'bell','Уведомления','События всех сервисов',const EfirNotificationSettingsPage()),
   _settingsLink(c,'download','Данные и память','Хранилище, кэш и загрузки',const EfirStorageSettingsPage()),
   Section('ОБНОВЛЕНИЕ ПРИЛОЖЕНИЯ'),
   CardSurface(child:ListTile(
    contentPadding:EdgeInsets.zero,
    leading:Glyph('download',color:teal,size:19),
    title:material.Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    subtitle:material.Text('Загрузка без прерывания музыки',style:TextStyle(color:muted,fontSize:9)),
    trailing:_checkingUpdates?material.SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Icon(Icons.system_update_alt_rounded,color:teal,size:19),
    onTap:_checkingUpdates?null:_checkUpdates,
   )),
   Section('ТЕМА ПРИЛОЖЕНИЯ'),
   ...List.generate(themeNames.length,(i)=>GestureDetector(onTap:()=>chooseTheme(i),child:Container(margin:EdgeInsets.only(bottom:8),padding:EdgeInsets.all(11),decoration:BoxDecoration(color:themePalettes[i][1],borderRadius:BorderRadius.circular(12),border:Border.all(color:selectedTheme==i?teal:themePalettes[i][5],width:selectedTheme==i?2:1)),child:Row(children:[
    Container(width:48,height:34,decoration:BoxDecoration(color:themePalettes[i][0],borderRadius:BorderRadius.circular(7)),child:Center(child:Container(width:29,height:5,decoration:BoxDecoration(color:accentColors[selectedAccent],borderRadius:BorderRadius.circular(4))))),
    material.SizedBox(width:11),material.Expanded(child:material.Text(themeNames[i],style:TextStyle(color:themePalettes[i][3],fontSize:12,fontWeight:FontWeight.w700))),
    if(selectedTheme==i)Glyph('check',color:teal,size:18) else Glyph('chevron',color:themePalettes[i][4],size:15)
   ])))),
   Section('ЦВЕТ АКЦЕНТА'),
   Wrap(spacing:13,runSpacing:12,children:List.generate(accentColors.length,(i)=>GestureDetector(onTap:()=>chooseAccent(i),child:Container(width:38,height:38,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?Glyph('check',color:Colors.white,size:17):null)))),
   Section('ОБОИ И ФОН'),
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.file(File(wallpaperPath!),height:112,width:double.infinity,fit:BoxFit.cover)) else Container(height:82,width:double.infinity,decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(9)),child:Center(child:Glyph('music',color:teal,size:27))),
    material.SizedBox(height:8),Row(children:[material.Expanded(child:material.Text(wallpaperPath==null?'Используется фон выбранной темы':'Собственные обои',style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:chooseWallpaper,child:material.Text('Выбрать',style:TextStyle(color:teal,fontSize:10)))]),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{setState(()=>wallpaperPath=null);await saveAppearance();},child:material.Text('Убрать обои',style:TextStyle(color:muted,fontSize:9)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
   ])),
   Section('НАСТРОЙКА ИНТЕРФЕЙСА'),
   CardSurface(child:Column(children:[
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ])),
   Section('РЕДАКТОР ПРИЛОЖЕНИЯ'),
   CardSurface(child:ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('settings',color:teal,size:18),title:material.Text('Открыть редактор',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:material.Text('Каталог, блоки и названия',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirEditorPage())))),
   Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('eq',color:teal,size:17),title:material.Text('Громкость плеера',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Отдельная настройка громкости музыки',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:13),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(context,snapshot)=>Slider(value:(snapshot.data??1).clamp(0,1).toDouble(),onChanged:(v)=>widget.audio.setVolume(v),activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Готово',style:TextStyle(color:teal)))]))),
    Divider(color:line,height:1),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('clock',color:teal,size:17),title:material.Text('Таймер сна',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Остановка: '+efirSleepLabel,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:13),onTap:()=>showModalBottomSheet(context:c,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Остановить музыку через',style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),...([15,30,45,60,90].map((m)=>ListTile(title:material.Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);}))),ListTile(title:material.Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})])))),
   ])),
   material.SizedBox(height:12),OutlinedButton.icon(onPressed:resetAppearance,icon:Glyph('check',color:teal,size:15),label:material.Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
   material.SizedBox(height:8),material.Text('Тема, обои, размер текста и скругления сохраняются на устройстве и применяются ко всем экранам.',style:TextStyle(color:muted,fontSize:10,height:1.45))
  ]),bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>material.Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:material.Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);

enum EfirBusinessKind { author, company }

class EfirAccountSecurityHubPage extends StatelessWidget {
 const EfirAccountSecurityHubPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Аккаунт и безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ЛИЧНЫЙ АККАУНТ'),_settingsLink(c,'user','Данные аккаунта','Имя и информация о профиле',const EfirAccountSettingsPage()),
  Section('ЗАЩИТА И КОНФИДЕНЦИАЛЬНОСТЬ'),_settingsLink(c,'lock','Безопасность и приватность','Видимость профиля и разрешения',const EfirSecuritySettingsPage()),
  CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Вход, синхронизация и серверное управление доступом потребуют подключения серверной части.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirPlaybackSettingsPage extends StatefulWidget {
 final AudioPlayer audio;
 const EfirPlaybackSettingsPage({super.key,required this.audio});
 @override State<EfirPlaybackSettingsPage> createState()=>_EfirPlaybackSettingsPageState();
}
class _EfirPlaybackSettingsPageState extends State<EfirPlaybackSettingsPage>{
 double speed=1.0;
 @override void initState(){super.initState();SharedPreferences.getInstance().then((p){if(mounted)setState(()=>speed=p.getDouble('efir_playback_speed')??1.0);});}
 Future<void> _setSpeed(double value)async{await widget.audio.setSpeed(value);final p=await SharedPreferences.getInstance();await p.setDouble('efir_playback_speed',value);if(mounted)setState(()=>speed=value);}
 Future<void> _sleep()async{
  final minutes=await showModalBottomSheet<int>(context:context,backgroundColor:surface,builder:(c)=>SafeArea(child:Wrap(children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Таймер остановки',style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),...([15,30,45,60,90].map((m)=>ListTile(title:material.Text('Через $m минут',style:TextStyle(color:ink,fontSize:11)),onTap:()=>Navigator.pop(c,m))),ListTile(title:material.Text('Выключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:()=>Navigator.pop(c,0))])));
  if(minutes==null)return;
  efirSleepTimer?.cancel();
  if(minutes==0){efirSleepLabel='Выключен';}
  else{efirSleepLabel='Через $minutes мин.';efirSleepTimer=Timer(Duration(minutes:minutes),()async{await widget.audio.pause();efirSleepTimer=null;efirSleepLabel='Выключен';});}
  if(mounted)setState((){});
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Музыка и подкасты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.all(18),children:[
   Section('ГРОМКОСТЬ'),
   CardSurface(child:material.Padding(padding:EdgeInsets.fromLTRB(12,10,12,8),child:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(context,snapshot){final v=(snapshot.data??1.0).clamp(0.0,1.0).toDouble();return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[material.Expanded(child:material.Text('Уровень громкости',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),material.Text('${(v*100).round()}%',style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))]),Slider(value:v,min:0,max:1,activeColor:teal,inactiveColor:line,onChanged:(value)=>widget.audio.setVolume(value))]);}))),
   Section('СКОРОСТЬ ВОСПРОИЗВЕДЕНИЯ'),
   CardSurface(child:material.Padding(padding:EdgeInsets.all(12),child:Wrap(spacing:7,runSpacing:7,children:[0.75,1.0,1.25,1.5,1.75,2.0].map((v)=>ChoiceChip(label:material.Text('${v}x',style:TextStyle(color:speed==v?Colors.white:ink,fontSize:10)),selected:speed==v,selectedColor:teal,backgroundColor:tile,side:BorderSide.none,onSelected:(_)=>_setSpeed(v))).toList()))),
   Section('ТАЙМЕР СНА'),
   CardSurface(child:ListTile(leading:Glyph('clock',color:teal,size:18),title:material.Text('Остановить воспроизведение',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text(efirSleepLabel,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_sleep)),
   Section('ПОВЕДЕНИЕ ПЛЕЕРА'),
   CardSurface(child:Column(children:[
    StreamBuilder<LoopMode>(stream:widget.audio.loopModeStream,builder:(context,snapshot){final mode=snapshot.data??LoopMode.off;return ListTile(dense:true,leading:Glyph('repeat',color:teal,size:17),title:material.Text('Повтор воспроизведения',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text(mode==LoopMode.off?'Выключен':mode==LoopMode.one?'Повтор одного трека':'Повтор очереди',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()async{final next=mode==LoopMode.off?LoopMode.all:mode==LoopMode.all?LoopMode.one:LoopMode.off;await widget.audio.setLoopMode(next);if(mounted)setState((){});});}),
    Divider(color:line,height:1),
    ListTile(dense:true,leading:Glyph('eq',color:teal,size:17),title:material.Text('Эквалайзер',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Открой управление звуковыми эффектами в плеере',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:(){Navigator.pop(c);ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:material.Text('Эквалайзер доступен на экране плеера')));}),
   ])),
   material.Padding(padding:EdgeInsets.only(top:12),child:material.Text('Громкость, скорость, повтор и таймер управляют текущим аудиоплеером. Параметры скорости сохраняются на устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.45)))
  ]));
}
class EfirChatServiceSettingsPage extends StatefulWidget {
 const EfirChatServiceSettingsPage({super.key});
 @override State<EfirChatServiceSettingsPage> createState()=>_EfirChatServiceSettingsPageState();
}
class _EfirChatServiceSettingsPageState extends State<EfirChatServiceSettingsPage> {
 bool compact=false,mutedChats=false,receipts=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();compact=p.getBool('efir_service_chat_compact')??false;mutedChats=p.getBool('efir_service_chat_muted')??false;receipts=p.getBool('efir_service_chat_receipts')??true;if(mounted)setState((){});}
 Future<void> _set(String k,bool v)async{final p=await SharedPreferences.getInstance();await p.setBool(k,v);if(mounted)setState((){if(k.endsWith('compact'))compact=v;if(k.endsWith('muted'))mutedChats=v;if(k.endsWith('receipts'))receipts=v;});}
 Widget _toggle(String k,String title,bool value)=>SwitchListTile(dense:true,activeThumbColor:teal,value:value,onChanged:(v)=>_set(k,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки чатов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[Section('ОБЩЕНИЕ'),CardSurface(child:Column(children:[_toggle('efir_service_chat_compact','Компактный вид сообщений',compact),_toggle('efir_service_chat_muted','Без звука',mutedChats),_toggle('efir_service_chat_receipts','Подтверждения прочтения',receipts)])),material.Padding(padding:const EdgeInsets.only(top:10),child:material.Text('Параметры сохраняются на устройстве. Серверные статусы и синхронизация появятся после подключения чатов к серверу.',style:TextStyle(color:muted,fontSize:9,height:1.45)))]));
}

class EfirBusinessCenterPage extends StatefulWidget {
 final EfirBusinessKind kind; const EfirBusinessCenterPage({super.key,required this.kind});
 @override State<EfirBusinessCenterPage> createState()=>_EfirBusinessCenterPageState();
}
class _EfirBusinessCenterPageState extends State<EfirBusinessCenterPage> {
 final name=TextEditingController(),about=TextEditingController(); List<String> items=[]; bool loading=true;
 bool get author=>widget.kind==EfirBusinessKind.author; String get prefix=>author?'efir_author_':'efir_company_';
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString(prefix+'name')??'';about.text=p.getString(prefix+'about')??'';items=p.getStringList(prefix+'items')??[];if(mounted)setState(()=>loading=false);}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString(prefix+'name',name.text.trim());await p.setString(prefix+'about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Профиль ${author?'автора':'компании'} сохранён на устройстве')));}
 Future<void> _add()async{final t=TextEditingController(),d=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(x)=>AlertDialog(backgroundColor:surface,title:material.Text(author?'Новая публикация':'Новая рекламная кампания',style:TextStyle(color:ink,fontSize:13)),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:t,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Название')),TextField(controller:d,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание'))]),actions:[TextButton(onPressed:()=>Navigator.pop(x,false),child:material.Text('Отмена')),TextButton(onPressed:()=>Navigator.pop(x,true),child:material.Text('Сохранить'))]));if(ok==true&&t.text.trim().isNotEmpty){items.insert(0,t.text.trim()+(d.text.trim().isEmpty?'':' — '+d.text.trim()));final p=await SharedPreferences.getInstance();await p.setStringList(prefix+'items',items);if(mounted)setState((){});}t.dispose();d.dispose();}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text(author?'Кабинет автора':'Кабинет компании',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(author?'ПРОФИЛЬ АВТОРА':'ПРОФИЛЬ КОМПАНИИ',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),TextField(controller:name,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:author?'Имя автора или проекта':'Название компании')),TextField(controller:about,maxLines:2,style:TextStyle(color:ink,fontSize:10),decoration:InputDecoration(labelText:'Описание')),Align(alignment:Alignment.centerRight,child:TextButton(onPressed:loading?null:_save,child:material.Text('Сохранить профиль',style:TextStyle(color:teal,fontSize:10))))])),
  Section(author?'АВТОРСКИЕ ПУБЛИКАЦИИ':'КОМПАНИЯ И РЕКЛАМА'),CardSurface(child:Column(children:[ListTile(dense:true,leading:Glyph(author?'mic':'business',color:teal,size:18),title:material.Text(author?'Мои публикации':'Мои рекламные кампании',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Сохранено: ${items.length}',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('plus',color:teal,size:16),onTap:_add),...items.take(8).map((v)=>ListTile(dense:true,title:material.Text(v,style:TextStyle(color:ink,fontSize:9)),leading:Glyph('document',color:muted,size:14)))])),
  Section(author?'МОНЕТИЗАЦИЯ АВТОРА':'МОНЕТИЗАЦИЯ КОМПАНИИ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text(author?'Отдельное направление: доход от авторских публикаций, контента и размещений.':'Отдельное направление: доход от рекламы, коммерческих размещений и услуг компании.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
  CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Профиль и черновики сохраняются локально. Начисления и реальные выплаты пока не выполняются — для них потребуется серверная и платёжная инфраструктура.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirFinanceCenterPage extends StatelessWidget {
 const EfirFinanceCenterPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Финансы и заработок',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('РАЗДЕЛЬНЫЙ УЧЁТ ДОХОДОВ'),CardSurface(child:Column(children:[ListTile(dense:true,leading:Glyph('mic',color:teal,size:18),title:material.Text('Доход автора',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Публикации и авторские размещения',style:TextStyle(color:muted,fontSize:8.5)),trailing:material.Text('0,00',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,leading:Glyph('business',color:teal,size:18),title:material.Text('Доход компании',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Реклама и коммерческие инструменты',style:TextStyle(color:muted,fontSize:8.5)),trailing:material.Text('0,00',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)))])),
  Section('ВЫПЛАТЫ И ОТЧЁТЫ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Баланс, история начислений, реквизиты и вывод средств появятся после подключения платёжной и серверной инфраструктуры. Сейчас это отдельный финансовый раздел без реальных денежных операций.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const material.SizedBox(height:12),material.SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const material.Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}if(mounted)setState((){});}
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:material.Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),const material.SizedBox(height:5),material.Text('PIN-код и биометрическую блокировку добавим отдельным этапом с защищённым системным хранилищем. Сейчас эти способы защиты не активны.',style:TextStyle(color:muted,fontSize:9,height:1.45))]))),
  Section('ВАЖНО'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Эти переключатели сохраняются локально. Они не заменяют серверные правила доступа, шифрование переписки или защиту входа — такие функции заработают после подключения аккаунтов и сервера.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {final p=await SharedPreferences.getInstance();for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}if(mounted)setState((){});}
 Future<void> _set(String k,bool v) async {setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_notif_'+k,v);}
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:material.Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   material.Padding(padding:const EdgeInsets.only(top:12),child:material.Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:material.Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:material.Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:material.Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:material.Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:material.Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:material.Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:material.Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:material.Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirEditorPage extends StatefulWidget {
 const EfirEditorPage({super.key});
 @override State<EfirEditorPage> createState()=>_EfirEditorPageState();
}
class _EfirEditorPageState extends State<EfirEditorPage>{
 final titleController=TextEditingController();
 @override void initState(){super.initState();titleController.text=catalogHeroTitle.replaceAll('\\n',' ');}
 @override void dispose(){titleController.dispose();super.dispose();}
 Future<void> save() async {
  catalogHeroTitle=titleController.text.trim().isEmpty?'Лучшая музыка\\nдля тебя':titleController.text.trim();
  await saveEditorConfig();
  themeRevision.value++;
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:material.Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    material.Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const material.SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const material.SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const material.Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final ValueChanged<int> onPlay;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.onPlay,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:material.Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:material.SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),material.Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:material.Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:material.Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:material.Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),material.SizedBox(height:8),material.Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),material.SizedBox(height:4),material.Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:material.Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover('assets/chill_morning.jpg',size:48,radius:8),title:material.Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text('${e.value.length} треков',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)material.Padding(padding:EdgeInsets.all(18),child:material.Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[material.Expanded(child:material.Text('${items.length} треков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:_addTrack,child:material.Text('Добавить музыку',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)material.Padding(padding:EdgeInsets.all(20),child:material.Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover('assets/mountain_cover.jpg',size:38),title:material.Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final ValueChanged<int> onPlay;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.onPlay,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Relax'];
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){final q=input.text.trim().toLowerCase();final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)).toList();final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:material.Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:tags.map((s)=>ActionChip(label:material.Text(s,style:TextStyle(color:ink,fontSize:9)),backgroundColor:tile,side:BorderSide.none,onPressed:(){input.text=s;setState((){});})).toList()),
 Section('Недавно слушали'),if(recent.isEmpty)material.Padding(padding:EdgeInsets.all(12),child:material.Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover('assets/chill_morning.jpg',size:38),title:material.Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:material.Text('Недавно прослушано',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 Section('Избранное'),if(widget.favorites.isEmpty)material.Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10)) else ...widget.tracks.asMap().entries.where((e)=>widget.favorites.contains(e.value.path)).take(8).map((e)=>ListTile(dense:true,title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(e.key))),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)material.Padding(padding:EdgeInsets.all(12),child:material.Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover('assets/mountain_cover.jpg',size:38),title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Локальный файл',style:TextStyle(color:muted,fontSize:9)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),material.SizedBox(height:13),
  Center(child:material.Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:material.Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),material.SizedBox(height:15),
  Row(children:[material.Text('12:34',style:TextStyle(color:ink,fontSize:9)),material.Expanded(child:material.Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),material.Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  material.SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),material.SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),material.Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
}
,caseSensitive:false).hasMatch(myStoryPath!)?ClipOval(child:Image.file(File(myStoryPath!),fit:BoxFit.cover,width:42,height:42)):Icon(myStoryPath!=null?Icons.play_arrow_rounded:Icons.add_a_photo_outlined,color:teal,size:20)),material.SizedBox(height:3),material.Text('История',style:TextStyle(color:teal,fontSize:8,fontWeight:FontWeight.w700))]))))
              else IconButton(tooltip:'Снять выделение',onPressed:()=>setState(()=>selectedChats.clear()),icon:Icon(Icons.close,color:muted,size:21)),
              material.Expanded(child:material.Text(selectedChats.isEmpty?'Чаты':'Выбрано: ${selectedChats.length}',style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w700))),
              if(selectedChats.isNotEmpty)...[
                IconButton(tooltip:'Прочитано',onPressed:()=>_setSelectedRead(true),icon:Icon(Icons.mark_email_read_outlined,color:teal,size:21)),
                IconButton(tooltip:'Закрепить / открепить',onPressed:_toggleSelectedPin,icon:Icon(Icons.push_pin_outlined,color:teal,size:21)),
                IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedChats,icon:Icon(Icons.delete_outline,color:Colors.redAccent,size:21)),
                PopupMenuButton<String>(onSelected:(v){if(v=='all')setState(()=>selectedChats.addAll(visibleChats));if(v=='unread')_setSelectedRead(false);if(v=='clear')_clearSelectedHistories();},itemBuilder:(_)=>[PopupMenuItem(value:'all',child:material.Text('Выбрать все')),PopupMenuItem(value:'unread',child:material.Text('Отметить непрочитанным')),PopupMenuItem(value:'clear',child:material.Text('Очистить историю'))]),
              ]else ...[
                IconButton(tooltip:'Создать группу',onPressed:_createGroup,icon:Icon(Icons.group_add_outlined,color:teal,size:22)),
              ],
            ])),
            material.Padding(
              padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
              child: TextField(
                controller: searchController,
                onChanged: (value) => setState(() => query = value),
                style: TextStyle(color: ink, fontSize: 11),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, color: muted, size: 18),
                  hintText: 'Поиск по чатам',
                  hintStyle: TextStyle(color: muted, fontSize: 10),
                  filled: true,
                  fillColor: surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    icon: Icon(Icons.close, color: muted, size: 16),
                    onPressed: () { searchController.clear(); setState(() => query = ''); },
                  ),
                ),
              ),
            ),
            material.Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: Row(children: [_filter('Все', 0), _filter('Личные', 1), _filter('Группы', 2)]),
            ),
            if (visibleChats.isEmpty)
              material.Padding(
                padding: const EdgeInsets.only(top: 42),
                child: Center(child: material.Text('Чаты не найдены', style: TextStyle(color: muted, fontSize: 11))),
              )
            else
              ...visibleChats.map((name) {
                final isSelected=selectedChats.contains(name);
                return InkWell(
                  onLongPress:()=>_toggleChatSelection(name),
                  onTap: () => selectedChats.isNotEmpty?_toggleChatSelection(name):openChat(name),
                  child: Container(
                    decoration:BoxDecoration(color:isSelected?teal.withOpacity(.12):Colors.transparent,border:Border(bottom:BorderSide(color:line.withOpacity(.45),width:.5))),
                    child:material.Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 17, vertical: 9),
                    child: Row(children: [
                      if(selectedChats.isNotEmpty)material.Padding(padding:const EdgeInsets.only(right:8),child:Icon(isSelected?Icons.check_circle:Icons.radio_button_unchecked,color:isSelected?teal:muted,size:20)),
                      ClipOval(child:material.SizedBox(width:42,height:42,child:Stack(fit:StackFit.expand,children:[Image.asset(['assets/mountain_cover.jpg','assets/chill_morning.jpg','assets/deep_vibes.jpg'][name.hashCode.abs()%3],fit:BoxFit.cover,errorBuilder:(_,__,___)=>ColoredBox(color:tile,child:Icon((groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music')?Icons.groups_rounded:Icons.person,color:teal))),if(groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music')Align(alignment:Alignment.bottomRight,child:Container(padding:EdgeInsets.all(2),decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:Icon(Icons.groups_rounded,color:Colors.white,size:10)))]))),
                      const material.SizedBox(width: 11),
                      material.Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children:[if(pinnedChats.contains(name))material.Padding(padding:const EdgeInsets.only(right:5),child:Icon(Icons.push_pin,color:teal,size:11)),material.Expanded(child:material.Text(name,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700),maxLines:1,overflow:TextOverflow.ellipsis))]),
                          const material.SizedBox(height: 4),
                          material.Text(chats[name]!.isEmpty ? '' : chats[name]!.last, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: muted, fontSize: 9)),
                        ],
                      )),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        material.Text(chats[name]!.isEmpty?'':'Сейчас', style: TextStyle(color: muted, fontSize: 8)),
                        if ((unreadCounts[name]??0)>0) Container(
                          margin: const EdgeInsets.only(top: 5),padding:const EdgeInsets.symmetric(horizontal:5,vertical:2),
                          decoration: BoxDecoration(color: teal, borderRadius:BorderRadius.circular(10)),
                          child: material.Text((unreadCounts[name]??0).toString(), style: const TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ]),
                    ]),
                  ),
                  ),
                );
              }),
          ],
        ),
        material.Positioned(
          right: 18,
          bottom: 14,
          child: PopupMenuButton<String>(
            onSelected: _onMenuSelected,
            color: surface,
            elevation: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            offset: const Offset(0, -8),
            itemBuilder: (context) => [
              PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.chat_bubble_outline, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Новый чат', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'contact', child: Row(children: [Icon(Icons.contacts_outlined, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Добавить контакт', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'invite', child: Row(children: [Icon(Icons.person_add_alt_1_outlined, color: teal, size: 18), const material.SizedBox(width: 10), material.Text('Пригласить друга', style: TextStyle(color: ink, fontSize: 11))])),
            ],
            child: Container(
              width: 54, height: 54,
              decoration: BoxDecoration(color: teal, shape: BoxShape.circle, boxShadow: [
                BoxShadow(color: ink.withOpacity(.18), blurRadius: 12, offset: const Offset(0, 5)),
              ]),
              child: const Icon(Icons.add_rounded, color: Colors.white, size: 27),
            ),
          ),
        ),
      ],
    );
  }
}

class ChatPage extends StatefulWidget {
  final String name;
  final List<String> messages;
  final ValueChanged<String> onSend;
  final VoidCallback? onChanged;
  const ChatPage({super.key, required this.name, required this.messages, required this.onSend, this.onChanged});
  @override
  State<ChatPage> createState() => _ChatPageState2();
}

class _ChatPageState2 extends State<ChatPage> {
  final input = TextEditingController();
  final Map<int, String> reactions = {};
  String? replyTo;
  int? pinnedIndex;
  bool mutedChat = false, compactMode = false;
  final Set<int> selectedMessages=<int>{};

  String get _settingsKey => 'efir_chat_settings_' + widget.name.hashCode.toString();

  @override
  void initState() { super.initState(); _loadSettings(); }

  Future<void> _loadSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      pinnedIndex = prefs.getInt(_settingsKey + '_pin');
      mutedChat = prefs.getBool(_settingsKey + '_muted') ?? false;
      compactMode = prefs.getBool(_settingsKey + '_compact') ?? false;
    });
  }

  Future<void> _saveSettings() async {
    final prefs = await SharedPreferences.getInstance();
    if (pinnedIndex == null) { await prefs.remove(_settingsKey + '_pin'); }
    else { await prefs.setInt(_settingsKey + '_pin', pinnedIndex!); }
    await prefs.setBool(_settingsKey + '_muted', mutedChat);
    await prefs.setBool(_settingsKey + '_compact', compactMode);
  }

  @override
  void dispose() { input.dispose(); super.dispose(); }

  void _changed() => widget.onChanged?.call();

  Future<void> _comingSoon(String title, String description) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: material.Text(title, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text(description, style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
          const material.SizedBox(height: 12),
          Row(children: [Icon(Icons.info_outline, color: teal, size: 16), const material.SizedBox(width: 7), material.Text('Функция появится после подключения сервера.', style: TextStyle(color: teal, fontSize: 9))]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: material.Text('Понятно', style: TextStyle(color: teal)))],
      ),
    );
  }

  Future<void> _openChatTools() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(15), child: material.Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'search', Icons.search, 'Поиск по переписке'),
        _actionTile(sheet, 'archive', Icons.archive_outlined, 'Архивировать чат'),
        _actionTile(sheet, 'group', Icons.group_add_outlined, 'Добавить участников'),
        _actionTile(sheet, 'media', Icons.photo_library_outlined, 'Общие фото и файлы'),
        _actionTile(sheet, 'privacy', Icons.lock_outline, 'Приватность и безопасность'),
        _actionTile(sheet, 'export', Icons.ios_share, 'Экспорт переписки'),
      ])),
    );
    if (!mounted || choice == null) return;
    const descriptions = {
      'search': ['Поиск по переписке', 'Здесь будет поиск сообщений, ссылок и файлов внутри этого чата.'],
      'archive': ['Архив чатов', 'Архивирование и восстановление чатов появится в следующем этапе. Пока переписка остаётся в общем списке.'],
      'group': ['Участники чата', 'Добавление участников и управление группой требует серверной авторизации.'],
      'media': ['Общие медиафайлы', 'Здесь будут собраны отправленные фотографии, видео, документы и ссылки.'],
      'privacy': ['Приватность и безопасность', 'Настройки блокировки, шифрования, скрытия статуса и управления сеансами подключатся вместе с сервером.'],
      'export': ['Экспорт переписки', 'Экспорт истории чата будет доступен после завершения формата хранения сообщений.'],
    };
    final data = descriptions[choice]!;
    await _comingSoon(data[0], data[1]);
  }

  Future<void> _voiceMessagePlaceholder() async {
    await _comingSoon('Голосовые сообщения', 'Кнопка записи будет находиться здесь. Для полноценной отправки голосовых сообщений нужны запись аудио, разрешение микрофона и серверная доставка собеседнику.');
  }

  Future<void> _callPlaceholder(bool video) async {
    await _comingSoon(video ? 'Видеозвонок' : 'Аудиозвонок', 'Интерфейс звонка предусмотрен, но соединение между пользователями требует сигнального сервера и WebRTC. Сейчас звонок не будет инициирован.');
  }

  Future<void> _attachmentOptions() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(14), child: material.Text('Прикрепить', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'file', Icons.insert_drive_file_outlined, 'Документ'),
        _actionTile(sheet, 'photo', Icons.photo_outlined, 'Фото'),
        _actionTile(sheet, 'video', Icons.videocam_outlined, 'Видео'),
        _actionTile(sheet, 'location', Icons.location_on_outlined, 'Геопозиция'),
        _actionTile(sheet, 'music', Icons.music_note_outlined, 'Музыка'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'file') { await _attachFile(); return; }
    final labels = {'photo':'Отправка фото', 'video':'Отправка видео', 'location':'Геопозиция', 'music':'Отправка музыки'};
    await _comingSoon(labels[choice]!, 'Этот тип вложений появится после подключения загрузки медиа. Пока можно прикрепить документ с устройства.');
  }

  void _send() {
    final value = input.text.trim();
    if (value.isEmpty) return;
    widget.onSend('Вы: ' + (replyTo == null ? value : '↪ Ответ на: ' + replyTo! + '\n' + value));
    input.clear();
    setState(() => replyTo = null);
    _changed();
  }

  Future<void> _attachFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(withData: false);
      if (result == null || result.files.isEmpty) return;
      final file = result.files.single;
      final size = file.size > 0 ? ' · ' + (file.size / 1024).toStringAsFixed(0) + ' КБ' : '';
      final path = file.path == null ? '' : '\n' + file.path!;
      widget.onSend('Вы: 📎 ' + file.name + size + path);
      _changed();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: material.Text('Не удалось прикрепить файл.')));
      debugPrint('Эфир chat attachment: $e');
    }
  }

  Widget _actionTile(BuildContext sheet, String value, IconData icon, String title) => ListTile(
    dense: true, leading: Icon(icon, color: teal, size: 19),
    title: material.Text(title, style: TextStyle(color: ink, fontSize: 11)),
    onTap: () => Navigator.pop(sheet, value),
  );

  void _toggleMessageSelection(int index){
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final count=selectedMessages.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:material.Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:material.Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true){
      final indices=selectedMessages.toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final i in indices){if(i>=0&&i<widget.messages.length)widget.messages.removeAt(i);}
        selectedMessages.clear();reactions.clear();pinnedIndex=null;
      });
      await _saveSettings();_changed();
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        material.Padding(padding: const EdgeInsets.all(14), child: material.Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
        _actionTile(sheet, 'forward', Icons.forward_rounded, 'Переслать'),
        _actionTile(sheet, 'react', Icons.add_reaction_outlined, 'Поставить реакцию'),
        _actionTile(sheet, 'pin', Icons.push_pin_outlined, pinnedIndex == index ? 'Открепить' : 'Закрепить'),
        _actionTile(sheet, 'delete', Icons.delete_outline, 'Удалить'),
      ])),
    );
    if (!mounted || action == null) return;
    switch (action) {
      case 'reply': setState(() => replyTo = message.split('\n').last); break;
      case 'copy':
        await Clipboard.setData(ClipboardData(text: message));
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: material.Text('Текст скопирован')));
        break;
      case 'edit':
        final controller = TextEditingController(text: message);
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: material.Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: material.Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: material.Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty) { setState(() => widget.messages[index] = edited); _changed(); }
        break;
      case 'forward': await Share.share(message, subject: 'Сообщение из Эфира'); break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: material.Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: material.Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null) setState(() => reactions[index] = emoji);
        break;
      case 'pin': setState(() => pinnedIndex = pinnedIndex == index ? null : index); await _saveSettings(); break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: material.Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: material.Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const material.Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true) {
          setState(() {
            widget.messages.removeAt(index); reactions.remove(index);
            if (pinnedIndex == index) pinnedIndex = null;
            else if (pinnedIndex != null && pinnedIndex! > index) pinnedIndex = pinnedIndex! - 1;
          });
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: material.Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: material.Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) { setState(() => mutedChat = v); refresh(() {}); _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: material.Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) { setState(() => compactMode = v); refresh(() {}); _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const material.Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: material.Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: material.Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: material.Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const material.Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true) { setState(() { widget.messages.clear(); pinnedIndex = null; reactions.clear(); }); await _saveSettings(); _changed(); if (mounted) Navigator.pop(sheet); }
          }),
          const Divider(height: 18),
          material.Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: material.Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: material.Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: material.Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: material.Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          material.Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(backgroundColor: bg, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          material.Text(widget.name, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
          material.Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:material.Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages.addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.toList()..sort();await Clipboard.setData(ClipboardData(text:ids.map((i)=>widget.messages[i]).join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Выбранные сообщения скопированы')));},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:(){final ids=selectedMessages.toList()..sort();Share.share(ids.map((i)=>widget.messages[i]).join('\\n'));},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск', onPressed: () => _comingSoon('Поиск по переписке', 'Здесь появится поиск сообщений по тексту, датам и вложениям.'), icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: material.Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: material.Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Column(children: [
        if (pinned != null) Material(color: tile, child: material.Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const material.SizedBox(width: 8),
          material.Expanded(child: material.Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        material.Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),material.SizedBox(width:7),material.Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_){setState((){widget.messages.removeAt(index);selectedMessages.clear();reactions.clear();pinnedIndex=null;});_saveSettings();_changed();},
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index):null,
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Container(
                  constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.78),
                  margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                  decoration:BoxDecoration(color:selected?teal.withOpacity(.22):tile,borderRadius:BorderRadius.circular(13),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null)),
                  child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                    Align(alignment:Alignment.centerLeft,child:material.Text(message,style:TextStyle(color:ink,fontSize:compactMode?10:11))),
                    if(reactions.containsKey(index))material.Padding(padding:const EdgeInsets.only(top:4),child:material.Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                  ]),
                ),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const material.SizedBox(width:8),material.Expanded(child:material.Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const material.Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:material.Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const material.SizedBox(width: 8),
          material.Expanded(child: material.Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        material.Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          material.Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, style: TextStyle(color: ink, fontSize: 11),
            decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
            onSubmitted: (_) => _send())),
          const material.SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onAccountSettings,onAuthors,onCompanies,onFinance;
 ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onAccountSettings,required this.onAuthors,required this.onCompanies,required this.onFinance});
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.fromLTRB(18,12,18,24),children:[
  Center(child:ClipOval(child:Cover('assets/mountain_cover.jpg',size:76,radius:50))),material.SizedBox(height:8),
  Center(child:material.Text('Eugeni Che',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Center(child:material.Text('● В сети',style:TextStyle(color:teal,fontSize:9))),
  material.SizedBox(height:20),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[_stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей')]),
  Section('МОЯ БИБЛИОТЕКА'),
  _menu('list','Мои плейлисты',onPlaylists),
  _menu('heart','Избранное',onPlaylists),
  Section('МОЙ КОНТЕНТ'),
  _menu('shorts','Мои Shorts',onStudio),
  _menu('music','Моя музыка',onStudio),
  _menu('mic','Мои подкасты',onStudio),
  _menu('group','Мои группы и чаты',onStudio),
  Section('АВТОРЫ'),
  _menu('mic','Кабинет автора',onAuthors),
  Section('КОМПАНИИ'),
  _menu('business','Кабинет компании',onCompanies),
  Section('ФИНАНСЫ И ЗАРАБОТОК'),
  _menu('wallet','Доходы и выплаты',onFinance),
  Section('СТУДИЯ'),
  _menu('compose','Общие инструменты студии',onStudio),
  Section('НАСТРОЙКИ'),
  _menu('settings','Настройки сервисов',onSettings),
  _menu('lock','Аккаунт и безопасность',onAccountSettings),
  _menu('shorts','Настройки Shorts',onShortsSettings),
  Section('О ПРИЛОЖЕНИИ'),
  _menu('info','О приложении',onSettings),
 ]);
 Widget _stat(String n,String t)=>Column(children:[material.Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700)),material.Text(t,style:TextStyle(color:muted,fontSize:9))]);
 Widget _menu(String i,String t,VoidCallback f)=>InkWell(onTap:f,child:material.Padding(padding:EdgeInsets.symmetric(vertical:10,horizontal:3),child:Row(children:[Glyph(i,color:teal,size:16),material.SizedBox(width:13),material.Expanded(child:material.Text(t,style:TextStyle(color:ink,fontSize:10.5))),Glyph('chevron',color:muted,size:13)])));
}

class EfirStudioPage extends StatefulWidget{
 const EfirStudioPage({super.key});
 @override State<EfirStudioPage> createState()=>_EfirStudioPageState();
}
class _EfirStudioPageState extends State<EfirStudioPage>{
 final List<Map<String,dynamic>> drafts=[];
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try{
   final p=await SharedPreferences.getInstance();
   final raw=p.getString('efir_studio_drafts_v1');
   if(raw!=null){final data=jsonDecode(raw) as List;drafts.addAll(data.map((e)=>Map<String,dynamic>.from(e as Map)));}
  }catch(e){debugPrint('Studio drafts read: $e');}
  if(mounted)setState((){});
 }
 Future<void> _saveDraft(Map<String,dynamic> draft) async {
  drafts.insert(0,draft);
  final p=await SharedPreferences.getInstance();
  await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
  if(mounted)setState((){});
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:material.Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')material.Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:material.Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)material.Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:material.Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:material.Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>material.Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  material.SizedBox(width:10),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),material.SizedBox(height:3),material.Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  material.Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)material.Padding(padding:EdgeInsets.only(top:20),child:material.Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:material.Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:material.Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    material.Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    material.SizedBox(height:5),material.Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
   ])),
   Section('ИНСТРУМЕНТЫ АВТОРА'),
   _tile('shorts','Создать Shorts','Выбрать видео и сохранить черновик',()=>_createDraft('Shorts')),
   _tile('music','Продвижение музыки','Релизы, треки и плейлисты',()=>_createDraft('Музыка')),
   _tile('mic','Продвижение подкаста','Выпуски и спонсорские интеграции',()=>_createDraft('Подкасты')),
   _tile('group','Группы и чаты','Сообщества и рекламные размещения',()=>_createDraft('Группы и чаты')),
   Section('КАБИНЕТ РЕКЛАМОДАТЕЛЯ'),
   _tile('compose','Создать рекламную кампанию','Подготовить размещение и бюджет',()=>_createDraft('Реклама',advertiser:true)),
   _tile('list','Мои кампании','Черновики и подготовленные заявки',_showDrafts),
   Section('ПЛАТЕЖИ И МОНЕТИЗАЦИЯ'),
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Row(children:[Glyph('info',color:teal,size:17),material.SizedBox(width:8),material.Expanded(child:material.Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    material.SizedBox(height:5),material.Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
   ])),
  ]),
 );
}

class ShortsSettingsPage extends StatefulWidget{
 const ShortsSettingsPage({super.key});
 @override State<ShortsSettingsPage> createState()=>_ShortsSettingsPageState();
}
class _ShortsSettingsPageState extends State<ShortsSettingsPage>{
 final Map<String,bool> values={'shorts_autoplay':true,'shorts_wifi_only':false,'shorts_data_saver':false,'shorts_recommendations':true,'shorts_comments':true,'shorts_notifications':true};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  setState(()=>values[key]=v);
  final p=await SharedPreferences.getInstance();
  await p.setBool('efir_'+key,v);
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:material.Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    _toggle('shorts_autoplay','Автоматическое воспроизведение','Для будущей видеоленты'),
    _toggle('shorts_wifi_only','Только по Wi-Fi','Не загружать видео через мобильную сеть'),
    _toggle('shorts_data_saver','Экономия трафика','Предпочитать уменьшенное качество видео'),
   ])),
   Section('ЛЕНТА И РЕКОМЕНДАЦИИ'),
   CardSurface(child:_toggle('shorts_recommendations','Персональные рекомендации','Учитывать интересы при подборе видео')),
   Section('ОБЩЕНИЕ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    _toggle('shorts_comments','Разрешить комментарии','Настройка для будущих публикаций'),
    _toggle('shorts_notifications','Уведомления Shorts','Новые реакции и комментарии'),
   ])),
   material.Padding(padding:EdgeInsets.only(top:12),child:material.Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
  ]),
 );
}

class SettingsPage extends StatefulWidget{
 final ValueChanged<int> onTabChanged;
 final AudioPlayer audio;
 SettingsPage({super.key,required this.audio,required this.onTabChanged});
 @override State<SettingsPage> createState()=>_SettingsPageState();
}
class _SettingsPageState extends State<SettingsPage>{
  bool _checkingUpdates=false;
  Future<void> _checkUpdates() async {
    if(_checkingUpdates)return;
    setState(()=>_checkingUpdates=true);
    try {
      await ShorebirdUpdater.checkForUpdates();
    } catch(e) {
      if(mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content:material.Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
  }
  Future<void> _chooseStartTab() async {
    const labels=['Музыка','Подкасты','Shorts','Чаты','Профиль'];
    final choice=await showDialog<int>(context:context,builder:(d)=>SimpleDialog(backgroundColor:surface,title:material.Text('Главный экран при запуске',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),children:List.generate(labels.length,(i)=>SimpleDialogOption(onPressed:()=>Navigator.pop(d,i),child:Row(children:[Icon(efirStartTab==i?Icons.radio_button_checked:Icons.radio_button_off,color:efirStartTab==i?teal:muted,size:18),material.SizedBox(width:10),material.Text(labels[i],style:TextStyle(color:ink,fontSize:11))])))));
    if(choice==null)return;
    final p=await SharedPreferences.getInstance();await p.setInt('efir_start_tab',choice);efirStartTab=choice;
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('При следующем запуске откроется раздел «${labels[choice]}»')));
  }
  Future<void> chooseTheme(int i) async {applyPalette(i,selectedAccent);await savePalette();if(mounted)setState((){});}
  Future<void> chooseAccent(int i) async {applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});}
  Future<void> chooseWallpaper() async {
    final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
    if(result==null||result.files.single.path==null)return;
    final source=File(result.files.single.path!);
    final directory=await getApplicationDocumentsDirectory();
    final folder=Directory('${directory.path}/wallpapers');
    await folder.create(recursive:true);
    final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
    final saved=await source.copy('${folder.path}/efir_wallpaper$ext');
    setState(()=>wallpaperPath=saved.path);
    await saveAppearance();
  }
  Future<void> setSleepTimer(Duration? duration) async {
    efirSleepTimer?.cancel();efirSleepTimer=null;
    if(duration==null){efirSleepLabel='Выключен';}else{
      efirSleepLabel='Через ${duration.inMinutes} мин.';
      efirSleepTimer=Timer(duration,()async{await widget.audio.pause();efirSleepTimer=null;efirSleepLabel='Выключен';if(mounted)setState((){});});
    }
    if(mounted)setState((){});
  }
  Future<void> resetAppearance() async {
    applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;interfaceTextScale=1.0;cardCornerRadius=12;
    await savePalette();await saveAppearance();if(mounted)setState((){});
  }
  Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged){
    return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
      Row(children:[material.Expanded(child:material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),material.Text(value,style:TextStyle(color:muted,fontSize:9))]),
      Slider(value:v.clamp(min,max).toDouble(),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
    ]);
  }
  @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки и оформление',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Row(children:[CircleAvatar(radius:22,backgroundColor:tile,child:Glyph('user',color:teal,size:19)),material.SizedBox(width:10),material.Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Эфир',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),material.Text('Настрой приложение под себя',style:TextStyle(color:muted,fontSize:9))])),Glyph('settings',color:teal,size:18)])),

   Section('НАСТРОЙКА ЗАПУСКА'),
   CardSurface(child:ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('music',color:teal,size:18),title:material.Text('Главный экран при входе',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text('Сейчас: '+['Музыка','Подкасты','Shorts','Чаты','Профиль'][efirStartTab],style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseStartTab)),
   Section('СЕРВИСЫ ЭФИРА'),
   _settingsLink(c,'music','Музыка и подкасты','Настройки музыкального сервиса',EfirPlaybackSettingsPage(audio:widget.audio)),
   _settingsLink(c,'shorts','Shorts','Просмотр, лента и комментарии',const ShortsSettingsPage()),
   _settingsLink(c,'chat','Чаты','Настройки общения и сообщений',const EfirChatServiceSettingsPage()),
   _settingsLink(c,'bell','Уведомления','События всех сервисов',const EfirNotificationSettingsPage()),
   _settingsLink(c,'download','Данные и память','Хранилище, кэш и загрузки',const EfirStorageSettingsPage()),
   Section('ОБНОВЛЕНИЕ ПРИЛОЖЕНИЯ'),
   CardSurface(child:ListTile(
    contentPadding:EdgeInsets.zero,
    leading:Glyph('download',color:teal,size:19),
    title:material.Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    subtitle:material.Text('Загрузка без прерывания музыки',style:TextStyle(color:muted,fontSize:9)),
    trailing:_checkingUpdates?material.SizedBox(width:20,height:20,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Icon(Icons.system_update_alt_rounded,color:teal,size:19),
    onTap:_checkingUpdates?null:_checkUpdates,
   )),
   Section('ТЕМА ПРИЛОЖЕНИЯ'),
   ...List.generate(themeNames.length,(i)=>GestureDetector(onTap:()=>chooseTheme(i),child:Container(margin:EdgeInsets.only(bottom:8),padding:EdgeInsets.all(11),decoration:BoxDecoration(color:themePalettes[i][1],borderRadius:BorderRadius.circular(12),border:Border.all(color:selectedTheme==i?teal:themePalettes[i][5],width:selectedTheme==i?2:1)),child:Row(children:[
    Container(width:48,height:34,decoration:BoxDecoration(color:themePalettes[i][0],borderRadius:BorderRadius.circular(7)),child:Center(child:Container(width:29,height:5,decoration:BoxDecoration(color:accentColors[selectedAccent],borderRadius:BorderRadius.circular(4))))),
    material.SizedBox(width:11),material.Expanded(child:material.Text(themeNames[i],style:TextStyle(color:themePalettes[i][3],fontSize:12,fontWeight:FontWeight.w700))),
    if(selectedTheme==i)Glyph('check',color:teal,size:18) else Glyph('chevron',color:themePalettes[i][4],size:15)
   ])))),
   Section('ЦВЕТ АКЦЕНТА'),
   Wrap(spacing:13,runSpacing:12,children:List.generate(accentColors.length,(i)=>GestureDetector(onTap:()=>chooseAccent(i),child:Container(width:38,height:38,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?Glyph('check',color:Colors.white,size:17):null)))),
   Section('ОБОИ И ФОН'),
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(9),child:Image.file(File(wallpaperPath!),height:112,width:double.infinity,fit:BoxFit.cover)) else Container(height:82,width:double.infinity,decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(9)),child:Center(child:Glyph('music',color:teal,size:27))),
    material.SizedBox(height:8),Row(children:[material.Expanded(child:material.Text(wallpaperPath==null?'Используется фон выбранной темы':'Собственные обои',style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:chooseWallpaper,child:material.Text('Выбрать',style:TextStyle(color:teal,fontSize:10)))]),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{setState(()=>wallpaperPath=null);await saveAppearance();},child:material.Text('Убрать обои',style:TextStyle(color:muted,fontSize:9)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
   ])),
   Section('НАСТРОЙКА ИНТЕРФЕЙСА'),
   CardSurface(child:Column(children:[
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ])),
   Section('РЕДАКТОР ПРИЛОЖЕНИЯ'),
   CardSurface(child:ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('settings',color:teal,size:18),title:material.Text('Открыть редактор',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:material.Text('Каталог, блоки и названия',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirEditorPage())))),
   Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('eq',color:teal,size:17),title:material.Text('Громкость плеера',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Отдельная настройка громкости музыки',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:13),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(context,snapshot)=>Slider(value:(snapshot.data??1).clamp(0,1).toDouble(),onChanged:(v)=>widget.audio.setVolume(v),activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Готово',style:TextStyle(color:teal)))]))),
    Divider(color:line,height:1),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('clock',color:teal,size:17),title:material.Text('Таймер сна',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Остановка: '+efirSleepLabel,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:13),onTap:()=>showModalBottomSheet(context:c,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Остановить музыку через',style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),...([15,30,45,60,90].map((m)=>ListTile(title:material.Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);}))),ListTile(title:material.Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})])))),
   ])),
   material.SizedBox(height:12),OutlinedButton.icon(onPressed:resetAppearance,icon:Glyph('check',color:teal,size:15),label:material.Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
   material.SizedBox(height:8),material.Text('Тема, обои, размер текста и скругления сохраняются на устройстве и применяются ко всем экранам.',style:TextStyle(color:muted,fontSize:10,height:1.45))
  ]),bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>material.Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:material.Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:material.Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);

enum EfirBusinessKind { author, company }

class EfirAccountSecurityHubPage extends StatelessWidget {
 const EfirAccountSecurityHubPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Аккаунт и безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ЛИЧНЫЙ АККАУНТ'),_settingsLink(c,'user','Данные аккаунта','Имя и информация о профиле',const EfirAccountSettingsPage()),
  Section('ЗАЩИТА И КОНФИДЕНЦИАЛЬНОСТЬ'),_settingsLink(c,'lock','Безопасность и приватность','Видимость профиля и разрешения',const EfirSecuritySettingsPage()),
  CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Вход, синхронизация и серверное управление доступом потребуют подключения серверной части.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirPlaybackSettingsPage extends StatefulWidget {
 final AudioPlayer audio;
 const EfirPlaybackSettingsPage({super.key,required this.audio});
 @override State<EfirPlaybackSettingsPage> createState()=>_EfirPlaybackSettingsPageState();
}
class _EfirPlaybackSettingsPageState extends State<EfirPlaybackSettingsPage>{
 double speed=1.0;
 @override void initState(){super.initState();SharedPreferences.getInstance().then((p){if(mounted)setState(()=>speed=p.getDouble('efir_playback_speed')??1.0);});}
 Future<void> _setSpeed(double value)async{await widget.audio.setSpeed(value);final p=await SharedPreferences.getInstance();await p.setDouble('efir_playback_speed',value);if(mounted)setState(()=>speed=value);}
 Future<void> _sleep()async{
  final minutes=await showModalBottomSheet<int>(context:context,backgroundColor:surface,builder:(c)=>SafeArea(child:Wrap(children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Таймер остановки',style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),...([15,30,45,60,90].map((m)=>ListTile(title:material.Text('Через $m минут',style:TextStyle(color:ink,fontSize:11)),onTap:()=>Navigator.pop(c,m))),ListTile(title:material.Text('Выключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:()=>Navigator.pop(c,0))])));
  if(minutes==null)return;
  efirSleepTimer?.cancel();
  if(minutes==0){efirSleepLabel='Выключен';}
  else{efirSleepLabel='Через $minutes мин.';efirSleepTimer=Timer(Duration(minutes:minutes),()async{await widget.audio.pause();efirSleepTimer=null;efirSleepLabel='Выключен';});}
  if(mounted)setState((){});
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Музыка и подкасты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.all(18),children:[
   Section('ГРОМКОСТЬ'),
   CardSurface(child:material.Padding(padding:EdgeInsets.fromLTRB(12,10,12,8),child:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(context,snapshot){final v=(snapshot.data??1.0).clamp(0.0,1.0).toDouble();return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Row(children:[material.Expanded(child:material.Text('Уровень громкости',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),material.Text('${(v*100).round()}%',style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))]),Slider(value:v,min:0,max:1,activeColor:teal,inactiveColor:line,onChanged:(value)=>widget.audio.setVolume(value))]);}))),
   Section('СКОРОСТЬ ВОСПРОИЗВЕДЕНИЯ'),
   CardSurface(child:material.Padding(padding:EdgeInsets.all(12),child:Wrap(spacing:7,runSpacing:7,children:[0.75,1.0,1.25,1.5,1.75,2.0].map((v)=>ChoiceChip(label:material.Text('${v}x',style:TextStyle(color:speed==v?Colors.white:ink,fontSize:10)),selected:speed==v,selectedColor:teal,backgroundColor:tile,side:BorderSide.none,onSelected:(_)=>_setSpeed(v))).toList()))),
   Section('ТАЙМЕР СНА'),
   CardSurface(child:ListTile(leading:Glyph('clock',color:teal,size:18),title:material.Text('Остановить воспроизведение',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text(efirSleepLabel,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_sleep)),
   Section('ПОВЕДЕНИЕ ПЛЕЕРА'),
   CardSurface(child:Column(children:[
    StreamBuilder<LoopMode>(stream:widget.audio.loopModeStream,builder:(context,snapshot){final mode=snapshot.data??LoopMode.off;return ListTile(dense:true,leading:Glyph('repeat',color:teal,size:17),title:material.Text('Повтор воспроизведения',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text(mode==LoopMode.off?'Выключен':mode==LoopMode.one?'Повтор одного трека':'Повтор очереди',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()async{final next=mode==LoopMode.off?LoopMode.all:mode==LoopMode.all?LoopMode.one:LoopMode.off;await widget.audio.setLoopMode(next);if(mounted)setState((){});});}),
    Divider(color:line,height:1),
    ListTile(dense:true,leading:Glyph('eq',color:teal,size:17),title:material.Text('Эквалайзер',style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Открой управление звуковыми эффектами в плеере',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:(){Navigator.pop(c);ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:material.Text('Эквалайзер доступен на экране плеера')));}),
   ])),
   material.Padding(padding:EdgeInsets.only(top:12),child:material.Text('Громкость, скорость, повтор и таймер управляют текущим аудиоплеером. Параметры скорости сохраняются на устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.45)))
  ]));
}
class EfirChatServiceSettingsPage extends StatefulWidget {
 const EfirChatServiceSettingsPage({super.key});
 @override State<EfirChatServiceSettingsPage> createState()=>_EfirChatServiceSettingsPageState();
}
class _EfirChatServiceSettingsPageState extends State<EfirChatServiceSettingsPage> {
 bool compact=false,mutedChats=false,receipts=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();compact=p.getBool('efir_service_chat_compact')??false;mutedChats=p.getBool('efir_service_chat_muted')??false;receipts=p.getBool('efir_service_chat_receipts')??true;if(mounted)setState((){});}
 Future<void> _set(String k,bool v)async{final p=await SharedPreferences.getInstance();await p.setBool(k,v);if(mounted)setState((){if(k.endsWith('compact'))compact=v;if(k.endsWith('muted'))mutedChats=v;if(k.endsWith('receipts'))receipts=v;});}
 Widget _toggle(String k,String title,bool value)=>SwitchListTile(dense:true,activeThumbColor:teal,value:value,onChanged:(v)=>_set(k,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Настройки чатов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[Section('ОБЩЕНИЕ'),CardSurface(child:Column(children:[_toggle('efir_service_chat_compact','Компактный вид сообщений',compact),_toggle('efir_service_chat_muted','Без звука',mutedChats),_toggle('efir_service_chat_receipts','Подтверждения прочтения',receipts)])),material.Padding(padding:const EdgeInsets.only(top:10),child:material.Text('Параметры сохраняются на устройстве. Серверные статусы и синхронизация появятся после подключения чатов к серверу.',style:TextStyle(color:muted,fontSize:9,height:1.45)))]));
}

class EfirBusinessCenterPage extends StatefulWidget {
 final EfirBusinessKind kind; const EfirBusinessCenterPage({super.key,required this.kind});
 @override State<EfirBusinessCenterPage> createState()=>_EfirBusinessCenterPageState();
}
class _EfirBusinessCenterPageState extends State<EfirBusinessCenterPage> {
 final name=TextEditingController(),about=TextEditingController(); List<String> items=[]; bool loading=true;
 bool get author=>widget.kind==EfirBusinessKind.author; String get prefix=>author?'efir_author_':'efir_company_';
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString(prefix+'name')??'';about.text=p.getString(prefix+'about')??'';items=p.getStringList(prefix+'items')??[];if(mounted)setState(()=>loading=false);}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString(prefix+'name',name.text.trim());await p.setString(prefix+'about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:material.Text('Профиль ${author?'автора':'компании'} сохранён на устройстве')));}
 Future<void> _add()async{final t=TextEditingController(),d=TextEditingController();final ok=await showDialog<bool>(context:context,builder:(x)=>AlertDialog(backgroundColor:surface,title:material.Text(author?'Новая публикация':'Новая рекламная кампания',style:TextStyle(color:ink,fontSize:13)),content:Column(mainAxisSize:MainAxisSize.min,children:[TextField(controller:t,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Название')),TextField(controller:d,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание'))]),actions:[TextButton(onPressed:()=>Navigator.pop(x,false),child:material.Text('Отмена')),TextButton(onPressed:()=>Navigator.pop(x,true),child:material.Text('Сохранить'))]));if(ok==true&&t.text.trim().isNotEmpty){items.insert(0,t.text.trim()+(d.text.trim().isEmpty?'':' — '+d.text.trim()));final p=await SharedPreferences.getInstance();await p.setStringList(prefix+'items',items);if(mounted)setState((){});}t.dispose();d.dispose();}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text(author?'Кабинет автора':'Кабинет компании',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text(author?'ПРОФИЛЬ АВТОРА':'ПРОФИЛЬ КОМПАНИИ',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),TextField(controller:name,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:author?'Имя автора или проекта':'Название компании')),TextField(controller:about,maxLines:2,style:TextStyle(color:ink,fontSize:10),decoration:InputDecoration(labelText:'Описание')),Align(alignment:Alignment.centerRight,child:TextButton(onPressed:loading?null:_save,child:material.Text('Сохранить профиль',style:TextStyle(color:teal,fontSize:10))))])),
  Section(author?'АВТОРСКИЕ ПУБЛИКАЦИИ':'КОМПАНИЯ И РЕКЛАМА'),CardSurface(child:Column(children:[ListTile(dense:true,leading:Glyph(author?'mic':'business',color:teal,size:18),title:material.Text(author?'Мои публикации':'Мои рекламные кампании',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Сохранено: ${items.length}',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('plus',color:teal,size:16),onTap:_add),...items.take(8).map((v)=>ListTile(dense:true,title:material.Text(v,style:TextStyle(color:ink,fontSize:9)),leading:Glyph('document',color:muted,size:14)))])),
  Section(author?'МОНЕТИЗАЦИЯ АВТОРА':'МОНЕТИЗАЦИЯ КОМПАНИИ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text(author?'Отдельное направление: доход от авторских публикаций, контента и размещений.':'Отдельное направление: доход от рекламы, коммерческих размещений и услуг компании.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
  CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Профиль и черновики сохраняются локально. Начисления и реальные выплаты пока не выполняются — для них потребуется серверная и платёжная инфраструктура.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirFinanceCenterPage extends StatelessWidget {
 const EfirFinanceCenterPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Финансы и заработок',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('РАЗДЕЛЬНЫЙ УЧЁТ ДОХОДОВ'),CardSurface(child:Column(children:[ListTile(dense:true,leading:Glyph('mic',color:teal,size:18),title:material.Text('Доход автора',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Публикации и авторские размещения',style:TextStyle(color:muted,fontSize:8.5)),trailing:material.Text('0,00',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,leading:Glyph('business',color:teal,size:18),title:material.Text('Доход компании',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Реклама и коммерческие инструменты',style:TextStyle(color:muted,fontSize:8.5)),trailing:material.Text('0,00',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)))])),
  Section('ВЫПЛАТЫ И ОТЧЁТЫ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Баланс, история начислений, реквизиты и вывод средств появятся после подключения платёжной и серверной инфраструктуры. Сейчас это отдельный финансовый раздел без реальных денежных операций.',style:TextStyle(color:muted,fontSize:9,height:1.5)))),
 ]));
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const material.SizedBox(height:12),material.SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const material.Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}if(mounted)setState((){});}
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:material.Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:material.Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[material.Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),const material.SizedBox(height:5),material.Text('PIN-код и биометрическую блокировку добавим отдельным этапом с защищённым системным хранилищем. Сейчас эти способы защиты не активны.',style:TextStyle(color:muted,fontSize:9,height:1.45))]))),
  Section('ВАЖНО'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Эти переключатели сохраняются локально. Они не заменяют серверные правила доступа, шифрование переписки или защиту входа — такие функции заработают после подключения аккаунтов и сервера.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {final p=await SharedPreferences.getInstance();for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}if(mounted)setState((){});}
 Future<void> _set(String k,bool v) async {setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_notif_'+k,v);}
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:material.Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   material.Padding(padding:const EdgeInsets.only(top:12),child:material.Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:material.Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:material.Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:material.Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:material.Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:material.Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:material.Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:material.Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:material.Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:material.Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:material.Padding(padding:const EdgeInsets.all(12),child:material.Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirEditorPage extends StatefulWidget {
 const EfirEditorPage({super.key});
 @override State<EfirEditorPage> createState()=>_EfirEditorPageState();
}
class _EfirEditorPageState extends State<EfirEditorPage>{
 final titleController=TextEditingController();
 @override void initState(){super.initState();titleController.text=catalogHeroTitle.replaceAll('\\n',' ');}
 @override void dispose(){titleController.dispose();super.dispose();}
 Future<void> save() async {
  catalogHeroTitle=titleController.text.trim().isEmpty?'Лучшая музыка\\nдля тебя':titleController.text.trim();
  await saveEditorConfig();
  themeRevision.value++;
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:material.Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:material.Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    material.Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const material.SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:material.Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const material.SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const material.Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final ValueChanged<int> onPlay;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.onPlay,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:material.Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:material.Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:material.Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:material.SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[material.Padding(padding:EdgeInsets.all(16),child:material.Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),material.Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:material.Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:material.Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:material.Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),material.SizedBox(height:8),material.Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),material.SizedBox(height:4),material.Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:material.Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover('assets/chill_morning.jpg',size:48,radius:8),title:material.Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:material.Text('${e.value.length} треков',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)material.Padding(padding:EdgeInsets.all(18),child:material.Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[material.Expanded(child:material.Text('${items.length} треков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:_addTrack,child:material.Text('Добавить музыку',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)material.Padding(padding:EdgeInsets.all(20),child:material.Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover('assets/mountain_cover.jpg',size:38),title:material.Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final ValueChanged<int> onPlay;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.onPlay,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Relax'];
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){final q=input.text.trim().toLowerCase();final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)).toList();final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:material.Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:tags.map((s)=>ActionChip(label:material.Text(s,style:TextStyle(color:ink,fontSize:9)),backgroundColor:tile,side:BorderSide.none,onPressed:(){input.text=s;setState((){});})).toList()),
 Section('Недавно слушали'),if(recent.isEmpty)material.Padding(padding:EdgeInsets.all(12),child:material.Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover('assets/chill_morning.jpg',size:38),title:material.Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:material.Text('Недавно прослушано',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 Section('Избранное'),if(widget.favorites.isEmpty)material.Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10)) else ...widget.tracks.asMap().entries.where((e)=>widget.favorites.contains(e.value.path)).take(8).map((e)=>ListTile(dense:true,title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(e.key))),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)material.Padding(padding:EdgeInsets.all(12),child:material.Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover('assets/mountain_cover.jpg',size:38),title:material.Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:material.Text('Локальный файл',style:TextStyle(color:muted,fontSize:9)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:material.Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),material.SizedBox(height:13),
  Center(child:material.Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:material.Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),material.SizedBox(height:15),
  Row(children:[material.Text('12:34',style:TextStyle(color:ink,fontSize:9)),material.Expanded(child:material.Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),material.Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  material.SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),material.SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),material.Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
}
