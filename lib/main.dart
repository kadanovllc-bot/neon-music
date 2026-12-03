import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter/services.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:audio_session/audio_session.dart';
import 'package:just_audio_background/just_audio_background.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shorebird_updater/shorebird_updater.dart';
import 'package:flutter_contacts/flutter_contacts.dart';
import 'package:share_plus/share_plus.dart';
import 'package:video_player/video_player.dart';
import 'package:camera/camera.dart';
import 'package:local_auth/local_auth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'podcasts.dart';
import 'core/audio/playback_write_queue.dart';
import 'music_catalog.dart';
import 'core/audio/audio_genre_metadata.dart';

bool _isEfirMusicMediaItem(Object? value) {
 if(value is! MediaItem)return false;
 return value.extras?['efir_source']=='music'||value.album=='Эфир';
}

Future<void> _efirMusicVolumeSaveQueue=Future<void>.value();

Future<void> _saveEfirMusicVolume(double value) {
 final operation=_efirMusicVolumeSaveQueue.then((_) async {
  final prefs=await SharedPreferences.getInstance();
  final saved=await prefs.setDouble('efir_player_volume_v1',value);
  if(!saved)throw StateError('Player volume preference was not saved');
 });
 _efirMusicVolumeSaveQueue=operation.catchError((Object error){
  debugPrint('Эфир music volume preference: $error');
 });
 return operation;
}

final GlobalKey<NavigatorState> efirNavigatorKey = GlobalKey<NavigatorState>();
const FlutterSecureStorage efirSecureStorage = FlutterSecureStorage();
final LocalAuthentication efirLocalAuth = LocalAuthentication();
final ValueNotifier<bool> efirAppLockState = ValueNotifier<bool>(false);
bool efirBiometricInProgress = false;
StreamSubscription<void>? efirNoisyOutputSubscription;
StreamSubscription<Set<AudioDevice>>? efirAudioDevicesSubscription;
final ValueNotifier<String> efirAudioOutputStatus=ValueNotifier<String>('Определяем аудиовыход…');
StreamSubscription<AudioInterruptionEvent>? efirInterruptionSubscription;
bool efirWasPlayingBeforeInterruption=false;
bool efirWasDuckedBeforeInterruption=false;
double? efirVolumeBeforeDucking;
int efirInterruptionIntentRevision=-1;
String? efirInterruptedMediaId;

Color bg=Color(0xFFFFFFFF), surface=Color(0xFFF4F6F8), tile=Color(0xFFE9EEF2);
Color ink=Color(0xFF17212B), muted=Color(0xFF707579), teal=Color(0xFF3390EC), line=Color(0xFFDDE3E8);
final ValueNotifier<int> themeRevision=ValueNotifier<int>(0);
final ValueNotifier<int> efirFavoritesRevision=ValueNotifier<int>(0);
final ValueNotifier<bool?> efirBackgroundAudioReady=ValueNotifier<bool?>(null);
String? wallpaperPath;
final ValueNotifier<String?> efirProfileAvatar = ValueNotifier<String?>(null);
double wallpaperDim=0.28;
int chatWallpaperPreset=0;
const List<List<Color>> chatWallpaperGradients=[
 [Color(0xFFEAF7F8),Color(0xFFD8EEF0)],
 [Color(0xFF20252B),Color(0xFF11161B)],
 [Color(0xFF25252B),Color(0xFF101114)],
 [Color(0xFF111316),Color(0xFF050607)],
 [Color(0xFF17191D),Color(0xFF292B30)],
 [Color(0xFF17344A),Color(0xFF10283A)],
 [Color(0xFF78639C),Color(0xFF4F426F)],
 [Color(0xFF56565A),Color(0xFF38383C)],
 [Color(0xFFF4F4F2),Color(0xFFE5E5E2)],
 [Color(0xFF52677C),Color(0xFF263B51)],
];
class ChatWallpaperPatternPainter extends CustomPainter {
  final bool dark;
  final int preset;
  const ChatWallpaperPatternPainter({this.dark=false,this.preset=0});
  @override
  void paint(Canvas canvas, Size size) {
    final baseColor = preset==5 ? const Color(0xFFD77C75) : preset==6 ? const Color(0xFF35275E) : preset==8 ? const Color(0xFF777777) : (dark ? Colors.white : const Color(0xFF39799A));
    final color=baseColor.withOpacity(dark ? 0.19 : 0.22);
    final line=Paint()..color=color..style=PaintingStyle.stroke..strokeWidth=1.25;
    final fill=Paint()..color=color..style=PaintingStyle.fill;
    final step = preset==2 || preset==3 ? 76.0 : preset==6 || preset==7 ? 104.0 : 88.0;
    for(double y=18;y<size.height+step;y+=step){
      for(double x=18;x<size.width+step;x+=step){
        final k=((x/step).round()+(y/step).round()+preset)%5;
        final cx=x+(k.isOdd?24:0), cy=y+(k.isEven?18:0);
        if(k==0){
          if(preset==1 || preset==5){
            canvas.drawCircle(Offset(cx,cy),11,line);
            canvas.drawCircle(Offset(cx,cy),5,line);
            canvas.drawLine(Offset(cx-15,cy-13),Offset(cx-7,cy-5),line);
          } else if(preset==7){
            canvas.drawCircle(Offset(cx,cy),12,line);
            canvas.drawCircle(Offset(cx+3,cy-2),2,fill);
            canvas.drawArc(Rect.fromCircle(center:Offset(cx,cy+3),radius:6),.2,2.7,false,line);
          } else {
            canvas.drawCircle(Offset(cx,cy),13,line);
            canvas.drawCircle(Offset(cx,cy),4,fill);
          }
        } else if(k==1){
          if(preset==1 || preset==5){
            canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center:Offset(cx,cy),width:19,height:25),const Radius.circular(3)),line);
            canvas.drawLine(Offset(cx-5,cy+8),Offset(cx+5,cy+8),line);
          } else {
            final p=Path()..moveTo(cx-13,cy-7)..quadraticBezierTo(cx,cy-17,cx+13,cy-5)..quadraticBezierTo(cx+5,cy+4,cx-7,cy+12)..close();
            canvas.drawPath(p,line);
          }
        } else if(k==2){
          if(preset==6){
            canvas.drawRect(Rect.fromCenter(center:Offset(cx,cy),width:20,height:24),line);
            canvas.drawLine(Offset(cx-6,cy-4),Offset(cx+6,cy-4),line);
            canvas.drawLine(Offset(cx-6,cy+2),Offset(cx+6,cy+2),line);
          } else {
            canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center:Offset(cx,cy),width:23,height:16),const Radius.circular(6)),line);
            canvas.drawLine(Offset(cx-6,cy),Offset(cx+6,cy),line);
          }
        } else if(k==3){
          final p=Path()..moveTo(cx-12,cy+8)..lineTo(cx+12,cy-8)..lineTo(cx+5,cy+11)..lineTo(cx,cy+2)..close();
          canvas.drawPath(p,line);
        } else {
          canvas.drawArc(Rect.fromCircle(center:Offset(cx,cy),radius:12),.3,4.8,false,line);
          canvas.drawCircle(Offset(cx+13,cy-10),2.5,fill);
        }
      }
    }
  }
  @override
  bool shouldRepaint(covariant ChatWallpaperPatternPainter oldDelegate)=>oldDelegate.dark!=dark||oldDelegate.preset!=preset;
}
double interfaceTextScale=1.0;
double cardCornerRadius=12.0;
Timer? efirSleepTimer;
String catalogHeroTitle='Лучшая музыка\\nдля тебя';
bool showCatalogGenres=true, showCatalogPlaylists=true, showCatalogLocalMusic=true;
const String efirRemoteConfigUrl='https://raw.githubusercontent.com/kadanovllc-bot/neon-music/main/config/efir_remote_config.json';
String efirSleepLabel='Выключен';
int selectedTheme=0, selectedAccent=0;
const themeNames=['Telegram — светлая','Telegram — тёмная'];
const themePalettes=[
 [Color(0xFFFFFFFF),Color(0xFFF4F6F8),Color(0xFFE9EEF2),Color(0xFF17212B),Color(0xFF707579),Color(0xFFDDE3E8)],
 [Color(0xFF17212B),Color(0xFF212A34),Color(0xFF2B3540),Color(0xFFF5F7FA),Color(0xFFA8B3C2),Color(0xFF303B47)]
];
const accentColors=[Color(0xFF3390EC),Color(0xFF4EAA5B),Color(0xFFE17055),Color(0xFFE5A000),Color(0xFF26A6A1),Color(0xFF8E6AC8),Color(0xFFE05C83),Color(0xFF607D8B)];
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
 await prefs.setInt('efir_chat_wallpaper_preset',chatWallpaperPreset);
 await prefs.setDouble('efir_text_scale',interfaceTextScale);
 await prefs.setDouble('efir_card_radius',cardCornerRadius);
}

Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();
 // Register the Android media session before creating AudioPlayer.
 // This ordering is required for reliable lock-screen and background controls.
 try {
  await JustAudioBackground.init(
   androidNotificationChannelId:'ru.efir.music.playback',
   androidNotificationChannelName:'Эфир',
   androidNotificationChannelDescription:'Управление музыкой и подкастами',
   androidNotificationIcon:'mipmap/ic_launcher',
   androidNotificationOngoing:true,
   // Keep the media notification available while paused so playback can be
   // resumed from the lock screen, notification shade or headset controls.
   androidStopForegroundOnPause:false,
   rewindInterval:const Duration(seconds:15),
   fastForwardInterval:const Duration(seconds:30),
   preloadArtwork:true,
   artDownscaleWidth:512,
   artDownscaleHeight:512,
  );
  efirBackgroundAudioReady.value=true;
 } catch(e) {
  efirBackgroundAudioReady.value=false;
  debugPrint('Audio service initialization failed: $e');
 }
 final audioSession=await AudioSession.instance;
 await audioSession.configure(const AudioSessionConfiguration.music());
 efirEqualizer=AndroidEqualizer();
 // Use explicit interruption handling so per-service resume preferences are honored.
 efirAudioPlayer=AudioPlayer(handleInterruptions:false,audioPipeline:AudioPipeline(androidAudioEffects:[efirEqualizer]));
 efirInterruptionSubscription=audioSession.interruptionEventStream.listen((event){
  unawaited(() async {
   final tag=efirAudioPlayer.sequenceState.currentSource?.tag;
   final mediaId=tag is MediaItem?tag.id:null;
   if(event.begin){
    // Ignore duplicate begin notifications; retain the first playback snapshot.
    if(efirWasPlayingBeforeInterruption||efirWasDuckedBeforeInterruption)return;
    efirInterruptedMediaId=mediaId;
    efirInterruptionIntentRevision=efirPlaybackRestoreGuard.revision;
    if(!efirAudioPlayer.playing)return;
    if(event.type==AudioInterruptionType.duck){
     efirWasDuckedBeforeInterruption=true;
     efirVolumeBeforeDucking=efirAudioPlayer.volume;
     await efirAudioPlayer.setVolume((efirAudioPlayer.volume*0.2).clamp(0.0,1.0));
    }else{
     efirWasPlayingBeforeInterruption=true;
     await efirAudioPlayer.pause();
    }
    return;
   }
   final shouldResume=efirWasPlayingBeforeInterruption;
   final wasDucked=efirWasDuckedBeforeInterruption;
   final interruptedId=efirInterruptedMediaId;
   final intentRevision=efirInterruptionIntentRevision;
   efirWasPlayingBeforeInterruption=false;
   efirWasDuckedBeforeInterruption=false;
   efirInterruptedMediaId=null;
   efirInterruptionIntentRevision=-1;
   if(wasDucked){
    final restoreVolume=efirVolumeBeforeDucking;
    efirVolumeBeforeDucking=null;
    if(restoreVolume!=null)await efirAudioPlayer.setVolume(restoreVolume);
   }
   if(!shouldResume)return;
   final currentTag=efirAudioPlayer.sequenceState.currentSource?.tag;
   final currentId=currentTag is MediaItem?currentTag.id:null;
   // Do not resume a different track or override a play/pause action made
   // by the user while the call/system interruption was active.
   if(interruptedId!=null&&currentId!=interruptedId)return;
   if(intentRevision!=efirPlaybackRestoreGuard.revision)return;
   final prefs=await SharedPreferences.getInstance();
   final isPodcast=currentTag is MediaItem&&
    (currentTag.extras?['efir_source']=='podcast'||currentTag.album=='Подкасты');
   final key=isPodcast?'efir_podcasts_resume_after_calls':'efir_music_resume_after_calls';
   // Preference loading is asynchronous; revalidate intent and source
   // identity immediately before resuming the shared player.
   final latestTag=efirAudioPlayer.sequenceState.currentSource?.tag;
   final latestId=latestTag is MediaItem?latestTag.id:null;
   final latestIsPodcast=latestTag is MediaItem&&
    (latestTag.extras?['efir_source']=='podcast'||latestTag.album=='Подкасты');
   if(intentRevision==efirPlaybackRestoreGuard.revision&&
      latestId==interruptedId&&latestIsPodcast==isPodcast&&
      (prefs.getBool(key)??true)&&!efirAudioPlayer.playing){
    await efirAudioPlayer.play();
   }
  }().catchError((e){debugPrint('Audio interruption handling failed: $e');}));
 },onError:(Object error,StackTrace stack){
  // Stream-level audio-session errors are separate from failures in the
  // asynchronous event handler; contain both to protect app playback.
  debugPrint('Audio interruption stream: $error');
 });
 efirAudioDevicesSubscription=audioSession.devicesStream.listen((devices){
  final outputs=devices.where((device)=>device.isOutput).toList();
  final labels=outputs.map((device){
   switch(device.type.name){
    case 'bluetoothA2dp': case 'bluetoothSco': case 'bluetoothLe': return 'Bluetooth';
    case 'wiredHeadset': case 'wiredHeadphones': return 'Проводные наушники';
    case 'builtInSpeaker': case 'builtInSpeakerSafe': return 'Динамик телефона';
    case 'builtInEarpiece': return 'Разговорный динамик';
    case 'hdmi': case 'displayPort': return 'Внешний дисплей';
    default: return device.name.isNotEmpty?device.name:'Внешнее устройство';
   }
  }).toSet();
  efirAudioOutputStatus.value=labels.isEmpty?'Аудиовыход не определён':labels.join(' · ');
 },onError:(Object error){debugPrint('Audio device monitoring failed: $error');});
 efirNoisyOutputSubscription=audioSession.becomingNoisyEventStream.listen((_) {
  unawaited(() async {
   // Capture the active source before reading preferences. The preference
   // lookup can yield while the user switches tracks or services.
   final initialTag=efirAudioPlayer.sequenceState.currentSource?.tag;
   final initialId=initialTag is MediaItem?initialTag.id:null;
   final initialIsPodcast=initialTag is MediaItem&&(initialTag.extras?['efir_source']=='podcast'||initialTag.album=='Подкасты');
   final intentRevision=efirPlaybackRestoreGuard.revision;
   final prefs=await SharedPreferences.getInstance();
   final currentTag=efirAudioPlayer.sequenceState.currentSource?.tag;
   final currentId=currentTag is MediaItem?currentTag.id:null;
   final currentIsPodcast=currentTag is MediaItem&&(currentTag.extras?['efir_source']=='podcast'||currentTag.album=='Подкасты');
   final key=initialIsPodcast?'efir_podcasts_pause_on_disconnect':'efir_music_pause_on_disconnect';
   // Never pause a newly selected source because of a delayed disconnect
   // event belonging to the previous source.
   if(initialId!=null&&currentId==initialId&&currentIsPodcast==initialIsPodcast&&
      intentRevision==efirPlaybackRestoreGuard.revision&&
      (prefs.getBool(key)??true)&&efirAudioPlayer.playing){
    // Reconnection deliberately does not auto-resume: the user starts audio.
    efirPlaybackRestoreGuard.markUserInteraction();
    await efirAudioPlayer.pause();
   }
  }().catchError((e){debugPrint('Pause after audio output disconnect: $e');}));
 },onError:(Object error,StackTrace stack){
  // A plugin stream error must not escape the audio-session listener.
  debugPrint('Audio output disconnect stream: $error');
 });

 try { final prefs=await SharedPreferences.getInstance(); final savedAvatar=prefs.getString('efir_profile_avatar_path'); final avatarExists=savedAvatar!=null&&savedAvatar.isNotEmpty&&await File(savedAvatar).exists(); efirProfileAvatar.value=avatarExists?savedAvatar:null; applyPalette(prefs.getInt('efir_theme')??0,prefs.getInt('efir_accent')??0); final wp=prefs.getString('efir_wallpaper')??''; wallpaperPath=wp.isEmpty?null:wp; wallpaperDim=prefs.getDouble('efir_wallpaper_dim')??0.28; chatWallpaperPreset=prefs.getInt('efir_chat_wallpaper_preset')??0; interfaceTextScale=prefs.getDouble('efir_text_scale')??1.0; cardCornerRadius=prefs.getDouble('efir_card_radius')??12.0; } catch (_) {}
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
 SharedPreferences? prefs;
 HttpClient? client;
 try {
  prefs=await SharedPreferences.getInstance();
  client=HttpClient()..connectionTimeout=const Duration(seconds:4);
  final request=await client.getUrl(Uri.parse(efirRemoteConfigUrl));
  final response=await request.close().timeout(const Duration(seconds:5));
  if(response.statusCode==200){
   const maxConfigBytes=64*1024;
   final mime=response.headers.contentType?.mimeType.toLowerCase();
   // GitHub raw serves JSON files as text/plain; reject HTML and other
   // unexpected payloads before attempting to decode remote configuration.
   if(mime!=null&&mime!='application/json'&&mime!='text/plain'&&!mime.endsWith('+json')){
    throw FormatException('Unexpected remote config content type: $mime');
   }
   if(response.contentLength>maxConfigBytes){
    throw const FormatException('Remote config exceeds 64 KB');
   }
   final bytes=BytesBuilder(copy:false);
   var received=0;
   final bodyStarted=Stopwatch()..start();
   await for(final chunk in response.timeout(const Duration(seconds:5))){
    received+=chunk.length;
    if(received>maxConfigBytes||bodyStarted.elapsed>const Duration(seconds:10)){
     throw const FormatException('Remote config response limit exceeded');
    }
    bytes.add(chunk);
   }
   final data=jsonDecode(utf8.decode(bytes.takeBytes())) as Map<String,dynamic>;
   if(!prefs.containsKey('editor_hero_title') && data['heroTitle'] is String) catalogHeroTitle=data['heroTitle'];
   if(!prefs.containsKey('editor_genres') && data['showGenres'] is bool) showCatalogGenres=data['showGenres'];
   if(!prefs.containsKey('editor_playlists') && data['showPlaylists'] is bool) showCatalogPlaylists=data['showPlaylists'];
   if(!prefs.containsKey('editor_local_music') && data['showLocalMusic'] is bool) showCatalogLocalMusic=data['showLocalMusic'];
  }
 } catch(e){
  debugPrint('Эфир remote config: $e');
 } finally {
  client?.close(force:true);
 }
 // Local creator settings remain authoritative even when the network is
 // unavailable. A failed preferences initialization is contained above.
 if(prefs!=null){
  catalogHeroTitle=prefs.getString('editor_hero_title')??catalogHeroTitle;
  showCatalogGenres=prefs.getBool('editor_genres')??showCatalogGenres;
  showCatalogPlaylists=prefs.getBool('editor_playlists')??showCatalogPlaylists;
  showCatalogLocalMusic=prefs.getBool('editor_local_music')??showCatalogLocalMusic;
 }
 themeRevision.value++;
}
Future<void> saveEditorConfig() async {
 final p=await SharedPreferences.getInstance();
 await p.setString('editor_hero_title',catalogHeroTitle);
 await p.setBool('editor_genres',showCatalogGenres);
 await p.setBool('editor_playlists',showCatalogPlaylists);
 await p.setBool('editor_local_music',showCatalogLocalMusic);
}
class UserAvatar extends StatelessWidget {
  final String label; final double radius; final bool group; final bool own;
  const UserAvatar({super.key,required this.label,this.radius=20,this.group=false,this.own=false});
  @override Widget build(BuildContext context)=>own
    ?ValueListenableBuilder<String?>(valueListenable:efirProfileAvatar,builder:(c,path,_)=>CircleAvatar(radius:radius,backgroundColor:tile,backgroundImage:path!=null&&File(path).existsSync()?FileImage(File(path)):null,child:path==null?Icon(Icons.person_outline,color:teal,size:radius):null))
    :CircleAvatar(radius:radius,backgroundColor:tile,child:group?Icon(Icons.groups_outlined,color:teal,size:radius):Text(label.trim().isEmpty?'?':label.trim().substring(0,1).toUpperCase(),style:TextStyle(color:teal,fontSize:radius*.78,fontWeight:FontWeight.w700)));
}

class CameraStoryPage extends StatefulWidget {
  final bool avatarMode;
  const CameraStoryPage({super.key,this.avatarMode=false});
  @override State<CameraStoryPage> createState()=>_CameraStoryPageState();
}
class _CameraStoryPageState extends State<CameraStoryPage> {
  CameraController? _camera; bool _initializing=true,_recording=false,_saving=false,_resumeMusicAfterRecording=false;
  String _mode='photo'; String? _error;
  @override void initState(){super.initState();_initCamera();}
  Future<void> _initCamera() async {
    try {
      final cameras=await availableCameras();
      if(cameras.isEmpty)throw CameraException('NoCamera','Камера не найдена');
      final selected=cameras.firstWhere((c)=>c.lensDirection==CameraLensDirection.back,orElse:()=>cameras.first);
      final prefs=await SharedPreferences.getInstance();
      // Camera capture must remain available if the shared audio preference
      // is malformed or the audio player rejects a volume update.
      try{
       final savedPlayerVolume=prefs.getDouble('efir_player_volume_v1');
       if(savedPlayerVolume!=null&&savedPlayerVolume.isFinite){
        await efirAudioPlayer.setVolume(savedPlayerVolume.clamp(0.0,1.0).toDouble());
       }else if(savedPlayerVolume!=null){
        debugPrint('Camera audio volume restore skipped: invalid saved value');
       }
      }catch(error){debugPrint('Camera audio volume restore: $error');}
      final microphoneEnabled=prefs.getBool('efir_chat_global_microphone')??true;
      final controller=CameraController(selected,ResolutionPreset.high,enableAudio:microphoneEnabled);
      await controller.initialize();
      if(!mounted){await controller.dispose();return;}
      setState(()=>_camera=controller);
    } catch(e){_error='Не удалось открыть камеру. Проверьте разрешение камеры и микрофона.';debugPrint('Эфир camera: $e');}
    finally{if(mounted)setState(()=>_initializing=false);}
  }
  Future<String> _saveMedia(String source,String ext) async {
    final dir=await getApplicationDocumentsDirectory();
    final targetDir=Directory('${dir.path}${Platform.pathSeparator}efir_media');
    if(!await targetDir.exists())await targetDir.create(recursive:true);
    final target='${targetDir.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}.$ext';
    await File(source).copy(target);return target;
  }
  Future<void> _capture() async {
    final camera=_camera;if(camera==null||!camera.value.isInitialized||_saving)return;
    if(_mode=='live'){
      await showDialog<void>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Прямой эфир',style:TextStyle(color:ink)),content:Text('Камера готова. Для подключения зрителей и запуска настоящей трансляции нужно подключить сервер прямых эфиров. Он пока не настроен.',style:TextStyle(color:muted,fontSize:12)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Понятно',style:TextStyle(color:teal)))]));
      return;
    }
    if(_mode=='video'&&!_recording){
      try{
        final prefs=await SharedPreferences.getInstance();
        if((prefs.getBool('efir_chat_global_pause_recording')??true)&&efirAudioPlayer.playing){_resumeMusicAfterRecording=true;await efirAudioPlayer.pause();}
        await camera.startVideoRecording();
        if(mounted)setState(()=>_recording=true);
      }catch(e){
        if(_resumeMusicAfterRecording){_resumeMusicAfterRecording=false;await efirAudioPlayer.play();}
        _showError('Не удалось начать запись видео.');
      }
      return;
    }
    setState(()=>_saving=true);
    try {
      String path;
      if(_mode=='photo'){final x=await camera.takePicture();path=await _saveMedia(x.path,'jpg');}
      else {final x=await camera.stopVideoRecording();path=await _saveMedia(x.path,'mp4');}
      if(_resumeMusicAfterRecording){_resumeMusicAfterRecording=false;await efirAudioPlayer.play();}
      if(!mounted)return;
      if(_recording)setState(()=>_recording=false);
      Navigator.pop(context,path);
    } catch(e){_showError('Не удалось сохранить материал.');}
    finally{if(mounted)setState(()=>_saving=false);}
  }
  void _showError(String message){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(message)));}
  @override void dispose(){_camera?.dispose();super.dispose();}
  @override Widget build(BuildContext context){
    final camera=_camera;
    return Scaffold(backgroundColor:Colors.black,body:SafeArea(child:Stack(fit:StackFit.expand,children:[
      if(camera!=null&&camera.value.isInitialized)CameraPreview(camera) else Center(child:Text(_error??'Открываем камеру…',style:const TextStyle(color:Colors.white,fontSize:13))),
      Positioned(top:8,left:12,right:12,child:Row(children:[IconButton(onPressed:()=>Navigator.pop(context),icon:const Icon(Icons.close,color:Colors.white)),const Spacer(),if(_mode=='photo'&&!widget.avatarMode)const Text('ИСТОРИЯ',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
      Positioned(left:0,right:0,bottom:20,child:Column(mainAxisSize:MainAxisSize.min,children:[
        if(!widget.avatarMode)Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          _modeButton('Фото','photo'),const SizedBox(width:24),_modeButton('Видео','video'),const SizedBox(width:24),_modeButton('Эфир','live'),
        ]),
        const SizedBox(height:22),
        Row(mainAxisAlignment:MainAxisAlignment.center,children:[
          GestureDetector(onTap:_capture,child:Container(width:76,height:76,decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:Colors.white,width:4)),child:Center(child:Container(width:58,height:58,decoration:BoxDecoration(color:_recording?Colors.red:Colors.white,shape:BoxShape.circle))))),
        ]),
        const SizedBox(height:12),
        Text(widget.avatarMode?'Сделать фото профиля':_recording?'Нажмите, чтобы завершить запись':_mode=='live'?'Подготовить прямой эфир':_mode=='video'?'Начать запись видео':'Снять фото',style:const TextStyle(color:Colors.white,fontSize:11)),
      ])),
      if(_saving||_initializing)const Center(child:CircularProgressIndicator(color:Colors.white)),
    ])));
  }
  Widget _modeButton(String label,String mode)=>GestureDetector(onTap:()=>setState(()=>_mode=mode),child:Container(padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),decoration:BoxDecoration(color:_mode==mode?Colors.white.withOpacity(.24):Colors.transparent,borderRadius:BorderRadius.circular(20)),child:Text(label,style:TextStyle(color:Colors.white,fontSize:12,fontWeight:_mode==mode?FontWeight.w700:FontWeight.w400))));
}

class StoryRingPainter extends CustomPainter {
  final int segments; StoryRingPainter({required this.segments});
  @override void paint(Canvas canvas,Size size){
    final count=segments<=0?1:segments;final rect=Offset.zero&size;final paint=Paint()..style=PaintingStyle.stroke..strokeWidth=2.2..strokeCap=StrokeCap.round..color=segments>0?teal:muted;
    const gap=.10;final sweep=(2*3.141592653589793/count)-gap;
    for(int i=0;i<count;i++){final start=-3.141592653589793/2+i*(sweep+gap);canvas.drawArc(rect.deflate(1.5),start,sweep,false,paint);}
  }
  @override bool shouldRepaint(covariant StoryRingPainter old)=>old.segments!=segments;
}
class EfirInAppBrowserPage extends StatefulWidget {
 final String url;
 const EfirInAppBrowserPage({super.key,required this.url});
 @override State<EfirInAppBrowserPage> createState()=>_EfirInAppBrowserPageState();
}
class _EfirInAppBrowserPageState extends State<EfirInAppBrowserPage> {
 late final WebViewController controller;
 bool loading=true;
 @override void initState(){
  super.initState();
  controller=WebViewController()
   ..setJavaScriptMode(JavaScriptMode.unrestricted)
   ..setNavigationDelegate(NavigationDelegate(
    onPageStarted:(_){if(mounted)setState(()=>loading=true);},
    onPageFinished:(_){if(mounted)setState(()=>loading=false);},
    onWebResourceError:(e){if(mounted)setState(()=>loading=false);},
   ))
   ..loadRequest(Uri.parse(widget.url));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  backgroundColor:bg,
  appBar:AppBar(
   backgroundColor:bg,
   leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Icon(Icons.close,color:ink)),
   title:Text('Браузер',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w600)),
   actions:[IconButton(onPressed:()=>controller.reload(),icon:Icon(Icons.refresh,color:teal))],
  ),
  body:Stack(children:[
   WebViewWidget(controller:controller),
   if(loading)LinearProgressIndicator(minHeight:2,color:teal,backgroundColor:line),
  ]),
 );
}

class StoryViewerPage extends StatefulWidget {
  final List<String> paths; const StoryViewerPage({super.key,required this.paths});
  @override State<StoryViewerPage> createState()=>_StoryViewerPageState();
}
class _StoryViewerPageState extends State<StoryViewerPage> {
  int index=0;Timer? timer;VideoPlayerController? video;bool _resumeMusicAfterVideo=false;bool mediaSwipeEnabled=true;
  @override void initState(){super.initState();_loadMediaPreference();_load();}
  Future<void> _loadMediaPreference() async {final p=await SharedPreferences.getInstance();if(mounted)setState(()=>mediaSwipeEnabled=p.getBool('efir_chat_global_media_swipe')??true);}
  Future<void> _load() async {
    timer?.cancel();await video?.dispose();video=null;
    if(index>=widget.paths.length){if(mounted)Navigator.pop(context);return;}
    final path=widget.paths[index];
    if(path.toLowerCase().endsWith('.mp4')){
      final v=VideoPlayerController.file(File(path));video=v;
      try{
        if(!_resumeMusicAfterVideo)_resumeMusicAfterVideo=await _pauseMusicForMedia();
        if(!mounted||!identical(video,v)){await v.dispose();return;}
        await v.initialize();
        if(!mounted||!identical(video,v)){await v.dispose();return;}
        await v.play();
        if(!mounted||!identical(video,v)){await v.dispose();return;}
        v.addListener(_videoTick);
        setState((){});
      }catch(e){
        debugPrint('Эфир story video playback failed: $e');
        if(mounted&&identical(video,v))_next();
      }
    }else{
      await _resumeMusicAfterMedia(_resumeMusicAfterVideo);_resumeMusicAfterVideo=false;
      if(mounted)setState((){});
      timer=Timer(const Duration(seconds:5),_next);
    }
  }
  void _videoTick(){final v=video;if(v!=null&&v.value.isInitialized&&v.value.position>=v.value.duration&&!v.value.isPlaying)_next();}
  void _next(){if(!mounted)return;setState(()=>index++);_load();}
  void _previous(){if(index<=0)return;setState(()=>index--);_load();}
  @override void dispose(){timer?.cancel();video?.removeListener(_videoTick);video?.dispose();_resumeMusicAfterMedia(_resumeMusicAfterVideo);super.dispose();}
  @override
  Widget build(BuildContext context) {
    final path = widget.paths[index.clamp(0, widget.paths.length - 1).toInt()];
    return Scaffold(
      backgroundColor: Colors.black,
      body: GestureDetector(
        onTapDown: (d) {
          if (!mediaSwipeEnabled) return;
          if (d.localPosition.dx < MediaQuery.of(context).size.width * .35) {
            _previous();
          } else {
            _next();
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (path.toLowerCase().endsWith('.mp4') && video != null && video!.value.isInitialized)
              Center(child: AspectRatio(aspectRatio: video!.value.aspectRatio, child: VideoPlayer(video!)))
            else
              Center(child: Image.file(File(path), fit: BoxFit.contain)),
            Positioned(
              top: MediaQuery.of(context).padding.top + 10,
              left: 12,
              right: 12,
              child: Row(
                children: List.generate(
                  widget.paths.length,
                  (i) => Expanded(
                    child: Container(
                      height: 3,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      decoration: BoxDecoration(
                        color: i <= index ? Colors.white : Colors.white24,
                        borderRadius: BorderRadius.circular(3),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: MediaQuery.of(context).padding.top + 22,
              right: 8,
              child: IconButton(
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close, color: Colors.white),
              ),
            ),
            const Positioned(
              bottom: 28,
              left: 16,
              child: Text('Моя история', style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w600)),
            ),
          ],
        ),
      ),
    );
  }
}

class Track { String title; final String path; String? artist,album,year,artworkPath; Track(this.title,this.path,{this.artist,this.album,this.year,this.artworkPath}); String get displayArtist=>artist??'Локальный файл'; }

late final AndroidEqualizer efirEqualizer;
late final AudioPlayer efirAudioPlayer;

Future<Uri>? _efirDefaultArtworkFuture;
Future<Uri> _efirDefaultArtworkUri() {
 return _efirDefaultArtworkFuture ??= () async {
  final directory=await getApplicationSupportDirectory();
  final artwork=File('${directory.path}/efir_default_media_artwork.jpg');
  if(!await artwork.exists()){
   final data=await rootBundle.load('assets/mountain_cover.jpg');
   await artwork.writeAsBytes(data.buffer.asUint8List(),flush:true);
  }
  return artwork.uri;
 }();
}

Future<bool> _pauseMusicForMedia() async {
 final prefs=await SharedPreferences.getInstance();
 if(!(prefs.getBool('efir_chat_global_pause_media')??false))return false;
 if(!efirAudioPlayer.playing)return false;
 await efirAudioPlayer.pause();
 return true;
}
Future<void> _resumeMusicAfterMedia(bool shouldResume) async {
 if(shouldResume&&!efirAudioPlayer.playing)await efirAudioPlayer.play();
}
class EfirApp extends StatelessWidget {
 EfirApp({super.key});
 @override Widget build(BuildContext c)=>AnimatedBuilder(animation:themeRevision,builder:(context,_)=>
  MaterialApp(navigatorKey:efirNavigatorKey,title:'Эфир',debugShowCheckedModeBanner:false,
   theme:ThemeData(useMaterial3:true,scaffoldBackgroundColor:Colors.transparent,colorScheme:ColorScheme.fromSeed(seedColor:teal,brightness:selectedTheme==1?Brightness.dark:Brightness.light).copyWith(primary:teal,secondary:teal,surface:surface,onSurface:ink,outline:line),dividerColor:line,iconTheme:IconThemeData(color:muted,size:22),appBarTheme:AppBarTheme(backgroundColor:bg,foregroundColor:ink,elevation:0,centerTitle:false),inputDecorationTheme:InputDecorationTheme(filled:true,fillColor:tile,border:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide.none),enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide.none),focusedBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(12),borderSide:BorderSide(color:teal,width:1.2)),hintStyle:TextStyle(color:muted)),snackBarTheme:SnackBarThemeData(backgroundColor:selectedTheme==1?Color(0xFF303B47):Color(0xFF263746),contentTextStyle:TextStyle(color:Colors.white),behavior:SnackBarBehavior.floating),visualDensity:VisualDensity(horizontal:0,vertical:0),fontFamily:'Roboto'),
   builder:(context,child){final media=MediaQuery.of(context);return Stack(fit:StackFit.expand,children:[ColoredBox(color:bg),if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())Image.file(File(wallpaperPath!),fit:BoxFit.cover),if(wallpaperPath!=null)ColoredBox(color:bg.withOpacity(wallpaperDim)),MediaQuery(data:media.copyWith(textScaler:TextScaler.linear(interfaceTextScale)),child:EfirLifecycleLock(child:child??SizedBox.shrink()))]);},
   home:SplashGate()));
 }
class EfirLockScreen extends StatefulWidget {
 final VoidCallback onUnlocked;
 const EfirLockScreen({super.key,required this.onUnlocked});
 @override State<EfirLockScreen> createState()=>_EfirLockScreenState();
}
class _EfirLockScreenState extends State<EfirLockScreen> {
 final _pin=TextEditingController();bool _busy=false;String? _error;bool _biometricAvailable=false;
 @override void initState(){super.initState();_checkBiometrics();}
 Future<void> _checkBiometrics()async{try{final supported=await efirLocalAuth.isDeviceSupported();if(mounted)setState(()=>_biometricAvailable=supported);}catch(_){}}
 Future<void> _unlockPin()async{
  if(_busy)return;final entered=_pin.text;
  if(entered.length<4||entered.length>6){setState(()=>_error='Введите PIN-код из 4–6 цифр');return;}
  setState((){_busy=true;_error=null;});
  try{final saved=await efirSecureStorage.read(key:'efir_app_pin');if(saved!=null&&saved==entered){widget.onUnlocked();}else{setState(()=>_error='Неверный PIN-код');_pin.clear();}}
  catch(_){setState(()=>_error='Не удалось проверить PIN-код. Попробуйте ещё раз.');}
  finally{if(mounted)setState(()=>_busy=false);}
 }
 Future<void> _unlockBiometric()async{
  if(_busy)return;setState((){_busy=true;_error=null;});efirBiometricInProgress=true;
  try{final ok=await efirLocalAuth.authenticate(localizedReason:'Подтвердите личность для доступа к Эфиру',options:const AuthenticationOptions(biometricOnly:false,stickyAuth:true));if(ok)widget.onUnlocked();else if(mounted)setState(()=>_error='Подтверждение не выполнено');}
  catch(_){if(mounted)setState(()=>_error='Биометрия недоступна. Используйте PIN-код.');}
  finally{efirBiometricInProgress=false;if(mounted)setState(()=>_busy=false);}
 }
 @override void dispose(){_pin.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,body:SafeArea(child:Center(child:ConstrainedBox(constraints:const BoxConstraints(maxWidth:340),child:Padding(padding:const EdgeInsets.all(28),child:Column(mainAxisSize:MainAxisSize.min,children:[
  Icon(Icons.lock_outline_rounded,color:teal,size:32),const SizedBox(height:18),
  Text('Эфир заблокирован',style:TextStyle(color:ink,fontSize:18,fontWeight:FontWeight.w700)),
  const SizedBox(height:7),Text('Введите PIN-код для продолжения',style:TextStyle(color:muted,fontSize:11)),
  const SizedBox(height:22),
  TextField(controller:_pin,obscureText:true,keyboardType:TextInputType.number,inputFormatters:[FilteringTextInputFormatter.digitsOnly],maxLength:6,textAlign:TextAlign.center,style:TextStyle(color:ink,fontSize:22,letterSpacing:8),decoration:InputDecoration(counterText:'',hintText:'••••',hintStyle:TextStyle(color:muted),filled:true,fillColor:surface,border:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:BorderSide(color:line)),enabledBorder:OutlineInputBorder(borderRadius:BorderRadius.circular(14),borderSide:BorderSide(color:line))),onSubmitted:(_)=>_unlockPin()),
  if(_error!=null)Padding(padding:const EdgeInsets.only(top:6),child:Text(_error!,style:TextStyle(color:Colors.red.shade700,fontSize:10),textAlign:TextAlign.center)),
  const SizedBox(height:14),SizedBox(width:double.infinity,child:FilledButton(onPressed:_busy?null:_unlockPin,style:FilledButton.styleFrom(backgroundColor:teal),child:_busy?const SizedBox(width:16,height:16,child:CircularProgressIndicator(strokeWidth:2,color:Colors.white)):const Text('Разблокировать'))),
  if(_biometricAvailable)TextButton.icon(onPressed:_busy?null:_unlockBiometric,icon:Icon(Icons.fingerprint,color:teal),label:Text('Биометрия / PIN телефона',style:TextStyle(color:teal,fontSize:11))),
 ]))))));
}
 
class EfirLifecycleLock extends StatefulWidget {
 final Widget child;
 const EfirLifecycleLock({super.key,required this.child});
 @override State<EfirLifecycleLock> createState()=>_EfirLifecycleLockState();
}
class _EfirLifecycleLockState extends State<EfirLifecycleLock> with WidgetsBindingObserver {
 bool _ready=false,_locked=false,_enabled=false,_backgrounded=false;
 @override void initState(){super.initState();WidgetsBinding.instance.addObserver(this);efirAppLockState.addListener(_onLockSetting);_loadLock();}
 Future<void> _loadLock()async{
  final p=await SharedPreferences.getInstance();var enabled=p.getBool('efir_app_lock_enabled')??false;
  final pin=await efirSecureStorage.read(key:'efir_app_pin');
  if(enabled&&(pin==null||pin.isEmpty)){enabled=false;await p.setBool('efir_app_lock_enabled',false);}
  efirAppLockState.value=enabled;
  if(mounted)setState((){_ready=true;_enabled=enabled;_locked=enabled;});
 }
 void _onLockSetting(){if(!mounted)return;setState((){_enabled=efirAppLockState.value;if(!_enabled)_locked=false;});}
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  if(state==AppLifecycleState.inactive||state==AppLifecycleState.paused){if(!efirBiometricInProgress)_backgrounded=true;}
  if(state==AppLifecycleState.resumed&&_backgrounded){_backgrounded=false;if(_enabled&&!efirBiometricInProgress&&mounted)setState(()=>_locked=true);}
 }
 @override void dispose(){WidgetsBinding.instance.removeObserver(this);efirAppLockState.removeListener(_onLockSetting);super.dispose();}
 @override Widget build(BuildContext c)=>Stack(fit:StackFit.expand,children:[
  widget.child,
  if(!_ready)Positioned.fill(child:Scaffold(backgroundColor:bg,body:Center(child:CircularProgressIndicator(color:teal)))),
  if(_ready&&_locked)Positioned.fill(child:EfirLockScreen(onUnlocked:(){if(mounted)setState(()=>_locked=false);})),
 ]);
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
        Positioned(left: -125, top: -135, child: Container(
          width: 360, height: 360,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Color(0x66FFFFFF), width: 28)),
        )),
        Positioned(right: -150, bottom: -180, child: Container(
          width: 410, height: 410,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: Color(0x55FFFFFF), width: 34)),
        )),
        SafeArea(child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Spacer(),
            Glyph('eq', color: teal, size: 43),
            SizedBox(height: 17),
            Text('Э Ф И Р', style: TextStyle(color: ink, fontSize: 27, letterSpacing: 7, fontWeight: FontWeight.w400)),
            SizedBox(height: 10),
            Text(
              phase == 0 ? 'Музыка. Подкасты. Shorts.' : 'СЛУШАЙ. ДУМАЙ. ЖИВИ.',
              style: TextStyle(color: muted, fontSize: 10, letterSpacing: 1.1),
            ),
            Spacer(),
            Container(width: 56, height: 2, decoration: BoxDecoration(color: teal.withOpacity(.55), borderRadius: BorderRadius.circular(2))),
            SizedBox(height: 38),
          ],
        )),
      ],
    ),
  );
}

class EfirHome extends StatefulWidget { EfirHome({super.key}); @override State<EfirHome> createState()=>_EfirHomeState(); }
class _EfirHomeState extends State<EfirHome> with WidgetsBindingObserver{
 final audio=efirAudioPlayer; final tracks=<Track>[]; final favorites=<String>{};
 final musicCatalog=MusicCatalogRepository();
 final playlists=<String,List<String>>{}; final recentHistory=<String>[]; final listeningStats=<String,Map<String,dynamic>>{}; final trackGenres=<String,String>{};
 Duration? _lastStatsPosition; DateTime? _lastStatsWallClock; Timer? _statsSaveTimer;
 int tab=0,current=0; bool shuffle=false,miniPlayerVisible=true; LoopMode loop=LoopMode.off;
 Timer? _persistTimer,_restoreIndexTimer;
 Future<void> _librarySaveQueue=Future<void>.value();
 StreamSubscription<int?>? _indexSubscription;
 StreamSubscription<Duration>? _positionSubscription;
 StreamSubscription<PlayerState>? _playerStateSubscription;
 StreamSubscription<bool>? _shuffleModeSubscription;
 StreamSubscription<LoopMode>? _loopModeSubscription;
 bool _playbackTouched=false;
 int? _restoreExpectedIndex;
 bool get _isMusicSource { final tag=audio.sequenceState.currentSource?.tag; return _isEfirMusicMediaItem(tag); }
 Track? get active=>tracks.isEmpty?null:tracks[current.clamp(0,tracks.length-1).toInt()];
 @override void initState(){
  super.initState();
  efirPlaybackRestoreGuard.beginSession();
  WidgetsBinding.instance.addObserver(this);
  _indexSubscription=audio.currentIndexStream.listen((i){if(i!=null&&_isMusicSource){current=i;_lastStatsPosition=Duration.zero;_lastStatsWallClock=DateTime.now();final switchedPath=active?.path;if(switchedPath!=null&&(recentHistory.isEmpty||recentHistory.first!=switchedPath)){if(audio.playing)_recordTrackPlay(switchedPath);recentHistory.remove(switchedPath);recentHistory.insert(0,switchedPath);if(recentHistory.length>100)recentHistory.removeLast();unawaited(_persistLibrary().catchError((Object error,StackTrace stack){debugPrint('Music history background save: $error');}));}if(_restoreExpectedIndex!=null){if(_restoreExpectedIndex==i){_restoreExpectedIndex=null;_restoreIndexTimer?.cancel();}else{_restoreExpectedIndex=null;_restoreIndexTimer?.cancel();_playbackTouched=true;efirPlaybackRestoreGuard.markUserInteraction();}}else{_playbackTouched=true;efirPlaybackRestoreGuard.markUserInteraction();}_schedulePlaybackSave();if(mounted)setState((){});}},onError:(Object error,StackTrace stack){debugPrint('Music current-index stream: $error');});
  _positionSubscription=audio.positionStream.listen((position) {if(_isMusicSource){_recordListeningProgress(position);_schedulePlaybackSave();}else{_lastStatsPosition=null;}},onError:(Object error,StackTrace stack){debugPrint('Music position stream: $error');});
  _playerStateSubscription=audio.playerStateStream.listen((_) {if(_isMusicSource){if(audio.playing){_schedulePlaybackSave();}else{unawaited(_persistPlaybackState().catchError((Object error,StackTrace stack){debugPrint('Music player-state save: $error');}));}}},onError:(Object error,StackTrace stack){debugPrint('Music player-state stream: $error');});
  _shuffleModeSubscription=audio.shuffleModeEnabledStream.listen((enabled){if(!_isMusicSource||shuffle==enabled)return;shuffle=enabled;unawaited(_persistLibrary().catchError((Object error,StackTrace stack){debugPrint('Music shuffle preference save: $error');}));_schedulePlaybackSave();if(mounted)setState((){});},onError:(Object error,StackTrace stack){debugPrint('Music shuffle stream: $error');});
  _loopModeSubscription=audio.loopModeStream.listen((mode){if(!_isMusicSource||loop==mode)return;loop=mode;unawaited(_persistLibrary().catchError((Object error,StackTrace stack){debugPrint('Music repeat preference save: $error');}));_schedulePlaybackSave();if(mounted)setState((){});},onError:(Object error,StackTrace stack){debugPrint('Music loop stream: $error');});
  unawaited(_restoreLibrary());
 }
 void _cancelMusicSubscription<T>(StreamSubscription<T>? subscription,String label){
  if(subscription==null)return;
  unawaited(subscription.cancel().catchError((Object error,StackTrace stack){
   debugPrint('$label: $error');
  }));
 }
 @override void dispose(){
  WidgetsBinding.instance.removeObserver(this);
  _persistTimer?.cancel();_restoreIndexTimer?.cancel();
  _flushListeningStatsInBackground();
  unawaited(_persistPlaybackState());
  _cancelMusicSubscription(_indexSubscription,'Music index subscription cleanup');
  _cancelMusicSubscription(_positionSubscription,'Music position subscription cleanup');
  _cancelMusicSubscription(_playerStateSubscription,'Music player-state subscription cleanup');
  _cancelMusicSubscription(_shuffleModeSubscription,'Music shuffle subscription cleanup');
  _cancelMusicSubscription(_loopModeSubscription,'Music loop subscription cleanup');
  // Keep the process-wide player alive for background playback.
  super.dispose();
 }
 @override void didChangeAppLifecycleState(AppLifecycleState state){
  // Flush the latest playback position as soon as Android backgrounds the app.
  // A debounce alone can lose the final seek position when the process is reclaimed.
  if(state==AppLifecycleState.inactive||state==AppLifecycleState.paused||state==AppLifecycleState.detached){
   _persistTimer?.cancel();
   _flushListeningStatsInBackground();
   unawaited(_persistPlaybackState());
  }
  if(state==AppLifecycleState.resumed){
   // Re-anchor progress after Android resumes; avoid counting a suspended
   // position-stream gap as playback or as a seek.
   _lastStatsPosition=audio.position;
   _lastStatsWallClock=DateTime.now();
   _schedulePlaybackSave();
   if(mounted)setState((){});
  }
  if(state==AppLifecycleState.paused){
   unawaited(() async {
    try{
     final initialTag=audio.sequenceState.currentSource?.tag;
     final initialId=initialTag is MediaItem?initialTag.id:null;
     final initialIsMusic=_isEfirMusicMediaItem(initialTag);
     final intentRevision=efirPlaybackRestoreGuard.revision;
     final prefs=await SharedPreferences.getInstance();
     final currentTag=audio.sequenceState.currentSource?.tag;
     final currentId=currentTag is MediaItem?currentTag.id:null;
     final currentIsMusic=_isEfirMusicMediaItem(currentTag);
     // Respect the music background policy without allowing a delayed
     // lifecycle callback to pause a newly selected track or newer intent.
     bool allowBackgroundPlayback=true;
     try{
      allowBackgroundPlayback=prefs.getBool('efir_music_background_playback')??true;
     }catch(error){
      // A malformed preference must not trigger an unintended background
      // pause; keep playback enabled until the setting can be repaired.
      debugPrint('Music background-playback preference ignored: $error');
     }
     if(WidgetsBinding.instance.lifecycleState==AppLifecycleState.paused &&
        initialId!=null&&currentId==initialId&&initialIsMusic&&currentIsMusic&&
        intentRevision==efirPlaybackRestoreGuard.revision&&audio.playing&&
        !allowBackgroundPlayback){
      efirPlaybackRestoreGuard.markUserInteraction();
      await audio.pause();
      await _persistPlaybackState();
     }
    }catch(error){
     // Lifecycle callbacks are fire-and-forget; contain transient storage
     // and player errors instead of leaking an unhandled async exception.
     debugPrint('Music background lifecycle policy: $error');
    }
   }());
  }
 }
 Future<void> _restoreLibrary() async {
  final restoreRevision=efirPlaybackRestoreGuard.beginRestore();
  try {
   final p=await SharedPreferences.getInstance();
   List<String> readStringList(String key){
    try{return p.getStringList(key)??[];}
    catch(error){
     // A preference with the wrong stored type must not abort restoration
     // of the remaining library and playback state.
     debugPrint('Library preference $key ignored: $error');
     return [];
    }
   }
   String? readLibraryString(String key){
    try{return p.getString(key);}
    catch(error){debugPrint('Library preference $key ignored: $error');return null;}
   }
   bool? readLibraryBool(String key){
    try{return p.getBool(key);}
    catch(error){debugPrint('Library preference $key ignored: $error');return null;}
   }
   int? readLibraryInt(String key){
    try{return p.getInt(key);}
    catch(error){debugPrint('Library preference $key ignored: $error');return null;}
   }
   double? readLibraryDouble(String key){
    try{return p.getDouble(key);}
    catch(error){debugPrint('Library preference $key ignored: $error');return null;}
   }
   Future<bool> restoredFileExists(String path,String label) async {
    try{return await File(path).exists();}
    catch(error){
     // Storage can temporarily reject an existence check. Skip only this
     // unavailable entry and keep the rest of the library restorable.
     debugPrint('$label file check: $error');
     return false;
    }
   }
   // Prefer the single-key v3 snapshot: unlike a series of independent
   // preference writes, it cannot expose a half-updated playback state.
   Map<String,dynamic>? snapshot;
   String? readSnapshotString(String key){
    try{return p.getString(key);}
    catch(error){
     // A wrong-type or damaged snapshot must not prevent legacy library
     // preferences and the rest of the app from being restored.
     debugPrint('Playback snapshot $key ignored: $error');
     return null;
    }
   }
   final snapshotRaw=readSnapshotString('efir_playback_snapshot_v3');
   if(snapshotRaw!=null){
    try{
     final decoded=Map<String,dynamic>.from(jsonDecode(snapshotRaw) as Map);
     final savedAt=decoded['savedAtMs'];
     final paths=decoded['trackPaths'];
     final queue=decoded['queuePaths'];
     final version=decoded['version'];
     final currentTrackPath=decoded['currentTrackPath'];
     final currentIndex=decoded['currentIndex'];
     final positionMs=decoded['positionMs'];
     final wasPlaying=decoded['wasPlaying'];
     final shuffleValue=decoded['shuffle'];
     final loopMode=decoded['loopMode'];
     final now=DateTime.now().millisecondsSinceEpoch;
     final valid=version==3&&
      savedAt is int&&savedAt>0&&savedAt<=now+const Duration(minutes:5).inMilliseconds&&
      paths is List&&paths.every((v)=>v is String&&v.isNotEmpty)&&paths.toSet().length==paths.length&&
      queue is List&&queue.every((v)=>v is String&&v.isNotEmpty)&&queue.toSet().length==queue.length&&
      (paths is! List||queue is! List||queue.every((path)=>paths.contains(path)))&&
      currentTrackPath is String&&currentTrackPath.isNotEmpty&&
      currentIndex is int&&currentIndex>=0&&currentIndex<paths.length&&
      (paths is! List||currentIndex<paths.length&&paths[currentIndex]==currentTrackPath)&&
      positionMs is int&&positionMs>=0&&
      wasPlaying is bool&&shuffleValue is bool&&
      loopMode is int&&loopMode>=0&&loopMode<LoopMode.values.length;
     if(valid){snapshot=decoded;}else{debugPrint('Playback snapshot v3 rejected: invalid fields or inconsistent track lists');}
    }catch(e){debugPrint('Playback snapshot v3: $e');}
   }
   // Retain an old library/queue, but never autoplay or seek to a stale
   // position after a long period without a saved playback update.
   final snapshotSavedAt=snapshot?['savedAtMs'] as int?;
   final playbackSavedAt=snapshotSavedAt??readLibraryInt('efir_playback_saved_at_ms');
   final restoreNowMs=DateTime.now().millisecondsSinceEpoch;
   final playbackStateIsFresh=playbackSavedAt!=null&&playbackSavedAt>0&&
    playbackSavedAt<=restoreNowMs+const Duration(minutes:5).inMilliseconds&&
    restoreNowMs-playbackSavedAt<=const Duration(days:30).inMilliseconds;
   final savedTrackPaths=(snapshot?['trackPaths'] as List?)?.whereType<String>().toList()??readStringList('efir_track_paths');
   final paths=<String>[];
   for(final path in savedTrackPaths){
    if(await restoredFileExists(path,'Music library restore'))paths.add(path);
   }
   if(!mounted||restoreRevision!=efirPlaybackRestoreGuard.revision)return;
   tracks.addAll(paths.map((path)=>Track(path.split(Platform.pathSeparator).last,path)));
   // Restore the last saved queue order; retain any library files added later.
   if(readLibraryBool('efir_music_remember_queue')??true){
    final savedQueue=(snapshot?['queuePaths'] as List?)?.whereType<String>().toList()??readStringList('efir_music_queue_paths');
    if(savedQueue.isNotEmpty){
     final byPath={for(final track in tracks)track.path:track};
     final restoredQueue=savedQueue.where(byPath.containsKey).map((path)=>byPath.remove(path)!).toList();
     tracks..clear()..addAll(restoredQueue)..addAll(byPath.values);
    }
   }
   final availableTrackPaths=tracks.map((track)=>track.path).toSet();
   final restoredFavorites=readStringList('efir_favorites');
   favorites.addAll(restoredFavorites.where(availableTrackPaths.contains).toSet());
   final savedArtwork=readLibraryString('efir_track_artwork_v1');
   if(savedArtwork!=null){
    try{
     final decoded=jsonDecode(savedArtwork);
     if(decoded is! Map)throw const FormatException('Expected an artwork map');
     for(final entry in decoded.entries){
      try{
       if(entry.key is! String||entry.value is! String||!availableTrackPaths.contains(entry.key)){
        throw const FormatException('Invalid artwork record');
       }
       final artworkPath=entry.value as String;
       if(artworkPath.isNotEmpty&&await restoredFileExists(artworkPath,'Music artwork restore')){
        if(!mounted||restoreRevision!=efirPlaybackRestoreGuard.revision)return;
        tracks.firstWhere((track)=>track.path==entry.key).artworkPath=artworkPath;
       }
      }catch(error){debugPrint('Artwork record skipped: $error');}
     }
    }catch(error){debugPrint('Artwork restore: $error');}
   }
   final savedGenres=readLibraryString('efir_track_genres_v1');
   if(savedGenres!=null){
    try{
     final decoded=jsonDecode(savedGenres);
     if(decoded is! Map)throw const FormatException('Expected a genre map');
     for(final entry in decoded.entries){
      if(entry.key is String&&entry.value is String&&availableTrackPaths.contains(entry.key)){
       final genre=(entry.value as String).trim();
       if(genre.isNotEmpty)trackGenres[entry.key as String]=genre;
      }else{
       debugPrint('Track genre record skipped: invalid key or value');
      }
     }
    }catch(error){debugPrint('Track genres restore: $error');}
   }
   final savedPlaylists=readLibraryString('efir_playlists_v1');
   if(savedPlaylists!=null){
    try{
     final decoded=jsonDecode(savedPlaylists);
     if(decoded is! Map)throw const FormatException('Expected a playlist map');
     for(final entry in decoded.entries){
      try{
       if(entry.key is! String||entry.key.toString().trim().isEmpty||entry.value is! List){
        throw const FormatException('Invalid playlist record');
       }
       final items=(entry.value as List).whereType<String>().where((path)=>path.isNotEmpty).toList();
       if(items.length!=(entry.value as List).length){
        debugPrint('Playlist restore: invalid track entries skipped in ${entry.key}');
       }
       playlists[entry.key as String]=items;
      }catch(error){
       // A damaged playlist must not prevent the music library and playback
       // snapshot from being restored.
       debugPrint('Playlist restore item skipped: $error');
      }
     }
    }catch(error){debugPrint('Playlists restore: $error');}
   }
   final restoredHistory=readStringList('efir_recent_history');
   recentHistory.addAll(restoredHistory.where(availableTrackPaths.contains).toSet().take(100));
   final statsRaw=readLibraryString('efir_listening_stats_v1');
   if(statsRaw!=null){
    try{
     final decoded=jsonDecode(statsRaw);
     if(decoded is! Map)throw const FormatException('Expected a listening stats map');
     for(final entry in decoded.entries){
      try{
       if(entry.key is! String||!availableTrackPaths.contains(entry.key)||entry.value is! Map){
        throw const FormatException('Invalid listening stats record');
       }
       final record=Map<String,dynamic>.from(entry.value as Map);
       final plays=record['plays']??0;
       final seconds=record['seconds']??0;
       final lastPlayed=record['lastPlayed']??'';
       if(plays is! int||plays<0||seconds is! int||seconds<0||lastPlayed is! String){
        throw const FormatException('Invalid listening stats fields');
       }
       listeningStats[entry.key as String]={
        'plays':plays,
        'seconds':seconds,
        'lastPlayed':lastPlayed,
       };
      }catch(error){debugPrint('Listening stats record skipped: $error');}
     }
    }catch(error){debugPrint('Listening stats restore: $error');}
   }
   shuffle=(snapshot?['shuffle'] as bool?)??readLibraryBool('efir_shuffle')??false;
   final savedLoop=(snapshot?['loopMode'] as int?)??readLibraryInt('efir_loop_mode');
   loop=savedLoop!=null?LoopMode.values[savedLoop.clamp(0,LoopMode.values.length-1).toInt()]:((readLibraryBool('efir_loop_one')??false)?LoopMode.one:LoopMode.off);
   if(tracks.isNotEmpty){
    final savedTrackPath=(snapshot?['currentTrackPath'] as String?)??readLibraryString('efir_current_track_path');
    final pathIndex=savedTrackPath==null?-1:tracks.indexWhere((track)=>track.path==savedTrackPath);
    current=pathIndex>=0?pathIndex:(readLibraryInt('efir_current_index')??0).clamp(0,tracks.length-1).toInt();
    // Do not let a late disk restore replace playback started during startup.
    if(mounted&&!_playbackTouched&&efirPlaybackRestoreGuard.canApply(restoreRevision)&&readLibraryString('efir_last_audio_type_v1')!='podcast'){
     final artworkUri=await _efirDefaultArtworkUri();
     final sources=<AudioSource>[];
     for(final track in tracks){
      if(_playbackTouched||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
      Uri? trackArtworkUri;
      final artworkPath=track.artworkPath;
      if(artworkPath!=null&&artworkPath.isNotEmpty){
       try{
        if(await File(artworkPath).exists()){
         trackArtworkUri=Uri.file(artworkPath);
        }
       }catch(error){
        // A missing or temporarily inaccessible artwork must not block
        // restoring the playable audio queue.
        debugPrint('Track artwork availability check: $error');
       }
      }
      if(_playbackTouched||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
      sources.add(AudioSource.uri(
       Uri.file(track.path),
       tag:MediaItem(
        id:track.path,
        title:track.title,
        artist:track.artist??'Локальный файл',
        album:track.album??'Эфир',
        artUri:trackArtworkUri??artworkUri,
        extras:const {'efir_source':'music'},
       ),
      ));
     }
     _restoreExpectedIndex=current;
     _restoreIndexTimer?.cancel();
     _restoreIndexTimer=Timer(const Duration(seconds:3),(){_restoreExpectedIndex=null;});
     try {
      final savedPosition=Duration(milliseconds:playbackStateIsFresh?((snapshot?['positionMs'] as int?)??readLibraryInt('efir_position_ms')??0).clamp(0,1<<62):0);
      await audio.setAudioSources(sources,initialIndex:current,initialPosition:savedPosition);
      // Some source files may have been replaced or shortened since the last
      // session. Clamp the restored seek to the prepared track's duration.
      final restoredDuration=audio.duration;
      if(restoredDuration!=null&&audio.position>restoredDuration){
       await audio.seek(restoredDuration);
      }
     } catch (_) {
      _restoreExpectedIndex=null;_restoreIndexTimer?.cancel();
      rethrow;
     }
     // A user can start another source while Android/just_audio is preparing
     // the restored playlist. Do not apply stale modes or resume over it.
     if(_playbackTouched||!_isMusicSource||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
     await audio.setShuffleModeEnabled(shuffle);
     if(_playbackTouched||!_isMusicSource||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
     await audio.setLoopMode(loop);
     if(_playbackTouched||!_isMusicSource||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
     // A malformed or out-of-range saved speed must not abort library
     // restoration or prevent the last track from resuming.
     try{
      final savedSpeed=readLibraryDouble('efir_playback_speed')??1.0;
      if(savedSpeed.isFinite&&savedSpeed>=0.5&&savedSpeed<=3.0){
       await audio.setSpeed(savedSpeed);
      }else{
       debugPrint('Playback speed restore skipped: invalid saved value');
      }
     }catch(error){debugPrint('Playback speed restore: $error');}
     if(_playbackTouched||!_isMusicSource||!efirPlaybackRestoreGuard.canApply(restoreRevision))return;
     if(playbackStateIsFresh&&((snapshot?['wasPlaying'] as bool?)??readLibraryBool('efir_was_playing')??false)){unawaited(audio.play().catchError((e){debugPrint('Resume playback: $e');}));}
    }
   }
  } catch(e){debugPrint('Library restore: $e');}
  if(mounted)setState((){});
  unawaited(_scanMissingTrackGenres());
 }
 Future<void> _scanMissingTrackGenres([List<Track>? candidates]) async {
  final pending=(candidates??tracks).where((track)=>!trackGenres.containsKey(track.path)||track.artist==null||track.album==null||track.year==null).toList();
  var changed=false;
  for(final track in pending){
   try{
    final metadata=await readAudioFileMetadata(track.path);
    // Metadata reads can finish after a track was removed or the page closed.
    // Do not let a stale scan repopulate genres or mutate an orphaned Track.
    if(!mounted||!tracks.any((current)=>identical(current,track)))continue;
    if(metadata.title!=null&&metadata.title!.isNotEmpty&&track.title!=metadata.title){track.title=metadata.title!;changed=true;}
    if(metadata.artist!=null&&metadata.artist!.isNotEmpty&&track.artist!=metadata.artist){track.artist=metadata.artist;changed=true;}
    if(metadata.album!=null&&metadata.album!.isNotEmpty&&track.album!=metadata.album){track.album=metadata.album;changed=true;}
    if(metadata.year!=null&&metadata.year!.isNotEmpty&&track.year!=metadata.year){track.year=metadata.year;changed=true;}
    if(metadata.genre!=null&&metadata.genre!.isNotEmpty&&!trackGenres.containsKey(track.path)){trackGenres[track.path]=metadata.genre!;changed=true;}
    if(metadata.artwork!=null&&track.artworkPath==null){
     final dir=await getApplicationSupportDirectory();
     if(!mounted||!tracks.any((current)=>identical(current,track)))continue;
     final artDir=Directory('${dir.path}/efir_album_artwork');
     if(!await artDir.exists())await artDir.create(recursive:true);
     if(!mounted||!tracks.any((current)=>identical(current,track)))continue;
     final artFile=File('${artDir.path}/${track.path.hashCode.abs()}.img');
     await artFile.writeAsBytes(metadata.artwork!,flush:true);
     if(!mounted||!tracks.any((current)=>identical(current,track)))continue;
     track.artworkPath=artFile.path;changed=true;
    }
   }catch(e){debugPrint('Audio metadata ${track.path}: $e');}
  }
  // A track can be removed after its metadata was applied but before a
  // later artwork await completes. Keep the genre index aligned with the
  // current library before persisting the background scan.
  final activeTrackPaths=tracks.map((track)=>track.path).toSet();
  final staleGenrePaths=trackGenres.keys.where((path)=>!activeTrackPaths.contains(path)).toList();
  if(staleGenrePaths.isNotEmpty){
   for(final path in staleGenrePaths){trackGenres.remove(path);}
   changed=true;
  }
  if(changed){
   try{await _persistLibrary();}
   catch(error,stack){debugPrint('Background metadata library save: $error\\n$stack');}
   if(mounted)setState((){});
  }
 }
 Future<void> _persistLibrary() async {
  // Capture one consistent library snapshot before waiting for storage or
  // another save. Rapid history/favorite/settings updates must not interleave
  // old and new collection values across SharedPreferences keys.
  final trackPaths=tracks.map((track)=>track.path).toList();
  final savedFavorites=favorites.toList();
  final savedPlaylists={for(final entry in playlists.entries)entry.key:List<String>.from(entry.value)};
  final savedHistory=List<String>.from(recentHistory);
  final savedStats={for(final entry in listeningStats.entries)entry.key:Map<String,dynamic>.from(entry.value)};
  final savedGenres=Map<String,String>.from(trackGenres);
  final savedArtwork={for(final track in tracks)if(track.artworkPath!=null)track.path:track.artworkPath};
  final savedShuffle=shuffle;
  final savedLoop=loop;
  final operation=_librarySaveQueue.then((_) async {
   final p=await SharedPreferences.getInstance();
   Future<void> writePreference(Future<bool> result,String key) async {
    if(!await result)throw StateError('Library preference was not saved: $key');
   }
   await writePreference(p.setStringList('efir_track_paths',trackPaths),'efir_track_paths');
   await writePreference(p.setStringList('efir_favorites',savedFavorites),'efir_favorites');
   await writePreference(p.setString('efir_playlists_v1',jsonEncode(savedPlaylists)),'efir_playlists_v1');
   await writePreference(p.setStringList('efir_recent_history',savedHistory),'efir_recent_history');
   await writePreference(p.setString('efir_listening_stats_v1',jsonEncode(savedStats)),'efir_listening_stats_v1');
   await writePreference(p.setString('efir_track_genres_v1',jsonEncode(savedGenres)),'efir_track_genres_v1');
   await writePreference(p.setString('efir_track_artwork_v1',jsonEncode(savedArtwork)),'efir_track_artwork_v1');
   await writePreference(p.setBool('efir_shuffle',savedShuffle),'efir_shuffle');
   await writePreference(p.setInt('efir_loop_mode',savedLoop.index),'efir_loop_mode');
   await writePreference(p.setBool('efir_loop_one',savedLoop==LoopMode.one),'efir_loop_one');
  });
  // Keep later saves flowing after an error, while preserving the failure
  // result for the caller that initiated this particular snapshot.
  _librarySaveQueue=operation.then<void>((_) {},onError:(Object error,StackTrace stack){
   debugPrint('Library save queue: $error');
  });
  try{await operation;}catch(error,stack){
   debugPrint('Library save: $error\\n$stack');
   rethrow;
  }
 }
 void _schedulePlaybackSave(){
  _persistTimer?.cancel();
  _persistTimer=Timer(const Duration(seconds:2),()=>unawaited(_persistPlaybackState().catchError((Object error,StackTrace stack){
   debugPrint('Music debounced playback save: $error');
  })));
 }
 Future<void> _persistPlaybackState() {
  if(!_isMusicSource)return Future<void>.value();
  return enqueuePlaybackStateWrite(_writePlaybackState,label:'Music');
 }
 Future<void> _writePlaybackState() async {
  if(!_isMusicSource)return;
  try {
   final p=await SharedPreferences.getInstance();
   // Read the playback snapshot only after storage is ready: the track or
   // source may have changed while SharedPreferences was initializing.
   if(!_isMusicSource)return;
   final writeIntentRevision=efirPlaybackRestoreGuard.revision;
   final writeSourceTag=audio.sequenceState.currentSource?.tag;
   final writeSourceId=writeSourceTag is MediaItem?writeSourceTag.id:null;
   if(!_isEfirMusicMediaItem(writeSourceTag))return;
   final trackPaths=tracks.map((t)=>t.path).toList();
   // currentIndex can be ambiguous when shuffle is enabled. Persist the
   // identity supplied by the active MediaItem, then resolve its index in the
   // restored queue by path on the next launch.
   final currentTag=audio.sequenceState.currentSource?.tag;
   final currentPath=_isEfirMusicMediaItem(currentTag)
    ?currentTag.id
    :(active?.path??'');
   final index=currentPath.isEmpty?current:trackPaths.indexOf(currentPath);
   if(index>=0&&index<tracks.length)current=index;
   final position=audio.position.inMilliseconds;
   final playing=audio.playing;
   final shuffleEnabled=shuffle;
   final loopMode=loop;
   bool rememberQueue=true;
   try{
    rememberQueue=p.getBool('efir_music_remember_queue')??true;
   }catch(error){
    // A corrupted preference must not prevent background playback state
    // from being persisted; retain the safe default of remembering the queue.
    debugPrint('Music queue preference ignored: $error');
   }
   final queuePaths=audio.sequenceState.sequence
    .map((source)=>source.tag)
    .whereType<MediaItem>()
    .where(_isEfirMusicMediaItem)
    .map((item)=>item.id)
    .where((path)=>trackPaths.contains(path))
    .toSet()
    .toList();
   final savedFavorites=favorites.toList();
   Future<void> writePreference(Future<bool> operation,String key) async {
    if(!await operation)throw StateError('Music preference was not saved: $key');
   }
   await writePreference(p.setInt('efir_playback_snapshot_version',2),'efir_playback_snapshot_version');
   await writePreference(p.setString('efir_current_track_path',currentPath),'efir_current_track_path');
   await writePreference(p.setInt('efir_current_index',index),'efir_current_index');
   await writePreference(p.setInt('efir_position_ms',position),'efir_position_ms');
   await writePreference(p.setInt('efir_playback_saved_at_ms',DateTime.now().millisecondsSinceEpoch),'efir_playback_saved_at_ms');
   await writePreference(p.setBool('efir_was_playing',playing),'efir_was_playing');
   await writePreference(p.setBool('efir_shuffle',shuffleEnabled),'efir_shuffle');
   await writePreference(p.setInt('efir_loop_mode',loopMode.index),'efir_loop_mode');
   await writePreference(p.setBool('efir_loop_one',loopMode==LoopMode.one),'efir_loop_one');
   await writePreference(p.setStringList('efir_track_paths',trackPaths),'efir_track_paths');
   if(rememberQueue){
    await writePreference(p.setStringList('efir_music_queue_paths',queuePaths.isEmpty?trackPaths:queuePaths),'efir_music_queue_paths');
   }else{
    await writePreference(p.remove('efir_music_queue_paths'),'efir_music_queue_paths');
   }
   await writePreference(p.setStringList('efir_favorites',savedFavorites),'efir_favorites');
   // Do not publish a stale snapshot if playback changed while the
   // compatibility keys above were being written.
   final latestSourceTag=audio.sequenceState.currentSource?.tag;
   final latestSourceId=latestSourceTag is MediaItem?latestSourceTag.id:null;
   if(writeIntentRevision!=efirPlaybackRestoreGuard.revision||
      latestSourceId!=writeSourceId||
      !_isEfirMusicMediaItem(latestSourceTag))return;
   // Re-sample time-sensitive player values after the compatibility writes.
   // Position and playing state may have changed while those async writes ran,
   // even though the user stayed on the same track and intent revision.
   final latestPosition=audio.position.inMilliseconds;
   final latestPlaying=audio.playing;
   final latestShuffle=shuffle;
   final latestLoop=loop;
   final latestSnapshotSavedAtMs=DateTime.now().millisecondsSinceEpoch;
   // Commit a complete playback snapshot in one preference value. Legacy
   // keys above remain for compatibility with older app versions.
   await writePreference(p.setString('efir_playback_snapshot_v3',jsonEncode({
    'version':3,
    'savedAtMs':latestSnapshotSavedAtMs,
    'trackPaths':trackPaths,
    'queuePaths':rememberQueue?(queuePaths.isEmpty?trackPaths:queuePaths):trackPaths,
    'currentTrackPath':currentPath,
    'currentIndex':index,
    'positionMs':latestPosition,
    'wasPlaying':latestPlaying,
    'shuffle':latestShuffle,
    'loopMode':latestLoop.index,
   })),'efir_playback_snapshot_v3');
   // The snapshot write itself is asynchronous too. Re-check ownership
   // before publishing the last-source marker, or a concurrent podcast start
   // could be overwritten by this older music save.
   final committedSourceTag=audio.sequenceState.currentSource?.tag;
   final committedSourceId=committedSourceTag is MediaItem?committedSourceTag.id:null;
   if(writeIntentRevision==efirPlaybackRestoreGuard.revision&&
      committedSourceId==writeSourceId&&
      _isEfirMusicMediaItem(committedSourceTag)){
    await writePreference(p.setString('efir_last_audio_type_v1','music'),'efir_last_audio_type_v1');
   }
  } catch(e){debugPrint('Playback state save: $e');}
 }
 void open(Widget w)=>Navigator.push(context,MaterialPageRoute(builder:(_)=>w));
 void switchTab(int value){Navigator.of(context).pop();setState(()=>tab=value);}
 Future<void> add() async {
  try {
   final result=await FilePicker.platform.pickFiles(type:FileType.audio,allowMultiple:true,withReadStream:true,withData:true);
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
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось импортировать аудио. Попробуйте выбрать один файл и проверьте, что это MP3, M4A, AAC, WAV или FLAC.')));
    return;
   }
   setState(()=>tracks.addAll(added));
   await _scanMissingTrackGenres(added);
   await _persistLibrary();
   if(tracks.length==added.length)await play(0);
  } catch(e) {
   debugPrint('File picker error: $e');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть аудиофайл. Попробуйте выбрать его ещё раз.')));
  }
 }
 void _flushListeningStatsInBackground(){
  _statsSaveTimer?.cancel();
  _statsSaveTimer=null;
  // Persist accumulated listening time before Android suspends or reclaims
  // the process; the debounce timer may otherwise never get another tick.
  unawaited(_persistLibrary().catchError((Object error){
   debugPrint('Listening statistics background save: $error');
  }));
 }
 void _recordListeningProgress(Duration position) {
  // Attribute background progress to the MediaItem actually owned by the
  // shared player, not a possibly lagging UI current index.
  final tag=audio.sequenceState.currentSource?.tag;
  // The shared player can switch to a podcast between the position-stream
  // source check and this callback. Never credit a non-music tick to the
  // previously active music track when that handoff happens.
  if(!_isEfirMusicMediaItem(tag)){
   _lastStatsPosition=position;
   _lastStatsWallClock=DateTime.now();
   return;
  }
  final sourcePath=tag.id;
  Track? track;
  for(final candidate in tracks){
   if(candidate.path==sourcePath){track=candidate;break;}
  }
  final now=DateTime.now();
  if(track==null||!audio.playing){_lastStatsPosition=position;_lastStatsWallClock=now;return;}
  final previous=_lastStatsPosition;final previousWall=_lastStatsWallClock;
  _lastStatsPosition=position;_lastStatsWallClock=now;
  if(previous==null||previousWall==null)return;
  final seconds=(position-previous).inSeconds;
  final elapsed=now.difference(previousWall).inSeconds;
  // Android may throttle position events in background. Accept delayed ticks
  // while rejecting forward seeks that exceed elapsed wall time materially.
  // Background audio can keep running while Android throttles Dart position
  // events. Allow a longer reporting gap, but still reject implausible seeks.
  if(seconds<=0||seconds>300||seconds>elapsed+3)return;
  final stats=listeningStats.putIfAbsent(track.path,()=>{'plays':0,'seconds':0,'lastPlayed':''});
  stats['seconds']=(stats['seconds'] as int? ?? 0)+seconds;
  _statsSaveTimer?.cancel();
  _statsSaveTimer=Timer(const Duration(seconds:3),()=>unawaited(_persistLibrary().catchError((Object error,StackTrace stack){
    debugPrint('Music listening statistics background save: $error');
   })));
 }
 void _recordTrackPlay(String path) {
  final stats=listeningStats.putIfAbsent(path,()=>{'plays':0,'seconds':0,'lastPlayed':''});
  stats['plays']=(stats['plays'] as int? ?? 0)+1;
  stats['lastPlayed']=DateTime.now().toIso8601String();
  _lastStatsPosition=null;_lastStatsWallClock=DateTime.now();
 }
 Future<void> play(int i) async {
  if(tracks.isEmpty)return; efirPlaybackRestoreGuard.markUserInteraction();final playIntentRevision=efirPlaybackRestoreGuard.revision;bool stillOwnsPlayIntent()=>playIntentRevision==efirPlaybackRestoreGuard.revision;_playbackTouched=true; current=(i+tracks.length)%tracks.length; final requestedIndex=current;final requestedTracks=List<Track>.from(tracks);final path=requestedTracks[requestedIndex].path;setState((){});
  try {
   final artworkUri=await _efirDefaultArtworkUri();
   if(!stillOwnsPlayIntent())return;
   final sources=requestedTracks.map((t)=>AudioSource.uri(Uri.file(t.path),tag:MediaItem(id:t.path,title:t.title,artist:t.artist??'Локальный файл',album:t.album??'Эфир',artUri:t.artworkPath!=null&&File(t.artworkPath!).existsSync()?Uri.file(t.artworkPath!):artworkUri,extras:const {'efir_source':'music'}))).toList();
   if(!stillOwnsPlayIntent())return;
   if(audio.playing)await audio.pause();
   if(!stillOwnsPlayIntent())return;
   await audio.setAudioSources(sources,initialIndex:requestedIndex,preload:true);
   if(!stillOwnsPlayIntent())return;
   // Count a track only after the shared player has accepted this selection.
   // A superseded or failed setup must not pollute listening history.
   recentHistory.remove(path);
   recentHistory.insert(0,path);
   _recordTrackPlay(path);
   if(recentHistory.length>100)recentHistory.removeLast();
   unawaited(_persistLibrary().catchError((Object error,StackTrace stack){
    debugPrint('Music play history save: $error');
   }));
   // Podcasts share the process-wide AudioPlayer, so restore the music
   // service's own speed whenever music takes ownership of the player.
   // Queue edits can happen after switching from podcasts; restore a
   // valid music speed without letting optional state block queue updates.
   try{
    final musicPrefs=await SharedPreferences.getInstance();
    if(!stillOwnsPlayIntent())return;
    final savedSpeed=musicPrefs.getDouble('efir_playback_speed')??1.0;
    if(savedSpeed.isFinite&&savedSpeed>=0.5&&savedSpeed<=3.0){
     await audio.setSpeed(savedSpeed);
     if(!stillOwnsPlayIntent())return;
    }else{
     debugPrint('Music queue speed restore skipped: invalid saved value');
    }
   }catch(error){debugPrint('Music queue speed restore: $error');}
   await _persistPlaybackState();
   if(!stillOwnsPlayIntent())return;
   await audio.setShuffleModeEnabled(shuffle);
   if(!stillOwnsPlayIntent())return;
   await audio.setLoopMode(loop);
   if(!stillOwnsPlayIntent())return;
   unawaited(audio.play().catchError((e){
    // Do not surface a delayed failure from a track that no longer owns
    // the shared player after a newer selection.
    if(!stillOwnsPlayIntent())return;
    debugPrint('Playback start error: $e');
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось запустить музыку: $e')));
   }));
   _schedulePlaybackSave();
  } catch(e){
   if(!stillOwnsPlayIntent())return;
   debugPrint('Playback error: $e');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Ошибка воспроизведения: $e')));
  }
  if(mounted&&stillOwnsPlayIntent())setState((){});
 }
 Future<void> toggle() async {
  if(!_isMusicSource){if(active!=null){await play(current);}else{await add();}return;}
  efirPlaybackRestoreGuard.markUserInteraction();
  final toggleIntentRevision=efirPlaybackRestoreGuard.revision;
  bool stillOwnsToggleIntent()=>efirPlaybackRestoreGuard.revision==toggleIntentRevision;
  _playbackTouched=true;
  if(active==null){await add();return;}
  try{
   if(audio.playing){
    await audio.pause();
    if(!stillOwnsToggleIntent())return;
   }else{
    unawaited(audio.play().catchError((e){
     // A newer selection owns the shared player; suppress stale toggle errors.
     if(!stillOwnsToggleIntent())return;
     debugPrint('Toggle playback error: $e');
     if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось запустить музыку: $e')));
    }));
   }
   if(!stillOwnsToggleIntent())return;
   _schedulePlaybackSave();
  }catch(e){
   if(!stillOwnsToggleIntent())return;
   debugPrint('Playback toggle error: $e');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Ошибка управления плеером: $e')));
  }
  if(mounted&&stillOwnsToggleIntent())setState((){});
 }
 Future<void> skip(int d) async {
  if(tracks.isEmpty||d==0)return;
  // Keep the existing MediaSession queue intact. Android Bluetooth/headset
  // transport buttons and the in-app controls must advance the same sequence,
  // preserving shuffle, repeat and the current playback position semantics.
  if(_isMusicSource&&audio.sequenceState.sequence.isNotEmpty&&d.abs()==1){
   efirPlaybackRestoreGuard.markUserInteraction();
   final skipIntentRevision=efirPlaybackRestoreGuard.revision;
   bool stillOwnsSkipIntent()=>efirPlaybackRestoreGuard.revision==skipIntentRevision;
   _playbackTouched=true;
   try{
    if(d>0){
     await audio.seekToNext();
    }else{
     await audio.seekToPrevious();
    }
    // A podcast or a newly selected track may have taken over while seek
    // was pending. Never persist or refresh UI for the superseded skip.
    if(!stillOwnsSkipIntent())return;
    _schedulePlaybackSave();
   }catch(e){
    if(!stillOwnsSkipIntent())return;
    debugPrint('Media skip failed: $e');
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось переключить трек: $e')));
   }
   if(mounted&&stillOwnsSkipIntent())setState((){});
   return;
  }
  await play(current+d);
 }
 Future<bool> replaceQueue(List<Track> next) async {
  if(next.isEmpty)return false;
  // Snapshot the actual player sequence before replacing it. The library's
  // current index is not a queue index after collections and reordering.
  final wasPlaying=audio.playing;
  final previousPosition=audio.position;
  final sequence=audio.sequenceState.sequence;
  final oldQueuePaths=sequence.map((source){
   final tag=source.tag;
   return tag is MediaItem?tag.id:null;
  }).whereType<String>().toList();
  final activePath=_isMusicSource?active?.path:null;
  final oldQueueIndex=audio.currentIndex??(activePath==null?-1:oldQueuePaths.indexOf(activePath));
  final retainedIndex=activePath==null?-1:next.indexWhere((t)=>t.path==activePath);
  var nextIndex=retainedIndex;
  if(nextIndex<0){
   // The active track was removed: prefer the next surviving item in the
   // previous queue order, then the closest previous item.
   String? replacementPath;
   if(oldQueueIndex>=0&&oldQueueIndex<oldQueuePaths.length){
    for(var i=oldQueueIndex+1;i<oldQueuePaths.length;i++){
     if(next.any((track)=>track.path==oldQueuePaths[i])){
      replacementPath=oldQueuePaths[i];
      break;
     }
    }
    if(replacementPath==null){
     for(var i=oldQueueIndex-1;i>=0;i--){
      if(next.any((track)=>track.path==oldQueuePaths[i])){
       replacementPath=oldQueuePaths[i];
       break;
      }
     }
    }
   }
   nextIndex=replacementPath==null
       ?(oldQueueIndex<0?current:oldQueueIndex).clamp(0,next.length-1).toInt()
       :next.indexWhere((track)=>track.path==replacementPath);
  }
  final nextPosition=retainedIndex>=0?previousPosition:Duration.zero;
  efirPlaybackRestoreGuard.markUserInteraction();
  final queueIntentRevision=efirPlaybackRestoreGuard.revision;
  _playbackTouched=true;
  var playerQueueApplied=false;
  try{
   final artworkUri=await _efirDefaultArtworkUri();
   // Artwork lookup is asynchronous. Do not let an older queue tap replace
   // audio after the user has switched sources or requested another restore.
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   final sources=next.map((t)=>AudioSource.uri(Uri.file(t.path),tag:MediaItem(id:t.path,title:t.title,artist:t.artist??'Локальный файл',album:t.album??'Эфир',artUri:t.artworkPath!=null&&File(t.artworkPath!).existsSync()?Uri.file(t.artworkPath!):artworkUri,extras:const {'efir_source':'music'}))).toList();
   await audio.setAudioSources(sources,initialIndex:nextIndex,initialPosition:nextPosition,preload:true);
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   // Commit the library queue only after the player accepted its replacement.
   tracks..clear()..addAll(next);
   current=nextIndex;
   // From this point the player and in-memory queue have accepted the edit.
   // Later preference or persistence failures must not report the whole
   // operation as rejected, otherwise callers may abandon a valid queue.
   playerQueueApplied=true;
   // Queue edits can happen after switching from podcasts; re-apply the
   // persisted music speed instead of inheriting the podcast playback rate.
   final musicPrefs=await SharedPreferences.getInstance();
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   await audio.setSpeed((musicPrefs.getDouble('efir_playback_speed')??1.0).clamp(0.5,3.0).toDouble());
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   await audio.setShuffleModeEnabled(shuffle);
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   await audio.setLoopMode(loop);
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   await _persistLibrary();
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   await _persistPlaybackState();
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   if(wasPlaying)unawaited(audio.play().catchError((e){debugPrint('Queue resume error: $e');}));
  }catch(e){
   debugPrint('Queue update error: $e');
   // Keep the accepted queue usable when only a secondary operation
   // (speed, shuffle/loop preference, or persistence) failed.
   if(!playerQueueApplied)return false;
   if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
   setState((){});
   return true;
  }
  if(!mounted||efirPlaybackRestoreGuard.revision!=queueIntentRevision)return false;
  setState((){});
  return true;
 }
 void favorite(){final t=active;if(t==null)return;setState(()=>favorites.contains(t.path)?favorites.remove(t.path):favorites.add(t.path));efirFavoritesRevision.value++;unawaited(_persistLibrary().catchError((Object error,StackTrace stack){debugPrint('Music favorites background save: $error');}));}
 Future<void> setTrackGenre(String path,String? genre) async {
  if(genre==null||genre.isEmpty){trackGenres.remove(path);}else{trackGenres[path]=genre;}
  await _persistLibrary();
  if(mounted)setState((){});
 }
 Future<void> playCollection(List<Track> collection) async {
  if(collection.isEmpty)return;
  if(!await replaceQueue(collection))return;
  await play(0);
 }
 Future<void> playPlaylist(String name) async {
  final paths=playlists[name]??[];
  final queue=paths.map((path){for(final track in tracks){if(track.path==path)return track;}return null;}).whereType<Track>().toList();
  if(queue.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('В плейлисте пока нет доступных треков')));return;}
  if(!await replaceQueue(queue))return;
  await play(0);
 }
 Future<void> createPlaylist(String name) async {final n=name.trim();if(n.isEmpty||playlists.containsKey(n))return;playlists[n]=[];await _persistLibrary();if(mounted)setState((){});}
 Future<void> addToPlaylist(String name,int index) async {if(index<0||index>=tracks.length)return;final path=tracks[index].path;final list=playlists.putIfAbsent(name,()=>[]);if(!list.contains(path))list.add(path);await _persistLibrary();if(mounted){setState((){});ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Добавлено в «$name»')));}}
 void player(){if(!_isMusicSource){if(active!=null)unawaited(play(current));return;}open(PlayerPage(audio:audio,equalizer:efirEqualizer,track:active,queueTracks:tracks,favorites:favorites,onToggle:toggle,onSkip:skip,onFavorite:favorite,onAdd:add,shuffle:shuffle,loop:loop,
  onShuffle:()async{
   final next=!shuffle;
   try{await audio.setShuffleModeEnabled(next);shuffle=next;await _persistLibrary();if(mounted)setState((){});}
   catch(e){debugPrint('Shuffle mode error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось изменить перемешивание: $e')));}
  },
  onQueue:(){
   // Build the queue screen from the same AudioPlayer sequence used by
   // Android MediaSession, rather than assuming the library list is identical.
   final sequence=audio.sequenceState.sequence;
   final mediaQueue=<Track>[];
   for(final source in sequence){
    final tag=source.tag;
    if(tag is MediaItem){
     final match=tracks.where((track)=>track.path==tag.id);
     if(match.isNotEmpty)mediaQueue.add(match.first);
    }
   }
   final visibleQueue=mediaQueue.isEmpty?List<Track>.from(tracks):mediaQueue;
   final activePath=active?.path;
   final visibleCurrent=activePath==null?0:visibleQueue.indexWhere((track)=>track.path==activePath);
   open(QueuePage(
    tracks:visibleQueue,
    audio:audio,
    currentIndex:visibleCurrent<0?0:visibleCurrent,
    onPlay:(selectedTrack)async{
     // Selecting an item inside the queue must seek within the existing
     // MediaSession sequence. Calling play(libraryIndex) would rebuild the
     // queue from the whole library and silently discard playlist ordering.
     final queueIndex=visibleQueue.indexWhere((track)=>track.path==selectedTrack.path);
     if(queueIndex<0)return;
     efirPlaybackRestoreGuard.markUserInteraction();
     _playbackTouched=true;
     try{
      await audio.seek(Duration.zero,index:queueIndex);
      if(!audio.playing)unawaited(audio.play().catchError((e){debugPrint('Queue item playback error: $e');}));
      _schedulePlaybackSave();
      if(mounted)setState((){});
     }catch(e){
      debugPrint('Queue item selection failed: $e');
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось выбрать трек: $e')));
     }
    },
    onAdd:add,
    onChanged:replaceQueue,
   ));
  },
  onLoop:()async{
   final next=loop==LoopMode.off?LoopMode.all:(loop==LoopMode.all?LoopMode.one:LoopMode.off);
   try{await audio.setLoopMode(next);loop=next;await _persistLibrary();if(mounted)setState((){});}
   catch(e){debugPrint('Loop mode error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось изменить повтор: $e')));}
  },
  onEqualizer:()=>open(EqualizerPage(equalizer:efirEqualizer))));}
 @override Widget build(BuildContext c){
  final pages=<Widget>[
   CatalogPage(tracks:tracks,onlineSourceCount:musicCatalog.sources.length,onAdd:add,onPlay:play,onPlayer:player,miniPlayerHidden:!miniPlayerVisible,onShowMiniPlayer:()=>setState(()=>miniPlayerVisible=true),onSearch:()=>open(SearchPage(tracks:tracks,favorites:favorites,recentHistory:recentHistory,listeningStats:listeningStats,trackGenres:trackGenres,onSetGenre:setTrackGenre,onPlay:play,onPlayCollection:playCollection,onTabChanged:switchTab))),
   PodcastsPage(player:audio,onEpisode:()=>open(EpisodePage(onTabChanged:switchTab)),onTabChanged:switchTab,onBeforePlayback:()async{_playbackTouched=true;if(efirAudioPlayer.playing)await efirAudioPlayer.pause();}),ShortsPage(),ChatsPage(),
   ProfilePage(trackCount:tracks.length,favoriteCount:favorites.length,onSettings:()=>open(SettingsPage(audio:audio,onTabChanged:switchTab)),onServiceSettings:()=>open(const EfirServiceSettingsHubPage()),onShortsSettings:()=>open(const ShortsSettingsPage()),onStudio:()=>open(const EfirWorkspaceHubPage()),onPlaylists:()=>open(PlaylistsPage(tracks:tracks,playlists:playlists,listeningStats:listeningStats,onPlay:play,onPlayPlaylist:playPlaylist,onCreate:createPlaylist,onAddTrack:addToPlaylist,onTabChanged:switchTab))),
  ];
  return Scaffold(body:SafeArea(child:Column(children:[
   Expanded(child:IndexedStack(index:tab,children:pages)),
   if(active!=null&&miniPlayerVisible&&_isMusicSource)MiniPlayer(track:active!,audio:audio,onTap:player,onToggle:toggle,onPrevious:()=>skip(-1),onNext:()=>skip(1),onDismiss:()=>setState(()=>miniPlayerVisible=false)),
   BottomBar(index:tab,onChange:(v)=>setState(()=>tab=v)),
  ])));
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
 @override Widget build(BuildContext c)=>Padding(padding:EdgeInsets.fromLTRB(16,14,16,12),child:Row(children:[
  if(back!=null)...[GestureDetector(onTap:back,child:Glyph('back',size:18)),SizedBox(width:13)],
  Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w700))),
  if(search!=null)GestureDetector(onTap:search,child:Glyph('search',size:18)),if(action!=null)action!,
 ]));
}
class Cover extends StatelessWidget{
 final String asset;final double size;final double radius;
 Cover(this.asset,{super.key,this.size=50,this.radius=9});
 @override Widget build(BuildContext c){final file=asset.startsWith('/')?File(asset):null;final image=file!=null?Image.file(file,width:size*1.1,height:size*1.1,fit:BoxFit.cover,errorBuilder:(_,__,___)=>_fallback()):Image.asset(asset,width:size*1.1,height:size*1.1,fit:BoxFit.cover,errorBuilder:(_,__,___)=>_fallback());return ClipRRect(borderRadius:BorderRadius.circular(radius),child:image);}
 Widget _fallback()=>Container(width:size,height:size,color:tile,child:Center(child:Glyph('music',color:teal)));
}
class CardSurface extends StatelessWidget{
 final Widget child;final EdgeInsets padding;
 CardSurface({super.key,required this.child,this.padding=const EdgeInsets.all(9)});
 @override Widget build(BuildContext c)=>Container(padding:padding,decoration:BoxDecoration(color:surface.withOpacity(wallpaperPath==null?1:.94),borderRadius:BorderRadius.circular(cardCornerRadius.clamp(10.0,18.0)),border:Border.all(color:line.withOpacity(.72),width:.7)),child:child);
}
class Section extends StatelessWidget{
 final String title;final String? right;
 Section(this.title,{super.key,this.right});
 @override Widget build(BuildContext c)=>Padding(padding:EdgeInsets.fromLTRB(19,14,19,7),child:Row(children:[Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),if(right!=null)Text(right!,style:TextStyle(color:muted,fontSize:9))]));
}
class BottomBar extends StatelessWidget{
 final int index;final ValueChanged<int> onChange;BottomBar({super.key,required this.index,required this.onChange});
 static const labels=['Музыка','Подкаст','Shorts','Чаты','Профиль'],icons=['music','mic','shorts','chat','user'];
 @override Widget build(BuildContext c)=>Container(height:64,decoration:BoxDecoration(color:bg,border:Border(top:BorderSide(color:line,width:.8))),child:Row(children:List.generate(5,(i)=>Expanded(child:InkWell(onTap:()=>onChange(i),borderRadius:BorderRadius.circular(12),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(icons[i],size:21,color:index==i?teal:muted),SizedBox(height:4),Text(labels[i],style:TextStyle(fontSize:10,color:index==i?teal:muted,fontWeight:index==i?FontWeight.w600:FontWeight.w400))]))))));
}
class CatalogPage extends StatelessWidget{
 final List<Track> tracks;final int onlineSourceCount;final VoidCallback onAdd,onPlayer,onSearch,onShowMiniPlayer;final ValueChanged<int> onPlay;final bool miniPlayerHidden;
 CatalogPage({super.key,required this.tracks,required this.onlineSourceCount,required this.onAdd,required this.onPlayer,required this.onSearch,required this.onPlay,required this.miniPlayerHidden,required this.onShowMiniPlayer});
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.zero,children:[
  Header('Эфир',search:onSearch),
  if(miniPlayerHidden)Padding(padding:EdgeInsets.fromLTRB(18,0,18,8),child:Align(alignment:Alignment.centerLeft,child:TextButton.icon(onPressed:onShowMiniPlayer,icon:Glyph('music',color:teal,size:14),label:Text('Сейчас играет · показать плеер',style:TextStyle(color:teal,fontSize:10))))),
  Padding(padding:EdgeInsets.symmetric(horizontal:16),child:GestureDetector(onTap:onPlayer,child:ClipRRect(borderRadius:BorderRadius.circular(16),child:SizedBox(height:168,child:Stack(fit:StackFit.expand,children:[
   Image.asset('assets/deep_vibes.jpg',fit:BoxFit.cover),
   DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Colors.transparent,Color(0x990D2028)]))),
   Positioned(left:13,bottom:12,child:Text(catalogHeroTitle,style:TextStyle(color:Colors.white,fontSize:14,height:1.12,fontWeight:FontWeight.w700))),
   Positioned(right:10,bottom:10,child:Container(width:25,height:25,decoration:BoxDecoration(color:Color(0xFFF7F8F8),shape:BoxShape.circle),child:Center(child:Glyph('play',color:teal,size:11)))),
  ]))))),
  Section('Онлайн-каталог'),
  Padding(padding:EdgeInsets.symmetric(horizontal:17),child:CardSurface(padding:EdgeInsets.all(16),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Container(width:38,height:38,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph('music',color:teal,size:19))),SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Каталог Эфира',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),Text('Подборки, новые релизы, альбомы и исполнители',style:TextStyle(color:muted,fontSize:9))]))]),
   SizedBox(height:10),Container(height:1,color:line),SizedBox(height:9),
   Row(children:[Glyph('cloud',color:muted,size:14),SizedBox(width:7),Expanded(child:Text('Собственный каталог: источник ещё не настроен',style:TextStyle(color:muted,fontSize:9))),Text('Ожидает',style:TextStyle(color:muted,fontSize:8,fontWeight:FontWeight.w700))]),
   SizedBox(height:7),Row(children:[Glyph('headphones',color:muted,size:14),SizedBox(width:7),Expanded(child:Text('Сторонние сервисы: подключено $onlineSourceCount',style:TextStyle(color:muted,fontSize:9))),Text('Ожидает',style:TextStyle(color:muted,fontSize:8,fontWeight:FontWeight.w700))]),
  ]))),
  if(showCatalogGenres) Section('Жанры',right:'Все ›'),
  if(showCatalogGenres) Padding(padding:EdgeInsets.symmetric(horizontal:17),child:LayoutBuilder(builder:(c,b)=>Wrap(spacing:7,runSpacing:7,children:[
   _genre('Поп','music',b.maxWidth),_genre('Рок','eq',b.maxWidth),_genre('Электроника','eq',b.maxWidth),_genre('Хип-хоп','music',b.maxWidth),_genre('Джаз','music',b.maxWidth),_genre('Relax','eq',b.maxWidth),
  ]))),
  if(showCatalogPlaylists) Section('Плейлисты',right:'Все ›'),
  if(showCatalogPlaylists) Padding(padding:EdgeInsets.symmetric(horizontal:17),child:Row(children:[
   Expanded(child:_playlist('Top-100','Эфир','assets/mountain_cover.jpg',onPlayer)),SizedBox(width:8),Expanded(child:_playlist('Dreamer','NEON MUSIC','assets/chill_morning.jpg',onPlayer)),
  ])),
  if(showCatalogLocalMusic) Section('Музыка с телефона'),
  if(showCatalogLocalMusic && tracks.isEmpty)Padding(padding:EdgeInsets.fromLTRB(17,0,17,12),child:CardSurface(child:ListTile(contentPadding:EdgeInsets.zero,leading:Glyph('music',color:teal),title:Text('Музыка с телефона',style:TextStyle(fontSize:11,color:ink)),subtitle:Text('Файлы хранятся отдельно внутри приложения',style:TextStyle(fontSize:9,color:muted)),trailing:TextButton(onPressed:onAdd,child:Text('Добавить',style:TextStyle(fontSize:10,color:teal))))))
  else if(showCatalogLocalMusic)Padding(padding:EdgeInsets.symmetric(horizontal:17),child:CardSurface(padding:EdgeInsets.symmetric(vertical:4),child:Column(children:tracks.asMap().entries.map((e)=>ListTile(dense:true,contentPadding:EdgeInsets.symmetric(horizontal:7),leading:Cover(e.value.artworkPath??'assets/mountain_cover.jpg',size:39),title:Text(e.value.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(fontSize:11,color:ink,fontWeight:FontWeight.w600)),subtitle:Text('Файл телефона · локальная библиотека',style:TextStyle(fontSize:9,color:muted)),trailing:GestureDetector(onTap:()=>onPlay(e.key),child:Glyph('play',color:teal,size:16)))).toList()))),
  SizedBox(height:10),
 ]);
 Widget _genre(String label,String glyph,double width)=>Container(width:(width-14)/3,height:54,decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(12),border:Border.all(color:line)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(glyph,color:teal,size:14),SizedBox(height:3),Text(label,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500))]));
 Widget _playlist(String title,String sub,String image,VoidCallback tap)=>GestureDetector(onTap:tap,child:CardSurface(padding:EdgeInsets.all(6),child:Row(children:[Cover(image,size:36,radius:7),SizedBox(width:6),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(fontSize:12,color:ink,fontWeight:FontWeight.w600)),Text(sub,style:TextStyle(fontSize:10,color:muted))])),Glyph('play',color:teal,size:13)])));
}
class MiniPlayer extends StatelessWidget{
 final Track track;final AudioPlayer audio;final VoidCallback onTap,onToggle,onPrevious,onNext,onDismiss;
 MiniPlayer({super.key,required this.track,required this.audio,required this.onTap,required this.onToggle,required this.onPrevious,required this.onNext,required this.onDismiss});
 @override Widget build(BuildContext c)=>GestureDetector(
  onTap:onTap,
  onHorizontalDragEnd:(details){if((details.primaryVelocity??0)<-250)onDismiss();},
  child:Container(height:58,color:surface,padding:EdgeInsets.symmetric(horizontal:9),child:Row(children:[
   Cover(track.artworkPath??'assets/chill_morning.jpg',size:36,radius:6),SizedBox(width:8),
   Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(track.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),Text(track.displayArtist,style:TextStyle(color:muted,fontSize:8))])),
   IconButton(tooltip:'Предыдущий трек',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:34,height:42),padding:EdgeInsets.zero,onPressed:onPrevious,icon:Glyph('previous',color:ink,size:15)),
   StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>IconButton(tooltip:s.data?.playing==true?'Пауза':'Воспроизвести',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:38,height:42),padding:EdgeInsets.zero,onPressed:onToggle,icon:Glyph(s.data?.playing==true?'pause':'play',color:teal,size:18))),
   IconButton(tooltip:'Следующий трек',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:34,height:42),padding:EdgeInsets.zero,onPressed:onNext,icon:Glyph('next',color:ink,size:15)),
   IconButton(tooltip:'Скрыть мини-плеер',visualDensity:VisualDensity.compact,constraints:BoxConstraints.tightFor(width:28,height:42),padding:EdgeInsets.zero,onPressed:onDismiss,icon:Glyph('close',color:muted,size:13)),
  ])));
}
class PlayerPage extends StatelessWidget{
 final AudioPlayer audio;final AndroidEqualizer equalizer;final Track? track;final List<Track> queueTracks;final Set<String> favorites;final VoidCallback onToggle,onFavorite,onAdd,onShuffle,onLoop,onQueue,onEqualizer;final ValueChanged<int> onSkip;final bool shuffle;final LoopMode loop;
 PlayerPage({super.key,required this.audio,required this.equalizer,required this.track,required this.queueTracks,required this.favorites,required this.onToggle,required this.onFavorite,required this.onAdd,required this.onShuffle,required this.onLoop,required this.onQueue,required this.onEqualizer,required this.onSkip,required this.shuffle,required this.loop});
 String _time(Duration d)=>d.inMinutes.toString()+':'+(d.inSeconds%60).toString().padLeft(2,'0');
 @override Widget build(BuildContext c)=>StreamBuilder<SequenceState?>(
  stream:audio.sequenceStateStream,
  initialData:audio.sequenceState,
  builder:(context,sequenceSnapshot){
   final tag=sequenceSnapshot.data?.currentSource?.tag;
   final mediaId=tag is MediaItem?tag.id:null;
   final resolvedTrack=mediaId==null?track:queueTracks.cast<Track?>().firstWhere((item)=>item?.path==mediaId,orElse:()=>null);
   final fav=resolvedTrack!=null&&favorites.contains(resolvedTrack.path);
   return Scaffold(backgroundColor:Colors.transparent,body:SafeArea(child:Column(children:[
   Header('',back:()=>Navigator.pop(c),action:Row(mainAxisSize:MainAxisSize.min,children:[GestureDetector(onTap:onQueue,child:Padding(padding:EdgeInsets.symmetric(horizontal:10,vertical:6),child:Glyph('list',color:teal,size:18))),GestureDetector(onTap:onAdd,child:Glyph('compose',size:17))])),
   Expanded(child:LayoutBuilder(builder:(c,b){
    final art=(b.maxWidth-32).clamp(210.0,310.0).toDouble();
    return ListView(padding:EdgeInsets.fromLTRB(16,0,16,12),children:[
     Center(child:Cover(resolvedTrack?.artworkPath??'assets/mountain_cover.jpg',size:art,radius:12)),SizedBox(height:18),
     Center(child:Text(resolvedTrack?.title??'Bequem_-_Sit_Back...',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
     SizedBox(height:3),Center(child:Text(resolvedTrack?.displayArtist??'Локальный файл',style:TextStyle(color:muted,fontSize:10))),SizedBox(height:12),
     StreamBuilder<Duration>(stream:audio.positionStream,builder:(c,s){
      final pos=s.data??Duration.zero;final dur=audio.duration??Duration.zero;final max=dur.inMilliseconds.toDouble();
      final v=max<=0?0.0:pos.inMilliseconds.clamp(0,dur.inMilliseconds).toDouble();
      return Column(children:[
       SliderTheme(data:SliderTheme.of(c).copyWith(trackHeight:2,thumbShape:RoundSliderThumbShape(enabledThumbRadius:3.5),overlayShape:RoundSliderOverlayShape(overlayRadius:8)),child:Slider(value:v,max:max<=0?1:max,onChanged:max<=0?null:(x){efirPlaybackRestoreGuard.markUserInteraction();audio.seek(Duration(milliseconds:x.round()));},activeColor:teal,inactiveColor:line)),
       Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text(_time(pos),style:TextStyle(fontSize:9,color:ink)),Text(_time(dur),style:TextStyle(fontSize:9,color:ink))]),
      ]);
     }),
     SizedBox(height:10),Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
      StreamBuilder<bool>(stream:audio.shuffleModeEnabledStream,initialData:shuffle,builder:(c,s)=>GestureDetector(onTap:onShuffle,child:Glyph('shuffle',color:(s.data??shuffle)?teal:muted,size:17))),GestureDetector(onTap:()=>onSkip(-1),child:Glyph('back',size:20)),
      StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>GestureDetector(onTap:onToggle,child:Container(width:48,height:48,decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:Center(child:Glyph(s.data?.playing==true?'pause':'play',color:Colors.white,size:18))))),
      GestureDetector(onTap:()=>onSkip(1),child:Transform.rotate(angle:3.14159,child:Glyph('back',size:20))),StreamBuilder<LoopMode>(stream:audio.loopModeStream,initialData:loop,builder:(c,s){final mode=s.data??loop;return GestureDetector(onTap:onLoop,child:Glyph(mode==LoopMode.one?'repeat_one':'repeat',color:mode==LoopMode.off?muted:teal,size:17));}),
     ]),
     SizedBox(height:12),
     CardSurface(padding:EdgeInsets.symmetric(horizontal:10,vertical:7),child:Row(children:[
      Expanded(child:InkWell(onTap:()async{efirPlaybackRestoreGuard.markUserInteraction();final p=audio.position;await audio.seek(p-Duration(seconds:10)<Duration.zero?Duration.zero:p-Duration(seconds:10));},child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.replay_10_rounded,color:teal,size:19),SizedBox(width:4),Text('−10 сек',style:TextStyle(color:ink,fontSize:9))]))),
      Container(width:1,height:23,color:line),
      Expanded(child:Center(child:PopupMenuButton<double>(tooltip:'Скорость воспроизведения',initialValue:audio.speed,onSelected:(v)async{efirPlaybackRestoreGuard.markUserInteraction();await audio.setSpeed(v);final p=await SharedPreferences.getInstance();await p.setDouble('efir_playback_speed',v);},itemBuilder:(_)=>[0.75,1.0,1.25,1.5,1.75,2.0].map((v)=>PopupMenuItem<double>(value:v,child:Text('${v}×',style:TextStyle(color:ink,fontSize:11)))).toList(),child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph('eq',color:teal,size:14),SizedBox(width:5),Text('${audio.speed}×',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),Icon(Icons.expand_more,color:muted,size:15)])))),
      Container(width:1,height:23,color:line),
      Expanded(child:InkWell(onTap:()async{efirPlaybackRestoreGuard.markUserInteraction();final d=audio.duration;final p=audio.position+Duration(seconds:10);await audio.seek(d!=null&&p>d?d:p);},child:Row(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(Icons.forward_10_rounded,color:teal,size:19),SizedBox(width:4),Text('+10 сек',style:TextStyle(color:ink,fontSize:9))]))),
     ])),
     SizedBox(height:12),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[
      ValueListenableBuilder<int>(valueListenable:efirFavoritesRevision,builder:(context,revision,_)=>GestureDetector(onTap:onFavorite,child:Glyph('heart',color:(resolvedTrack!=null&&favorites.contains(resolvedTrack.path))?teal:muted,size:17))),
      if(resolvedTrack!=null)GestureDetector(onTap:()=>Share.shareXFiles([XFile(resolvedTrack.path)],text:'Слушай музыку вместе с Эфиром'),child:Glyph('share',color:muted,size:17)),
      GestureDetector(onTap:()=>ScaffoldMessenger.of(c).showSnackBar(SnackBar(content:Text('Этот трек уже сохранён на устройстве'),duration:Duration(seconds:2))),child:Glyph('download',color:muted,size:17)),
      GestureDetector(onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(ctx)=>SafeArea(child:Padding(padding:EdgeInsets.fromLTRB(20,18,20,28),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Текст песни',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:8),Text(resolvedTrack?.title??'Нет выбранного трека',style:TextStyle(color:muted,fontSize:10)),SizedBox(height:18),Center(child:Text('Текст песни пока не добавлен',style:TextStyle(color:muted,fontSize:11))),SizedBox(height:8)])))),child:Text('Текст',style:TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w600))),
     ]),
     SizedBox(height:12),Row(children:[Glyph('music',color:muted,size:14),Expanded(child:StreamBuilder<double>(stream:audio.volumeStream,builder:(c,s)=>Slider(value:(s.data??.7).clamp(0,1).toDouble(),onChanged:(v){audio.setVolume(v);unawaited(_saveEfirMusicVolume(v));},activeColor:teal,inactiveColor:line))),IconButton(tooltip:'Эквалайзер',onPressed:onEqualizer,icon:Glyph('eq',color:teal,size:18))]),
    ]);
   })),
  ])));
  }
 );
 }
}

class EqualizerPage extends StatefulWidget {
 final AndroidEqualizer equalizer;
 const EqualizerPage({super.key,required this.equalizer});
 @override State<EqualizerPage> createState()=>_EqualizerPageState();
}
class _EqualizerPageState extends State<EqualizerPage> {
 late final Future<AndroidEqualizerParameters> _parameters;
 @override void initState(){super.initState();_parameters=widget.equalizer.parameters.timeout(const Duration(seconds:6));}
 Future<void> _setEnabled(bool enabled) async {
  try{await widget.equalizer.setEnabled(enabled);}
  catch(error,stack){
   debugPrint('Equalizer enabled state: $error\\n$stack');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось изменить эквалайзер: $error')));
  }
 }
 Future<void> _setGain(AndroidEqualizerBand band,double gain) async {
  try{
   await widget.equalizer.setEnabled(true);
   await band.setGain(gain);
  }catch(error,stack){
   debugPrint('Equalizer band update: $error\\n$stack');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось изменить частоту: $error')));
  }
 }
 @override Widget build(BuildContext context)=>Scaffold(backgroundColor:Colors.transparent,body:SafeArea(child:Column(children:[
  Header('Эквалайзер',back:()=>Navigator.pop(context)),
  Expanded(child:FutureBuilder<AndroidEqualizerParameters>(future:_parameters,builder:(context,snapshot){
   if(snapshot.hasError)return Center(child:Padding(padding:const EdgeInsets.all(22),child:Text('Эквалайзер недоступен на этом устройстве: ${snapshot.error}',style:TextStyle(color:muted,fontSize:11),textAlign:TextAlign.center)));
   if(!snapshot.hasData)return Center(child:CircularProgressIndicator(color:teal));
   final params=snapshot.data!;
   return ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
    CardSurface(child:Row(children:[Expanded(child:Text('Влияние на звук',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),StreamBuilder<bool>(stream:widget.equalizer.enabledStream,initialData:widget.equalizer.enabled,builder:(c,s)=>Switch(value:s.data??false,activeColor:teal,onChanged:_setEnabled)) ])),
    SizedBox(height:12),
    ...params.bands.map((band)=>CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:7),child:Column(children:[
     Row(children:[Expanded(child:Text(band.centerFrequency>=1000?'${(band.centerFrequency/1000).toStringAsFixed(1)} kHz':'${band.centerFrequency.round()} Hz',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),StreamBuilder<double>(stream:band.gainStream,initialData:band.gain,builder:(c,s)=>Text('${(s.data??band.gain).toStringAsFixed(1)} dB',style:TextStyle(color:teal,fontSize:9,fontWeight:FontWeight.w700)))]),
     StreamBuilder<double>(stream:band.gainStream,initialData:band.gain,builder:(c,s)=>Slider(value:(s.data??band.gain).clamp(params.minDecibels,params.maxDecibels).toDouble(),min:params.minDecibels,max:params.maxDecibels,activeColor:teal,inactiveColor:line,onChanged:(v)=>_setGain(band,v)))
    ]))),
    Text('Ползунки изменяют частотные полосы аудиосигнала плеера на Android.',style:TextStyle(color:muted,fontSize:9)),
   ]);
  }))
 ])));
}

class QueuePage extends StatefulWidget{
 final List<Track> tracks;final AudioPlayer audio;final int currentIndex;final ValueChanged<Track> onPlay;final VoidCallback onAdd;final ValueChanged<List<Track>> onChanged;
 QueuePage({super.key,required this.tracks,required this.audio,required this.currentIndex,required this.onPlay,required this.onAdd,required this.onChanged});
 @override State<QueuePage> createState()=>_QueuePageState();
}
class _QueuePageState extends State<QueuePage>{
 late List<Track> items;
 @override void initState(){super.initState();items=List<Track>.from(widget.tracks);}
 void _reorder(int oldIndex,int newIndex){
  if(newIndex>oldIndex)newIndex--;
  final item=items.removeAt(oldIndex);items.insert(newIndex,item);
  setState((){});widget.onChanged(List<Track>.from(items));
 }
 void _remove(int index){
  if(items.length<=1)return;
  final removed=items.removeAt(index);setState((){});
  widget.onChanged(List<Track>.from(items));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('«${removed.title}» удалён из очереди')));
 }
 @override Widget build(BuildContext c)=>StreamBuilder<SequenceState?>(
  stream:widget.audio.sequenceStateStream,
  initialData:widget.audio.sequenceState,
  builder:(context,snapshot){
   final tag=snapshot.data?.currentSource?.tag;
   final activePath=_isEfirMusicMediaItem(tag)?(tag as MediaItem).id:null;
   final liveIndex=activePath==null?widget.currentIndex:items.indexWhere((track)=>track.path==activePath);
   return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Очередь воспроизведения',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),actions:[IconButton(onPressed:widget.onAdd,icon:Glyph('plus',color:teal,size:18))]),body:items.isEmpty?Center(child:Text('Очередь пуста',style:TextStyle(color:muted,fontSize:11))):ReorderableListView.builder(padding:EdgeInsets.fromLTRB(14,8,14,20),itemCount:items.length,onReorder:_reorder,itemBuilder:(context,index){
    final track=items[index];final isCurrent=liveIndex>=0&&liveIndex<items.length&&index==liveIndex;
    return ListTile(key:ValueKey(track.path),dense:true,contentPadding:EdgeInsets.symmetric(horizontal:5),leading:Text('${index+1}'.padLeft(2,'0'),style:TextStyle(color:isCurrent?teal:muted,fontSize:10,fontWeight:FontWeight.w700)),title:Text(track.title,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:10,fontWeight:isCurrent?FontWeight.w700:FontWeight.w400)),subtitle:Text(isCurrent?'Воспроизводится сейчас':'Локальная библиотека',style:TextStyle(color:muted,fontSize:8)),trailing:Row(mainAxisSize:MainAxisSize.min,children:[IconButton(onPressed:()=>_remove(index),icon:Glyph('close',color:muted,size:13)),Glyph('reorder',color:muted,size:15)]),onTap:()=>widget.onPlay(track));
   }));
  });
}
class ShortsPage extends StatefulWidget{ShortsPage({super.key});@override State<ShortsPage> createState()=>_ShortsPageState();}
class _ShortsPageState extends State<ShortsPage>{
 int index=0;
 bool shortsMuted=true, seekingForward=false, seekingBackward=false;
 final liked=<int>{},saved=<int>{};
 final comments=<int,List<Map<String,dynamic>>>{};
 final List<String> videoPaths=[];
 VideoPlayerController? _video;
 bool _resumeMusicAfterShort=false;
 int _changeRequest=0;
 Timer? _seekTimer;
 static const images=['assets/mountain_cover.jpg','assets/deep_vibes.jpg','assets/chill_morning.jpg'];
 static const captions=['В каждом мгновении\nсвоя музыка ♫','Открой новые ощущения','Музыка для твоего дня'];
 int get _count=>images.length+videoPaths.length;
 bool get _isVideo=>index>=images.length;
 String get _caption=>_isVideo?'Моё видео':captions[index];
 @override void initState(){super.initState();_restoreVideos();}
 Future<void> _restoreVideos() async{
  try {
   final prefs=await SharedPreferences.getInstance();
   final paths=prefs.getStringList('efir_shorts_local_videos_v1')??[];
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
    }catch(error){debugPrint('Эфир Shorts comments restore failed: $error');}
   }
   if(!mounted)return;
   setState(()=>videoPaths.addAll(paths.where((path)=>File(path).existsSync())));
  } catch(error) {
   debugPrint('Эфир Shorts videos restore failed: $error');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content:Text('Не удалось восстановить локальные видео Shorts.')),
   );
  }
 }
 Future<void> _saveComments() async{
  try{
   final prefs=await SharedPreferences.getInstance();
   final saved=await prefs.setString('efir_shorts_comments_v2',jsonEncode(comments.map((k,v)=>MapEntry(k.toString(),v))));
   if(!saved)throw StateError('Shorts comments were not saved');
  }catch(error){
   debugPrint('Эфир Shorts comments save failed: $error');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(
    const SnackBar(content:Text('Не удалось сохранить комментарии на устройстве.')),
   );
  }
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
  File? copied;
  try{
   final result=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);
   if(!mounted||result==null||result.files.isEmpty||result.files.single.path==null)return;
   final source=File(result.files.single.path!);
   final dir=await getApplicationDocumentsDirectory();
   if(!mounted)return;
   final targetDir=Directory('${dir.path}/efir_shorts');
   if(!await targetDir.exists())await targetDir.create(recursive:true);
   if(!mounted)return;
   final safeName='short_${DateTime.now().millisecondsSinceEpoch}_${result.files.single.name.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'),'_')}';
   copied=await source.copy('${targetDir.path}/$safeName');
   if(!mounted){await copied.delete();return;}
   final prefs=await SharedPreferences.getInstance();
   if(!mounted){await copied.delete();return;}
   final copiedPath=copied!.path;
   if(!await copied.exists()||await copied.length()==0){
    throw StateError('Выбранный видеофайл пуст или недоступен');
   }
   setState(()=>videoPaths.add(copiedPath));
   final saved=await prefs.setStringList('efir_shorts_local_videos_v1',List<String>.unmodifiable(videoPaths));
   if(!saved)throw StateError('Не удалось сохранить список видео');
   if(!mounted)return;
   await _changeIndex(_count-1);
  }catch(e){
   if(copied!=null){
    try{if(await copied.exists())await copied.delete();}catch(cleanupError){debugPrint('Эфир Shorts video cleanup failed: $cleanupError');}
    if(mounted)setState(()=>videoPaths.remove(copied!.path));
   }
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось добавить видео: $e')));
  }
 }
 Future<void> _changeIndex(int next) async{
  if(!mounted||_count==0)return;
  final request=++_changeRequest;
  _stopSeeking();
  final normalized=(next%_count+_count)%_count;
  final old=_video;
  _video=null;
  if(old!=null){await old.pause();await old.dispose();}
  if(!mounted||request!=_changeRequest)return;
  if(next<images.length){await _resumeMusicAfterMedia(_resumeMusicAfterShort);_resumeMusicAfterShort=false;}
  if(!mounted||request!=_changeRequest)return;
  setState(()=>index=normalized);
  if(index>=images.length){
   if(!_resumeMusicAfterShort)_resumeMusicAfterShort=await _pauseMusicForMedia();
   if(!mounted||request!=_changeRequest)return;
   final path=videoPaths[index-images.length];
   final controller=VideoPlayerController.file(File(path));
   _video=controller;
   try{
    await controller.initialize();
    if(!mounted||request!=_changeRequest||!identical(_video,controller)){await controller.dispose();return;}
    await controller.setLooping(true);
    await controller.setVolume(shortsMuted?0:1);
    if(mounted&&request==_changeRequest&&identical(_video,controller)){await controller.play();setState((){});}
   }catch(e){
    if(identical(_video,controller)){_video=null;await controller.dispose();}
    if(mounted&&request==_changeRequest)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось воспроизвести видео: $e')));
   }
  }
 }
 Future<void> _toggleSound() async{
  final previous=shortsMuted;
  final next=!previous;
  setState(()=>shortsMuted=next);
  final controller=_video;
  if(controller!=null&&controller.value.isInitialized){
   try {
    await controller.setVolume(next?0:1);
   } catch(error) {
    debugPrint('Эфир Shorts volume change failed: $error');
    if(mounted&&identical(_video,controller))setState(()=>shortsMuted=previous);
    if(mounted)ScaffoldMessenger.of(context).showSnackBar(
     const SnackBar(content:Text('Не удалось изменить звук видео.')),
    );
   }
  }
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
   if(!mounted||c==null||!identical(c,controller)||!c.value.isInitialized)return;
   final current=c.value.position;
   final duration=c.value.duration;
   final delta=Duration(milliseconds:forward?1500:-1500);
   final target=current+delta;
   final bounded=target<Duration.zero?Duration.zero:(target>duration?duration:target);
   c.seekTo(bounded).catchError((Object error){
    debugPrint('Эфир Shorts seek failed: $error');
    _stopSeeking();
   });
  });
 }
 void _stopSeeking(){
  _seekTimer?.cancel();_seekTimer=null;
  if(seekingForward||seekingBackward){
   if(mounted)setState(() { seekingForward=false; seekingBackward=false; });
  }
 }
 Future<void> _showComments() async {
  final input=TextEditingController();
  Map<String,dynamic>? replyTarget;
  await showModalBottomSheet(context:context,isScrollControlled:true,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>StatefulBuilder(builder:(context,refresh){
   final list=comments[index]??<Map<String,dynamic>>[];
   Widget voteButton(Map<String,dynamic> item,String vote,IconData icon){
    final selected=(item['vote']??'')==vote;
    final count=(item[vote=='like'?'likes':'dislikes'] as num?)?.toInt()??0;
    return InkWell(onTap:(){_voteComment(item,vote);refresh((){});},borderRadius:BorderRadius.circular(14),child:Padding(padding:const EdgeInsets.symmetric(horizontal:7,vertical:5),child:Row(mainAxisSize:MainAxisSize.min,children:[
     Icon(icon,size:14,color:selected?teal:muted),const SizedBox(width:4),Text('$count',style:TextStyle(color:selected?teal:muted,fontSize:9))
    ])));
   }
   Widget commentTile(Map<String,dynamic> item,{bool isReply=false}){
    final replies=List<Map<String,dynamic>>.from((item['replies'] as List? ?? const []).map((v)=>Map<String,dynamic>.from(v as Map)));
    return Padding(padding:EdgeInsets.only(left:isReply?34:0,bottom:12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Row(crossAxisAlignment:CrossAxisAlignment.start,children:[
      CircleAvatar(radius:isReply?12:15,backgroundColor:tile,child:Glyph('user',color:teal,size:isReply?11:13)),
      const SizedBox(width:9),
      Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
       Row(children:[
        Text(isReply?'Участник':'Автор',style:TextStyle(color:ink,fontSize:9,fontWeight:FontWeight.w700)),
        const SizedBox(width:7),
        Text(_commentTime(item['time']),style:TextStyle(color:muted,fontSize:8)),
       ]),
       const SizedBox(height:4),
       Text((item['text']??'').toString(),style:TextStyle(color:ink,fontSize:10,height:1.35)),
       const SizedBox(height:4),
       Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:2,children:[
        voteButton(item,'like',Icons.thumb_up_alt_outlined),
        voteButton(item,'dislike',Icons.thumb_down_alt_outlined),
        if(!isReply)TextButton(onPressed:(){replyTarget=item;input.clear();refresh((){});},style:TextButton.styleFrom(minimumSize:Size.zero,padding:const EdgeInsets.symmetric(horizontal:7,vertical:5),tapTargetSize:MaterialTapTargetSize.shrinkWrap),child:Text('Ответить',style:TextStyle(color:teal,fontSize:9))),
       ]),
      ])),
     ]),
     if(replies.isNotEmpty)...[
      const SizedBox(height:4),
      ...replies.map((reply)=>commentTile(reply,isReply:true)),
     ],
    ]));
   }
   return SafeArea(child:Padding(padding:EdgeInsets.fromLTRB(16,14,16,MediaQuery.of(context).viewInsets.bottom+12),child:SizedBox(height:MediaQuery.of(context).size.height*.72,child:Column(children:[
    Row(children:[
     Expanded(child:Text('Комментарии · ${list.length}',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),
     IconButton(onPressed:()=>Navigator.pop(sheet),icon:Icon(Icons.close,color:muted,size:18)),
    ]),
    Divider(color:line,height:1),
    Expanded(child:list.isEmpty?Center(child:Text('Пока нет комментариев. Будь первым!',style:TextStyle(color:muted,fontSize:10))):ListView(padding:const EdgeInsets.only(top:12),children:list.map((item)=>commentTile(item)).toList())),
    if(replyTarget!=null)Container(margin:const EdgeInsets.only(bottom:7),padding:const EdgeInsets.symmetric(horizontal:10,vertical:7),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(10)),child:Row(children:[
     Expanded(child:Text('Ответ для: ${(replyTarget!['text']??'').toString()}',maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:9))),
     InkWell(onTap:(){replyTarget=null;refresh((){});},child:Icon(Icons.close,color:muted,size:15)),
    ])),
    Row(children:[
     Expanded(child:TextField(controller:input,minLines:1,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(hintText:replyTarget==null?'Написать комментарий...':'Написать ответ...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,isDense:true,contentPadding:const EdgeInsets.symmetric(horizontal:14,vertical:11),border:OutlineInputBorder(borderRadius:BorderRadius.circular(20),borderSide:BorderSide.none)))),
     const SizedBox(width:5),
     IconButton(onPressed:(){final target=replyTarget;_addComment(input,parent:target,refresh:refresh);if(target!=null)replyTarget=null;},icon:Glyph('send',color:teal,size:18)),
    ]),
   ]))));
  }));
  input.dispose();
 }
 Future<void> _share() async {
  try {
   await Clipboard.setData(ClipboardData(text:'Эфир — Shorts: ${_caption.replaceAll('\\n',' ')}'));
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Текст публикации скопирован')));
  } catch(error) {
   debugPrint('Эфир Shorts share copy failed: $error');
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text('Не удалось скопировать текст публикации.')));
  }
 }
 void _save(){
  setState(()=>saved.contains(index)?saved.remove(index):saved.add(index));
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(saved.contains(index)?'Добавлено в сохранённое':'Удалено из сохранённого')));
 }
 @override void dispose(){_stopSeeking();_video?.dispose();_resumeMusicAfterMedia(_resumeMusicAfterShort);super.dispose();}
 @override Widget build(BuildContext c)=>GestureDetector(onVerticalDragEnd:(d)=>_changeIndex(index+((d.primaryVelocity??0)<0?1:-1)),child:Stack(fit:StackFit.expand,children:[
  if(_isVideo&&_video!=null&&_video!.value.isInitialized)FittedBox(fit:BoxFit.cover,child:SizedBox(width:_video!.value.size.width,height:_video!.value.size.height,child:VideoPlayer(_video!)))
  else if(_isVideo)Container(color:Color(0xFF18252B),child:Center(child:CircularProgressIndicator(color:teal)))
  else Image.asset(images[index],fit:BoxFit.cover),
  DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0x660D2833),Colors.transparent,Color(0xCC0D2833)]))),
  Positioned.fill(child:LayoutBuilder(builder:(context,box)=>GestureDetector(behavior:HitTestBehavior.translucent,onLongPressStart:(d)=>_startSeeking(d,box.biggest),onLongPressEnd:(_)=>_stopSeeking(),child:const SizedBox.expand()))),
  if(_video!=null&&_video!.value.isInitialized)Center(child:GestureDetector(onTap:(){final v=_video!;setState(()=>v.value.isPlaying?v.pause():v.play());},child:Container(width:54,height:54,decoration:BoxDecoration(color:Color(0x55000000),shape:BoxShape.circle),child:Icon(_video!.value.isPlaying?Icons.pause_rounded:Icons.play_arrow_rounded,color:Colors.white,size:34)))),
  if(seekingForward||seekingBackward)Center(child:Container(padding:EdgeInsets.symmetric(horizontal:18,vertical:12),decoration:BoxDecoration(color:Color(0xAA000000),borderRadius:BorderRadius.circular(24)),child:Row(mainAxisSize:MainAxisSize.min,children:[Icon(seekingForward?Icons.fast_forward:Icons.fast_rewind,color:Colors.white),SizedBox(width:8),Text(seekingForward?'Перемотка вперёд':'Перемотка назад',style:TextStyle(color:Colors.white,fontSize:12,fontWeight:FontWeight.w700))]))),
  Positioned(left:18,top:16,child:Text('Shorts',style:TextStyle(color:Colors.white,fontSize:18,fontWeight:FontWeight.w700))),
  Positioned(right:10,top:7,child:Row(children:[
   _topButton(shortsMuted?Icons.volume_off_rounded:Icons.volume_up_rounded,shortsMuted?'Включить звук':'Выключить звук',_toggleSound),
   SizedBox(width:7),
   _topButton(Icons.add_rounded,'Добавить видео',_pickVideo),
  ])),
  Positioned(right:12,bottom:105,child:Column(children:[
   _social('heart',liked.contains(index)?'Нравится':'Лайк',()=>setState(()=>liked.contains(index)?liked.remove(index):liked.add(index)),liked.contains(index)),
   _social('chat',(comments[index]?.fold<int>(0,(n,item)=>n+1+((item['replies'] as List?)?.length??0))??0).toString()+' комм.',_showComments,false),
   _social('share','Поделиться',_share,false),
   _social('download',saved.contains(index)?'Сохранено':'Сохранить',_save,saved.contains(index)),
  ])),
  Positioned(left:18,bottom:23,right:68,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text('@efir_music  ✓',style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700)),SizedBox(height:6),
   Text(_caption,style:TextStyle(color:Colors.white,fontSize:12,height:1.3)),SizedBox(height:7),
   Text(_isVideo?'♫  Локальное видео':'♫  Подборка Эфир',style:TextStyle(color:Colors.white,fontSize:9)),
  ])),
 ]));
 Widget _topButton(IconData icon,String label,VoidCallback tap)=>Material(color:Color(0xDDFFFFFF),shape:CircleBorder(),child:Tooltip(message:label,child:InkWell(customBorder:CircleBorder(),onTap:tap,child:Padding(padding:EdgeInsets.all(11),child:Icon(icon,color:Color(0xFF3390EC),size:22)))));
 Widget _social(String icon,String label,VoidCallback tap,bool on)=>Padding(padding:EdgeInsets.only(bottom:17),child:GestureDetector(onTap:tap,child:Column(children:[Container(width:42,height:42,decoration:BoxDecoration(color:Color(0x55000000),shape:BoxShape.circle,border:Border.all(color:Colors.white.withOpacity(.22))),child:Center(child:Glyph(icon,color:on?Color(0xFFFF8FA3):Colors.white,size:21))),SizedBox(height:4),Text(label,style:TextStyle(color:Colors.white,fontSize:9,fontWeight:FontWeight.w600))])));
}
class ChatsPage extends StatefulWidget {
  const ChatsPage({super.key});
  @override
  State<ChatsPage> createState() => _ChatsPageState();
}

class _ChatsPageState extends State<ChatsPage> {
  int filter = 0;
  final searchController = TextEditingController();
  String query = '';
  bool _searchOpen = false;
  final chats = <String, List<String>>{
    'Анна Смирнова': ['Отличная песня! ♫'],
    'Музыкальный чат': ['Давайте обсудим новинки! 🔊'],
    'Друзья': ['Фото'],
    'Иван Петров': ['Хорошо, увидимся!'],
    'Relax Music': ['Отправил трек ♫'],
  };
  final unreadCounts=<String,int>{};
  final groupMembers=<String,List<String>>{};
  String _chatRows='Двухстрочный';
  String _swipeAction='Архивировать';
  bool _showMessagePreview=true;
  bool _showAdultContent=false;
  final Set<String> _archivedChats=<String>{};
  final Set<String> _pinnedChats=<String>{};
  final Set<String> _mutedChats=<String>{};
  Future<void> _chatSaveQueue=Future<void>.value();

  @override
  void initState() {
    super.initState();
    _loadChats();
    _loadStories();
  }

  Future<void> _loadChats() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      String readString(String key,String fallback) {
        try { return prefs.getString(key)??fallback; }
        catch(e) { debugPrint('Эфир chat preference $key: $e'); return fallback; }
      }
      bool readBool(String key,bool fallback) {
        try { return prefs.getBool(key)??fallback; }
        catch(e) { debugPrint('Эфир chat preference $key: $e'); return fallback; }
      }
      List<String> readStringList(String key) {
        try { return (prefs.getStringList(key)??const <String>[]).where((v)=>v.trim().isNotEmpty).toList(); }
        catch(e) { debugPrint('Эфир chat preference $key: $e'); return <String>[]; }
      }
      Map<String,dynamic>? readJsonMap(String key) {
        try {
          final raw=prefs.getString(key);
          if(raw==null||raw.isEmpty)return null;
          final value=jsonDecode(raw);
          return value is Map<String,dynamic>?value:null;
        } catch(e) {
          debugPrint('Эфир chat data $key: $e');
          return null;
        }
      }

      final rows=readString('efir_chat_global_rows','Двухстрочный');
      final swipe=readString('efir_chat_global_swipe','Архивировать');
      final messagePreview=readBool('efir_chat_global_message_preview',true);
      final adultContent=readBool('efir_chat_global_adult_content',false);
      final archived=readStringList('efir_archived_chats_v1').toSet();
      final pinned=readStringList('efir_pinned_chats_v1').toSet();
      final muted=readStringList('efir_muted_chats_v1').toSet();

      final decoded=readJsonMap('efir_local_chats_v1');
      final restoredChats=<String,List<String>>{};
      if(decoded!=null) {
        for(final entry in decoded.entries) {
          if(entry.key.trim().isEmpty||entry.value is! List)continue;
          final messages=(entry.value as List).whereType<String>().toList();
          restoredChats[entry.key]=messages;
        }
      }
      final restoredUnread=<String,int>{};
      final unreadData=readJsonMap('efir_chat_unread_v1');
      if(unreadData!=null) {
        for(final entry in unreadData.entries) {
          final count=entry.value;
          if(restoredChats.containsKey(entry.key)&&count is num&&count.isFinite&&count>=0) {
            restoredUnread[entry.key]=count.toInt();
          }
        }
      }
      for(final entry in restoredChats.entries) {
        restoredUnread.putIfAbsent(entry.key,()=>entry.value.where((m)=>!m.startsWith('Вы: ')).length);
      }
      final restoredGroups=<String,List<String>>{};
      final groupsData=readJsonMap('efir_group_members_v1');
      if(groupsData!=null) {
        for(final entry in groupsData.entries) {
          if(restoredChats.containsKey(entry.key)&&entry.value is List) {
            restoredGroups[entry.key]=(entry.value as List).whereType<String>().where((name)=>name.trim().isNotEmpty).toSet().toList();
          }
        }
      }
      if(!mounted)return;
      setState(() {
        _chatRows=['Однострочный','Двухстрочный','Трёхстрочный'].contains(rows)?rows:'Двухстрочный';
        _swipeAction=['Архивировать','Удалить','Закрепить','Отключить уведомления'].contains(swipe)?swipe:'Архивировать';
        _showMessagePreview=messagePreview;
        _showAdultContent=adultContent;
        _archivedChats..clear()..addAll(archived.where(restoredChats.containsKey));
        _pinnedChats..clear()..addAll(pinned.where(restoredChats.containsKey));
        _mutedChats..clear()..addAll(muted.where(restoredChats.containsKey));
        if(decoded!=null)chats..clear()..addAll(restoredChats);
        unreadCounts..clear()..addAll(restoredUnread);
        groupMembers..clear()..addAll(restoredGroups);
      });
    } catch(e) {
      debugPrint('Эфир chat preferences restore: $e');
      if(mounted)setState((){});
    }
  }

  Future<void> _saveChats() {
    // Capture an immutable snapshot before waiting for storage or earlier writes.
    final chatsSnapshot=<String,List<String>>{
      for(final entry in chats.entries)entry.key:List<String>.from(entry.value),
    };
    final unreadSnapshot=Map<String,int>.from(unreadCounts);
    final groupsSnapshot=<String,List<String>>{
      for(final entry in groupMembers.entries)entry.key:List<String>.from(entry.value),
    };
    final archivedSnapshot=_archivedChats.toList();
    final pinnedSnapshot=_pinnedChats.toList();
    final mutedSnapshot=_mutedChats.toList();

    _chatSaveQueue=_chatSaveQueue.then((_) async {
      final prefs=await SharedPreferences.getInstance();
      Future<void> write(Future<bool> operation,String key) async {
        final saved=await operation;
        if(!saved)throw StateError('Preference $key was not saved');
      }
      await write(prefs.setString('efir_local_chats_v1',jsonEncode(chatsSnapshot)),'efir_local_chats_v1');
      await write(prefs.setString('efir_chat_unread_v1',jsonEncode(unreadSnapshot)),'efir_chat_unread_v1');
      await write(prefs.setString('efir_group_members_v1',jsonEncode(groupsSnapshot)),'efir_group_members_v1');
      await write(prefs.setStringList('efir_archived_chats_v1',archivedSnapshot),'efir_archived_chats_v1');
      await write(prefs.setStringList('efir_pinned_chats_v1',pinnedSnapshot),'efir_pinned_chats_v1');
      await write(prefs.setStringList('efir_muted_chats_v1',mutedSnapshot),'efir_muted_chats_v1');
    }).catchError((Object error,StackTrace stackTrace) {
      debugPrint('Эфир chat save failed: $error');
    });
    return _chatSaveQueue;
  }

  Future<bool> _handleChatSwipe(String name) async {
    switch(_swipeAction){
      case 'Архивировать':
        return true;
      case 'Удалить':
        final confirmed=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(
          backgroundColor:surface,title:Text('Удалить чат?',style:TextStyle(color:ink,fontSize:14)),
          content:Text('Переписка «$name» будет удалена с этого устройства.',style:TextStyle(color:muted,fontSize:11)),
          actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
        ))??false;
        return confirmed;
      case 'Закрепить':
        final wasPinned=_pinnedChats.contains(name);
        setState(()=>wasPinned?_pinnedChats.remove(name):_pinnedChats.add(name));
        await _saveChats();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(wasPinned?'Чат «$name» откреплён.':'Чат «$name» закреплён.')));
        return false;
      case 'Отключить уведомления':
        final wasMuted=_mutedChats.contains(name);
        setState(()=>wasMuted?_mutedChats.remove(name):_mutedChats.add(name));
        await _saveChats();
        if(mounted)ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(wasMuted?'Уведомления для «$name» включены.':'Уведомления для «$name» отключены.')));
        return false;
      default:return false;
    }
  }

  Future<void> _deleteChat(String name) async {
    final messages=chats[name];
    if(messages==null)return;
    // Remove only attachments located in Эфир's dedicated chat-media directory.
    try {
      final appDir=await getApplicationDocumentsDirectory();
      final mediaDir=Directory('${appDir.path}${Platform.pathSeparator}efir_chat_media').absolute;
      for(final message in List<String>.from(messages)) {
        final match=RegExp(r'^Локальный файл: (.+)

  Future<void> _showArchivedChats() async {
    await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>StatefulBuilder(builder:(sheet,refresh)=>SafeArea(child:Padding(
      padding:const EdgeInsets.fromLTRB(14,12,14,18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Архив чатов',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
        if(_archivedChats.isEmpty)Padding(padding:const EdgeInsets.all(18),child:Text('Архив пуст.',style:TextStyle(color:muted,fontSize:10)))
        else ..._archivedChats.where(chats.containsKey).toList().map((name)=>ListTile(
          dense:true,
          leading:UserAvatar(label:name,radius:17,group:groupMembers.containsKey(name)),
          title:Text(name,style:TextStyle(color:ink,fontSize:11)),
          subtitle:Text(chats[name]!.isEmpty?'Нет сообщений':chats[name]!.last,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:9)),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            if((unreadCounts[name]??0)>0)Container(padding:const EdgeInsets.symmetric(horizontal:6,vertical:3),decoration:BoxDecoration(color:teal,borderRadius:BorderRadius.circular(10)),child:Text('${unreadCounts[name]}',style:const TextStyle(color:Colors.white,fontSize:8))),
            TextButton(onPressed:()async{setState(()=>_archivedChats.remove(name));await _saveChats();refresh((){});},child:Text('Вернуть',style:TextStyle(color:teal,fontSize:10))),
          ]),
          onTap:()async{
            setState(()=>_archivedChats.remove(name));
            await _saveChats();
            if(!mounted)return;
            Navigator.pop(sheet);
            openChat(name);
          },
        )),
      ]),
    ))));
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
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
        onArchive: () { setState(() => _archivedChats.add(name)); _saveChats(); Navigator.pop(context); },
      ),
    ));
  }

  Future<void> _newChat() async {
    final input = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новый чат', style: TextStyle(color: ink, fontSize: 14)),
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
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text('Отмена', style: TextStyle(color: muted))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, input.text.trim()), child: Text('Создать', style: TextStyle(color: teal))),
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
      backgroundColor:surface,title:Text('Новая группа',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
      content:SizedBox(width:double.maxFinite,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:nameController,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(hintText:'Название группы',hintStyle:TextStyle(color:muted,fontSize:10))),
        const SizedBox(height:10),Align(alignment:Alignment.centerLeft,child:Text('Добавить участников',style:TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w700))),
        SizedBox(height:220,child:ListView(children:chats.keys.map((person)=>CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,activeColor:teal,value:selected.contains(person),title:Text(person,style:TextStyle(color:ink,fontSize:10)),onChanged:(v)=>refresh((){if(v==true)selected.add(person);else selected.remove(person);}))).toList())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,{'name':nameController.text.trim(),'members':selected.toList()}),child:Text('Создать',style:TextStyle(color:teal)))],
    )));
    nameController.dispose();
    if(result==null)return;
    final groupName=(result['name'] as String).trim();
    final members=List<String>.from(result['members'] as List);
    if(groupName.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Укажите название группы.')));return;}
    if(chats.containsKey(groupName)){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Чат с таким названием уже существует.')));return;}
    setState((){chats[groupName]=['Группа создана на этом устройстве.'];groupMembers[groupName]=members;});
    await _saveChats();if(mounted)openChat(groupName);
  }
  List<String> _stories = [];
  Future<void> _loadStories() async {
    try{
      final prefs=await SharedPreferences.getInstance();
      List<String> saved;
      try{saved=prefs.getStringList('efir_story_paths_v1')??[];}
      catch(error){debugPrint('Эфир stories preference: $error');return;}
      final existing=<String>[];
      for(final path in saved){
        if(path.trim().isEmpty)continue;
        try{if(await File(path).exists())existing.add(path);}
        catch(error){debugPrint('Эфир story file check: $error');}
      }
      if(!mounted)return;
      setState(()=>_stories=existing);
    }catch(error){debugPrint('Эфир stories restore: $error');}
  }
  Future<void> _shareStory() async {
    final path=await Navigator.push<String>(context,MaterialPageRoute(builder:(_)=>const CameraStoryPage()));
    if(path==null||!mounted)return;
    final nextStories=List<String>.unmodifiable([..._stories,path]);
    try{
      final prefs=await SharedPreferences.getInstance();
      if(!mounted)return;
      final saved=await prefs.setStringList('efir_story_paths_v1',nextStories);
      if(!saved)throw StateError('История не сохранена в настройках устройства');
      if(!mounted)return;
      setState(()=>_stories=nextStories);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('История сохранена на устройстве. Для публикации другим пользователям потребуется сервер.')));
    }catch(error){
      debugPrint('Эфир story save: $error');
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить историю.')));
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
        const SnackBar(content: Text('Не удалось открыть меню отправки приглашения.')),
      );
    }
  }

  Future<void> _openPhoneContacts() async {
    try {
      final granted = await FlutterContacts.requestPermission(readonly: true);
      if (!granted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Разрешите доступ к контактам, чтобы выбрать знакомых.')),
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
              child: SizedBox(
                height: MediaQuery.of(sheetContext).size.height * .78,
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                    child: Row(children: [
                      Expanded(child: Text('Контакты телефона', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700))),
                      IconButton(onPressed: () => Navigator.pop(sheetContext), icon: Icon(Icons.close, color: muted, size: 19)),
                    ]),
                  ),
                  Padding(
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                    child: Text('Выберите контакт, чтобы добавить его в список чатов.', style: TextStyle(color: muted, fontSize: 9)),
                  ),
                  Expanded(
                    child: visible.isEmpty
                      ? Center(child: Text(phoneContacts.isEmpty ? 'В телефонной книге нет контактов.' : 'Ничего не найдено.', style: TextStyle(color: muted, fontSize: 11)))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final contact = visible[index];
                            final name = contact.displayName.trim().isEmpty ? 'Контакт' : contact.displayName.trim();
                            final phone = contact.phones.isNotEmpty ? contact.phones.first.number : '';
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(radius: 19, backgroundColor: tile, child: Glyph('user', color: teal, size: 17)),
                              title: Text(name, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600)),
                              subtitle: Text(phone.isEmpty ? 'Номер не указан' : phone, style: TextStyle(color: muted, fontSize: 9)),
                              trailing: TextButton(
                                onPressed: () {
                                  final chatName = chats.containsKey(name) && phone.isNotEmpty ? '$name · $phone' : name;
                                  setState(() => chats.putIfAbsent(chatName, () => ['Контакт добавлен из телефонной книги. Переписка пока доступна только на этом устройстве.']));
                                  _saveChats();
                                  Navigator.pop(sheetContext);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Контакт добавлен. Для переписки с другом понадобится подключить сервер.')),
                                  );
                                },
                                child: Text('Добавить', style: TextStyle(color: teal, fontSize: 10, fontWeight: FontWeight.w700)),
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
        const SnackBar(content: Text('Не удалось открыть контакты телефона.')),
      );
    }
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'contact': _openPhoneContacts(); break;
      case 'invite': _inviteFriend(); break;
      case 'group': _createGroup(); break;
      case 'new': _newChat(); break;
    }
  }

  Widget _filter(String label, int value) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => setState(() => filter = value),
    child: Container(
      margin: const EdgeInsets.only(right: 19),
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(mainAxisSize:MainAxisSize.min,children:[
        Text(label,style:TextStyle(color:filter==value?teal:muted,fontSize:10,fontWeight:filter==value?FontWeight.w700:FontWeight.w500)),
        const SizedBox(height:5),
        AnimatedContainer(duration:const Duration(milliseconds:160),width:filter==value?24:8,height:2,decoration:BoxDecoration(color:filter==value?teal:Colors.transparent,borderRadius:BorderRadius.circular(2))),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final chatOrder = chats.keys.toList();
    final unreadTotal = unreadCounts.values.fold<int>(0,(sum,count)=>sum+count);
    final visibleChats = chats.keys.where((name) {
      if(_archivedChats.contains(name)) return false;
      final isGroup=groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music';
      if (filter == 1 && isGroup) return false;
      if (filter == 2 && !isGroup) return false;
      if (filter == 3 && (unreadCounts[name]??0)<=0) return false;
      final last = chats[name]!.isEmpty ? '' : chats[name]!.last;
      return q.isEmpty || name.toLowerCase().contains(q) || last.toLowerCase().contains(q);
    }).toList()..sort((a,b){
      final pinA=_pinnedChats.contains(a),pinB=_pinnedChats.contains(b);
      if(pinA!=pinB)return pinA?-1:1;
      final unreadA=(unreadCounts[a]??0)>0,unreadB=(unreadCounts[b]??0)>0;
      if(unreadA!=unreadB)return unreadA?-1:1;
      return chatOrder.indexOf(a).compareTo(chatOrder.indexOf(b));
    });

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 84),
          children: [
            Padding(padding:const EdgeInsets.fromLTRB(16,10,12,9),child:Row(children:[
              Container(width:34,height:34,decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:const Icon(Icons.graphic_eq_rounded,color:Colors.white,size:20)),
              const SizedBox(width:10),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('Эфир',style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w800,letterSpacing:-.35)),
                Text('Сообщения и сообщества',style:TextStyle(color:muted,fontSize:9)),
              ])),
              IconButton(tooltip:'Поиск по чатам',onPressed:()=>setState((){_searchOpen=!_searchOpen;if(!_searchOpen){searchController.clear();query='';}}),icon:Icon(_searchOpen?Icons.close_rounded:Icons.search_rounded,color:ink,size:21)),
              PopupMenuButton<String>(tooltip:'Меню чатов',color:surface,onSelected:(v){if(v=='archive')_showArchivedChats();if(v=='group')_createGroup();if(v=='contact')_openPhoneContacts();if(v=='new')_newChat();},itemBuilder:(_)=>[
                PopupMenuItem(value:'archive',child:Row(children:[Icon(Icons.archive_outlined,color:teal,size:17),const SizedBox(width:10),Text('Архив',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'group',child:Row(children:[Icon(Icons.group_add_outlined,color:teal,size:17),const SizedBox(width:10),Text('Новая группа',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'contact',child:Row(children:[Icon(Icons.contacts_outlined,color:teal,size:17),const SizedBox(width:10),Text('Контакты',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'new',child:Row(children:[Icon(Icons.edit_square,color:teal,size:17),const SizedBox(width:10),Text('Новое сообщение',style:TextStyle(color:ink,fontSize:11))])),
              ],icon:Icon(Icons.more_vert_rounded,color:ink,size:21)),
            ])),
            SizedBox(height:92,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:16),children:[
              Padding(padding:const EdgeInsets.only(right:14),child:Column(children:[
              Stack(
                children: [
                  GestureDetector(
                    onTap: () {
                      if (_stories.isEmpty) {
                        _shareStory();
                      } else {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => StoryViewerPage(paths: _stories)));
                      }
                    },
                    child: CustomPaint(
                      painter: StoryRingPainter(segments: _stories.length),
                      child: Container(
                        width: 58,
                        height: 58,
                        padding: const EdgeInsets.all(4),
                        child: ClipOval(
                          child: ValueListenableBuilder<String?>(
                            valueListenable: efirProfileAvatar,
                            builder: (c, path, _) => path != null && File(path).existsSync()
                                ? Image.file(File(path), fit: BoxFit.cover)
                                : Container(color: tile, child: Icon(Icons.person_outline, color: teal, size: 26)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _shareStory,
                      child: Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(color: teal, shape: BoxShape.circle, border: Border.all(color: bg, width: 2)),
                        child: const Icon(Icons.add, color: Colors.white, size: 14),
                      ),
                    ),
                  ),
                ],
              ),
                const SizedBox(height:5),Text(_stories.isEmpty?'Моя история':'Моя история · ${_stories.length}',style:TextStyle(color:ink,fontSize:9,fontWeight:FontWeight.w600))
              ])),
            ])),
            if(_searchOpen) Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: SizedBox(height:40,child:TextField(
                controller: searchController,
                autofocus: true,
                onChanged: (value) => setState(() => query = value),
                style: TextStyle(color: ink, fontSize: 11),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, color: muted, size: 17),
                  hintText: 'Поиск',
                  hintStyle: TextStyle(color: muted, fontSize: 10),
                  filled: true,
                  fillColor: surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    icon: Icon(Icons.close, color: muted, size: 15),
                    onPressed: () { searchController.clear(); setState(() => query = ''); },
                  ),
                ),
              )),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children: [_filter('Все', 0), _filter('Личные', 1), _filter('Группы', 2), _filter(unreadTotal>0?'Непрочитанные · $unreadTotal':'Непрочитанные', 3)])),
            ),
            if (visibleChats.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 42),
                child: Center(child: Text('Чаты не найдены', style: TextStyle(color: muted, fontSize: 11))),
              )
            else
              ...visibleChats.map((name) {
                return Dismissible(
                  key:ValueKey('efir-chat-'+name),direction:DismissDirection.endToStart,
                  background:Container(alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),margin:const EdgeInsets.symmetric(horizontal:14,vertical:4),decoration:BoxDecoration(color:teal,borderRadius:BorderRadius.circular(12)),child:Row(mainAxisAlignment:MainAxisAlignment.end,children:[Text(_swipeAction,style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700)),const SizedBox(width:7),Icon(_swipeAction=='Удалить'?Icons.delete_outline:_swipeAction=='Закрепить'?Icons.push_pin_outlined:_swipeAction=='Отключить уведомления'?Icons.notifications_off_outlined:Icons.archive_outlined,color:Colors.white,size:17)])),
                  confirmDismiss:(_)=>_handleChatSwipe(name),
                  onDismissed:(_)async{
                    if(_swipeAction=='Архивировать'){
                      setState(()=>_archivedChats.add(name));
                      await _saveChats();
                    }else if(_swipeAction=='Удалить'){
                      await _deleteChat(name);
                    }
                  },
                  child:InkWell(
                  onTap: () => openChat(name),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Row(children: [
                      UserAvatar(label:name,radius:24,group:(groupMembers.containsKey(name)||name == 'Музыкальный чат'||name == 'Relax Music')),
                      const SizedBox(width: 11),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children:[Expanded(child:Text(name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w600))),if(_pinnedChats.contains(name))Padding(padding:const EdgeInsets.only(left:4),child:Icon(Icons.push_pin,color:teal,size:11)),if(_mutedChats.contains(name))Padding(padding:const EdgeInsets.only(left:4),child:Icon(Icons.notifications_off_outlined,color:muted,size:11))]),
                          const SizedBox(height: 4),
                          Text(_showMessagePreview?(chats[name]!.isEmpty?'':(!_showAdultContent&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(chats[name]!.last)?'🔞 Контент 18+ скрыт':chats[name]!.last.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''))):'Предпросмотр отключён',maxLines:_chatRows=='Трёхстрочный'?3:_chatRows=='Однострочный'?1:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:12)),
                        ],
                      )),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(chats[name]!.isEmpty?'':'Сейчас', style: TextStyle(color: muted, fontSize: 10)),
                        if ((unreadCounts[name]??0)>0) Container(
                          margin: const EdgeInsets.only(top: 5),padding:const EdgeInsets.symmetric(horizontal:5,vertical:2),
                          decoration: BoxDecoration(color: teal, borderRadius:BorderRadius.circular(10)),
                          child: Text((unreadCounts[name]??0).toString(), style: const TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ]),
                    ]),
                  ),
                  ),
                );
              }),
          ],
        ),
        Positioned(
          right: 18,
          bottom: 14,
          child: PopupMenuButton<String>(
            onSelected: _onMenuSelected,
            color: surface,
            elevation: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            offset: const Offset(0, -8),
            itemBuilder: (context) => [
              PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.chat_bubble_outline, color: teal, size: 18), const SizedBox(width: 10), Text('Новый чат', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'contact', child: Row(children: [Icon(Icons.contacts_outlined, color: teal, size: 18), const SizedBox(width: 10), Text('Добавить контакт', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'group', child: Row(children: [Icon(Icons.group_add_outlined, color: teal, size: 18), const SizedBox(width: 10), Text('Новая группа', style: TextStyle(color: ink, fontSize: 11))])),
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
  final VoidCallback? onArchive;
  const ChatPage({super.key, required this.name, required this.messages, required this.onSend, this.onChanged, this.onArchive});
  @override
  State<ChatPage> createState() => _ChatPageState2();
}

class _ChatPageState2 extends State<ChatPage> {
  final input = TextEditingController();
  final searchInput = TextEditingController();
  final Map<int, String> reactions = {};
  String? replyTo;
  int? pinnedIndex;
  bool mutedChat = false, compactMode = false;
  double messageTextSize = 1.0, bubbleRadius = 13;
  int chatNameColor = 0, chatThemeColor = 0;
  bool sendByEnter = false;
  bool animationsEnabled = true, stickersEmojiEnabled = true;
  bool nightChatTheme = false, dayChatTheme = false;
  bool adultContentEnabled=false;
  Timer? _automaticThemeTimer;
  String wallpaperMode = 'По умолчанию';
  final Set<int> selectedMessages=<int>{};
  Future<void> _settingsSaveQueue=Future<void>.value();

  Color get _chatBackgroundColor => nightChatTheme ? const Color(0xFF17212B) : dayChatTheme ? const Color(0xFFFFFFFF) : bg;
  Color get _chatSurfaceColor => nightChatTheme ? const Color(0xFF212A34) : dayChatTheme ? const Color(0xFFF4F6F8) : tile;
  Color get _chatTextColor => nightChatTheme ? const Color(0xFFF5F7FA) : dayChatTheme ? const Color(0xFF17212B) : ink;
  Color get _chatMutedColor => nightChatTheme ? const Color(0xFFA8B3C2) : dayChatTheme ? const Color(0xFF707579) : muted;
  Color get _chatDialogSurface => nightChatTheme ? const Color(0xFF26313D) : dayChatTheme ? const Color(0xFFFFFFFF) : surface;

  Color get _chatNameTint => accentColors[chatNameColor.clamp(0, accentColors.length - 1).toInt()];

  String get _settingsKey => 'efir_chat_settings_v2_' + base64Url.encode(utf8.encode(widget.name)).replaceAll('=', '');
  String get _legacySettingsKey => 'efir_chat_settings_' + widget.name.hashCode.toString();

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _automaticThemeTimer = Timer.periodic(const Duration(minutes: 1), (_) => _applyAutomaticTheme());
  }

  Future<void> _applyAutomaticTheme() async {
    try{
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !(prefs.getBool('efir_chat_global_night_theme') ?? false)) return;
    final hour = DateTime.now().hour;
    final isNight = hour >= 22 || hour < 7;
    if (nightChatTheme != isNight || dayChatTheme) {
      setState(() { nightChatTheme = isNight; dayChatTheme = false; });
    }
    }catch(error){debugPrint('Эфир automatic chat theme: $error');}
  }

  Future<void> _loadSettings() async {
    try{
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    final legacy=_legacySettingsKey;
    int? readPin()=>prefs.getInt(_settingsKey+'_pin')??prefs.getInt(legacy+'_pin');
    String? readReactions()=>prefs.getString(_settingsKey+'_reactions')??prefs.getString(legacy+'_reactions');
    bool readMuted()=>prefs.getBool(_settingsKey+'_muted')??prefs.getBool(legacy+'_muted')??false;
    bool readCompact()=>prefs.getBool(_settingsKey+'_compact')??prefs.getBool(legacy+'_compact')??false;
    setState(() {
      final savedPin=readPin();
      pinnedIndex=savedPin!=null&&savedPin>=0&&savedPin<widget.messages.length?savedPin:null;
      final savedReactions=readReactions();
      if(savedReactions!=null){
        try {
          final decoded=jsonDecode(savedReactions) as Map<String,dynamic>;
          reactions
            ..clear()
            ..addEntries(decoded.entries.where((entry) {
              final index=int.tryParse(entry.key);
              return index!=null&&index>=0&&index<widget.messages.length&&entry.value is String;
            }).map((entry)=>MapEntry(int.parse(entry.key),entry.value as String)));
        } catch(_) { reactions.clear(); }
      }
      mutedChat=readMuted();
      compactMode=readCompact();
      messageTextSize=(prefs.getDouble('efir_chat_global_text_size')??1.0).clamp(0.8,1.5).toDouble();
      bubbleRadius=(prefs.getDouble('efir_chat_global_bubble_radius')??13).clamp(4,24).toDouble();
      chatNameColor=(prefs.getInt('efir_chat_global_name_color')??0).clamp(0,accentColors.length-1).toInt();
      chatThemeColor=(prefs.getInt('efir_chat_global_theme_color')??0).clamp(0,accentColors.length-1).toInt();
      sendByEnter=prefs.getBool('efir_chat_global_send_enter')??false;
      animationsEnabled=prefs.getBool('efir_chat_global_animations')??true;
      stickersEmojiEnabled=prefs.getBool('efir_chat_global_stickers_emoji')??true;
      adultContentEnabled=prefs.getBool('efir_chat_global_adult_content')??false;
      final automaticNight=prefs.getBool('efir_chat_global_night_theme')??false;
      final hour=DateTime.now().hour;
      nightChatTheme=automaticNight?(hour>=22||hour<7):false;
      dayChatTheme=!automaticNight&&(prefs.getBool('efir_chat_global_day_theme')??false);
      wallpaperMode=prefs.getString('efir_chat_global_wallpaper')??'По умолчанию';
    });
    // Persist migrated values under a stable key, then remove legacy hash-based keys.
    await _saveSettings();
    }catch(error){debugPrint('Эфир chat settings restore: $error');}
  }

  Future<void> _saveSettings() {
    // Capture values now so a later tap cannot change an earlier queued write.
    final pinSnapshot=pinnedIndex;
    final reactionsSnapshot=Map<int,String>.from(reactions);
    final mutedSnapshot=mutedChat;
    final compactSnapshot=compactMode;
    _settingsSaveQueue=_settingsSaveQueue.then((_) async {
      final prefs=await SharedPreferences.getInstance();
      Future<void> write(Future<bool> operation,String key) async {
        final saved=await operation;
        if(!saved)throw StateError('Preference $key was not saved');
      }
      if(pinSnapshot==null){await write(prefs.remove(_settingsKey+'_pin'),'pin');}
      else{await write(prefs.setInt(_settingsKey+'_pin',pinSnapshot),'pin');}
      await write(prefs.setString(
        _settingsKey+'_reactions',
        jsonEncode(reactionsSnapshot.map((key,value)=>MapEntry(key.toString(),value))),
      ),'reactions');
      await write(prefs.setBool(_settingsKey+'_muted',mutedSnapshot),'muted');
      await write(prefs.setBool(_settingsKey+'_compact',compactSnapshot),'compact');
      await write(prefs.remove(_legacySettingsKey+'_pin'),'legacy pin');
      await write(prefs.remove(_legacySettingsKey+'_reactions'),'legacy reactions');
      await write(prefs.remove(_legacySettingsKey+'_muted'),'legacy muted');
      await write(prefs.remove(_legacySettingsKey+'_compact'),'legacy compact');
    }).catchError((Object error,StackTrace stackTrace){
      debugPrint('Эфир chat settings save failed: $error');
    });
    return _settingsSaveQueue;
  }

  @override
  void dispose() { _automaticThemeTimer?.cancel(); input.dispose(); searchInput.dispose(); super.dispose(); }

  void _changed() => widget.onChanged?.call();

  Future<void> _comingSoon(String title, String description) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(title, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(description, style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
          const SizedBox(height: 12),
          Row(children: [Icon(Icons.info_outline, color: teal, size: 16), const SizedBox(width: 7), Text('Функция появится после подключения сервера.', style: TextStyle(color: teal, fontSize: 9))]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Понятно', style: TextStyle(color: teal)))],
      ),
    );
  }

  Future<void> _searchMessages() async {
    searchInput.clear();
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (dialog, refresh) {
        final query = searchInput.text.trim().toLowerCase();
        final matches = widget.messages.asMap().entries.where((entry) =>
          query.isNotEmpty && entry.value.toLowerCase().contains(query)).toList().reversed.toList();
        return AlertDialog(
          backgroundColor: _chatDialogSurface,
          title: Text('Поиск по переписке', style: TextStyle(color: _chatTextColor, fontSize: 15, fontWeight: FontWeight.w700)),
          content: SizedBox(width: double.maxFinite, height: 360, child: Column(children: [
            TextField(
              controller: searchInput, autofocus: true, onChanged: (_) => refresh(() {}),
              style: TextStyle(color: _chatTextColor, fontSize: 12),
              decoration: InputDecoration(hintText: 'Введите текст сообщения', hintStyle: TextStyle(color: _chatMutedColor, fontSize: 11), prefixIcon: Icon(Icons.search, color: _chatMutedColor, size: 18), filled: true, fillColor: _chatSurfaceColor, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)),
            ),
            const SizedBox(height: 10),
            Expanded(child: query.isEmpty
              ? Center(child: Text('Поиск по тексту сообщений', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
              : matches.isEmpty
                ? Center(child: Text('Ничего не найдено', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
                : ListView.separated(
                    itemCount: matches.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: _chatMutedColor.withOpacity(.2)),
                    itemBuilder: (_, i) {
                      final item = matches[i];
                      return ListTile(
                        dense: true, contentPadding: EdgeInsets.zero,
                        title: Text(item.value, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: _chatTextColor, fontSize: 11)),
                        subtitle: Text('Сообщение ${item.key + 1}', style: TextStyle(color: _chatMutedColor, fontSize: 9)),
                        onTap: () async {
                          if (!mounted) return;
                          if (item.key < 0 ||
                              item.key >= widget.messages.length ||
                              widget.messages[item.key] != item.value) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Сообщение изменилось или уже удалено. Обновите поиск.')),
                            );
                            refresh(() {});
                            return;
                          }
                          try {
                            await Clipboard.setData(ClipboardData(text: item.value));
                          } catch (error) {
                            debugPrint('Эфир chat search copy failed: $error');
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Не удалось скопировать сообщение.')),
                            );
                            return;
                          }
                          if (!mounted) return;
                          Navigator.pop(dialog);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(content: Text('Сообщение скопировано')),
                          );
                        },
                      );
                    },
                  )),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Закрыть', style: TextStyle(color: teal)))],
        );
      }),
    );
  }

  Future<void> _showSharedMedia() async {
    final files = List<MapEntry<int, String>>.unmodifiable(
      widget.messages.asMap().entries.where((e) =>
        e.value.contains('📎') || RegExp(r'\.(jpg|jpeg|png|gif|webp|mp4|mov|pdf|docx?|xlsx?)', caseSensitive: false).hasMatch(e.value)
      ).toList().reversed,
    );
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
      backgroundColor: _chatDialogSurface,
      title: Text('Общие файлы и медиа', style: TextStyle(color: _chatTextColor, fontSize: 14, fontWeight: FontWeight.w700)),
      content: SizedBox(width: double.maxFinite, height: 300, child: files.isEmpty
        ? Center(child: Text('В этой переписке пока нет вложений.', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
        : ListView.builder(itemCount: files.length,itemBuilder:(_,i)=>ListTile(
          dense:true,leading:Icon(Icons.insert_drive_file_outlined,color:teal,size:18),
          title:Text(files[i].value,maxLines:3,overflow:TextOverflow.ellipsis,style:TextStyle(color:_chatTextColor,fontSize:10)),
          subtitle:Text('Сообщение ${files[i].key+1}',style:TextStyle(color:_chatMutedColor,fontSize:9)),
          onTap:() async {
            final item = files[i];
            if (!mounted) return;
            if (item.key < 0 || item.key >= widget.messages.length ||
                widget.messages[item.key] != item.value) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Сообщение с вложением изменилось или удалено. Обновите список.')),
              );
              return;
            }
            try {
              await Clipboard.setData(ClipboardData(text:item.value));
            } catch (error) {
              debugPrint('Эфир shared media copy failed: $error');
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Не удалось скопировать сведения о вложении.')),
              );
            }
          },
        )),
      ),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:Text('Закрыть',style:TextStyle(color:teal)))],
    ));
  }

  Future<void> _openChatTools() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(15), child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'search', Icons.search, 'Поиск по переписке'),
        _actionTile(sheet, 'archive', Icons.archive_outlined, 'Архивировать чат'),
        _actionTile(sheet, 'group', Icons.group_add_outlined, 'Добавить участников'),
        _actionTile(sheet, 'media', Icons.photo_library_outlined, 'Общие фото и файлы'),
        _actionTile(sheet, 'privacy', Icons.lock_outline, 'Приватность и безопасность'),
        _actionTile(sheet, 'export', Icons.ios_share, 'Экспорт переписки'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'search') { await _searchMessages(); return; }
    if (choice == 'export') {
      final conversationSnapshot = List<String>.unmodifiable(widget.messages);
      if (conversationSnapshot.isEmpty) {
        if (mounted) _comingSoon('Экспорт переписки', 'В этой переписке пока нет сообщений для экспорта.');
        return;
      }
      try {
        await Share.share(conversationSnapshot.join('\\n'), subject: 'Переписка: ${widget.name}');
      } catch (error) {
        debugPrint('Эфир chat export failed: $error');
        if (mounted) _comingSoon('Не удалось экспортировать', 'Не получилось открыть системное меню отправки. Попробуйте ещё раз.');
      }
      return;
    }
    if (choice == 'media') { await _showSharedMedia(); return; }
    if (choice == 'archive') { widget.onArchive?.call(); return; }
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
        Padding(padding: const EdgeInsets.all(14), child: Text('Прикрепить', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'file', Icons.insert_drive_file_outlined, 'Документ'),
        _actionTile(sheet, 'photo', Icons.photo_outlined, 'Фото'),
        _actionTile(sheet, 'video', Icons.videocam_outlined, 'Видео'),
        _actionTile(sheet, 'location', Icons.location_on_outlined, 'Геопозиция'),
        _actionTile(sheet, 'music', Icons.music_note_outlined, 'Музыка'),
        if (stickersEmojiEnabled) _actionTile(sheet, 'emoji', Icons.emoji_emotions_outlined, 'Эмодзи'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'file') { await _attachFile(); return; }
    if (choice == 'emoji') { await _pickChatEmoji(); return; }
    if (choice == 'photo') { await _attachFile(type: FileType.image, label: 'Фото'); return; }
    if (choice == 'video') { await _attachFile(type: FileType.video, label: 'Видео'); return; }
    if (choice == 'music') { await _attachFile(type: FileType.audio, label: 'Музыка'); return; }
    if (choice == 'location') {
      await _comingSoon('Геопозиция', 'Передача текущей геопозиции требует отдельного разрешения Android и доставки сообщения через сервер.');
      return;
    }
  }

  Future<void> _pickChatEmoji() async {
    const emojis = ['😀','😂','🥰','😍','😉','😊','🤔','😎','😭','❤️','👍','👎','👏','🔥','🎵','🎧','✨','🙏','🎉','💬','🌿','☀️','🌙','🚀'];
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(14),
        child: GridView.count(
          crossAxisCount: 6,
          shrinkWrap: true,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: emojis.map((emoji) => InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.pop(sheet, emoji),
            child: Center(child: Text(emoji, style: const TextStyle(fontSize: 25))),
          )).toList(),
        ),
      )),
    );
    if (selected != null && mounted) {
      final text = input.text;
      final selection = input.selection;
      final textLength = text.length;
      final rawStart = selection.start < 0 ? textLength : selection.start;
      final rawEnd = selection.end < 0 ? textLength : selection.end;
      final start = rawStart.clamp(0, textLength).toInt();
      final end = rawEnd.clamp(start, textLength).toInt();
      input.value = TextEditingValue(
        text: text.replaceRange(start, end, selected),
        selection: TextSelection.collapsed(offset: start + selected.length),
      );
    }
  }

  Future<void> _openMessageLink(String message) async {
    if(!mounted)return;
    final match=RegExp(r'https?://[^\s<>()]+',caseSensitive:false).firstMatch(message);
    if(match==null)return;
    var raw=match.group(0)!;
    while(raw.isNotEmpty&&'.,!?;:'.contains(raw[raw.length-1])){raw=raw.substring(0,raw.length-1);}
    final uri=Uri.tryParse(raw);
    if(uri==null||!(uri.scheme=='http'||uri.scheme=='https')||!uri.hasAuthority||uri.host.isEmpty)return;
    try {
      final prefs=await SharedPreferences.getInstance();
      bool inApp=true;
      try{inApp=prefs.getBool('efir_chat_global_in_app_browser')??true;}
      catch(error){debugPrint('Эфир in-app browser preference: $error');}
      if(!mounted)return;
      if(inApp){
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>EfirInAppBrowserPage(url:uri.toString())));
      }else{
        final ok=await launchUrl(uri,mode:LaunchMode.externalApplication);
        if(!ok&&mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть ссылку.')));
      }
    } catch (error) {
      debugPrint('Эфир chat link opening failed: $error');
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Не удалось открыть ссылку. Проверьте соединение и настройки браузера.')),
      );
    }
  }

  void _send() {
    if (!mounted) return;
    final value = input.text.trim();
    if (value.isEmpty) return;
    final replySnapshot = replyTo;
    widget.onSend('Вы: ' + (replySnapshot == null ? value : '↪ Ответ на: ' + replySnapshot + '\n' + value));
    if (!mounted) return;
    input.clear();
    setState(() => replyTo = null);
    _changed();
  }

  Future<void> _attachFile({FileType type = FileType.any, String label = 'Документ'}) async {
    File? createdTarget;
    try {
      final result = await FilePicker.platform.pickFiles(type: type, withData: true);
      if (!mounted || result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final appDir = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      final mediaDir = Directory('${appDir.path}${Platform.pathSeparator}efir_chat_media');
      await mediaDir.create(recursive: true);
      if (!mounted) return;
      var safeName = picked.name.replaceAll(RegExp(r'[^A-Za-z0-9А-Яа-яЁё._ -]'), '_').trim();
      safeName = safeName.replaceAll(RegExp(r'^\.+'), '').replaceAll(RegExp(r'[. ]+$'), '');
      if (safeName.isEmpty) safeName = 'attachment';
      final storedName = '${DateTime.now().microsecondsSinceEpoch}_$safeName';
      final target = File('${mediaDir.path}${Platform.pathSeparator}$storedName');
      createdTarget = target;
      if (picked.bytes != null && picked.bytes!.isNotEmpty) {
        await target.writeAsBytes(picked.bytes!, flush: true);
      } else if (picked.path != null) {
        await File(picked.path!).copy(target.path);
      } else {
        throw StateError('Файл недоступен для копирования');
      }
      if (!await target.exists() || await target.length() == 0) {
        throw StateError('Файл пуст или не был сохранён');
      }
      final bytes = await target.length();
      if (!mounted) {
        await target.delete();
        return;
      }
      final size = bytes >= 1024 * 1024
          ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ'
          : bytes >= 1024
              ? '${(bytes / 1024).toStringAsFixed(1)} КБ'
              : '$bytes Б';
      widget.onSend('Вы: 📎 $label: ${picked.name} · $size\nЛокальный файл: ${target.path}');
      _changed();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Файл сохранён в Эфире: ${picked.name}')),
      );
    } catch (e) {
      if (createdTarget != null) {
        try {
          if (await createdTarget.exists()) await createdTarget.delete();
        } catch (cleanupError) {
          debugPrint('Эфир chat attachment cleanup failed: $cleanupError');
        }
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить вложение. Попробуйте выбрать файл ещё раз.')),
      );
      debugPrint('Эфир chat attachment: $e');
    }
  }

  Widget _actionTile(BuildContext sheet, String value, IconData icon, String title) => ListTile(
    dense: true, leading: Icon(icon, color: teal, size: 19),
    title: Text(title, style: TextStyle(color: ink, fontSize: 11)),
    onTap: () => Navigator.pop(sheet, value),
  );

  Future<void> _cleanupMessageAttachment(String message) async {
    final match=RegExp(r'^Локальный файл: (.+)
    final updatedReactions = <int, String>{};
    for (final entry in reactions.entries) {
      if (entry.key < index) updatedReactions[entry.key] = entry.value;
      if (entry.key > index) updatedReactions[entry.key - 1] = entry.value;
    }
    reactions
      ..clear()
      ..addAll(updatedReactions);
    if (pinnedIndex == index) {
      pinnedIndex = null;
    } else if (pinnedIndex != null && pinnedIndex! > index) {
      pinnedIndex = pinnedIndex! - 1;
    }
    final updatedSelection = selectedMessages
        .where((selected) => selected != index)
        .map((selected) => selected > index ? selected - 1 : selected)
        .toSet();
    selectedMessages
      ..clear()
      ..addAll(updatedSelection);
  }

  void _toggleMessageSelection(int index){
    if(!mounted||index<0||index>=widget.messages.length)return;
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final snapshot=<int,String>{
      for(final index in selectedMessages)
        if(index>=0&&index<widget.messages.length) index:widget.messages[index],
    };
    if(snapshot.isEmpty)return;
    final count=snapshot.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true&&mounted){
      final indices=snapshot.keys.where((index)=>
        index>=0&&index<widget.messages.length&&widget.messages[index]==snapshot[index]
      ).toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final index in indices){_removeMessageAt(index);}
        selectedMessages.clear();
      });
      if(indices.length!=snapshot.length){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Некоторые сообщения уже изменились и не были удалены.')));
      }
      if(indices.isNotEmpty){await _saveSettings();_changed();}
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(14), child: Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        if (message.startsWith('Вы: ')) _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
        _actionTile(sheet, 'forward', Icons.forward_rounded, 'Переслать'),
        _actionTile(sheet, 'react', Icons.add_reaction_outlined, 'Поставить реакцию'),
        _actionTile(sheet, 'pin', Icons.push_pin_outlined, pinnedIndex == index ? 'Открепить' : 'Закрепить'),
        _actionTile(sheet, 'delete', Icons.delete_outline, 'Удалить'),
      ])),
    );
    if (!mounted || action == null) return;
    bool isOriginalMessage() =>
        index>=0&&index<widget.messages.length&&widget.messages[index]==message;
    void showStaleMessageNotice() {
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content:Text('Сообщение изменилось или уже удалено. Повторите действие.')),
      );
    }
    switch (action) {
      case 'reply':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        setState(() => replyTo = message.split('\n').last);
        break;
      case 'copy':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Clipboard.setData(ClipboardData(text: message));
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        } catch (error) {
          debugPrint('Эфир chat message copy failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось скопировать текст.')),
          );
        }
        break;
      case 'edit':
        final controller = TextEditingController(
          text: message.startsWith('Вы: ') ? message.substring(4) : message,
        );
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => widget.messages[index] = message.startsWith('Вы: ') ? 'Вы: $edited' : edited);
          _changed();
        }
        break;
      case 'forward':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Share.share(message, subject: 'Сообщение из Эфира');
        } catch (error) {
          debugPrint('Эфир chat forward failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть меню пересылки.')),
          );
        }
        break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => reactions[index] = emoji);
          await _saveSettings();
        }
        break;
      case 'pin':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        setState(() => pinnedIndex = pinnedIndex == index ? null : index);
        await _saveSettings();
        break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => _removeMessageAt(index));
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => mutedChat = v); refresh(() {}); await _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => compactMode = v); refresh(() {}); await _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true && mounted) {
              final previousMessages=List<String>.from(widget.messages);
              setState(() {
                widget.messages.clear();
                pinnedIndex=null;
                reactions.clear();
                selectedMessages.clear();
                replyTo=null;
              });
              // Clear the visible conversation immediately; remove files independently.
              unawaited(Future.wait(previousMessages.map(_cleanupMessageAttachment)));
              await _saveSettings();
              if(!mounted)return;
              _changed();
              Navigator.pop(sheet);
            }
          }),
          const Divider(height: 18),
          Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    // Apply the selected chat-wide theme locally without changing the app palette.
    final bg = _chatBackgroundColor;
    final tile = _chatSurfaceColor;
    final ink = _chatTextColor;
    final muted = _chatMutedColor;
    final surface = _chatDialogSurface;
    final chatBackground = bg;
    return Scaffold(
      backgroundColor: chatBackground,
      appBar: AppBar(backgroundColor: chatBackground, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Row(children:[UserAvatar(label:widget.name,radius:17),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(widget.name, style: TextStyle(color: _chatNameTint, fontSize: 14, fontWeight: FontWeight.w700)),
          Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]))]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages..clear()..addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Clipboard.setData(ClipboardData(text:snapshot.join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Выбранные сообщения скопированы')));}catch(error){debugPrint('Эфир selected chat copy failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось скопировать выбранные сообщения.')));}},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Share.share(snapshot.join('\\n'));}catch(error){debugPrint('Эфир selected chat forward failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть меню пересылки.')));}},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск по переписке', onPressed: _searchMessages, icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Stack(fit:StackFit.expand,children:[
        Positioned.fill(child:Builder(builder:(context){
          final preset=chatWallpaperGradients[chatWallpaperPreset.clamp(0,chatWallpaperGradients.length-1).toInt()];
          final customWallpaper=wallpaperPath!=null&&File(wallpaperPath!).existsSync();
          final noWallpaper=wallpaperMode=='Без обоев';
          final lightHaze=wallpaperMode=='Светлая дымка';
          final darkHaze=wallpaperMode=='Тёмная дымка';
          final warmGraphite=wallpaperMode=='Тёплый графит';
          final darkPattern=nightChatTheme||darkHaze||warmGraphite||selectedTheme==1;
          return Stack(fit:StackFit.expand,children:[
            if(noWallpaper)
              ColoredBox(color:_chatBackgroundColor)
            else if(lightHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFFF7FAFC),Color(0xFFE7EEF3)])))
            else if(darkHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFF253544),Color(0xFF17212B)])))
            else if(warmGraphite)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF49433F),Color(0xFF292A2D)])))
            else if(customWallpaper)
              Image.file(File(wallpaperPath!),fit:BoxFit.cover)
            else
              DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:preset))),
            if(!noWallpaper)Positioned.fill(child:CustomPaint(painter:ChatWallpaperPatternPainter(dark:darkPattern,preset:chatWallpaperPreset))),
            if(!noWallpaper&&!lightHaze&&!darkHaze&&!warmGraphite&&customWallpaper&&wallpaperDim>0)
              DecoratedBox(decoration:BoxDecoration(color:Colors.black.withOpacity(wallpaperDim.clamp(0,.8)))),
          ]);
        })),
        Column(children: [
        if (pinned != null) Material(color: tile, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const SizedBox(width: 8),
          Expanded(child: Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),SizedBox(width:7),Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_) async {
              if (!mounted || index >= widget.messages.length ||
                  widget.messages[index] != message) {
                if (mounted) setState(() {});
                return;
              }
              setState(() => _removeMessageAt(index));
              await _saveSettings();
              _changed();
            },
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index): (RegExp(r'https?://[^\s<>()]+',caseSensitive:false).hasMatch(message)?()=>_openMessageLink(message):null),
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.end,children:[
                  if(!message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(right:6,bottom:8),child:UserAvatar(label:widget.name,radius:13)),
                  AnimatedContainer(
                    duration: animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero,
                    curve: Curves.easeOut,
                    constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.70),
                    margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                    decoration:BoxDecoration(color:selected?teal.withOpacity(.22):(nightChatTheme?(message.startsWith('Вы: ')?const Color(0xFF2B5278):const Color(0xFF263442)):(message.startsWith('Вы: ')?const Color(0xFFE2FFC7):Colors.white)),borderRadius:BorderRadius.only(topLeft:Radius.circular(bubbleRadius),topRight:Radius.circular(bubbleRadius),bottomLeft:Radius.circular(message.startsWith('Вы: ')?bubbleRadius:4),bottomRight:Radius.circular(message.startsWith('Вы: ')?4:bubbleRadius)),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null),boxShadow:nightChatTheme?const []:[BoxShadow(color:Colors.black.withOpacity(.035),blurRadius:2,offset:const Offset(0,1))]),
                    child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                      Align(alignment:Alignment.centerLeft,child:Text((!adultContentEnabled&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(message))?'🔞 Контент 18+ скрыт настройкой':message.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''),style:TextStyle(color:nightChatTheme?const Color(0xFFF1F3F5):const Color(0xFF17212B),fontSize:(compactMode?10:11)*messageTextSize))),
                      if(reactions.containsKey(index))Padding(padding:const EdgeInsets.only(top:4),child:Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                    ]),
                  ),
                  if(message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(left:6,bottom:8),child:UserAvatar(label:'Вы',radius:13,own:true)),
                ]),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const SizedBox(width:8),Expanded(child:Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const SizedBox(width: 8),
          Expanded(child: Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, textInputAction: sendByEnter ? TextInputAction.send : TextInputAction.newline, style: TextStyle(color: ink, fontSize: 11),
             decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
               contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
               border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
             onSubmitted: (_) { if (sendByEnter) _send(); })),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
        ]),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onServiceSettings;
 const ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onServiceSettings});

 Widget _group(String title,String subtitle,List<Widget> children)=>Padding(
  padding:const EdgeInsets.only(top:18),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Padding(padding:const EdgeInsets.only(left:3,bottom:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w800,letterSpacing:.35)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Column(children:children)),
  ]),
 );
 Widget _row(String icon,String title,String subtitle,VoidCallback action,{String? badge})=>InkWell(
  onTap:action,
  child:Padding(padding:const EdgeInsets.symmetric(vertical:11),child:Row(children:[
   Container(width:36,height:36,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:18))),
   const SizedBox(width:11),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   if(badge!=null)Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(7)),child:Text(badge,style:TextStyle(color:muted,fontSize:8))),
   const SizedBox(width:5),Glyph('chevron',color:muted,size:14),
  ])),
 );

 @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.fromLTRB(16,14,16,30),children:[
  CardSurface(padding:const EdgeInsets.all(15),child:Column(children:[
   Center(child:GestureDetector(
    onTap:()async{
     final path=await Navigator.push<String>(c,MaterialPageRoute(builder:(_)=>const CameraStoryPage(avatarMode:true)));
     if(path!=null){efirProfileAvatar.value=path;final prefs=await SharedPreferences.getInstance();await prefs.setString('efir_profile_avatar_path',path);}
    },
    child:ValueListenableBuilder<String?>(valueListenable:efirProfileAvatar,builder:(context,path,_)=>Container(
     width:82,height:82,padding:const EdgeInsets.all(2),
     decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:teal,width:2)),
     child:ClipOval(child:path!=null&&File(path).existsSync()?Image.file(File(path),fit:BoxFit.cover):Image.asset('assets/mountain_cover.jpg',fit:BoxFit.cover)),
    )),
   )),
   const SizedBox(height:9),
   Text('Eugeni Che',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w800)),
   const SizedBox(height:3),Text('● В сети',style:TextStyle(color:teal,fontSize:9)),
   const SizedBox(height:13),
   Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
    _stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей'),
   ]),
   const SizedBox(height:12),
   SizedBox(width:double.infinity,child:OutlinedButton(
    onPressed:onSettings,style:OutlinedButton.styleFrom(foregroundColor:teal,side:BorderSide(color:line),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10))),
    child:const Text('Редактировать профиль',style:TextStyle(fontSize:10,fontWeight:FontWeight.w600)),
   )),
  ])),
  _group('МОЯ МЕДИАТЕКА','Личные коллекции и сохранённый контент',[
   _row('list','Плейлисты','Созданные и сохранённые подборки',onPlaylists),
   Divider(height:1,color:line),
   _row('heart','Избранное','Любимые треки и материалы',onPlaylists),
   Divider(height:1,color:line),
   _row('download','Мои загрузки','Сохранённые материалы на устройстве',onPlaylists),
  ]),
  _group('МОИ ПРОЕКТЫ','Управление публикациями и каналами',[
   _row('music','Музыка','Мои треки, релизы и альбомы',onStudio),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Шоу, выпуски и подписки',onStudio),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Мои короткие видео и публикации',onStudio),
   Divider(height:1,color:line),
   _row('group','Сообщества','Группы, каналы и чаты',onStudio),
  ]),
  _group('НАСТРОЙКИ СЕРВИСОВ','Каждый раздел будет иметь собственные категории и параметры',[
   _row('music','Музыка','Плеер, воспроизведение и библиотека',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Выпуски, воспроизведение и подписки',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Лента, автозапуск, трафик и публикации',onShortsSettings),
   Divider(height:1,color:line),
   _row('chat','Чаты','Сообщения, медиа, фон и поведение',onServiceSettings),
  ]),
  _group('ДЛЯ АВТОРОВ И КОМПАНИЙ','Отдельные рабочие пространства и инструменты',[
   _row('compose','Кабинет автора','Публикации, аудитория и инструменты автора',onStudio),
   Divider(height:1,color:line),
   _row('briefcase','Рекламный кабинет','Кампании, размещения и рекламные материалы',onStudio),
   Divider(height:1,color:line),
   _row('chart','Монетизация и доходы','Статистика, начисления и выплаты',onStudio),
  ]),
  _group('ФИНАНСЫ','Платежи, баланс и история операций',[
   _row('wallet','Кошелёк Эфира','Баланс и способы оплаты',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
   Divider(height:1,color:line),
   _row('card','Платежи и подписки','История операций и активные подписки',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
  ]),
  _group('АККАУНТ И ПРИЛОЖЕНИЕ','Личные данные, безопасность и общие параметры',[
   _row('user','Профиль и личные данные','Имя, фотография и информация о себе',onSettings),
   Divider(height:1,color:line),
   _row('lock','Конфиденциальность','Безопасность и доступ к аккаунту',onSettings),
   Divider(height:1,color:line),
   _row('settings','Общие настройки','Оформление, уведомления и память',onSettings),
  ]),
 ]);
 Widget _stat(String n,String t)=>Column(children:[
  Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w800)),
  const SizedBox(height:2),Text(t,style:TextStyle(color:muted,fontSize:9)),
 ]);
}

class EfirServiceSettingsHubPage extends StatelessWidget{
 const EfirServiceSettingsHubPage({super.key});
 Widget _item(BuildContext c,String icon,String title,String subtitle,Widget page)=>Padding(
  padding:const EdgeInsets.only(bottom:9),
  child:CardSurface(child:InkWell(onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>page)),
   child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),child:Row(children:[
    Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(11)),child:Center(child:Glyph(icon,color:teal,size:19))),
    const SizedBox(width:11),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
     const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
    ])),Glyph('chevron',color:muted,size:14),
   ]))),
  ),
 );
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки сервисов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text('У каждого направления «Эфира» — собственные параметры и управление.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:16),Section('МЕДИА И КОНТЕНТ'),
   _item(c,'music','Музыка','Воспроизведение, управление библиотекой и загрузками',const EfirMediaPreferencesPage(service:'music')),
   _item(c,'mic','Подкасты','Выпуски, подписки и параметры прослушивания',const EfirMediaPreferencesPage(service:'podcasts')),
   _item(c,'shorts','Shorts','Лента, автозапуск, трафик и публикации',const ShortsSettingsPage()),
   const SizedBox(height:7),Section('ОБЩЕНИЕ'),
   _item(c,'chat','Чаты','Оформление, уведомления, медиа и поведение',const EfirChatSettingsPage()),
  ]),
 );
}

class EfirMediaPreferencesPage extends StatefulWidget{
 final String service;
 const EfirMediaPreferencesPage({super.key,required this.service});
 @override State<EfirMediaPreferencesPage> createState()=>_EfirMediaPreferencesPageState();
}
class _EfirMediaPreferencesPageState extends State<EfirMediaPreferencesPage>{
 late final Map<String,bool> values;
 late final Map<String,String> labels;
 bool loading=true;
 bool get isMusic=>widget.service=='music';
 String get prefix=>'efir_${widget.service}_';
 @override void initState(){
  super.initState();
  values=isMusic
   ?{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next':true,'download_wifi_only':false,'normalize_volume':false,'remember_queue':true}
   :{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next_episode':false,'download_wifi_only':true,'new_episode_alerts':true,'remember_position':true,'auto_remove_finished':false};
  labels=isMusic
   ?{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next':'Автоматически включать следующий трек','download_wifi_only':'Загружать только по Wi-Fi','normalize_volume':'Выравнивание громкости','remember_queue':'Запоминать очередь'}
   :{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next_episode':'Автоматически включать следующий выпуск','download_wifi_only':'Загружать только по Wi-Fi','new_episode_alerts':'Уведомлять о новых выпусках','remember_position':'Запоминать позицию прослушивания','auto_remove_finished':'Удалять прослушанные выпуски'};
  _load();
 }
 Future<void> _load()async{
  final prefs=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=prefs.getBool(prefix+k)??values[k]!;}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String key,bool value)async{
  setState(()=>values[key]=value);
  final prefs=await SharedPreferences.getInstance();
  await prefs.setBool(prefix+key,value);
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text(isMusic?'Настройки музыки':'Настройки подкастов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text(isMusic?'Параметры музыкального плеера и управления библиотекой.':'Параметры прослушивания подкастов и управления выпусками.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:12),
   ValueListenableBuilder<bool?>(
    valueListenable:efirBackgroundAudioReady,
    builder:(context,ready,_)=>CardSurface(
     child:ListTile(
      dense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
      leading:Icon(ready==true?Icons.headphones:ready==false?Icons.warning_amber_rounded:Icons.schedule,color:ready==true?teal:muted,size:18),
      title:Text('Системное аудиоуправление',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),
      subtitle:Text(
       ready==true?'Служба плеера подключена. Доступны системные элементы управления.':
       ready==false?'Служба не запустилась. Фоновое управление может быть недоступно.':
       'Определяем состояние службы…',
       style:TextStyle(color:muted,fontSize:9,height:1.35),
      ),
     ),
    ),
   ),
   const SizedBox(height:8),
   ValueListenableBuilder<String>(valueListenable:efirAudioOutputStatus,builder:(context,status,_)=>CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),leading:Glyph('headphones',color:teal,size:17),title:Text('Текущий аудиовыход',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text(status,style:TextStyle(color:muted,fontSize:9))))),
   const SizedBox(height:16),Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.take(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:16),Section(isMusic?'БИБЛИОТЕКА И ЗВУК':'ЗАГРУЗКИ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.skip(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:12),Text('Фоновое воспроизведение уже управляет поведением плеера при сворачивании приложения. Остальные параметры будут подключаться к соответствующим функциям по мере реализации.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
  ]),
 );
}

class EfirWalletPage extends StatelessWidget{
 const EfirWalletPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Кошелёк и платежи',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,10,16,24),children:[
   CardSurface(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('КОШЕЛЁК ЭФИРА',style:TextStyle(color:muted,fontSize:9,fontWeight:FontWeight.w700,letterSpacing:1)),
    const SizedBox(height:12),Text('Платёжный раздел готовится',style:TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w800)),
    const SizedBox(height:6),Text('Баланс, пополнение и выплаты появятся после подключения платёжного провайдера и серверной финансовой системы.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   ])),
   const SizedBox(height:16),Section('УПРАВЛЕНИЕ ФИНАНСАМИ'),
   CardSurface(child:Column(children:[
    ListTile(leading:Glyph('card',color:teal,size:19),title:Text('Способы оплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Банковские карты и другие методы',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('history',color:teal,size:19),title:Text('История операций',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Платежи, возвраты и начисления',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('chart',color:teal,size:19),title:Text('Доходы и выплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Для авторов и компаний',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
   ])),
  ]),
 );
 Future<void> _info(BuildContext c)=>showDialog<void>(context:c,builder:(_)=>AlertDialog(
  backgroundColor:surface,title:Text('Раздел готовится',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  content:Text('Финансовые операции пока не выполняются. Для них потребуется защищённый сервер и подключение платёжного провайдера.',style:TextStyle(color:muted,fontSize:10,height:1.4)),
  actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text('Понятно',style:TextStyle(color:teal)))],
 ));
}

class EfirWorkspaceHubPage extends StatelessWidget {
  const EfirWorkspaceHubPage({super.key});

  Widget _workspaceTile(
    BuildContext context, {
    required String icon,
    required String title,
    required String subtitle,
    required String status,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CardSurface(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: teal.withOpacity(.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(child: Glyph(icon, color: teal, size: 20)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(
                  color: ink, fontSize: 12, fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(
                  color: muted, fontSize: 9, height: 1.35,
                )),
                const SizedBox(height: 6),
                Text(status, style: TextStyle(
                  color: teal, fontSize: 8, fontWeight: FontWeight.w700,
                )),
              ],
            )),
            Glyph('chevron', color: muted, size: 14),
          ]),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Рабочие пространства', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Раздельные кабинеты для личных публикаций и работы организации.',
          style: TextStyle(color: muted, fontSize: 10, height: 1.45),
        ),
        const SizedBox(height: 16),
        Section('ЛИЧНОЕ ТВОРЧЕСТВО'),
        _workspaceTile(
          context,
          icon: 'compose',
          title: 'Кабинет автора',
          subtitle: 'Музыка, подкасты, Shorts, публикации и черновики.',
          status: 'Локальная подготовка материалов доступна',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirStudioPage(),
          )),
        ),
        const SizedBox(height: 8),
        Section('ДЛЯ ОРГАНИЗАЦИЙ'),
        _workspaceTile(
          context,
          icon: 'briefcase',
          title: 'Кабинет компании',
          subtitle: 'Профиль организации, сотрудники, кампании и документы.',
          status: 'Подготовка локальных черновиков',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirBusinessWorkspacePage(),
          )),
        ),
        const SizedBox(height: 8),
        CardSurface(padding: const EdgeInsets.all(13), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Glyph('lock', color: muted, size: 16),
            const SizedBox(width: 9),
            Expanded(child: Text(
              'Права доступа к рабочим пространствам должны подтверждаться сервером. '
              'Назначение ролей и доступ к финансовым операциям пока не включены.',
              style: TextStyle(color: muted, fontSize: 9, height: 1.45),
            )),
          ],
        )),
      ],
    ),
  );
}

class EfirBusinessWorkspacePage extends StatefulWidget {
  const EfirBusinessWorkspacePage({super.key});

  @override
  State<EfirBusinessWorkspacePage> createState() =>
      _EfirBusinessWorkspacePageState();
}

class _EfirBusinessWorkspacePageState
    extends State<EfirBusinessWorkspacePage> {
  static const _storageKey = 'efir_business_workspace_drafts_v1';
  final _companyName = TextEditingController();
  final _description = TextEditingController();
  final _campaignName = TextEditingController();
  final _campaignGoal = TextEditingController();
  final List<Map<String, dynamic>> _drafts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  @override
  void dispose() {
    _companyName.dispose();
    _description.dispose();
    _campaignName.dispose();
    _campaignGoal.dispose();
    super.dispose();
  }

  Future<void> _loadDrafts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as List;
        _drafts.addAll(decoded.map(
          (entry) => Map<String, dynamic>.from(entry as Map),
        ));
      }
      _companyName.text = prefs.getString('efir_business_name') ?? '';
      _description.text = prefs.getString('efir_business_description') ?? '';
    } catch (error) {
      debugPrint('Business workspace restore failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveCompany() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('efir_business_name', _companyName.text.trim());
    await prefs.setString(
      'efir_business_description', _description.text.trim(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Черновик профиля компании сохранён на устройстве'),
    ));
  }

  Future<void> _createCampaign() async {
    _campaignName.clear();
    _campaignGoal.clear();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новая кампания', style: TextStyle(
          color: ink, fontSize: 14, fontWeight: FontWeight.w700,
        )),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _campaignName,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Название кампании'),
            ),
            TextField(
              controller: _campaignGoal,
              maxLines: 3,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Цель и описание'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Отмена', style: TextStyle(color: muted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Сохранить', style: TextStyle(color: teal)),
          ),
        ],
      ),
    );
    if (confirmed != true || _campaignName.text.trim().isEmpty) return;
    _drafts.insert(0, {
      'title': _campaignName.text.trim(),
      'goal': _campaignGoal.text.trim(),
      'createdAt': DateTime.now().toIso8601String(),
      'status': 'Черновик',
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_drafts));
    if (mounted) setState(() {});
  }

  Widget _sectionCard(String title, String subtitle, Widget child) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CardSurface(padding: const EdgeInsets.all(13), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(
              color: ink, fontSize: 11, fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(
              color: muted, fontSize: 9, height: 1.35,
            )),
            const SizedBox(height: 10),
            child,
          ],
        )),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Кабинет компании', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: teal))
      : ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _sectionCard(
            'ПРОФИЛЬ ОРГАНИЗАЦИИ',
            'Черновик сведений о компании хранится только на этом устройстве.',
            Column(children: [
              TextField(
                controller: _companyName,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Название компании'),
              ),
              TextField(
                controller: _description,
                maxLines: 3,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Описание деятельности'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saveCompany,
                  child: Text('Сохранить черновик', style: TextStyle(color: teal)),
                ),
              ),
            ]),
          ),
          _sectionCard(
            'КОМАНДА И ДОСТУПЫ',
            'Приглашения сотрудников и назначение полномочий появятся после подключения авторизации и серверной модели ролей.',
            Row(children: [
              Glyph('group', color: muted, size: 17),
              const SizedBox(width: 8),
              Expanded(child: Text(
                'Управление участниками пока недоступно',
                style: TextStyle(color: muted, fontSize: 9),
              )),
            ]),
          ),
          _sectionCard(
            'РЕКЛАМНЫЕ КАМПАНИИ',
            'Подготовьте описание кампании. Создание заявки не запускает рекламу и не списывает деньги.',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              OutlinedButton.icon(
                onPressed: _createCampaign,
                icon: Glyph('plus', color: teal, size: 15),
                label: Text('Создать черновик кампании', style: TextStyle(
                  color: teal, fontSize: 10,
                )),
              ),
              const SizedBox(height: 6),
              if (_drafts.isEmpty)
                Text('Черновиков пока нет.', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              ..._drafts.map((draft) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Glyph('compose', color: teal, size: 16),
                title: Text(
                  (draft['title'] ?? 'Без названия').toString(),
                  style: TextStyle(color: ink, fontSize: 10),
                ),
                subtitle: Text('Черновик · не опубликовано', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              )),
            ]),
          ),
        ],
      ),
  );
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
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
   if(!saved)throw StateError('Studio draft was not saved');
   if(mounted)setState((){});
  } catch(error) {
   drafts.remove(draft);
   debugPrint('Эфир studio draft save failed: $error');
   if(mounted) {
    setState((){});
    ScaffoldMessenger.of(context).showSnackBar(
     const SnackBar(content:Text('Не удалось сохранить черновик. Попробуйте ещё раз.')),
    );
   }
  }
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)Padding(padding:EdgeInsets.only(top:20),child:Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    SizedBox(height:5),Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
    Row(children:[Glyph('info',color:teal,size:17),SizedBox(width:8),Expanded(child:Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    SizedBox(height:5),Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир module settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  final previous=values[key]!;
  setState(()=>values[key]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_'+key,v);
   if(!saved)throw StateError('Module preference was not saved');
  } catch(error) {
   debugPrint('Эфир module setting save failed: $error');
   if(mounted)setState(()=>values[key]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку.')));
  }
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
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
   Padding(padding:EdgeInsets.only(top:12),child:Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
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
        SnackBar(content:Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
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
  @override
Widget build(BuildContext c) => Scaffold(
 appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,28),children:[
  CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:5),leading:CircleAvatar(radius:25,backgroundColor:tile,child:Glyph('user',color:teal,size:22)),title:Text('Мой профиль',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),subtitle:Text('Имя, фотография и информация о себе',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:15),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirAccountSettingsPage())))),
  const SizedBox(height:16),
  Section('АККАУНТ'),
  _settingsLink(c,'lock','Конфиденциальность и безопасность','Код-пароль, доступ и защита приложения',const EfirSecuritySettingsPage()),
  _settingsLink(c,'bell','Уведомления и звуки','Личные сообщения, группы и системные сигналы',const EfirNotificationSettingsPage()),
  Section('НАСТРОЙКИ ПРИЛОЖЕНИЯ'),
  _settingsLink(c,'chat','Настройки чатов','Список, оформление сообщений, медиа и поведение',const EfirChatSettingsPage()),
  _settingsLink(c,'download','Данные и память','Использование хранилища и очистка временных файлов',const EfirStorageSettingsPage()),
  _settingsLink(c,'palette','Оформление','Тема, цветовой акцент, обои и параметры интерфейса',const EfirAppearanceSettingsPage()),
  Section('ВОСПРОИЗВЕДЕНИЕ'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('eq',color:teal,size:18),title:Text('Громкость музыки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Отдельная громкость аудиоплеера',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(_,snap)=>Slider(value:(snap.data??1).clamp(0,1).toDouble(),onChanged:(v){widget.audio.setVolume(v);unawaited(_saveEfirMusicVolume(v));},activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Готово',style:TextStyle(color:teal)))])))),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('clock',color:teal,size:18),title:Text('Таймер сна',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Остановка музыки: $efirSleepLabel',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[...[15,30,45,60,90].map((m)=>ListTile(title:Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);})),ListTile(title:Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})]))))),
  Section('СИСТЕМА'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('download',color:teal,size:18),title:Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Обновление приложения',style:TextStyle(color:muted,fontSize:9)),trailing:_checkingUpdates?SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Glyph('chevron',color:muted,size:14),onTap:_checkingUpdates?null:_checkUpdates)),
  const SizedBox(height:14),Center(child:Text('Эфир · настройки устройства',style:TextStyle(color:muted,fontSize:9)))
 ]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged),
);
}

class EfirAppearanceSettingsPage extends StatefulWidget {
 const EfirAppearanceSettingsPage({super.key});
 @override State<EfirAppearanceSettingsPage> createState()=>_EfirAppearanceSettingsPageState();
}
class _EfirAppearanceSettingsPageState extends State<EfirAppearanceSettingsPage> {
 Future<void> _chooseWallpaper() async {
  final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
  if(result==null||result.files.single.path==null)return;
  final source=File(result.files.single.path!);
  final directory=await getApplicationDocumentsDirectory();
  final folder=Directory('${directory.path}/wallpapers');
  await folder.create(recursive:true);
  final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
  final saved=await source.copy('${folder.path}/efir_wallpaper${ext}');
  wallpaperPath=saved.path;
  await saveAppearance();
  if(mounted)setState((){});
 }
 Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Row(children:[Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text(value,style:TextStyle(color:muted,fontSize:9))]),
  Slider(value:v.clamp(min,max),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
 ]);
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Оформление',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Section('ТЕМА ОФОРМЛЕНИЯ'),
   CardSurface(child:Column(children:List.generate(themeNames.length,(i)=>RadioListTile<int>(
    dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:i,groupValue:selectedTheme,
    title:Text(themeNames[i],style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),
    subtitle:Text(i==0?'Светлая тема в стиле Telegram':'Тёмная тема в стиле Telegram',style:TextStyle(color:muted,fontSize:9)),
    onChanged:(v)async{if(v==null)return;applyPalette(v,selectedAccent);await savePalette();if(mounted)setState((){});},
   )))),
   Section('ЦВЕТОВОЙ АКЦЕНТ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(14),child:Wrap(spacing:14,runSpacing:14,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()async{applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});},
    child:Container(width:34,height:34,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?const Icon(Icons.check,color:Colors.white,size:17):null),
   ))))),
   Section('ОБОИ ЧАТОВ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Фон переписки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:10),
    GridView.builder(
     shrinkWrap:true,
     physics:const NeverScrollableScrollPhysics(),
     itemCount:chatWallpaperGradients.length,
     gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:3,mainAxisSpacing:9,crossAxisSpacing:9,childAspectRatio:1.22),
     itemBuilder:(context,i)=>GestureDetector(
      onTap:()async{chatWallpaperPreset=i;await saveAppearance();if(mounted)setState((){});},
      child:ClipRRect(
       borderRadius:BorderRadius.circular(9),
       child:Stack(fit:StackFit.expand,children:[
        DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:chatWallpaperGradients[i]))),
        CustomPaint(painter:ChatWallpaperPatternPainter(dark:i==1||i==2||i==3||i==4||i==5||i==6||i==7||i==9,preset:i)),
        if(chatWallpaperPreset==i)Container(decoration:BoxDecoration(border:Border.all(color:teal,width:3),borderRadius:BorderRadius.circular(9)),child:const Align(alignment:Alignment.topRight,child:Padding(padding:EdgeInsets.all(4),child:Icon(Icons.check_circle,color:Colors.white,size:16)))),
        Positioned(left:5,bottom:4,child:Text((i+1).toString(),style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700,shadows:[Shadow(color:Colors.black54,blurRadius:3)]))),
       ]),
      ),
     ),
    ),
    const SizedBox(height:8),
    Text('10 вариантов узоров для переписки. Выбор сохраняется и применяется ко всем локальным чатам.',style:TextStyle(color:muted,fontSize:9,height:1.35)),
   ]))),
   Section('ОБОИ И ИНТЕРФЕЙС'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.file(File(wallpaperPath!),height:120,width:double.infinity,fit:BoxFit.cover)),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('image',color:teal,size:18),title:Text('Собственные обои',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text(wallpaperPath==null?'Используется фон выбранной темы':'Изображение сохранено на устройстве',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseWallpaper),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{wallpaperPath=null;await saveAppearance();if(mounted)setState((){});},child:Text('Убрать обои',style:TextStyle(color:muted,fontSize:10)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ]))),
   const SizedBox(height:12),
   OutlinedButton.icon(onPressed:()async{applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;chatWallpaperPreset=0;interfaceTextScale=1;cardCornerRadius=12;await savePalette();await saveAppearance();if(mounted)setState((){});},icon:Glyph('refresh',color:teal,size:15),label:Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
  ]),
 );
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);


class EfirChatSettingsPage extends StatefulWidget {
 const EfirChatSettingsPage({super.key});
 @override State<EfirChatSettingsPage> createState()=>_EfirChatSettingsPageState();
}

class _EfirChatSettingsPageState extends State<EfirChatSettingsPage> {
 final Map<String,bool> switches = {
  'night_theme': false,
  'day_theme': false,
  'in_app_browser': true,
  'animations': true,
  'stickers_emoji': true,
  'media_swipe': true,
  'proximity_listen': false,
  'proximity_record': false,
  'pause_recording': true,
  'pause_media': false,
  'microphone': true,
  'direct_share': true,
  'adult_content': false,
  'send_enter': false,
  'message_preview': true,
 };
 String chatRows='Двухстрочный';
 String swipeAction='Архивировать';
 String distance='Километры';
 double messageTextSize=1.0;
 String wallpaperMode='По умолчанию';
 int chatNameColor=0;
 int chatThemeColor=0;
 double bubbleRadius=12;
 bool loading=true;
 // Serialize preference writes so rapid setting changes cannot be persisted
 // out of order when the user taps a switch repeatedly.
 Future<void> _settingsWriteQueue=Future<void>.value();
 final Map<String,int> _switchRevisions=<String,int>{};

 Future<void> _enqueueSettingsWrite(String key,Future<void> Function(SharedPreferences) action) {
  final next=_settingsWriteQueue.then((_) async {
   final prefs=await SharedPreferences.getInstance();
   await action(prefs);
  });
  _settingsWriteQueue=next.catchError((Object error,StackTrace stack){
   debugPrint('Эфир chat setting "$key" save failed: $error\\n$stack');
  });
  return _settingsWriteQueue;
 }

 T _readChatPreference<T>(SharedPreferences prefs,String key,T fallback,T? Function() read) {
  try { return read() ?? fallback; }
  catch(error) {
   debugPrint('Эфир chat setting "$key" is invalid; using default: $error');
   return fallback;
  }
 }

 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in switches.keys){
    switches[k]=_readChatPreference<bool>(p,k,switches[k]!,()=>p.getBool('efir_chat_global_'+k));
   }
   final savedRows=_readChatPreference<String>(p,'rows',chatRows,()=>p.getString('efir_chat_global_rows'));
   chatRows=['Однострочный','Двухстрочный','Трёхстрочный'].contains(savedRows)?savedRows:'Двухстрочный';
   final savedSwipe=_readChatPreference<String>(p,'swipe',swipeAction,()=>p.getString('efir_chat_global_swipe'));
   swipeAction=['Архивировать','Удалить','Закрепить','Отключить уведомления'].contains(savedSwipe)?savedSwipe:'Архивировать';
   final savedDistance=_readChatPreference<String>(p,'distance',distance,()=>p.getString('efir_chat_global_distance'));
   distance=['Километры','Мили'].contains(savedDistance)?savedDistance:'Километры';
   messageTextSize=_readChatPreference<double>(p,'text_size',messageTextSize,()=>p.getDouble('efir_chat_global_text_size')).clamp(.8,1.5).toDouble();
   final savedWallpaper=_readChatPreference<String>(p,'wallpaper',wallpaperMode,()=>p.getString('efir_chat_global_wallpaper'));
   wallpaperMode=['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'].contains(savedWallpaper)?savedWallpaper:'По умолчанию';
   chatNameColor=_readChatPreference<int>(p,'name_color',chatNameColor,()=>p.getInt('efir_chat_global_name_color')).clamp(0,accentColors.length-1).toInt();
   chatThemeColor=_readChatPreference<int>(p,'theme_color',chatThemeColor,()=>p.getInt('efir_chat_global_theme_color')).clamp(0,accentColors.length-1).toInt();
   bubbleRadius=_readChatPreference<double>(p,'bubble_radius',bubbleRadius,()=>p.getDouble('efir_chat_global_bubble_radius')).clamp(4,24).toDouble();
  } catch(error,stack) {
   debugPrint('Эфир chat settings load failed: $error\\n$stack');
  } finally {
   if(mounted)setState(()=>loading=false);
  }
 }
 Future<void> _toggle(String k,bool v) async {
  // Day and night chat themes are mutually exclusive.
  final revision=(_switchRevisions[k]??0)+1;
  _switchRevisions[k]=revision;
  setState((){
   switches[k]=v;
   if(v && k=='night_theme') switches['day_theme']=false;
   if(v && k=='day_theme') switches['night_theme']=false;
  });
  await _enqueueSettingsWrite(k,(p) async {
   if(_switchRevisions[k]!=revision)return;
   await p.setBool('efir_chat_global_'+k,v);
   if(v && k=='night_theme') await p.setBool('efir_chat_global_day_theme',false);
   if(v && k=='day_theme') await p.setBool('efir_chat_global_night_theme',false);
   if(k=='message_preview') await p.setBool('efir_chat_global_message_preview',v);
  });
 }
 Future<void> _saveString(String k,String v) async {
  setState((){
   if(k=='rows')chatRows=v;
   if(k=='swipe')swipeAction=v;
   if(k=='distance')distance=v;
   if(k=='wallpaper')wallpaperMode=v;
  });
  await _enqueueSettingsWrite(k,(p) async {
   await p.setString('efir_chat_global_'+k,v);
  });
 }
 Future<void> _saveTextSize(double v) async {
  setState(()=>messageTextSize=v);
  await _enqueueSettingsWrite('text_size',(p) async {
   await p.setDouble('efir_chat_global_text_size',v);
  });
 }
 Future<void> _saveChatColor(String key,int v) async {
  setState((){if(key=='name_color')chatNameColor=v;else chatThemeColor=v;});
  await _enqueueSettingsWrite(key,(p) async {
   await p.setInt('efir_chat_global_'+key,v);
  });
 }
 Future<void> _saveBubbleRadius(double v) async {
  setState(()=>bubbleRadius=v);
  await _enqueueSettingsWrite('bubble_radius',(p) async {
   await p.setDouble('efir_chat_global_bubble_radius',v);
  });
 }
 Widget _colorChoices(String title,int selected,String key)=>Padding(
  padding:const EdgeInsets.fromLTRB(10,10,10,12),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
   const SizedBox(height:10),
   Wrap(spacing:12,runSpacing:10,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()=>_saveChatColor(key,i),
    child:Container(width:27,height:27,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selected==i?ink:line,width:selected==i?2.5:1)),
     child:selected==i?const Icon(Icons.check,color:Colors.white,size:14):null),
   ))),
  ]),
 );
 Widget _section(String title)=>Padding(
  padding:const EdgeInsets.fromLTRB(2,18,2,7),
  child:Text(title.toUpperCase(),style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w600,letterSpacing:.35)),
 );
 Widget _switch(String key,String title,{String? subtitle})=>SwitchListTile(
  dense:false,contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:3),
  activeThumbColor:teal,value:switches[key]??false,onChanged:(v)=>_toggle(key,v),
  title:Text(title,style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w500)),
  subtitle:subtitle==null?null:Text(subtitle,style:TextStyle(color:muted,fontSize:12,height:1.3)),
 );
 Widget _choice(String title,String value,List<String> options,String key)=>ListTile(
  dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),
  title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
  subtitle:Text(value,style:TextStyle(color:muted,fontSize:9)),
  trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>showModalBottomSheet(context:context,backgroundColor:surface,
   shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(16))),
   builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    Padding(padding:const EdgeInsets.all(14),child:Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),
    ...options.map((v)=>ListTile(dense:true,title:Text(v,style:TextStyle(color:ink,fontSize:14)),trailing:value==v?Glyph('check',color:teal,size:16):null,onTap:(){_saveString(key,v);Navigator.pop(ctx);})),
   ]))),
 );
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,
   leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),
   title:Text('Настройки чатов',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(
   padding:const EdgeInsets.fromLTRB(16,6,16,24),
   children:[
    _section('Список чатов'),
    CardSurface(child:Column(children:[
     _choice('Количество строк в чате',chatRows,['Двухстрочный','Трёхстрочный'],'rows'),
     Divider(height:1,color:line),
     _choice('Смахивание влево',swipeAction,['Архивировать','Удалить','Закрепить','Отключить уведомления'],'swipe'),
     Divider(height:1,color:line),
     _switch('night_theme','Смена темы ночью',subtitle:'Автоматически переключать оформление в ночное время'),
     _switch('in_app_browser','Встроенный браузер',subtitle:'Открывать ссылки внутри приложения'),
     _switch('animations','Анимации',subtitle:'Настройки анимации и экономии заряда'),
     _switch('stickers_emoji','Стикеры и эмодзи',subtitle:'Управление панелью эмодзи и реакциями'),
    ])),
    _section('Медиафайлы и звук'),
    CardSurface(child:Column(children:[
     _switch('media_swipe','Листать медиафайлы по нажатию',subtitle:'Переключать фото нажатием у края экрана'),
     _switch('proximity_listen','Поднести и слушать',subtitle:'Переключать звук на верхний динамик при поднесении телефона'),
     _switch('proximity_record','Поднести и говорить',subtitle:'Записывать голосовое сообщение при поднесении телефона'),
     _switch('pause_recording','Пауза музыки при записи',subtitle:'Приостанавливать воспроизведение во время записи видеосообщения'),
     _switch('pause_media','Пауза музыки при запуске медиа',subtitle:'Приостанавливать музыку при воспроизведении медиа'),
     _switch('microphone','Микрофон',subtitle:'Записывать звук с микрофона при съёмке видео'),
    ])),
    _section('Прочие настройки'),
    CardSurface(child:Column(children:[
     _switch('direct_share','Direct Share',subtitle:'Показывать недавние чаты в системном меню отправки'),
     _switch('adult_content','Показ материалов 18+',subtitle:'Не скрывать материалы, предназначенные только для взрослых'),
     _switch('send_enter','Отправка по Enter',subtitle:'Отправлять сообщение нажатием Enter вместо переноса строки'),
     _choice('Мера расстояния',distance,['Километры','Мили'],'distance'),
    ])),
    _section('Внешний вид переписки'),
    CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Padding(padding:const EdgeInsets.fromLTRB(10,12,10,0),child:Row(children:[
      Expanded(child:Text('Размер текста сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),
      Text('${(messageTextSize*100).round()}%',style:TextStyle(color:muted,fontSize:9)),
     ])),
     Slider(value:messageTextSize.clamp(.8,1.5),min:.8,max:1.5,divisions:14,activeColor:teal,inactiveColor:line,onChanged:_saveTextSize),
     _switch('message_preview','Предварительный просмотр сообщений'),
     _choice('Обои чатов',wallpaperMode,['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'],'wallpaper'),
     Divider(height:1,color:line),
     _colorChoices('Цвет имени',chatNameColor,'name_color'),
     Divider(height:1,color:line),
     _colorChoices('Цветовая тема',chatThemeColor,'theme_color'),
     _switch('day_theme','Переключение на дневную тему'),
     ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      title: Text('Настройки темы', style: TextStyle(color: ink, fontSize: 11)),
      trailing: Glyph('chevron', color: muted, size: 14),
      onTap: () {
       showModalBottomSheet<void>(
        context: context,
        backgroundColor: surface,
        builder: (ctx) => SafeArea(
         child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
           mainAxisSize: MainAxisSize.min,
           children: [
            Text('Настройки темы', style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Цветовая тема и цвет имени задаются выше.', style: TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 8),
            TextButton(
             onPressed: () => Navigator.pop(ctx),
             child: Text('Готово', style: TextStyle(color: teal)),
            ),
           ],
          ),
         ),
        ),
       );
      },
     ),
     Padding(padding:const EdgeInsets.fromLTRB(10,10,10,0),child:Row(children:[Expanded(child:Text('Углы блоков сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text('${bubbleRadius.round()} px',style:TextStyle(color:muted,fontSize:9))])),
     Slider(value:bubbleRadius.clamp(4,24),min:4,max:24,divisions:20,activeColor:teal,inactiveColor:line,onChanged:_saveBubbleRadius),
    ])),
    Padding(padding:const EdgeInsets.only(top:12),child:Text('Выбранные параметры сохраняются на этом устройстве.',style:TextStyle(color:muted,fontSize:9))),
   ],
  ),
 );
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const SizedBox(height:12),SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 bool lockEnabled=false,hasPin=false,biometricAvailable=false,loading=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}
  final pin=await efirSecureStorage.read(key:'efir_app_pin');
  lockEnabled=(p.getBool('efir_app_lock_enabled')??false)&&pin!=null&&pin.isNotEmpty;
  hasPin=pin!=null&&pin.isNotEmpty;efirAppLockState.value=lockEnabled;
  try{biometricAvailable=await efirLocalAuth.isDeviceSupported();}catch(_){}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Future<void> _setupPin()async{
  final one=TextEditingController(),two=TextEditingController();
  final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Настроить PIN-код',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),content:Column(mainAxisSize:MainAxisSize.min,children:[
   Text('Придумай код из 4–6 цифр. Он будет храниться в зашифрованном хранилище устройства.',style:TextStyle(color:muted,fontSize:10)),
   const SizedBox(height:12),TextField(controller:one,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Новый PIN-код',counterText:'')),
   TextField(controller:two,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Повтори PIN-код',counterText:'')),
  ]),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),FilledButton(onPressed:(){if(one.text.length<4||one.text.length>6||one.text!=two.text){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Коды не совпадают или имеют неверную длину')));return;}Navigator.pop(d,true);},style:FilledButton.styleFrom(backgroundColor:teal),child:const Text('Сохранить'))]));
  if(result==true){
   try{await efirSecureStorage.write(key:'efir_app_pin',value:one.text);final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',true);efirAppLockState.value=true;if(mounted)setState((){hasPin=true;lockEnabled=true;});}
   catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить PIN в защищённом хранилище')));}
  }
  one.dispose();two.dispose();
 }
 Future<void> _disableLock()async{
  final pin=TextEditingController();
  final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Отключить блокировку',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:pin,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Текущий PIN-код',counterText:'')),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:Text('Продолжить',style:TextStyle(color:teal))) ]));
  if(ok==true){final saved=await efirSecureStorage.read(key:'efir_app_pin');if(saved==pin.text){await efirSecureStorage.delete(key:'efir_app_pin');final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',false);efirAppLockState.value=false;if(mounted)setState((){hasPin=false;lockEnabled=false;});}else if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Неверный PIN-код')));}}
  pin.dispose();
 }
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),if(lockEnabled)Icon(Icons.verified_user_outlined,color:teal,size:17)]),
   const SizedBox(height:5),Text(loading?'Проверяем защищённое хранилище…':lockEnabled?'PIN-код включён. При возвращении в приложение потребуется разблокировка.': 'Блокировка выключена. Включение не затрагивает музыку, переписки и настройки.',style:TextStyle(color:muted,fontSize:9,height:1.45)),
   const SizedBox(height:10),SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:loading?null:lockEnabled?_disableLock:_setupPin,icon:Icon(lockEnabled?Icons.lock_open_outlined:Icons.lock_outline,color:teal,size:16),label:Text(loading?'Подождите':lockEnabled?'Отключить блокировку':hasPin?'Включить блокировку':'Настроить PIN-код',style:TextStyle(color:teal,fontSize:10)))),
   if(biometricAvailable)Padding(padding:const EdgeInsets.only(top:4),child:Text('Можно разблокировать через биометрию или системный PIN-код телефона.',style:TextStyle(color:muted,fontSize:8.5)))
  ]))),
  Section('ВАЖНО'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('PIN хранится через Android Keystore в зашифрованном хранилище. Биометрия проверяется системным механизмом Android. Это локальная защита устройства; серверная авторизация и сквозное шифрование переписки требуют отдельного этапа.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир notification settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String k,bool v) async {
  final previous=values[k]!;
  setState(()=>values[k]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_notif_'+k,v);
   if(!saved)throw StateError('Notification preference was not saved');
  } catch(error) {
   debugPrint('Эфир notification setting save failed: $error');
   if(mounted)setState(()=>values[k]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку уведомлений.')));
  }
 }
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   Padding(padding:const EdgeInsets.only(top:12),child:Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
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
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final Map<String,Map<String,dynamic>> listeningStats;final ValueChanged<int> onPlay;final ValueChanged<String> onPlayPlaylist;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.listeningStats,required this.onPlay,required this.onPlayPlaylist,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[Padding(padding:EdgeInsets.all(16),child:Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();final playlistSeconds=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0));final playlistPlays=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['plays'] as int? ?? 0));
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),SizedBox(height:8),Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),SizedBox(height:4),Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover(widget.tracks.firstWhere((t)=>e.value.contains(t.path),orElse:()=>Track('', '')).artworkPath??'assets/chill_morning.jpg',size:48,radius:8),title:Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:Text('${e.value.length} треков · ${e.value.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0))~/60} мин прослушивания',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)Padding(padding:EdgeInsets.all(18),child:Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[Expanded(child:Text('${items.length} треков · ${(playlistSeconds/3600).floor()} ч ${((playlistSeconds%3600)/60).floor()} мин · $playlistPlays запусков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:items.isEmpty?null:()=>widget.onPlayPlaylist(name!),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:10))),TextButton(onPressed:_addTrack,child:Text('Добавить',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)Padding(padding:EdgeInsets.all(20),child:Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final Map<String,Map<String,dynamic>> listeningStats;final Map<String,String> trackGenres;final Future<void> Function(String,String?) onSetGenre;final ValueChanged<int> onPlay;final ValueChanged<List<Track>> onPlayCollection;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.listeningStats,required this.trackGenres,required this.onSetGenre,required this.onPlay,required this.onPlayCollection,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();String? selectedGenre;static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Классика','Relax','Подкаст'];
 List<String> get _availableGenres=>(<String>{...tags,...widget.trackGenres.values}).toList()..sort();
  Future<void> _chooseGenre(Track track) async {final value=await showModalBottomSheet<String?>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(context)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[Padding(padding:EdgeInsets.all(16),child:Text('Жанр: ${track.title}',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),..._availableGenres.map((tag)=>ListTile(dense:true,title:Text(tag,style:TextStyle(color:ink,fontSize:11)),trailing:widget.trackGenres[track.path]==tag?Icon(Icons.check,color:teal,size:18):null,onTap:()=>Navigator.pop(context,tag))),ListTile(dense:true,title:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)),onTap:()=>Navigator.pop(context,'__none__'))])));if(value!=null)await widget.onSetGenre(track.path,value=='__none__'?null:value);}
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){
  final q=input.text.trim().toLowerCase();
  final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)&&(selectedGenre==null||widget.trackGenres[e.value.path]==selectedGenre)).toList();
  final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
  final genreTracks=widget.tracks.where((t)=>widget.trackGenres[t.path]==selectedGenre).toList();
  final totalSeconds=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['seconds'] as int? ?? 0));
  final totalPlays=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['plays'] as int? ?? 0));
  final topTracks=widget.tracks.where((t)=>widget.listeningStats.containsKey(t.path)).toList()..sort((a,b)=>(widget.listeningStats[b.path]?['seconds'] as int? ?? 0).compareTo(widget.listeningStats[a.path]?['seconds'] as int? ?? 0));

 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Статистика прослушивания'),
  Container(padding:EdgeInsets.all(14),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(16),border:Border.all(color:line.withOpacity(.7))),child:Row(children:[
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${(totalSeconds/3600).floor()} ч ${((totalSeconds%3600)/60).floor()} мин',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Время прослушивания',style:TextStyle(color:muted,fontSize:9))])),
   Container(width:1,height:32,color:line),
   Expanded(child:Padding(padding:EdgeInsets.only(left:14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$totalPlays',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Запусков треков',style:TextStyle(color:muted,fontSize:9))])))
  ])),
  Section('Чаще всего слушали'),
  if(topTracks.isEmpty)Padding(padding:EdgeInsets.all(10),child:Text('Статистика появится по мере прослушивания музыки.',style:TextStyle(color:muted,fontSize:10))) else ...topTracks.take(5).map((t)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(t.artworkPath??'assets/mountain_cover.jpg',size:34),title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('${((widget.listeningStats[t.path]?['seconds'] as int? ?? 0)/60).floor()} мин · ${widget.listeningStats[t.path]?['plays']??0} запусков',style:TextStyle(color:muted,fontSize:9)),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)))),
  Section('Жанровая статистика'),
  ..._availableGenres.map((genre){final genrePaths=widget.trackGenres.entries.where((e)=>e.value==genre).map((e)=>e.key).toSet();final seconds=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0));final plays=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['plays'] as int? ?? 0));final count=genrePaths.length;return count==0?const SizedBox.shrink():Padding(padding:EdgeInsets.only(bottom:7),child:InkWell(onTap:()=>setState(()=>selectedGenre=selectedGenre==genre?null:genre),borderRadius:BorderRadius.circular(12),child:Container(padding:EdgeInsets.symmetric(horizontal:11,vertical:9),decoration:BoxDecoration(color:selectedGenre==genre?teal.withOpacity(.14):tile,borderRadius:BorderRadius.circular(12)),child:Row(children:[Expanded(child:Text(genre,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),Text('$count тр. · ${(seconds/60).floor()} мин · $plays запусков',style:TextStyle(color:muted,fontSize:9))]))));}),
  Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:_availableGenres.map((s)=>ActionChip(label:Text(s,style:TextStyle(color:selectedGenre==s?Colors.white:ink,fontSize:9)),backgroundColor:selectedGenre==s?teal:tile,side:BorderSide.none,onPressed:(){setState(()=>selectedGenre=selectedGenre==s?null:s);})).toList()),if(selectedGenre!=null)...[Row(children:[Expanded(child:Section('Жанр: $selectedGenre')),TextButton(onPressed:()=>setState(()=>selectedGenre=null),child:Text('Сбросить',style:TextStyle(color:teal,fontSize:9)))]),if(genreTracks.isEmpty)Text('В этом жанре пока нет треков. Назначь жанр через результаты поиска.',style:TextStyle(color:muted,fontSize:10)) else ...genreTracks.map((t)=>ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('play',color:teal,size:14),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)),onLongPress:()=>_chooseGenre(t)))],
 Row(children:[Expanded(child:Section('Недавно слушали')),if(recent.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(recent.map((i)=>widget.tracks[i]).toList()),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),if(recent.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/chill_morning.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('Прослушиваний: ${widget.listeningStats[widget.tracks[i].path]?['plays']??0} · ${((widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0)/60).floor()} мин.',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 ValueListenableBuilder<int>(valueListenable:efirFavoritesRevision,builder:(context,revision,_){
  final favoriteEntries=widget.tracks.asMap().entries.where((entry)=>widget.favorites.contains(entry.value.path)).take(8).toList();
  final favoriteTracks=widget.tracks.where((track)=>widget.favorites.contains(track.path)).toList();
  return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Section('Избранное')),if(favoriteTracks.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(favoriteTracks),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),
   if(favoriteEntries.isEmpty)Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10))
   else ...favoriteEntries.map((entry)=>ListTile(dense:true,title:Text(entry.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(entry.key))),
  ]);
 }),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover(e.value.artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text(widget.trackGenres[e.value.path]??'Жанр не задан',style:TextStyle(color:muted,fontSize:9)),trailing:PopupMenuButton<String>(icon:Glyph('more',color:muted,size:15),color:surface,onSelected:(value)=>widget.onSetGenre(e.value.path,value=='__none__'?null:value),itemBuilder:(_)=>[..._availableGenres.map((tag)=>PopupMenuItem(value:tag,child:Text(tag,style:TextStyle(color:ink,fontSize:11)))),PopupMenuItem(value:'__none__',child:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)))]),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),SizedBox(height:13),
  Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),SizedBox(height:15),
  Row(children:[Text('12:34',style:TextStyle(color:ink,fontSize:9)),Expanded(child:Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
},multiLine:true).firstMatch(message);
    if(match==null)return;
    try {
      final appDir=await getApplicationDocumentsDirectory();
      final mediaDir=Directory('${appDir.path}${Platform.pathSeparator}efir_chat_media').absolute;
      final file=File(match.group(1)!.trim()).absolute;
      // Only remove files created inside Эфир's own chat-media folder.
      if(file.parent.path!=mediaDir.path)return;
      if(await file.exists())await file.delete();
    } catch(error) {
      debugPrint('Эфир chat attachment cleanup failed: $error');
    }
  }

  // Keep index-based message metadata aligned when a message is removed.
  void _removeMessageAt(int index) {
    if (index < 0 || index >= widget.messages.length) return;
    final removedMessage=widget.messages[index];
    // File cleanup is independent of the synchronous message-list update.
    unawaited(_cleanupMessageAttachment(removedMessage));
    widget.messages.removeAt(index);
    final updatedReactions = <int, String>{};
    for (final entry in reactions.entries) {
      if (entry.key < index) updatedReactions[entry.key] = entry.value;
      if (entry.key > index) updatedReactions[entry.key - 1] = entry.value;
    }
    reactions
      ..clear()
      ..addAll(updatedReactions);
    if (pinnedIndex == index) {
      pinnedIndex = null;
    } else if (pinnedIndex != null && pinnedIndex! > index) {
      pinnedIndex = pinnedIndex! - 1;
    }
    final updatedSelection = selectedMessages
        .where((selected) => selected != index)
        .map((selected) => selected > index ? selected - 1 : selected)
        .toSet();
    selectedMessages
      ..clear()
      ..addAll(updatedSelection);
  }

  void _toggleMessageSelection(int index){
    if(!mounted||index<0||index>=widget.messages.length)return;
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final snapshot=<int,String>{
      for(final index in selectedMessages)
        if(index>=0&&index<widget.messages.length) index:widget.messages[index],
    };
    if(snapshot.isEmpty)return;
    final count=snapshot.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true&&mounted){
      final indices=snapshot.keys.where((index)=>
        index>=0&&index<widget.messages.length&&widget.messages[index]==snapshot[index]
      ).toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final index in indices){_removeMessageAt(index);}
        selectedMessages.clear();
      });
      if(indices.length!=snapshot.length){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Некоторые сообщения уже изменились и не были удалены.')));
      }
      if(indices.isNotEmpty){await _saveSettings();_changed();}
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(14), child: Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        if (message.startsWith('Вы: ')) _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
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
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Clipboard.setData(ClipboardData(text: message));
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        } catch (error) {
          debugPrint('Эфир chat message copy failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось скопировать текст.')),
          );
        }
        break;
      case 'edit':
        final controller = TextEditingController(
          text: message.startsWith('Вы: ') ? message.substring(4) : message,
        );
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => widget.messages[index] = message.startsWith('Вы: ') ? 'Вы: $edited' : edited);
          _changed();
        }
        break;
      case 'forward':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Share.share(message, subject: 'Сообщение из Эфира');
        } catch (error) {
          debugPrint('Эфир chat forward failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть меню пересылки.')),
          );
        }
        break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null) {
          if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
            break;
          }
          setState(() => reactions[index] = emoji);
          await _saveSettings();
        }
        break;
      case 'pin':
        if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
          break;
        }
        setState(() => pinnedIndex = pinnedIndex == index ? null : index);
        await _saveSettings();
        break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => _removeMessageAt(index));
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => mutedChat = v); refresh(() {}); await _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => compactMode = v); refresh(() {}); await _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true && mounted) {
              final previousMessages = List<String>.from(widget.messages);
              setState(() {
                widget.messages.clear();
                pinnedIndex = null;
                reactions.clear();
                selectedMessages.clear();
                replyTo = null;
              });
              unawaited(Future.wait(previousMessages.map(_cleanupMessageAttachment)));
              await _saveSettings();
              if (!mounted) return;
              _changed();
              Navigator.pop(sheet);
            }
          }),
          const Divider(height: 18),
          Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    // Apply the selected chat-wide theme locally without changing the app palette.
    final bg = _chatBackgroundColor;
    final tile = _chatSurfaceColor;
    final ink = _chatTextColor;
    final muted = _chatMutedColor;
    final surface = _chatDialogSurface;
    final chatBackground = bg;
    return Scaffold(
      backgroundColor: chatBackground,
      appBar: AppBar(backgroundColor: chatBackground, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Row(children:[UserAvatar(label:widget.name,radius:17),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(widget.name, style: TextStyle(color: _chatNameTint, fontSize: 14, fontWeight: FontWeight.w700)),
          Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]))]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages..clear()..addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Clipboard.setData(ClipboardData(text:snapshot.join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Выбранные сообщения скопированы')));}catch(error){debugPrint('Эфир selected chat copy failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось скопировать выбранные сообщения.')));}},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Share.share(snapshot.join('\\n'));}catch(error){debugPrint('Эфир selected chat forward failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть меню пересылки.')));}},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск по переписке', onPressed: _searchMessages, icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Stack(fit:StackFit.expand,children:[
        Positioned.fill(child:Builder(builder:(context){
          final preset=chatWallpaperGradients[chatWallpaperPreset.clamp(0,chatWallpaperGradients.length-1).toInt()];
          final customWallpaper=wallpaperPath!=null&&File(wallpaperPath!).existsSync();
          final noWallpaper=wallpaperMode=='Без обоев';
          final lightHaze=wallpaperMode=='Светлая дымка';
          final darkHaze=wallpaperMode=='Тёмная дымка';
          final warmGraphite=wallpaperMode=='Тёплый графит';
          final darkPattern=nightChatTheme||darkHaze||warmGraphite||selectedTheme==1;
          return Stack(fit:StackFit.expand,children:[
            if(noWallpaper)
              ColoredBox(color:_chatBackgroundColor)
            else if(lightHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFFF7FAFC),Color(0xFFE7EEF3)])))
            else if(darkHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFF253544),Color(0xFF17212B)])))
            else if(warmGraphite)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF49433F),Color(0xFF292A2D)])))
            else if(customWallpaper)
              Image.file(File(wallpaperPath!),fit:BoxFit.cover)
            else
              DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:preset))),
            if(!noWallpaper)Positioned.fill(child:CustomPaint(painter:ChatWallpaperPatternPainter(dark:darkPattern,preset:chatWallpaperPreset))),
            if(!noWallpaper&&!lightHaze&&!darkHaze&&!warmGraphite&&customWallpaper&&wallpaperDim>0)
              DecoratedBox(decoration:BoxDecoration(color:Colors.black.withOpacity(wallpaperDim.clamp(0,.8)))),
          ]);
        })),
        Column(children: [
        if (pinned != null) Material(color: tile, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const SizedBox(width: 8),
          Expanded(child: Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),SizedBox(width:7),Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_) async {
              if (!mounted || index >= widget.messages.length ||
                  widget.messages[index] != message) {
                if (mounted) setState(() {});
                return;
              }
              setState(() => _removeMessageAt(index));
              await _saveSettings();
              _changed();
            },
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index): (RegExp(r'https?://[^\s<>()]+',caseSensitive:false).hasMatch(message)?()=>_openMessageLink(message):null),
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.end,children:[
                  if(!message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(right:6,bottom:8),child:UserAvatar(label:widget.name,radius:13)),
                  AnimatedContainer(
                    duration: animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero,
                    curve: Curves.easeOut,
                    constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.70),
                    margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                    decoration:BoxDecoration(color:selected?teal.withOpacity(.22):(nightChatTheme?(message.startsWith('Вы: ')?const Color(0xFF2B5278):const Color(0xFF263442)):(message.startsWith('Вы: ')?const Color(0xFFE2FFC7):Colors.white)),borderRadius:BorderRadius.only(topLeft:Radius.circular(bubbleRadius),topRight:Radius.circular(bubbleRadius),bottomLeft:Radius.circular(message.startsWith('Вы: ')?bubbleRadius:4),bottomRight:Radius.circular(message.startsWith('Вы: ')?4:bubbleRadius)),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null),boxShadow:nightChatTheme?const []:[BoxShadow(color:Colors.black.withOpacity(.035),blurRadius:2,offset:const Offset(0,1))]),
                    child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                      Align(alignment:Alignment.centerLeft,child:Text((!adultContentEnabled&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(message))?'🔞 Контент 18+ скрыт настройкой':message.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''),style:TextStyle(color:nightChatTheme?const Color(0xFFF1F3F5):const Color(0xFF17212B),fontSize:(compactMode?10:11)*messageTextSize))),
                      if(reactions.containsKey(index))Padding(padding:const EdgeInsets.only(top:4),child:Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                    ]),
                  ),
                  if(message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(left:6,bottom:8),child:UserAvatar(label:'Вы',radius:13,own:true)),
                ]),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const SizedBox(width:8),Expanded(child:Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const SizedBox(width: 8),
          Expanded(child: Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, textInputAction: sendByEnter ? TextInputAction.send : TextInputAction.newline, style: TextStyle(color: ink, fontSize: 11),
             decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
               contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
               border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
             onSubmitted: (_) { if (sendByEnter) _send(); })),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
        ]),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onServiceSettings;
 const ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onServiceSettings});

 Widget _group(String title,String subtitle,List<Widget> children)=>Padding(
  padding:const EdgeInsets.only(top:18),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Padding(padding:const EdgeInsets.only(left:3,bottom:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w800,letterSpacing:.35)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Column(children:children)),
  ]),
 );
 Widget _row(String icon,String title,String subtitle,VoidCallback action,{String? badge})=>InkWell(
  onTap:action,
  child:Padding(padding:const EdgeInsets.symmetric(vertical:11),child:Row(children:[
   Container(width:36,height:36,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:18))),
   const SizedBox(width:11),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   if(badge!=null)Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(7)),child:Text(badge,style:TextStyle(color:muted,fontSize:8))),
   const SizedBox(width:5),Glyph('chevron',color:muted,size:14),
  ])),
 );

 @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.fromLTRB(16,14,16,30),children:[
  CardSurface(padding:const EdgeInsets.all(15),child:Column(children:[
   Center(child:GestureDetector(
    onTap:()async{
     final path=await Navigator.push<String>(c,MaterialPageRoute(builder:(_)=>const CameraStoryPage(avatarMode:true)));
     if(path!=null){efirProfileAvatar.value=path;final prefs=await SharedPreferences.getInstance();await prefs.setString('efir_profile_avatar_path',path);}
    },
    child:ValueListenableBuilder<String?>(valueListenable:efirProfileAvatar,builder:(context,path,_)=>Container(
     width:82,height:82,padding:const EdgeInsets.all(2),
     decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:teal,width:2)),
     child:ClipOval(child:path!=null&&File(path).existsSync()?Image.file(File(path),fit:BoxFit.cover):Image.asset('assets/mountain_cover.jpg',fit:BoxFit.cover)),
    )),
   )),
   const SizedBox(height:9),
   Text('Eugeni Che',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w800)),
   const SizedBox(height:3),Text('● В сети',style:TextStyle(color:teal,fontSize:9)),
   const SizedBox(height:13),
   Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
    _stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей'),
   ]),
   const SizedBox(height:12),
   SizedBox(width:double.infinity,child:OutlinedButton(
    onPressed:onSettings,style:OutlinedButton.styleFrom(foregroundColor:teal,side:BorderSide(color:line),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10))),
    child:const Text('Редактировать профиль',style:TextStyle(fontSize:10,fontWeight:FontWeight.w600)),
   )),
  ])),
  _group('МОЯ МЕДИАТЕКА','Личные коллекции и сохранённый контент',[
   _row('list','Плейлисты','Созданные и сохранённые подборки',onPlaylists),
   Divider(height:1,color:line),
   _row('heart','Избранное','Любимые треки и материалы',onPlaylists),
   Divider(height:1,color:line),
   _row('download','Мои загрузки','Сохранённые материалы на устройстве',onPlaylists),
  ]),
  _group('МОИ ПРОЕКТЫ','Управление публикациями и каналами',[
   _row('music','Музыка','Мои треки, релизы и альбомы',onStudio),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Шоу, выпуски и подписки',onStudio),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Мои короткие видео и публикации',onStudio),
   Divider(height:1,color:line),
   _row('group','Сообщества','Группы, каналы и чаты',onStudio),
  ]),
  _group('НАСТРОЙКИ СЕРВИСОВ','Каждый раздел будет иметь собственные категории и параметры',[
   _row('music','Музыка','Плеер, воспроизведение и библиотека',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Выпуски, воспроизведение и подписки',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Лента, автозапуск, трафик и публикации',onShortsSettings),
   Divider(height:1,color:line),
   _row('chat','Чаты','Сообщения, медиа, фон и поведение',onServiceSettings),
  ]),
  _group('ДЛЯ АВТОРОВ И КОМПАНИЙ','Отдельные рабочие пространства и инструменты',[
   _row('compose','Кабинет автора','Публикации, аудитория и инструменты автора',onStudio),
   Divider(height:1,color:line),
   _row('briefcase','Рекламный кабинет','Кампании, размещения и рекламные материалы',onStudio),
   Divider(height:1,color:line),
   _row('chart','Монетизация и доходы','Статистика, начисления и выплаты',onStudio),
  ]),
  _group('ФИНАНСЫ','Платежи, баланс и история операций',[
   _row('wallet','Кошелёк Эфира','Баланс и способы оплаты',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
   Divider(height:1,color:line),
   _row('card','Платежи и подписки','История операций и активные подписки',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
  ]),
  _group('АККАУНТ И ПРИЛОЖЕНИЕ','Личные данные, безопасность и общие параметры',[
   _row('user','Профиль и личные данные','Имя, фотография и информация о себе',onSettings),
   Divider(height:1,color:line),
   _row('lock','Конфиденциальность','Безопасность и доступ к аккаунту',onSettings),
   Divider(height:1,color:line),
   _row('settings','Общие настройки','Оформление, уведомления и память',onSettings),
  ]),
 ]);
 Widget _stat(String n,String t)=>Column(children:[
  Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w800)),
  const SizedBox(height:2),Text(t,style:TextStyle(color:muted,fontSize:9)),
 ]);
}

class EfirServiceSettingsHubPage extends StatelessWidget{
 const EfirServiceSettingsHubPage({super.key});
 Widget _item(BuildContext c,String icon,String title,String subtitle,Widget page)=>Padding(
  padding:const EdgeInsets.only(bottom:9),
  child:CardSurface(child:InkWell(onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>page)),
   child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),child:Row(children:[
    Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(11)),child:Center(child:Glyph(icon,color:teal,size:19))),
    const SizedBox(width:11),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
     const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
    ])),Glyph('chevron',color:muted,size:14),
   ]))),
  ),
 );
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки сервисов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text('У каждого направления «Эфира» — собственные параметры и управление.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:16),Section('МЕДИА И КОНТЕНТ'),
   _item(c,'music','Музыка','Воспроизведение, управление библиотекой и загрузками',const EfirMediaPreferencesPage(service:'music')),
   _item(c,'mic','Подкасты','Выпуски, подписки и параметры прослушивания',const EfirMediaPreferencesPage(service:'podcasts')),
   _item(c,'shorts','Shorts','Лента, автозапуск, трафик и публикации',const ShortsSettingsPage()),
   const SizedBox(height:7),Section('ОБЩЕНИЕ'),
   _item(c,'chat','Чаты','Оформление, уведомления, медиа и поведение',const EfirChatSettingsPage()),
  ]),
 );
}

class EfirMediaPreferencesPage extends StatefulWidget{
 final String service;
 const EfirMediaPreferencesPage({super.key,required this.service});
 @override State<EfirMediaPreferencesPage> createState()=>_EfirMediaPreferencesPageState();
}
class _EfirMediaPreferencesPageState extends State<EfirMediaPreferencesPage>{
 late final Map<String,bool> values;
 late final Map<String,String> labels;
 bool loading=true;
 bool get isMusic=>widget.service=='music';
 String get prefix=>'efir_${widget.service}_';
 @override void initState(){
  super.initState();
  values=isMusic
   ?{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next':true,'download_wifi_only':false,'normalize_volume':false,'remember_queue':true}
   :{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next_episode':false,'download_wifi_only':true,'new_episode_alerts':true,'remember_position':true,'auto_remove_finished':false};
  labels=isMusic
   ?{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next':'Автоматически включать следующий трек','download_wifi_only':'Загружать только по Wi-Fi','normalize_volume':'Выравнивание громкости','remember_queue':'Запоминать очередь'}
   :{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next_episode':'Автоматически включать следующий выпуск','download_wifi_only':'Загружать только по Wi-Fi','new_episode_alerts':'Уведомлять о новых выпусках','remember_position':'Запоминать позицию прослушивания','auto_remove_finished':'Удалять прослушанные выпуски'};
  _load();
 }
 Future<void> _load()async{
  final prefs=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=prefs.getBool(prefix+k)??values[k]!;}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String key,bool value)async{
  setState(()=>values[key]=value);
  final prefs=await SharedPreferences.getInstance();
  await prefs.setBool(prefix+key,value);
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text(isMusic?'Настройки музыки':'Настройки подкастов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text(isMusic?'Параметры музыкального плеера и управления библиотекой.':'Параметры прослушивания подкастов и управления выпусками.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:12),
   ValueListenableBuilder<bool?>(
    valueListenable:efirBackgroundAudioReady,
    builder:(context,ready,_)=>CardSurface(
     child:ListTile(
      dense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
      leading:Icon(ready==true?Icons.headphones:ready==false?Icons.warning_amber_rounded:Icons.schedule,color:ready==true?teal:muted,size:18),
      title:Text('Системное аудиоуправление',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),
      subtitle:Text(
       ready==true?'Служба плеера подключена. Доступны системные элементы управления.':
       ready==false?'Служба не запустилась. Фоновое управление может быть недоступно.':
       'Определяем состояние службы…',
       style:TextStyle(color:muted,fontSize:9,height:1.35),
      ),
     ),
    ),
   ),
   const SizedBox(height:8),
   ValueListenableBuilder<String>(valueListenable:efirAudioOutputStatus,builder:(context,status,_)=>CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),leading:Glyph('headphones',color:teal,size:17),title:Text('Текущий аудиовыход',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text(status,style:TextStyle(color:muted,fontSize:9))))),
   const SizedBox(height:16),Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.take(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:16),Section(isMusic?'БИБЛИОТЕКА И ЗВУК':'ЗАГРУЗКИ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.skip(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:12),Text('Фоновое воспроизведение уже управляет поведением плеера при сворачивании приложения. Остальные параметры будут подключаться к соответствующим функциям по мере реализации.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
  ]),
 );
}

class EfirWalletPage extends StatelessWidget{
 const EfirWalletPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Кошелёк и платежи',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,10,16,24),children:[
   CardSurface(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('КОШЕЛЁК ЭФИРА',style:TextStyle(color:muted,fontSize:9,fontWeight:FontWeight.w700,letterSpacing:1)),
    const SizedBox(height:12),Text('Платёжный раздел готовится',style:TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w800)),
    const SizedBox(height:6),Text('Баланс, пополнение и выплаты появятся после подключения платёжного провайдера и серверной финансовой системы.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   ])),
   const SizedBox(height:16),Section('УПРАВЛЕНИЕ ФИНАНСАМИ'),
   CardSurface(child:Column(children:[
    ListTile(leading:Glyph('card',color:teal,size:19),title:Text('Способы оплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Банковские карты и другие методы',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('history',color:teal,size:19),title:Text('История операций',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Платежи, возвраты и начисления',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('chart',color:teal,size:19),title:Text('Доходы и выплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Для авторов и компаний',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
   ])),
  ]),
 );
 Future<void> _info(BuildContext c)=>showDialog<void>(context:c,builder:(_)=>AlertDialog(
  backgroundColor:surface,title:Text('Раздел готовится',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  content:Text('Финансовые операции пока не выполняются. Для них потребуется защищённый сервер и подключение платёжного провайдера.',style:TextStyle(color:muted,fontSize:10,height:1.4)),
  actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text('Понятно',style:TextStyle(color:teal)))],
 ));
}

class EfirWorkspaceHubPage extends StatelessWidget {
  const EfirWorkspaceHubPage({super.key});

  Widget _workspaceTile(
    BuildContext context, {
    required String icon,
    required String title,
    required String subtitle,
    required String status,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CardSurface(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: teal.withOpacity(.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(child: Glyph(icon, color: teal, size: 20)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(
                  color: ink, fontSize: 12, fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(
                  color: muted, fontSize: 9, height: 1.35,
                )),
                const SizedBox(height: 6),
                Text(status, style: TextStyle(
                  color: teal, fontSize: 8, fontWeight: FontWeight.w700,
                )),
              ],
            )),
            Glyph('chevron', color: muted, size: 14),
          ]),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Рабочие пространства', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Раздельные кабинеты для личных публикаций и работы организации.',
          style: TextStyle(color: muted, fontSize: 10, height: 1.45),
        ),
        const SizedBox(height: 16),
        Section('ЛИЧНОЕ ТВОРЧЕСТВО'),
        _workspaceTile(
          context,
          icon: 'compose',
          title: 'Кабинет автора',
          subtitle: 'Музыка, подкасты, Shorts, публикации и черновики.',
          status: 'Локальная подготовка материалов доступна',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirStudioPage(),
          )),
        ),
        const SizedBox(height: 8),
        Section('ДЛЯ ОРГАНИЗАЦИЙ'),
        _workspaceTile(
          context,
          icon: 'briefcase',
          title: 'Кабинет компании',
          subtitle: 'Профиль организации, сотрудники, кампании и документы.',
          status: 'Подготовка локальных черновиков',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirBusinessWorkspacePage(),
          )),
        ),
        const SizedBox(height: 8),
        CardSurface(padding: const EdgeInsets.all(13), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Glyph('lock', color: muted, size: 16),
            const SizedBox(width: 9),
            Expanded(child: Text(
              'Права доступа к рабочим пространствам должны подтверждаться сервером. '
              'Назначение ролей и доступ к финансовым операциям пока не включены.',
              style: TextStyle(color: muted, fontSize: 9, height: 1.45),
            )),
          ],
        )),
      ],
    ),
  );
}

class EfirBusinessWorkspacePage extends StatefulWidget {
  const EfirBusinessWorkspacePage({super.key});

  @override
  State<EfirBusinessWorkspacePage> createState() =>
      _EfirBusinessWorkspacePageState();
}

class _EfirBusinessWorkspacePageState
    extends State<EfirBusinessWorkspacePage> {
  static const _storageKey = 'efir_business_workspace_drafts_v1';
  final _companyName = TextEditingController();
  final _description = TextEditingController();
  final _campaignName = TextEditingController();
  final _campaignGoal = TextEditingController();
  final List<Map<String, dynamic>> _drafts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  @override
  void dispose() {
    _companyName.dispose();
    _description.dispose();
    _campaignName.dispose();
    _campaignGoal.dispose();
    super.dispose();
  }

  Future<void> _loadDrafts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as List;
        _drafts.addAll(decoded.map(
          (entry) => Map<String, dynamic>.from(entry as Map),
        ));
      }
      _companyName.text = prefs.getString('efir_business_name') ?? '';
      _description.text = prefs.getString('efir_business_description') ?? '';
    } catch (error) {
      debugPrint('Business workspace restore failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveCompany() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('efir_business_name', _companyName.text.trim());
    await prefs.setString(
      'efir_business_description', _description.text.trim(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Черновик профиля компании сохранён на устройстве'),
    ));
  }

  Future<void> _createCampaign() async {
    _campaignName.clear();
    _campaignGoal.clear();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новая кампания', style: TextStyle(
          color: ink, fontSize: 14, fontWeight: FontWeight.w700,
        )),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _campaignName,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Название кампании'),
            ),
            TextField(
              controller: _campaignGoal,
              maxLines: 3,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Цель и описание'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Отмена', style: TextStyle(color: muted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Сохранить', style: TextStyle(color: teal)),
          ),
        ],
      ),
    );
    if (confirmed != true || _campaignName.text.trim().isEmpty) return;
    _drafts.insert(0, {
      'title': _campaignName.text.trim(),
      'goal': _campaignGoal.text.trim(),
      'createdAt': DateTime.now().toIso8601String(),
      'status': 'Черновик',
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_drafts));
    if (mounted) setState(() {});
  }

  Widget _sectionCard(String title, String subtitle, Widget child) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CardSurface(padding: const EdgeInsets.all(13), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(
              color: ink, fontSize: 11, fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(
              color: muted, fontSize: 9, height: 1.35,
            )),
            const SizedBox(height: 10),
            child,
          ],
        )),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Кабинет компании', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: teal))
      : ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _sectionCard(
            'ПРОФИЛЬ ОРГАНИЗАЦИИ',
            'Черновик сведений о компании хранится только на этом устройстве.',
            Column(children: [
              TextField(
                controller: _companyName,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Название компании'),
              ),
              TextField(
                controller: _description,
                maxLines: 3,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Описание деятельности'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saveCompany,
                  child: Text('Сохранить черновик', style: TextStyle(color: teal)),
                ),
              ),
            ]),
          ),
          _sectionCard(
            'КОМАНДА И ДОСТУПЫ',
            'Приглашения сотрудников и назначение полномочий появятся после подключения авторизации и серверной модели ролей.',
            Row(children: [
              Glyph('group', color: muted, size: 17),
              const SizedBox(width: 8),
              Expanded(child: Text(
                'Управление участниками пока недоступно',
                style: TextStyle(color: muted, fontSize: 9),
              )),
            ]),
          ),
          _sectionCard(
            'РЕКЛАМНЫЕ КАМПАНИИ',
            'Подготовьте описание кампании. Создание заявки не запускает рекламу и не списывает деньги.',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              OutlinedButton.icon(
                onPressed: _createCampaign,
                icon: Glyph('plus', color: teal, size: 15),
                label: Text('Создать черновик кампании', style: TextStyle(
                  color: teal, fontSize: 10,
                )),
              ),
              const SizedBox(height: 6),
              if (_drafts.isEmpty)
                Text('Черновиков пока нет.', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              ..._drafts.map((draft) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Glyph('compose', color: teal, size: 16),
                title: Text(
                  (draft['title'] ?? 'Без названия').toString(),
                  style: TextStyle(color: ink, fontSize: 10),
                ),
                subtitle: Text('Черновик · не опубликовано', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              )),
            ]),
          ),
        ],
      ),
  );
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
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
   if(!saved)throw StateError('Studio draft was not saved');
   if(mounted)setState((){});
  } catch(error) {
   drafts.remove(draft);
   debugPrint('Эфир studio draft save failed: $error');
   if(mounted) {
    setState((){});
    ScaffoldMessenger.of(context).showSnackBar(
     const SnackBar(content:Text('Не удалось сохранить черновик. Попробуйте ещё раз.')),
    );
   }
  }
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)Padding(padding:EdgeInsets.only(top:20),child:Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    SizedBox(height:5),Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
    Row(children:[Glyph('info',color:teal,size:17),SizedBox(width:8),Expanded(child:Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    SizedBox(height:5),Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир module settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  final previous=values[key]!;
  setState(()=>values[key]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_'+key,v);
   if(!saved)throw StateError('Module preference was not saved');
  } catch(error) {
   debugPrint('Эфир module setting save failed: $error');
   if(mounted)setState(()=>values[key]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку.')));
  }
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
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
   Padding(padding:EdgeInsets.only(top:12),child:Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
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
        SnackBar(content:Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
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
  @override
Widget build(BuildContext c) => Scaffold(
 appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,28),children:[
  CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:5),leading:CircleAvatar(radius:25,backgroundColor:tile,child:Glyph('user',color:teal,size:22)),title:Text('Мой профиль',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),subtitle:Text('Имя, фотография и информация о себе',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:15),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirAccountSettingsPage())))),
  const SizedBox(height:16),
  Section('АККАУНТ'),
  _settingsLink(c,'lock','Конфиденциальность и безопасность','Код-пароль, доступ и защита приложения',const EfirSecuritySettingsPage()),
  _settingsLink(c,'bell','Уведомления и звуки','Личные сообщения, группы и системные сигналы',const EfirNotificationSettingsPage()),
  Section('НАСТРОЙКИ ПРИЛОЖЕНИЯ'),
  _settingsLink(c,'chat','Настройки чатов','Список, оформление сообщений, медиа и поведение',const EfirChatSettingsPage()),
  _settingsLink(c,'download','Данные и память','Использование хранилища и очистка временных файлов',const EfirStorageSettingsPage()),
  _settingsLink(c,'palette','Оформление','Тема, цветовой акцент, обои и параметры интерфейса',const EfirAppearanceSettingsPage()),
  Section('ВОСПРОИЗВЕДЕНИЕ'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('eq',color:teal,size:18),title:Text('Громкость музыки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Отдельная громкость аудиоплеера',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(_,snap)=>Slider(value:(snap.data??1).clamp(0,1).toDouble(),onChanged:(v){widget.audio.setVolume(v);unawaited(_saveEfirMusicVolume(v));},activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Готово',style:TextStyle(color:teal)))])))),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('clock',color:teal,size:18),title:Text('Таймер сна',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Остановка музыки: $efirSleepLabel',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[...[15,30,45,60,90].map((m)=>ListTile(title:Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);})),ListTile(title:Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})]))))),
  Section('СИСТЕМА'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('download',color:teal,size:18),title:Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Обновление приложения',style:TextStyle(color:muted,fontSize:9)),trailing:_checkingUpdates?SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Glyph('chevron',color:muted,size:14),onTap:_checkingUpdates?null:_checkUpdates)),
  const SizedBox(height:14),Center(child:Text('Эфир · настройки устройства',style:TextStyle(color:muted,fontSize:9)))
 ]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged),
);
}

class EfirAppearanceSettingsPage extends StatefulWidget {
 const EfirAppearanceSettingsPage({super.key});
 @override State<EfirAppearanceSettingsPage> createState()=>_EfirAppearanceSettingsPageState();
}
class _EfirAppearanceSettingsPageState extends State<EfirAppearanceSettingsPage> {
 Future<void> _chooseWallpaper() async {
  final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
  if(result==null||result.files.single.path==null)return;
  final source=File(result.files.single.path!);
  final directory=await getApplicationDocumentsDirectory();
  final folder=Directory('${directory.path}/wallpapers');
  await folder.create(recursive:true);
  final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
  final saved=await source.copy('${folder.path}/efir_wallpaper${ext}');
  wallpaperPath=saved.path;
  await saveAppearance();
  if(mounted)setState((){});
 }
 Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Row(children:[Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text(value,style:TextStyle(color:muted,fontSize:9))]),
  Slider(value:v.clamp(min,max),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
 ]);
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Оформление',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Section('ТЕМА ОФОРМЛЕНИЯ'),
   CardSurface(child:Column(children:List.generate(themeNames.length,(i)=>RadioListTile<int>(
    dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:i,groupValue:selectedTheme,
    title:Text(themeNames[i],style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),
    subtitle:Text(i==0?'Светлая тема в стиле Telegram':'Тёмная тема в стиле Telegram',style:TextStyle(color:muted,fontSize:9)),
    onChanged:(v)async{if(v==null)return;applyPalette(v,selectedAccent);await savePalette();if(mounted)setState((){});},
   )))),
   Section('ЦВЕТОВОЙ АКЦЕНТ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(14),child:Wrap(spacing:14,runSpacing:14,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()async{applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});},
    child:Container(width:34,height:34,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?const Icon(Icons.check,color:Colors.white,size:17):null),
   ))))),
   Section('ОБОИ ЧАТОВ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Фон переписки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:10),
    GridView.builder(
     shrinkWrap:true,
     physics:const NeverScrollableScrollPhysics(),
     itemCount:chatWallpaperGradients.length,
     gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:3,mainAxisSpacing:9,crossAxisSpacing:9,childAspectRatio:1.22),
     itemBuilder:(context,i)=>GestureDetector(
      onTap:()async{chatWallpaperPreset=i;await saveAppearance();if(mounted)setState((){});},
      child:ClipRRect(
       borderRadius:BorderRadius.circular(9),
       child:Stack(fit:StackFit.expand,children:[
        DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:chatWallpaperGradients[i]))),
        CustomPaint(painter:ChatWallpaperPatternPainter(dark:i==1||i==2||i==3||i==4||i==5||i==6||i==7||i==9,preset:i)),
        if(chatWallpaperPreset==i)Container(decoration:BoxDecoration(border:Border.all(color:teal,width:3),borderRadius:BorderRadius.circular(9)),child:const Align(alignment:Alignment.topRight,child:Padding(padding:EdgeInsets.all(4),child:Icon(Icons.check_circle,color:Colors.white,size:16)))),
        Positioned(left:5,bottom:4,child:Text((i+1).toString(),style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700,shadows:[Shadow(color:Colors.black54,blurRadius:3)]))),
       ]),
      ),
     ),
    ),
    const SizedBox(height:8),
    Text('10 вариантов узоров для переписки. Выбор сохраняется и применяется ко всем локальным чатам.',style:TextStyle(color:muted,fontSize:9,height:1.35)),
   ]))),
   Section('ОБОИ И ИНТЕРФЕЙС'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.file(File(wallpaperPath!),height:120,width:double.infinity,fit:BoxFit.cover)),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('image',color:teal,size:18),title:Text('Собственные обои',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text(wallpaperPath==null?'Используется фон выбранной темы':'Изображение сохранено на устройстве',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseWallpaper),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{wallpaperPath=null;await saveAppearance();if(mounted)setState((){});},child:Text('Убрать обои',style:TextStyle(color:muted,fontSize:10)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ]))),
   const SizedBox(height:12),
   OutlinedButton.icon(onPressed:()async{applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;chatWallpaperPreset=0;interfaceTextScale=1;cardCornerRadius=12;await savePalette();await saveAppearance();if(mounted)setState((){});},icon:Glyph('refresh',color:teal,size:15),label:Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
  ]),
 );
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);


class EfirChatSettingsPage extends StatefulWidget {
 const EfirChatSettingsPage({super.key});
 @override State<EfirChatSettingsPage> createState()=>_EfirChatSettingsPageState();
}

class _EfirChatSettingsPageState extends State<EfirChatSettingsPage> {
 final Map<String,bool> switches = {
  'night_theme': false,
  'day_theme': false,
  'in_app_browser': true,
  'animations': true,
  'stickers_emoji': true,
  'media_swipe': true,
  'proximity_listen': false,
  'proximity_record': false,
  'pause_recording': true,
  'pause_media': false,
  'microphone': true,
  'direct_share': true,
  'adult_content': false,
  'send_enter': false,
  'message_preview': true,
 };
 String chatRows='Двухстрочный';
 String swipeAction='Архивировать';
 String distance='Километры';
 double messageTextSize=1.0;
 String wallpaperMode='По умолчанию';
 int chatNameColor=0;
 int chatThemeColor=0;
 double bubbleRadius=12;
 bool loading=true;
 // Serialize preference writes so rapid setting changes cannot be persisted
 // out of order when the user taps a switch repeatedly.
 Future<void> _settingsWriteQueue=Future<void>.value();
 final Map<String,int> _switchRevisions=<String,int>{};

 Future<void> _enqueueSettingsWrite(String key,Future<void> Function(SharedPreferences) action) {
  final next=_settingsWriteQueue.then((_) async {
   final prefs=await SharedPreferences.getInstance();
   await action(prefs);
  });
  _settingsWriteQueue=next.catchError((Object error,StackTrace stack){
   debugPrint('Эфир chat setting "$key" save failed: $error\\n$stack');
  });
  return _settingsWriteQueue;
 }

 T _readChatPreference<T>(SharedPreferences prefs,String key,T fallback,T? Function() read) {
  try { return read() ?? fallback; }
  catch(error) {
   debugPrint('Эфир chat setting "$key" is invalid; using default: $error');
   return fallback;
  }
 }

 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in switches.keys){
    switches[k]=_readChatPreference<bool>(p,k,switches[k]!,()=>p.getBool('efir_chat_global_'+k));
   }
   final savedRows=_readChatPreference<String>(p,'rows',chatRows,()=>p.getString('efir_chat_global_rows'));
   chatRows=['Однострочный','Двухстрочный','Трёхстрочный'].contains(savedRows)?savedRows:'Двухстрочный';
   final savedSwipe=_readChatPreference<String>(p,'swipe',swipeAction,()=>p.getString('efir_chat_global_swipe'));
   swipeAction=['Архивировать','Удалить','Закрепить','Отключить уведомления'].contains(savedSwipe)?savedSwipe:'Архивировать';
   final savedDistance=_readChatPreference<String>(p,'distance',distance,()=>p.getString('efir_chat_global_distance'));
   distance=['Километры','Мили'].contains(savedDistance)?savedDistance:'Километры';
   messageTextSize=_readChatPreference<double>(p,'text_size',messageTextSize,()=>p.getDouble('efir_chat_global_text_size')).clamp(.8,1.5).toDouble();
   final savedWallpaper=_readChatPreference<String>(p,'wallpaper',wallpaperMode,()=>p.getString('efir_chat_global_wallpaper'));
   wallpaperMode=['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'].contains(savedWallpaper)?savedWallpaper:'По умолчанию';
   chatNameColor=_readChatPreference<int>(p,'name_color',chatNameColor,()=>p.getInt('efir_chat_global_name_color')).clamp(0,accentColors.length-1).toInt();
   chatThemeColor=_readChatPreference<int>(p,'theme_color',chatThemeColor,()=>p.getInt('efir_chat_global_theme_color')).clamp(0,accentColors.length-1).toInt();
   bubbleRadius=_readChatPreference<double>(p,'bubble_radius',bubbleRadius,()=>p.getDouble('efir_chat_global_bubble_radius')).clamp(4,24).toDouble();
  } catch(error,stack) {
   debugPrint('Эфир chat settings load failed: $error\\n$stack');
  } finally {
   if(mounted)setState(()=>loading=false);
  }
 }
 Future<void> _toggle(String k,bool v) async {
  // Day and night chat themes are mutually exclusive.
  final revision=(_switchRevisions[k]??0)+1;
  _switchRevisions[k]=revision;
  setState((){
   switches[k]=v;
   if(v && k=='night_theme') switches['day_theme']=false;
   if(v && k=='day_theme') switches['night_theme']=false;
  });
  await _enqueueSettingsWrite(k,(p) async {
   if(_switchRevisions[k]!=revision)return;
   await p.setBool('efir_chat_global_'+k,v);
   if(v && k=='night_theme') await p.setBool('efir_chat_global_day_theme',false);
   if(v && k=='day_theme') await p.setBool('efir_chat_global_night_theme',false);
   if(k=='message_preview') await p.setBool('efir_chat_global_message_preview',v);
  });
 }
 Future<void> _saveString(String k,String v) async {
  setState((){
   if(k=='rows')chatRows=v;
   if(k=='swipe')swipeAction=v;
   if(k=='distance')distance=v;
   if(k=='wallpaper')wallpaperMode=v;
  });
  await _enqueueSettingsWrite(k,(p) async {
   await p.setString('efir_chat_global_'+k,v);
  });
 }
 Future<void> _saveTextSize(double v) async {
  setState(()=>messageTextSize=v);
  await _enqueueSettingsWrite('text_size',(p) async {
   await p.setDouble('efir_chat_global_text_size',v);
  });
 }
 Future<void> _saveChatColor(String key,int v) async {
  setState((){if(key=='name_color')chatNameColor=v;else chatThemeColor=v;});
  await _enqueueSettingsWrite(key,(p) async {
   await p.setInt('efir_chat_global_'+key,v);
  });
 }
 Future<void> _saveBubbleRadius(double v) async {
  setState(()=>bubbleRadius=v);
  await _enqueueSettingsWrite('bubble_radius',(p) async {
   await p.setDouble('efir_chat_global_bubble_radius',v);
  });
 }
 Widget _colorChoices(String title,int selected,String key)=>Padding(
  padding:const EdgeInsets.fromLTRB(10,10,10,12),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
   const SizedBox(height:10),
   Wrap(spacing:12,runSpacing:10,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()=>_saveChatColor(key,i),
    child:Container(width:27,height:27,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selected==i?ink:line,width:selected==i?2.5:1)),
     child:selected==i?const Icon(Icons.check,color:Colors.white,size:14):null),
   ))),
  ]),
 );
 Widget _section(String title)=>Padding(
  padding:const EdgeInsets.fromLTRB(2,18,2,7),
  child:Text(title.toUpperCase(),style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w600,letterSpacing:.35)),
 );
 Widget _switch(String key,String title,{String? subtitle})=>SwitchListTile(
  dense:false,contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:3),
  activeThumbColor:teal,value:switches[key]??false,onChanged:(v)=>_toggle(key,v),
  title:Text(title,style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w500)),
  subtitle:subtitle==null?null:Text(subtitle,style:TextStyle(color:muted,fontSize:12,height:1.3)),
 );
 Widget _choice(String title,String value,List<String> options,String key)=>ListTile(
  dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),
  title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
  subtitle:Text(value,style:TextStyle(color:muted,fontSize:9)),
  trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>showModalBottomSheet(context:context,backgroundColor:surface,
   shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(16))),
   builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    Padding(padding:const EdgeInsets.all(14),child:Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),
    ...options.map((v)=>ListTile(dense:true,title:Text(v,style:TextStyle(color:ink,fontSize:14)),trailing:value==v?Glyph('check',color:teal,size:16):null,onTap:(){_saveString(key,v);Navigator.pop(ctx);})),
   ]))),
 );
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,
   leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),
   title:Text('Настройки чатов',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(
   padding:const EdgeInsets.fromLTRB(16,6,16,24),
   children:[
    _section('Список чатов'),
    CardSurface(child:Column(children:[
     _choice('Количество строк в чате',chatRows,['Двухстрочный','Трёхстрочный'],'rows'),
     Divider(height:1,color:line),
     _choice('Смахивание влево',swipeAction,['Архивировать','Удалить','Закрепить','Отключить уведомления'],'swipe'),
     Divider(height:1,color:line),
     _switch('night_theme','Смена темы ночью',subtitle:'Автоматически переключать оформление в ночное время'),
     _switch('in_app_browser','Встроенный браузер',subtitle:'Открывать ссылки внутри приложения'),
     _switch('animations','Анимации',subtitle:'Настройки анимации и экономии заряда'),
     _switch('stickers_emoji','Стикеры и эмодзи',subtitle:'Управление панелью эмодзи и реакциями'),
    ])),
    _section('Медиафайлы и звук'),
    CardSurface(child:Column(children:[
     _switch('media_swipe','Листать медиафайлы по нажатию',subtitle:'Переключать фото нажатием у края экрана'),
     _switch('proximity_listen','Поднести и слушать',subtitle:'Переключать звук на верхний динамик при поднесении телефона'),
     _switch('proximity_record','Поднести и говорить',subtitle:'Записывать голосовое сообщение при поднесении телефона'),
     _switch('pause_recording','Пауза музыки при записи',subtitle:'Приостанавливать воспроизведение во время записи видеосообщения'),
     _switch('pause_media','Пауза музыки при запуске медиа',subtitle:'Приостанавливать музыку при воспроизведении медиа'),
     _switch('microphone','Микрофон',subtitle:'Записывать звук с микрофона при съёмке видео'),
    ])),
    _section('Прочие настройки'),
    CardSurface(child:Column(children:[
     _switch('direct_share','Direct Share',subtitle:'Показывать недавние чаты в системном меню отправки'),
     _switch('adult_content','Показ материалов 18+',subtitle:'Не скрывать материалы, предназначенные только для взрослых'),
     _switch('send_enter','Отправка по Enter',subtitle:'Отправлять сообщение нажатием Enter вместо переноса строки'),
     _choice('Мера расстояния',distance,['Километры','Мили'],'distance'),
    ])),
    _section('Внешний вид переписки'),
    CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Padding(padding:const EdgeInsets.fromLTRB(10,12,10,0),child:Row(children:[
      Expanded(child:Text('Размер текста сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),
      Text('${(messageTextSize*100).round()}%',style:TextStyle(color:muted,fontSize:9)),
     ])),
     Slider(value:messageTextSize.clamp(.8,1.5),min:.8,max:1.5,divisions:14,activeColor:teal,inactiveColor:line,onChanged:_saveTextSize),
     _switch('message_preview','Предварительный просмотр сообщений'),
     _choice('Обои чатов',wallpaperMode,['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'],'wallpaper'),
     Divider(height:1,color:line),
     _colorChoices('Цвет имени',chatNameColor,'name_color'),
     Divider(height:1,color:line),
     _colorChoices('Цветовая тема',chatThemeColor,'theme_color'),
     _switch('day_theme','Переключение на дневную тему'),
     ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      title: Text('Настройки темы', style: TextStyle(color: ink, fontSize: 11)),
      trailing: Glyph('chevron', color: muted, size: 14),
      onTap: () {
       showModalBottomSheet<void>(
        context: context,
        backgroundColor: surface,
        builder: (ctx) => SafeArea(
         child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
           mainAxisSize: MainAxisSize.min,
           children: [
            Text('Настройки темы', style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Цветовая тема и цвет имени задаются выше.', style: TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 8),
            TextButton(
             onPressed: () => Navigator.pop(ctx),
             child: Text('Готово', style: TextStyle(color: teal)),
            ),
           ],
          ),
         ),
        ),
       );
      },
     ),
     Padding(padding:const EdgeInsets.fromLTRB(10,10,10,0),child:Row(children:[Expanded(child:Text('Углы блоков сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text('${bubbleRadius.round()} px',style:TextStyle(color:muted,fontSize:9))])),
     Slider(value:bubbleRadius.clamp(4,24),min:4,max:24,divisions:20,activeColor:teal,inactiveColor:line,onChanged:_saveBubbleRadius),
    ])),
    Padding(padding:const EdgeInsets.only(top:12),child:Text('Выбранные параметры сохраняются на этом устройстве.',style:TextStyle(color:muted,fontSize:9))),
   ],
  ),
 );
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const SizedBox(height:12),SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 bool lockEnabled=false,hasPin=false,biometricAvailable=false,loading=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}
  final pin=await efirSecureStorage.read(key:'efir_app_pin');
  lockEnabled=(p.getBool('efir_app_lock_enabled')??false)&&pin!=null&&pin.isNotEmpty;
  hasPin=pin!=null&&pin.isNotEmpty;efirAppLockState.value=lockEnabled;
  try{biometricAvailable=await efirLocalAuth.isDeviceSupported();}catch(_){}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Future<void> _setupPin()async{
  final one=TextEditingController(),two=TextEditingController();
  final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Настроить PIN-код',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),content:Column(mainAxisSize:MainAxisSize.min,children:[
   Text('Придумай код из 4–6 цифр. Он будет храниться в зашифрованном хранилище устройства.',style:TextStyle(color:muted,fontSize:10)),
   const SizedBox(height:12),TextField(controller:one,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Новый PIN-код',counterText:'')),
   TextField(controller:two,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Повтори PIN-код',counterText:'')),
  ]),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),FilledButton(onPressed:(){if(one.text.length<4||one.text.length>6||one.text!=two.text){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Коды не совпадают или имеют неверную длину')));return;}Navigator.pop(d,true);},style:FilledButton.styleFrom(backgroundColor:teal),child:const Text('Сохранить'))]));
  if(result==true){
   try{await efirSecureStorage.write(key:'efir_app_pin',value:one.text);final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',true);efirAppLockState.value=true;if(mounted)setState((){hasPin=true;lockEnabled=true;});}
   catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить PIN в защищённом хранилище')));}
  }
  one.dispose();two.dispose();
 }
 Future<void> _disableLock()async{
  final pin=TextEditingController();
  final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Отключить блокировку',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:pin,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Текущий PIN-код',counterText:'')),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:Text('Продолжить',style:TextStyle(color:teal))) ]));
  if(ok==true){final saved=await efirSecureStorage.read(key:'efir_app_pin');if(saved==pin.text){await efirSecureStorage.delete(key:'efir_app_pin');final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',false);efirAppLockState.value=false;if(mounted)setState((){hasPin=false;lockEnabled=false;});}else if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Неверный PIN-код')));}}
  pin.dispose();
 }
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),if(lockEnabled)Icon(Icons.verified_user_outlined,color:teal,size:17)]),
   const SizedBox(height:5),Text(loading?'Проверяем защищённое хранилище…':lockEnabled?'PIN-код включён. При возвращении в приложение потребуется разблокировка.': 'Блокировка выключена. Включение не затрагивает музыку, переписки и настройки.',style:TextStyle(color:muted,fontSize:9,height:1.45)),
   const SizedBox(height:10),SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:loading?null:lockEnabled?_disableLock:_setupPin,icon:Icon(lockEnabled?Icons.lock_open_outlined:Icons.lock_outline,color:teal,size:16),label:Text(loading?'Подождите':lockEnabled?'Отключить блокировку':hasPin?'Включить блокировку':'Настроить PIN-код',style:TextStyle(color:teal,fontSize:10)))),
   if(biometricAvailable)Padding(padding:const EdgeInsets.only(top:4),child:Text('Можно разблокировать через биометрию или системный PIN-код телефона.',style:TextStyle(color:muted,fontSize:8.5)))
  ]))),
  Section('ВАЖНО'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('PIN хранится через Android Keystore в зашифрованном хранилище. Биометрия проверяется системным механизмом Android. Это локальная защита устройства; серверная авторизация и сквозное шифрование переписки требуют отдельного этапа.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир notification settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String k,bool v) async {
  final previous=values[k]!;
  setState(()=>values[k]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_notif_'+k,v);
   if(!saved)throw StateError('Notification preference was not saved');
  } catch(error) {
   debugPrint('Эфир notification setting save failed: $error');
   if(mounted)setState(()=>values[k]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку уведомлений.')));
  }
 }
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   Padding(padding:const EdgeInsets.only(top:12),child:Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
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
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final Map<String,Map<String,dynamic>> listeningStats;final ValueChanged<int> onPlay;final ValueChanged<String> onPlayPlaylist;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.listeningStats,required this.onPlay,required this.onPlayPlaylist,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[Padding(padding:EdgeInsets.all(16),child:Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();final playlistSeconds=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0));final playlistPlays=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['plays'] as int? ?? 0));
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),SizedBox(height:8),Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),SizedBox(height:4),Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover(widget.tracks.firstWhere((t)=>e.value.contains(t.path),orElse:()=>Track('', '')).artworkPath??'assets/chill_morning.jpg',size:48,radius:8),title:Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:Text('${e.value.length} треков · ${e.value.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0))~/60} мин прослушивания',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)Padding(padding:EdgeInsets.all(18),child:Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[Expanded(child:Text('${items.length} треков · ${(playlistSeconds/3600).floor()} ч ${((playlistSeconds%3600)/60).floor()} мин · $playlistPlays запусков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:items.isEmpty?null:()=>widget.onPlayPlaylist(name!),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:10))),TextButton(onPressed:_addTrack,child:Text('Добавить',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)Padding(padding:EdgeInsets.all(20),child:Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final Map<String,Map<String,dynamic>> listeningStats;final Map<String,String> trackGenres;final Future<void> Function(String,String?) onSetGenre;final ValueChanged<int> onPlay;final ValueChanged<List<Track>> onPlayCollection;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.listeningStats,required this.trackGenres,required this.onSetGenre,required this.onPlay,required this.onPlayCollection,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();String? selectedGenre;static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Классика','Relax','Подкаст'];
 List<String> get _availableGenres=>(<String>{...tags,...widget.trackGenres.values}).toList()..sort();
  Future<void> _chooseGenre(Track track) async {final value=await showModalBottomSheet<String?>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(context)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[Padding(padding:EdgeInsets.all(16),child:Text('Жанр: ${track.title}',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),..._availableGenres.map((tag)=>ListTile(dense:true,title:Text(tag,style:TextStyle(color:ink,fontSize:11)),trailing:widget.trackGenres[track.path]==tag?Icon(Icons.check,color:teal,size:18):null,onTap:()=>Navigator.pop(context,tag))),ListTile(dense:true,title:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)),onTap:()=>Navigator.pop(context,'__none__'))])));if(value!=null)await widget.onSetGenre(track.path,value=='__none__'?null:value);}
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){
  final q=input.text.trim().toLowerCase();
  final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)&&(selectedGenre==null||widget.trackGenres[e.value.path]==selectedGenre)).toList();
  final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
  final genreTracks=widget.tracks.where((t)=>widget.trackGenres[t.path]==selectedGenre).toList();
  final totalSeconds=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['seconds'] as int? ?? 0));
  final totalPlays=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['plays'] as int? ?? 0));
  final topTracks=widget.tracks.where((t)=>widget.listeningStats.containsKey(t.path)).toList()..sort((a,b)=>(widget.listeningStats[b.path]?['seconds'] as int? ?? 0).compareTo(widget.listeningStats[a.path]?['seconds'] as int? ?? 0));

 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Статистика прослушивания'),
  Container(padding:EdgeInsets.all(14),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(16),border:Border.all(color:line.withOpacity(.7))),child:Row(children:[
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${(totalSeconds/3600).floor()} ч ${((totalSeconds%3600)/60).floor()} мин',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Время прослушивания',style:TextStyle(color:muted,fontSize:9))])),
   Container(width:1,height:32,color:line),
   Expanded(child:Padding(padding:EdgeInsets.only(left:14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$totalPlays',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Запусков треков',style:TextStyle(color:muted,fontSize:9))])))
  ])),
  Section('Чаще всего слушали'),
  if(topTracks.isEmpty)Padding(padding:EdgeInsets.all(10),child:Text('Статистика появится по мере прослушивания музыки.',style:TextStyle(color:muted,fontSize:10))) else ...topTracks.take(5).map((t)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(t.artworkPath??'assets/mountain_cover.jpg',size:34),title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('${((widget.listeningStats[t.path]?['seconds'] as int? ?? 0)/60).floor()} мин · ${widget.listeningStats[t.path]?['plays']??0} запусков',style:TextStyle(color:muted,fontSize:9)),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)))),
  Section('Жанровая статистика'),
  ..._availableGenres.map((genre){final genrePaths=widget.trackGenres.entries.where((e)=>e.value==genre).map((e)=>e.key).toSet();final seconds=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0));final plays=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['plays'] as int? ?? 0));final count=genrePaths.length;return count==0?const SizedBox.shrink():Padding(padding:EdgeInsets.only(bottom:7),child:InkWell(onTap:()=>setState(()=>selectedGenre=selectedGenre==genre?null:genre),borderRadius:BorderRadius.circular(12),child:Container(padding:EdgeInsets.symmetric(horizontal:11,vertical:9),decoration:BoxDecoration(color:selectedGenre==genre?teal.withOpacity(.14):tile,borderRadius:BorderRadius.circular(12)),child:Row(children:[Expanded(child:Text(genre,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),Text('$count тр. · ${(seconds/60).floor()} мин · $plays запусков',style:TextStyle(color:muted,fontSize:9))]))));}),
  Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:_availableGenres.map((s)=>ActionChip(label:Text(s,style:TextStyle(color:selectedGenre==s?Colors.white:ink,fontSize:9)),backgroundColor:selectedGenre==s?teal:tile,side:BorderSide.none,onPressed:(){setState(()=>selectedGenre=selectedGenre==s?null:s);})).toList()),if(selectedGenre!=null)...[Row(children:[Expanded(child:Section('Жанр: $selectedGenre')),TextButton(onPressed:()=>setState(()=>selectedGenre=null),child:Text('Сбросить',style:TextStyle(color:teal,fontSize:9)))]),if(genreTracks.isEmpty)Text('В этом жанре пока нет треков. Назначь жанр через результаты поиска.',style:TextStyle(color:muted,fontSize:10)) else ...genreTracks.map((t)=>ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('play',color:teal,size:14),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)),onLongPress:()=>_chooseGenre(t)))],
 Row(children:[Expanded(child:Section('Недавно слушали')),if(recent.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(recent.map((i)=>widget.tracks[i]).toList()),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),if(recent.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/chill_morning.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('Прослушиваний: ${widget.listeningStats[widget.tracks[i].path]?['plays']??0} · ${((widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0)/60).floor()} мин.',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 ValueListenableBuilder<int>(valueListenable:efirFavoritesRevision,builder:(context,revision,_){
  final favoriteEntries=widget.tracks.asMap().entries.where((entry)=>widget.favorites.contains(entry.value.path)).take(8).toList();
  final favoriteTracks=widget.tracks.where((track)=>widget.favorites.contains(track.path)).toList();
  return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Section('Избранное')),if(favoriteTracks.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(favoriteTracks),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),
   if(favoriteEntries.isEmpty)Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10))
   else ...favoriteEntries.map((entry)=>ListTile(dense:true,title:Text(entry.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(entry.key))),
  ]);
 }),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover(e.value.artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text(widget.trackGenres[e.value.path]??'Жанр не задан',style:TextStyle(color:muted,fontSize:9)),trailing:PopupMenuButton<String>(icon:Glyph('more',color:muted,size:15),color:surface,onSelected:(value)=>widget.onSetGenre(e.value.path,value=='__none__'?null:value),itemBuilder:(_)=>[..._availableGenres.map((tag)=>PopupMenuItem(value:tag,child:Text(tag,style:TextStyle(color:ink,fontSize:11)))),PopupMenuItem(value:'__none__',child:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)))]),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),SizedBox(height:13),
  Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),SizedBox(height:15),
  Row(children:[Text('12:34',style:TextStyle(color:ink,fontSize:9)),Expanded(child:Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
},multiLine:true).firstMatch(message);
        if(match==null)continue;
        final file=File(match.group(1)!.trim()).absolute;
        if(file.parent.path==mediaDir.path&&await file.exists()) {
          try { await file.delete(); }
          catch(error) { debugPrint('Эфир deleted chat attachment cleanup failed: $error'); }
        }
      }
    } catch(error) {
      debugPrint('Эфир chat media cleanup failed: $error');
    }
    setState(() {
      chats.remove(name);
      unreadCounts.remove(name);
      groupMembers.remove(name);
      _archivedChats.remove(name);
      _pinnedChats.remove(name);
      _mutedChats.remove(name);
    });
    await _saveChats();
    try {
      final prefs=await SharedPreferences.getInstance();
      final settingsKey='efir_chat_settings_v2_'+base64Url.encode(utf8.encode(name)).replaceAll('=', '');
      final legacySettingsKey='efir_chat_settings_${name.hashCode}';
      await prefs.remove(settingsKey+'_pin');
      await prefs.remove(settingsKey+'_reactions');
      await prefs.remove(settingsKey+'_muted');
      await prefs.remove(settingsKey+'_compact');
      await prefs.remove(legacySettingsKey+'_pin');
      await prefs.remove(legacySettingsKey+'_reactions');
      await prefs.remove(legacySettingsKey+'_muted');
      await prefs.remove(legacySettingsKey+'_compact');
    } catch(error) {
      debugPrint('Эфир deleted chat settings cleanup failed: $error');
    }
  }

  Future<void> _showArchivedChats() async {
    await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(sheet)=>StatefulBuilder(builder:(sheet,refresh)=>SafeArea(child:Padding(
      padding:const EdgeInsets.fromLTRB(14,12,14,18),child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
        Text('Архив чатов',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
        if(_archivedChats.isEmpty)Padding(padding:const EdgeInsets.all(18),child:Text('Архив пуст.',style:TextStyle(color:muted,fontSize:10)))
        else ..._archivedChats.where(chats.containsKey).toList().map((name)=>ListTile(
          dense:true,
          leading:UserAvatar(label:name,radius:17,group:groupMembers.containsKey(name)),
          title:Text(name,style:TextStyle(color:ink,fontSize:11)),
          subtitle:Text(chats[name]!.isEmpty?'Нет сообщений':chats[name]!.last,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:9)),
          trailing:Row(mainAxisSize:MainAxisSize.min,children:[
            if((unreadCounts[name]??0)>0)Container(padding:const EdgeInsets.symmetric(horizontal:6,vertical:3),decoration:BoxDecoration(color:teal,borderRadius:BorderRadius.circular(10)),child:Text('${unreadCounts[name]}',style:const TextStyle(color:Colors.white,fontSize:8))),
            TextButton(onPressed:()async{setState(()=>_archivedChats.remove(name));await _saveChats();refresh((){});},child:Text('Вернуть',style:TextStyle(color:teal,fontSize:10))),
          ]),
          onTap:()async{
            setState(()=>_archivedChats.remove(name));
            await _saveChats();
            if(!mounted)return;
            Navigator.pop(sheet);
            openChat(name);
          },
        )),
      ]),
    ))));
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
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
        onArchive: () { setState(() => _archivedChats.add(name)); _saveChats(); Navigator.pop(context); },
      ),
    ));
  }

  Future<void> _newChat() async {
    final input = TextEditingController();
    final name = await showDialog<String>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новый чат', style: TextStyle(color: ink, fontSize: 14)),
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
          TextButton(onPressed: () => Navigator.pop(dialogContext), child: Text('Отмена', style: TextStyle(color: muted))),
          TextButton(onPressed: () => Navigator.pop(dialogContext, input.text.trim()), child: Text('Создать', style: TextStyle(color: teal))),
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
      backgroundColor:surface,title:Text('Новая группа',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
      content:SizedBox(width:double.maxFinite,child:Column(mainAxisSize:MainAxisSize.min,children:[
        TextField(controller:nameController,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(hintText:'Название группы',hintStyle:TextStyle(color:muted,fontSize:10))),
        const SizedBox(height:10),Align(alignment:Alignment.centerLeft,child:Text('Добавить участников',style:TextStyle(color:muted,fontSize:10,fontWeight:FontWeight.w700))),
        SizedBox(height:220,child:ListView(children:chats.keys.map((person)=>CheckboxListTile(dense:true,contentPadding:EdgeInsets.zero,activeColor:teal,value:selected.contains(person),title:Text(person,style:TextStyle(color:ink,fontSize:10)),onChanged:(v)=>refresh((){if(v==true)selected.add(person);else selected.remove(person);}))).toList())),
      ])),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,{'name':nameController.text.trim(),'members':selected.toList()}),child:Text('Создать',style:TextStyle(color:teal)))],
    )));
    nameController.dispose();
    if(result==null)return;
    final groupName=(result['name'] as String).trim();
    final members=List<String>.from(result['members'] as List);
    if(groupName.isEmpty){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Укажите название группы.')));return;}
    if(chats.containsKey(groupName)){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Чат с таким названием уже существует.')));return;}
    setState((){chats[groupName]=['Группа создана на этом устройстве.'];groupMembers[groupName]=members;});
    await _saveChats();if(mounted)openChat(groupName);
  }
  List<String> _stories = [];
  Future<void> _loadStories() async {
    try{
      final prefs=await SharedPreferences.getInstance();
      List<String> saved;
      try{saved=prefs.getStringList('efir_story_paths_v1')??[];}
      catch(error){debugPrint('Эфир stories preference: $error');return;}
      final existing=<String>[];
      for(final path in saved){
        if(path.trim().isEmpty)continue;
        try{if(await File(path).exists())existing.add(path);}
        catch(error){debugPrint('Эфир story file check: $error');}
      }
      if(!mounted)return;
      setState(()=>_stories=existing);
    }catch(error){debugPrint('Эфир stories restore: $error');}
  }
  Future<void> _shareStory() async {
    final path=await Navigator.push<String>(context,MaterialPageRoute(builder:(_)=>const CameraStoryPage()));
    if(path==null||!mounted)return;
    final nextStories=List<String>.unmodifiable([..._stories,path]);
    try{
      final prefs=await SharedPreferences.getInstance();
      if(!mounted)return;
      final saved=await prefs.setStringList('efir_story_paths_v1',nextStories);
      if(!saved)throw StateError('История не сохранена в настройках устройства');
      if(!mounted)return;
      setState(()=>_stories=nextStories);
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('История сохранена на устройстве. Для публикации другим пользователям потребуется сервер.')));
    }catch(error){
      debugPrint('Эфир story save: $error');
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить историю.')));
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
        const SnackBar(content: Text('Не удалось открыть меню отправки приглашения.')),
      );
    }
  }

  Future<void> _openPhoneContacts() async {
    try {
      final granted = await FlutterContacts.requestPermission(readonly: true);
      if (!granted) {
        if (mounted) ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Разрешите доступ к контактам, чтобы выбрать знакомых.')),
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
              child: SizedBox(
                height: MediaQuery.of(sheetContext).size.height * .78,
                child: Column(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                    child: Row(children: [
                      Expanded(child: Text('Контакты телефона', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700))),
                      IconButton(onPressed: () => Navigator.pop(sheetContext), icon: Icon(Icons.close, color: muted, size: 19)),
                    ]),
                  ),
                  Padding(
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
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 4, 18, 8),
                    child: Text('Выберите контакт, чтобы добавить его в список чатов.', style: TextStyle(color: muted, fontSize: 9)),
                  ),
                  Expanded(
                    child: visible.isEmpty
                      ? Center(child: Text(phoneContacts.isEmpty ? 'В телефонной книге нет контактов.' : 'Ничего не найдено.', style: TextStyle(color: muted, fontSize: 11)))
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final contact = visible[index];
                            final name = contact.displayName.trim().isEmpty ? 'Контакт' : contact.displayName.trim();
                            final phone = contact.phones.isNotEmpty ? contact.phones.first.number : '';
                            return ListTile(
                              dense: true,
                              leading: CircleAvatar(radius: 19, backgroundColor: tile, child: Glyph('user', color: teal, size: 17)),
                              title: Text(name, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600)),
                              subtitle: Text(phone.isEmpty ? 'Номер не указан' : phone, style: TextStyle(color: muted, fontSize: 9)),
                              trailing: TextButton(
                                onPressed: () {
                                  final chatName = chats.containsKey(name) && phone.isNotEmpty ? '$name · $phone' : name;
                                  setState(() => chats.putIfAbsent(chatName, () => ['Контакт добавлен из телефонной книги. Переписка пока доступна только на этом устройстве.']));
                                  _saveChats();
                                  Navigator.pop(sheetContext);
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Контакт добавлен. Для переписки с другом понадобится подключить сервер.')),
                                  );
                                },
                                child: Text('Добавить', style: TextStyle(color: teal, fontSize: 10, fontWeight: FontWeight.w700)),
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
        const SnackBar(content: Text('Не удалось открыть контакты телефона.')),
      );
    }
  }

  void _onMenuSelected(String value) {
    switch (value) {
      case 'contact': _openPhoneContacts(); break;
      case 'invite': _inviteFriend(); break;
      case 'group': _createGroup(); break;
      case 'new': _newChat(); break;
    }
  }

  Widget _filter(String label, int value) => GestureDetector(
    behavior: HitTestBehavior.opaque,
    onTap: () => setState(() => filter = value),
    child: Container(
      margin: const EdgeInsets.only(right: 19),
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Column(mainAxisSize:MainAxisSize.min,children:[
        Text(label,style:TextStyle(color:filter==value?teal:muted,fontSize:10,fontWeight:filter==value?FontWeight.w700:FontWeight.w500)),
        const SizedBox(height:5),
        AnimatedContainer(duration:const Duration(milliseconds:160),width:filter==value?24:8,height:2,decoration:BoxDecoration(color:filter==value?teal:Colors.transparent,borderRadius:BorderRadius.circular(2))),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final chatOrder = chats.keys.toList();
    final unreadTotal = unreadCounts.values.fold<int>(0,(sum,count)=>sum+count);
    final visibleChats = chats.keys.where((name) {
      if(_archivedChats.contains(name)) return false;
      final isGroup=groupMembers.containsKey(name)||name=='Музыкальный чат'||name=='Relax Music';
      if (filter == 1 && isGroup) return false;
      if (filter == 2 && !isGroup) return false;
      if (filter == 3 && (unreadCounts[name]??0)<=0) return false;
      final last = chats[name]!.isEmpty ? '' : chats[name]!.last;
      return q.isEmpty || name.toLowerCase().contains(q) || last.toLowerCase().contains(q);
    }).toList()..sort((a,b){
      final pinA=_pinnedChats.contains(a),pinB=_pinnedChats.contains(b);
      if(pinA!=pinB)return pinA?-1:1;
      final unreadA=(unreadCounts[a]??0)>0,unreadB=(unreadCounts[b]??0)>0;
      if(unreadA!=unreadB)return unreadA?-1:1;
      return chatOrder.indexOf(a).compareTo(chatOrder.indexOf(b));
    });

    return Stack(
      children: [
        ListView(
          padding: const EdgeInsets.fromLTRB(0, 0, 0, 84),
          children: [
            Padding(padding:const EdgeInsets.fromLTRB(16,10,12,9),child:Row(children:[
              Container(width:34,height:34,decoration:BoxDecoration(color:teal,shape:BoxShape.circle),child:const Icon(Icons.graphic_eq_rounded,color:Colors.white,size:20)),
              const SizedBox(width:10),
              Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
                Text('Эфир',style:TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w800,letterSpacing:-.35)),
                Text('Сообщения и сообщества',style:TextStyle(color:muted,fontSize:9)),
              ])),
              IconButton(tooltip:'Поиск по чатам',onPressed:()=>setState((){_searchOpen=!_searchOpen;if(!_searchOpen){searchController.clear();query='';}}),icon:Icon(_searchOpen?Icons.close_rounded:Icons.search_rounded,color:ink,size:21)),
              PopupMenuButton<String>(tooltip:'Меню чатов',color:surface,onSelected:(v){if(v=='archive')_showArchivedChats();if(v=='group')_createGroup();if(v=='contact')_openPhoneContacts();if(v=='new')_newChat();},itemBuilder:(_)=>[
                PopupMenuItem(value:'archive',child:Row(children:[Icon(Icons.archive_outlined,color:teal,size:17),const SizedBox(width:10),Text('Архив',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'group',child:Row(children:[Icon(Icons.group_add_outlined,color:teal,size:17),const SizedBox(width:10),Text('Новая группа',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'contact',child:Row(children:[Icon(Icons.contacts_outlined,color:teal,size:17),const SizedBox(width:10),Text('Контакты',style:TextStyle(color:ink,fontSize:11))])),
                PopupMenuItem(value:'new',child:Row(children:[Icon(Icons.edit_square,color:teal,size:17),const SizedBox(width:10),Text('Новое сообщение',style:TextStyle(color:ink,fontSize:11))])),
              ],icon:Icon(Icons.more_vert_rounded,color:ink,size:21)),
            ])),
            SizedBox(height:92,child:ListView(scrollDirection:Axis.horizontal,padding:const EdgeInsets.symmetric(horizontal:16),children:[
              Padding(padding:const EdgeInsets.only(right:14),child:Column(children:[
              Stack(
                children: [
                  GestureDetector(
                    onTap: () {
                      if (_stories.isEmpty) {
                        _shareStory();
                      } else {
                        Navigator.push(context, MaterialPageRoute(builder: (_) => StoryViewerPage(paths: _stories)));
                      }
                    },
                    child: CustomPaint(
                      painter: StoryRingPainter(segments: _stories.length),
                      child: Container(
                        width: 58,
                        height: 58,
                        padding: const EdgeInsets.all(4),
                        child: ClipOval(
                          child: ValueListenableBuilder<String?>(
                            valueListenable: efirProfileAvatar,
                            builder: (c, path, _) => path != null && File(path).existsSync()
                                ? Image.file(File(path), fit: BoxFit.cover)
                                : Container(color: tile, child: Icon(Icons.person_outline, color: teal, size: 26)),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    right: 0,
                    bottom: 0,
                    child: GestureDetector(
                      onTap: _shareStory,
                      child: Container(
                        width: 21,
                        height: 21,
                        decoration: BoxDecoration(color: teal, shape: BoxShape.circle, border: Border.all(color: bg, width: 2)),
                        child: const Icon(Icons.add, color: Colors.white, size: 14),
                      ),
                    ),
                  ),
                ],
              ),
                const SizedBox(height:5),Text(_stories.isEmpty?'Моя история':'Моя история · ${_stories.length}',style:TextStyle(color:ink,fontSize:9,fontWeight:FontWeight.w600))
              ])),
            ])),
            if(_searchOpen) Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: SizedBox(height:40,child:TextField(
                controller: searchController,
                autofocus: true,
                onChanged: (value) => setState(() => query = value),
                style: TextStyle(color: ink, fontSize: 11),
                decoration: InputDecoration(
                  prefixIcon: Icon(Icons.search_rounded, color: muted, size: 17),
                  hintText: 'Поиск',
                  hintStyle: TextStyle(color: muted, fontSize: 10),
                  filled: true,
                  fillColor: surface,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none),
                  suffixIcon: query.isEmpty ? null : IconButton(
                    icon: Icon(Icons.close, color: muted, size: 15),
                    onPressed: () { searchController.clear(); setState(() => query = ''); },
                  ),
                ),
              )),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(18, 0, 18, 10),
              child: SingleChildScrollView(scrollDirection:Axis.horizontal,child:Row(children: [_filter('Все', 0), _filter('Личные', 1), _filter('Группы', 2), _filter(unreadTotal>0?'Непрочитанные · $unreadTotal':'Непрочитанные', 3)])),
            ),
            if (visibleChats.isEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 42),
                child: Center(child: Text('Чаты не найдены', style: TextStyle(color: muted, fontSize: 11))),
              )
            else
              ...visibleChats.map((name) {
                return Dismissible(
                  key:ValueKey('efir-chat-'+name),direction:DismissDirection.endToStart,
                  background:Container(alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),margin:const EdgeInsets.symmetric(horizontal:14,vertical:4),decoration:BoxDecoration(color:teal,borderRadius:BorderRadius.circular(12)),child:Row(mainAxisAlignment:MainAxisAlignment.end,children:[Text(_swipeAction,style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700)),const SizedBox(width:7),Icon(_swipeAction=='Удалить'?Icons.delete_outline:_swipeAction=='Закрепить'?Icons.push_pin_outlined:_swipeAction=='Отключить уведомления'?Icons.notifications_off_outlined:Icons.archive_outlined,color:Colors.white,size:17)])),
                  confirmDismiss:(_)=>_handleChatSwipe(name),
                  onDismissed:(_)async{
                    if(_swipeAction=='Архивировать'){
                      setState(()=>_archivedChats.add(name));
                      await _saveChats();
                    }else if(_swipeAction=='Удалить'){
                      await _deleteChat(name);
                    }
                  },
                  child:InkWell(
                  onTap: () => openChat(name),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                    child: Row(children: [
                      UserAvatar(label:name,radius:24,group:(groupMembers.containsKey(name)||name == 'Музыкальный чат'||name == 'Relax Music')),
                      const SizedBox(width: 11),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children:[Expanded(child:Text(name,maxLines:1,overflow:TextOverflow.ellipsis,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w600))),if(_pinnedChats.contains(name))Padding(padding:const EdgeInsets.only(left:4),child:Icon(Icons.push_pin,color:teal,size:11)),if(_mutedChats.contains(name))Padding(padding:const EdgeInsets.only(left:4),child:Icon(Icons.notifications_off_outlined,color:muted,size:11))]),
                          const SizedBox(height: 4),
                          Text(_showMessagePreview?(chats[name]!.isEmpty?'':(!_showAdultContent&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(chats[name]!.last)?'🔞 Контент 18+ скрыт':chats[name]!.last.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''))):'Предпросмотр отключён',maxLines:_chatRows=='Трёхстрочный'?3:_chatRows=='Однострочный'?1:2,overflow:TextOverflow.ellipsis,style:TextStyle(color:muted,fontSize:12)),
                        ],
                      )),
                      Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                        Text(chats[name]!.isEmpty?'':'Сейчас', style: TextStyle(color: muted, fontSize: 10)),
                        if ((unreadCounts[name]??0)>0) Container(
                          margin: const EdgeInsets.only(top: 5),padding:const EdgeInsets.symmetric(horizontal:5,vertical:2),
                          decoration: BoxDecoration(color: teal, borderRadius:BorderRadius.circular(10)),
                          child: Text((unreadCounts[name]??0).toString(), style: const TextStyle(color: Colors.white, fontSize: 8)),
                        ),
                      ]),
                    ]),
                  ),
                  ),
                );
              }),
          ],
        ),
        Positioned(
          right: 18,
          bottom: 14,
          child: PopupMenuButton<String>(
            onSelected: _onMenuSelected,
            color: surface,
            elevation: 8,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            offset: const Offset(0, -8),
            itemBuilder: (context) => [
              PopupMenuItem(value: 'new', child: Row(children: [Icon(Icons.chat_bubble_outline, color: teal, size: 18), const SizedBox(width: 10), Text('Новый чат', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'contact', child: Row(children: [Icon(Icons.contacts_outlined, color: teal, size: 18), const SizedBox(width: 10), Text('Добавить контакт', style: TextStyle(color: ink, fontSize: 11))])),
              PopupMenuItem(value: 'group', child: Row(children: [Icon(Icons.group_add_outlined, color: teal, size: 18), const SizedBox(width: 10), Text('Новая группа', style: TextStyle(color: ink, fontSize: 11))])),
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
  final VoidCallback? onArchive;
  const ChatPage({super.key, required this.name, required this.messages, required this.onSend, this.onChanged, this.onArchive});
  @override
  State<ChatPage> createState() => _ChatPageState2();
}

class _ChatPageState2 extends State<ChatPage> {
  final input = TextEditingController();
  final searchInput = TextEditingController();
  final Map<int, String> reactions = {};
  String? replyTo;
  int? pinnedIndex;
  bool mutedChat = false, compactMode = false;
  double messageTextSize = 1.0, bubbleRadius = 13;
  int chatNameColor = 0, chatThemeColor = 0;
  bool sendByEnter = false;
  bool animationsEnabled = true, stickersEmojiEnabled = true;
  bool nightChatTheme = false, dayChatTheme = false;
  bool adultContentEnabled=false;
  Timer? _automaticThemeTimer;
  String wallpaperMode = 'По умолчанию';
  final Set<int> selectedMessages=<int>{};
  Future<void> _settingsSaveQueue=Future<void>.value();

  Color get _chatBackgroundColor => nightChatTheme ? const Color(0xFF17212B) : dayChatTheme ? const Color(0xFFFFFFFF) : bg;
  Color get _chatSurfaceColor => nightChatTheme ? const Color(0xFF212A34) : dayChatTheme ? const Color(0xFFF4F6F8) : tile;
  Color get _chatTextColor => nightChatTheme ? const Color(0xFFF5F7FA) : dayChatTheme ? const Color(0xFF17212B) : ink;
  Color get _chatMutedColor => nightChatTheme ? const Color(0xFFA8B3C2) : dayChatTheme ? const Color(0xFF707579) : muted;
  Color get _chatDialogSurface => nightChatTheme ? const Color(0xFF26313D) : dayChatTheme ? const Color(0xFFFFFFFF) : surface;

  Color get _chatNameTint => accentColors[chatNameColor.clamp(0, accentColors.length - 1).toInt()];

  String get _settingsKey => 'efir_chat_settings_' + widget.name.hashCode.toString();

  @override
  void initState() {
    super.initState();
    _loadSettings();
    _automaticThemeTimer = Timer.periodic(const Duration(minutes: 1), (_) => _applyAutomaticTheme());
  }

  Future<void> _applyAutomaticTheme() async {
    try{
    final prefs = await SharedPreferences.getInstance();
    if (!mounted || !(prefs.getBool('efir_chat_global_night_theme') ?? false)) return;
    final hour = DateTime.now().hour;
    final isNight = hour >= 22 || hour < 7;
    if (nightChatTheme != isNight || dayChatTheme) {
      setState(() { nightChatTheme = isNight; dayChatTheme = false; });
    }
    }catch(error){debugPrint('Эфир automatic chat theme: $error');}
  }

  Future<void> _loadSettings() async {
    try{
    final prefs = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() {
      final savedPin = prefs.getInt(_settingsKey + '_pin');
      pinnedIndex = savedPin != null && savedPin >= 0 && savedPin < widget.messages.length ? savedPin : null;
      final savedReactions=prefs.getString(_settingsKey + '_reactions');
      if(savedReactions!=null){
        try {
          final decoded=jsonDecode(savedReactions) as Map<String,dynamic>;
          reactions
            ..clear()
            ..addEntries(decoded.entries.where((entry) {
              final index = int.tryParse(entry.key);
              return index != null && index >= 0 && index < widget.messages.length;
            }).map((entry) => MapEntry(int.parse(entry.key), entry.value.toString())));
        } catch (_) { reactions.clear(); }
      }
      mutedChat = prefs.getBool(_settingsKey + '_muted') ?? false;
      compactMode = prefs.getBool(_settingsKey + '_compact') ?? false;
      messageTextSize = (prefs.getDouble('efir_chat_global_text_size') ?? 1.0).clamp(0.8, 1.5).toDouble();
      bubbleRadius = (prefs.getDouble('efir_chat_global_bubble_radius') ?? 13).clamp(4, 24).toDouble();
      chatNameColor = (prefs.getInt('efir_chat_global_name_color') ?? 0).clamp(0, accentColors.length - 1).toInt();
      chatThemeColor = (prefs.getInt('efir_chat_global_theme_color') ?? 0).clamp(0, accentColors.length - 1).toInt();
      sendByEnter = prefs.getBool('efir_chat_global_send_enter') ?? false;
      animationsEnabled = prefs.getBool('efir_chat_global_animations') ?? true;
      stickersEmojiEnabled = prefs.getBool('efir_chat_global_stickers_emoji') ?? true;
      adultContentEnabled = prefs.getBool('efir_chat_global_adult_content') ?? false;
      final automaticNight = prefs.getBool('efir_chat_global_night_theme') ?? false;
      final hour = DateTime.now().hour;
      nightChatTheme = automaticNight ? (hour >= 22 || hour < 7) : false;
      dayChatTheme = !automaticNight && (prefs.getBool('efir_chat_global_day_theme') ?? false);
      wallpaperMode = prefs.getString('efir_chat_global_wallpaper') ?? 'По умолчанию';
    });
  }

  Future<void> _saveSettings() {
    // Capture values now so a later tap cannot change an earlier queued write.
    final pinSnapshot=pinnedIndex;
    final reactionsSnapshot=Map<int,String>.from(reactions);
    final mutedSnapshot=mutedChat;
    final compactSnapshot=compactMode;
    _settingsSaveQueue=_settingsSaveQueue.then((_) async {
      final prefs=await SharedPreferences.getInstance();
      if(pinSnapshot==null){await prefs.remove(_settingsKey+'_pin');}
      else{await prefs.setInt(_settingsKey+'_pin',pinSnapshot);}
      await prefs.setString(
        _settingsKey+'_reactions',
        jsonEncode(reactionsSnapshot.map((key,value)=>MapEntry(key.toString(),value))),
      );
      await prefs.setBool(_settingsKey+'_muted',mutedSnapshot);
      await prefs.setBool(_settingsKey+'_compact',compactSnapshot);
    }).catchError((Object error,StackTrace stackTrace){
      debugPrint('Эфир chat settings save failed: $error');
    });
    return _settingsSaveQueue;
  }

  @override
  void dispose() { _automaticThemeTimer?.cancel(); input.dispose(); searchInput.dispose(); super.dispose(); }

  void _changed() => widget.onChanged?.call();

  Future<void> _comingSoon(String title, String description) async {
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (dialog) => AlertDialog(
        backgroundColor: surface,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        title: Text(title, style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
        content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(description, style: TextStyle(color: muted, fontSize: 11, height: 1.45)),
          const SizedBox(height: 12),
          Row(children: [Icon(Icons.info_outline, color: teal, size: 16), const SizedBox(width: 7), Text('Функция появится после подключения сервера.', style: TextStyle(color: teal, fontSize: 9))]),
        ]),
        actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Понятно', style: TextStyle(color: teal)))],
      ),
    );
  }

  Future<void> _searchMessages() async {
    searchInput.clear();
    await showDialog<void>(
      context: context,
      builder: (dialog) => StatefulBuilder(builder: (dialog, refresh) {
        final query = searchInput.text.trim().toLowerCase();
        final matches = widget.messages.asMap().entries.where((entry) =>
          query.isNotEmpty && entry.value.toLowerCase().contains(query)).toList().reversed.toList();
        return AlertDialog(
          backgroundColor: _chatDialogSurface,
          title: Text('Поиск по переписке', style: TextStyle(color: _chatTextColor, fontSize: 15, fontWeight: FontWeight.w700)),
          content: SizedBox(width: double.maxFinite, height: 360, child: Column(children: [
            TextField(
              controller: searchInput, autofocus: true, onChanged: (_) => refresh(() {}),
              style: TextStyle(color: _chatTextColor, fontSize: 12),
              decoration: InputDecoration(hintText: 'Введите текст сообщения', hintStyle: TextStyle(color: _chatMutedColor, fontSize: 11), prefixIcon: Icon(Icons.search, color: _chatMutedColor, size: 18), filled: true, fillColor: _chatSurfaceColor, border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none)),
            ),
            const SizedBox(height: 10),
            Expanded(child: query.isEmpty
              ? Center(child: Text('Поиск по тексту сообщений', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
              : matches.isEmpty
                ? Center(child: Text('Ничего не найдено', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
                : ListView.separated(
                    itemCount: matches.length,
                    separatorBuilder: (_, __) => Divider(height: 1, color: _chatMutedColor.withOpacity(.2)),
                    itemBuilder: (_, i) {
                      final item = matches[i];
                      return ListTile(
                        dense: true, contentPadding: EdgeInsets.zero,
                        title: Text(item.value, maxLines: 3, overflow: TextOverflow.ellipsis, style: TextStyle(color: _chatTextColor, fontSize: 11)),
                        subtitle: Text('Сообщение ${item.key + 1}', style: TextStyle(color: _chatMutedColor, fontSize: 9)),
                        onTap: () async {
                          if (!mounted) return;
                          if (item.key < 0 ||
                              item.key >= widget.messages.length ||
                              widget.messages[item.key] != item.value) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Сообщение изменилось или уже удалено. Обновите поиск.')),
                            );
                            refresh(() {});
                            return;
                          }
                          try {
                            await Clipboard.setData(ClipboardData(text: item.value));
                          } catch (error) {
                            debugPrint('Эфир chat search copy failed: $error');
                            if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(content: Text('Не удалось скопировать сообщение.')),
                            );
                            return;
                          }
                          if (mounted) Navigator.pop(dialog);
                          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение скопировано')));
                        },
                      );
                    },
                  )),
          ])),
          actions: [TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Закрыть', style: TextStyle(color: teal)))],
        );
      }),
    );
  }

  Future<void> _showSharedMedia() async {
    final files = List<MapEntry<int, String>>.unmodifiable(
      widget.messages.asMap().entries.where((e) =>
        e.value.contains('📎') || RegExp(r'\.(jpg|jpeg|png|gif|webp|mp4|mov|pdf|docx?|xlsx?)', caseSensitive: false).hasMatch(e.value)
      ).toList().reversed,
    );
    if (!mounted) return;
    await showDialog<void>(context: context, builder: (dialog) => AlertDialog(
      backgroundColor: _chatDialogSurface,
      title: Text('Общие файлы и медиа', style: TextStyle(color: _chatTextColor, fontSize: 14, fontWeight: FontWeight.w700)),
      content: SizedBox(width: double.maxFinite, height: 300, child: files.isEmpty
        ? Center(child: Text('В этой переписке пока нет вложений.', style: TextStyle(color: _chatMutedColor, fontSize: 11)))
        : ListView.builder(itemCount: files.length,itemBuilder:(_,i)=>ListTile(
          dense:true,leading:Icon(Icons.insert_drive_file_outlined,color:teal,size:18),
          title:Text(files[i].value,maxLines:3,overflow:TextOverflow.ellipsis,style:TextStyle(color:_chatTextColor,fontSize:10)),
          subtitle:Text('Сообщение ${files[i].key+1}',style:TextStyle(color:_chatMutedColor,fontSize:9)),
          onTap:() async {
            final item = files[i];
            if (!mounted) return;
            if (item.key < 0 || item.key >= widget.messages.length ||
                widget.messages[item.key] != item.value) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Сообщение с вложением изменилось или удалено. Обновите список.')),
              );
              return;
            }
            try {
              await Clipboard.setData(ClipboardData(text:item.value));
            } catch (error) {
              debugPrint('Эфир shared media copy failed: $error');
              if (mounted) ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Не удалось скопировать сведения о вложении.')),
              );
            }
          },
        )),
      ),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog),child:Text('Закрыть',style:TextStyle(color:teal)))],
    ));
  }

  Future<void> _openChatTools() async {
    final choice = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(15), child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'search', Icons.search, 'Поиск по переписке'),
        _actionTile(sheet, 'archive', Icons.archive_outlined, 'Архивировать чат'),
        _actionTile(sheet, 'group', Icons.group_add_outlined, 'Добавить участников'),
        _actionTile(sheet, 'media', Icons.photo_library_outlined, 'Общие фото и файлы'),
        _actionTile(sheet, 'privacy', Icons.lock_outline, 'Приватность и безопасность'),
        _actionTile(sheet, 'export', Icons.ios_share, 'Экспорт переписки'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'search') { await _searchMessages(); return; }
    if (choice == 'export') {
      final conversationSnapshot = List<String>.unmodifiable(widget.messages);
      if (conversationSnapshot.isEmpty) {
        if (mounted) _comingSoon('Экспорт переписки', 'В этой переписке пока нет сообщений для экспорта.');
        return;
      }
      try {
        await Share.share(conversationSnapshot.join('\\n'), subject: 'Переписка: ${widget.name}');
      } catch (error) {
        debugPrint('Эфир chat export failed: $error');
        if (mounted) _comingSoon('Не удалось экспортировать', 'Не получилось открыть системное меню отправки. Попробуйте ещё раз.');
      }
      return;
    }
    if (choice == 'media') { await _showSharedMedia(); return; }
    if (choice == 'archive') { widget.onArchive?.call(); return; }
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
        Padding(padding: const EdgeInsets.all(14), child: Text('Прикрепить', style: TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700))),
        _actionTile(sheet, 'file', Icons.insert_drive_file_outlined, 'Документ'),
        _actionTile(sheet, 'photo', Icons.photo_outlined, 'Фото'),
        _actionTile(sheet, 'video', Icons.videocam_outlined, 'Видео'),
        _actionTile(sheet, 'location', Icons.location_on_outlined, 'Геопозиция'),
        _actionTile(sheet, 'music', Icons.music_note_outlined, 'Музыка'),
        if (stickersEmojiEnabled) _actionTile(sheet, 'emoji', Icons.emoji_emotions_outlined, 'Эмодзи'),
      ])),
    );
    if (!mounted || choice == null) return;
    if (choice == 'file') { await _attachFile(); return; }
    if (choice == 'emoji') { await _pickChatEmoji(); return; }
    if (choice == 'photo') { await _attachFile(type: FileType.image, label: 'Фото'); return; }
    if (choice == 'video') { await _attachFile(type: FileType.video, label: 'Видео'); return; }
    if (choice == 'music') { await _attachFile(type: FileType.audio, label: 'Музыка'); return; }
    if (choice == 'location') {
      await _comingSoon('Геопозиция', 'Передача текущей геопозиции требует отдельного разрешения Android и доставки сообщения через сервер.');
      return;
    }
  }

  Future<void> _pickChatEmoji() async {
    const emojis = ['😀','😂','🥰','😍','😉','😊','🤔','😎','😭','❤️','👍','👎','👏','🔥','🎵','🎧','✨','🙏','🎉','💬','🌿','☀️','🌙','🚀'];
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Padding(
        padding: const EdgeInsets.all(14),
        child: GridView.count(
          crossAxisCount: 6,
          shrinkWrap: true,
          mainAxisSpacing: 8,
          crossAxisSpacing: 8,
          children: emojis.map((emoji) => InkWell(
            borderRadius: BorderRadius.circular(12),
            onTap: () => Navigator.pop(sheet, emoji),
            child: Center(child: Text(emoji, style: const TextStyle(fontSize: 25))),
          )).toList(),
        ),
      )),
    );
    if (selected != null && mounted) {
      final text = input.text;
      final selection = input.selection;
      final textLength = text.length;
      final rawStart = selection.start < 0 ? textLength : selection.start;
      final rawEnd = selection.end < 0 ? textLength : selection.end;
      final start = rawStart.clamp(0, textLength).toInt();
      final end = rawEnd.clamp(start, textLength).toInt();
      input.value = TextEditingValue(
        text: text.replaceRange(start, end, selected),
        selection: TextSelection.collapsed(offset: start + selected.length),
      );
    }
  }

  Future<void> _openMessageLink(String message) async {
    if(!mounted)return;
    final match=RegExp(r'https?://[^\s<>()]+',caseSensitive:false).firstMatch(message);
    if(match==null)return;
    var raw=match.group(0)!;
    while(raw.isNotEmpty&&'.,!?;:'.contains(raw[raw.length-1])){raw=raw.substring(0,raw.length-1);}
    final uri=Uri.tryParse(raw);
    if(uri==null||!(uri.scheme=='http'||uri.scheme=='https')||!uri.hasAuthority||uri.host.isEmpty)return;
    try {
      final prefs=await SharedPreferences.getInstance();
      bool inApp=true;
      try{inApp=prefs.getBool('efir_chat_global_in_app_browser')??true;}
      catch(error){debugPrint('Эфир in-app browser preference: $error');}
      if(!mounted)return;
      if(inApp){
        await Navigator.push(context,MaterialPageRoute(builder:(_)=>EfirInAppBrowserPage(url:uri.toString())));
      }else{
        final ok=await launchUrl(uri,mode:LaunchMode.externalApplication);
        if(!ok&&mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть ссылку.')));
      }
    } catch(error) {
      debugPrint('Эфир chat link opening failed: $error');
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть ссылку. Проверьте подключение и повторите попытку.')));
    }
  }

  void _send() {
    if (!mounted) return;
    final value = input.text.trim();
    if (value.isEmpty) return;
    final replySnapshot = replyTo;
    widget.onSend('Вы: ' + (replySnapshot == null ? value : '↪ Ответ на: ' + replySnapshot + '\n' + value));
    if (!mounted) return;
    input.clear();
    setState(() => replyTo = null);
    _changed();
  }

  Future<void> _attachFile({FileType type = FileType.any, String label = 'Документ'}) async {
    File? createdTarget;
    try {
      final result = await FilePicker.platform.pickFiles(type: type, withData: true);
      if (!mounted || result == null || result.files.isEmpty) return;
      final picked = result.files.single;
      final appDir = await getApplicationDocumentsDirectory();
      if (!mounted) return;
      final mediaDir = Directory('${appDir.path}${Platform.pathSeparator}efir_chat_media');
      await mediaDir.create(recursive: true);
      if (!mounted) return;
      var safeName = picked.name.replaceAll(RegExp(r'[^A-Za-z0-9А-Яа-яЁё._ -]'), '_').trim();
      safeName = safeName.replaceAll(RegExp(r'^\.+'), '').replaceAll(RegExp(r'[. ]+$'), '');
      if (safeName.isEmpty) safeName = 'attachment';
      final storedName = '${DateTime.now().microsecondsSinceEpoch}_$safeName';
      final target = File('${mediaDir.path}${Platform.pathSeparator}$storedName');
      createdTarget = target;
      if (picked.bytes != null && picked.bytes!.isNotEmpty) {
        await target.writeAsBytes(picked.bytes!, flush: true);
      } else if (picked.path != null) {
        await File(picked.path!).copy(target.path);
      } else {
        throw StateError('Файл недоступен для копирования');
      }
      if (!await target.exists() || await target.length() == 0) {
        throw StateError('Файл пуст или не был сохранён');
      }
      final bytes = await target.length();
      if (!mounted) {
        await target.delete();
        return;
      }
      final size = bytes >= 1024 * 1024
          ? '${(bytes / (1024 * 1024)).toStringAsFixed(1)} МБ'
          : bytes >= 1024
              ? '${(bytes / 1024).toStringAsFixed(1)} КБ'
              : '$bytes Б';
      widget.onSend('Вы: 📎 $label: ${picked.name} · $size\nЛокальный файл: ${target.path}');
      _changed();
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Файл сохранён в Эфире: ${picked.name}')),
      );
    } catch (e) {
      if (createdTarget != null) {
        try {
          if (await createdTarget.exists()) await createdTarget.delete();
        } catch (cleanupError) {
          debugPrint('Эфир legacy attachment cleanup failed: $cleanupError');
        }
      }
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Не удалось сохранить вложение. Попробуйте выбрать файл ещё раз.')),
      );
      debugPrint('Эфир chat attachment: $e');
    }
  }

  Widget _actionTile(BuildContext sheet, String value, IconData icon, String title) => ListTile(
    dense: true, leading: Icon(icon, color: teal, size: 19),
    title: Text(title, style: TextStyle(color: ink, fontSize: 11)),
    onTap: () => Navigator.pop(sheet, value),
  );

  Future<void> _cleanupMessageAttachment(String message) async {
    final match=RegExp(r'^Локальный файл: (.+)
    final updatedReactions = <int, String>{};
    for (final entry in reactions.entries) {
      if (entry.key < index) updatedReactions[entry.key] = entry.value;
      if (entry.key > index) updatedReactions[entry.key - 1] = entry.value;
    }
    reactions
      ..clear()
      ..addAll(updatedReactions);
    if (pinnedIndex == index) {
      pinnedIndex = null;
    } else if (pinnedIndex != null && pinnedIndex! > index) {
      pinnedIndex = pinnedIndex! - 1;
    }
    final updatedSelection = selectedMessages
        .where((selected) => selected != index)
        .map((selected) => selected > index ? selected - 1 : selected)
        .toSet();
    selectedMessages
      ..clear()
      ..addAll(updatedSelection);
  }

  void _toggleMessageSelection(int index){
    if(!mounted||index<0||index>=widget.messages.length)return;
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final snapshot=<int,String>{
      for(final index in selectedMessages)
        if(index>=0&&index<widget.messages.length) index:widget.messages[index],
    };
    if(snapshot.isEmpty)return;
    final count=snapshot.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true&&mounted){
      final indices=snapshot.keys.where((index)=>
        index>=0&&index<widget.messages.length&&widget.messages[index]==snapshot[index]
      ).toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final index in indices){_removeMessageAt(index);}
        selectedMessages.clear();
      });
      if(indices.length!=snapshot.length){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Некоторые сообщения уже изменились и не были удалены.')));
      }
      if(indices.isNotEmpty){await _saveSettings();_changed();}
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(14), child: Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        if (message.startsWith('Вы: ')) _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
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
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Clipboard.setData(ClipboardData(text: message));
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        } catch (error) {
          debugPrint('Эфир chat message copy failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось скопировать текст.')),
          );
        }
        break;
      case 'edit':
        final controller = TextEditingController(
          text: message.startsWith('Вы: ') ? message.substring(4) : message,
        );
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => widget.messages[index] = message.startsWith('Вы: ') ? 'Вы: $edited' : edited);
          _changed();
        }
        break;
      case 'forward':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Share.share(message, subject: 'Сообщение из Эфира');
        } catch (error) {
          debugPrint('Эфир chat forward failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть меню пересылки.')),
          );
        }
        break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null) {
          if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
            break;
          }
          setState(() => reactions[index] = emoji);
          await _saveSettings();
        }
        break;
      case 'pin':
        if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
          break;
        }
        setState(() => pinnedIndex = pinnedIndex == index ? null : index);
        await _saveSettings();
        break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => _removeMessageAt(index));
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => mutedChat = v); refresh(() {}); await _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => compactMode = v); refresh(() {}); await _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true && mounted) {
              final previousMessages=List<String>.from(widget.messages);
              setState(() {
                widget.messages.clear();
                pinnedIndex=null;
                reactions.clear();
                selectedMessages.clear();
                replyTo=null;
              });
              // Clear the visible conversation immediately; remove files independently.
              unawaited(Future.wait(previousMessages.map(_cleanupMessageAttachment)));
              await _saveSettings();
              if(!mounted)return;
              _changed();
              Navigator.pop(sheet);
            }
          }),
          const Divider(height: 18),
          Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    // Apply the selected chat-wide theme locally without changing the app palette.
    final bg = _chatBackgroundColor;
    final tile = _chatSurfaceColor;
    final ink = _chatTextColor;
    final muted = _chatMutedColor;
    final surface = _chatDialogSurface;
    final chatBackground = bg;
    return Scaffold(
      backgroundColor: chatBackground,
      appBar: AppBar(backgroundColor: chatBackground, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Row(children:[UserAvatar(label:widget.name,radius:17),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(widget.name, style: TextStyle(color: _chatNameTint, fontSize: 14, fontWeight: FontWeight.w700)),
          Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]))]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages..clear()..addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Clipboard.setData(ClipboardData(text:snapshot.join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Выбранные сообщения скопированы')));}catch(error){debugPrint('Эфир selected chat copy failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось скопировать выбранные сообщения.')));}},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Share.share(snapshot.join('\\n'));}catch(error){debugPrint('Эфир selected chat forward failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть меню пересылки.')));}},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск по переписке', onPressed: _searchMessages, icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Stack(fit:StackFit.expand,children:[
        Positioned.fill(child:Builder(builder:(context){
          final preset=chatWallpaperGradients[chatWallpaperPreset.clamp(0,chatWallpaperGradients.length-1).toInt()];
          final customWallpaper=wallpaperPath!=null&&File(wallpaperPath!).existsSync();
          final noWallpaper=wallpaperMode=='Без обоев';
          final lightHaze=wallpaperMode=='Светлая дымка';
          final darkHaze=wallpaperMode=='Тёмная дымка';
          final warmGraphite=wallpaperMode=='Тёплый графит';
          final darkPattern=nightChatTheme||darkHaze||warmGraphite||selectedTheme==1;
          return Stack(fit:StackFit.expand,children:[
            if(noWallpaper)
              ColoredBox(color:_chatBackgroundColor)
            else if(lightHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFFF7FAFC),Color(0xFFE7EEF3)])))
            else if(darkHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFF253544),Color(0xFF17212B)])))
            else if(warmGraphite)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF49433F),Color(0xFF292A2D)])))
            else if(customWallpaper)
              Image.file(File(wallpaperPath!),fit:BoxFit.cover)
            else
              DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:preset))),
            if(!noWallpaper)Positioned.fill(child:CustomPaint(painter:ChatWallpaperPatternPainter(dark:darkPattern,preset:chatWallpaperPreset))),
            if(!noWallpaper&&!lightHaze&&!darkHaze&&!warmGraphite&&customWallpaper&&wallpaperDim>0)
              DecoratedBox(decoration:BoxDecoration(color:Colors.black.withOpacity(wallpaperDim.clamp(0,.8)))),
          ]);
        })),
        Column(children: [
        if (pinned != null) Material(color: tile, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const SizedBox(width: 8),
          Expanded(child: Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),SizedBox(width:7),Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_) async {
              if (!mounted || index >= widget.messages.length ||
                  widget.messages[index] != message) {
                if (mounted) setState(() {});
                return;
              }
              setState(() => _removeMessageAt(index));
              await _saveSettings();
              _changed();
            },
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index): (RegExp(r'https?://[^\s<>()]+',caseSensitive:false).hasMatch(message)?()=>_openMessageLink(message):null),
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.end,children:[
                  if(!message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(right:6,bottom:8),child:UserAvatar(label:widget.name,radius:13)),
                  AnimatedContainer(
                    duration: animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero,
                    curve: Curves.easeOut,
                    constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.70),
                    margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                    decoration:BoxDecoration(color:selected?teal.withOpacity(.22):(nightChatTheme?(message.startsWith('Вы: ')?const Color(0xFF2B5278):const Color(0xFF263442)):(message.startsWith('Вы: ')?const Color(0xFFE2FFC7):Colors.white)),borderRadius:BorderRadius.only(topLeft:Radius.circular(bubbleRadius),topRight:Radius.circular(bubbleRadius),bottomLeft:Radius.circular(message.startsWith('Вы: ')?bubbleRadius:4),bottomRight:Radius.circular(message.startsWith('Вы: ')?4:bubbleRadius)),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null),boxShadow:nightChatTheme?const []:[BoxShadow(color:Colors.black.withOpacity(.035),blurRadius:2,offset:const Offset(0,1))]),
                    child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                      Align(alignment:Alignment.centerLeft,child:Text((!adultContentEnabled&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(message))?'🔞 Контент 18+ скрыт настройкой':message.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''),style:TextStyle(color:nightChatTheme?const Color(0xFFF1F3F5):const Color(0xFF17212B),fontSize:(compactMode?10:11)*messageTextSize))),
                      if(reactions.containsKey(index))Padding(padding:const EdgeInsets.only(top:4),child:Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                    ]),
                  ),
                  if(message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(left:6,bottom:8),child:UserAvatar(label:'Вы',radius:13,own:true)),
                ]),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const SizedBox(width:8),Expanded(child:Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const SizedBox(width: 8),
          Expanded(child: Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, textInputAction: sendByEnter ? TextInputAction.send : TextInputAction.newline, style: TextStyle(color: ink, fontSize: 11),
             decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
               contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
               border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
             onSubmitted: (_) { if (sendByEnter) _send(); })),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
        ]),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onServiceSettings;
 const ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onServiceSettings});

 Widget _group(String title,String subtitle,List<Widget> children)=>Padding(
  padding:const EdgeInsets.only(top:18),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Padding(padding:const EdgeInsets.only(left:3,bottom:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w800,letterSpacing:.35)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Column(children:children)),
  ]),
 );
 Widget _row(String icon,String title,String subtitle,VoidCallback action,{String? badge})=>InkWell(
  onTap:action,
  child:Padding(padding:const EdgeInsets.symmetric(vertical:11),child:Row(children:[
   Container(width:36,height:36,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:18))),
   const SizedBox(width:11),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   if(badge!=null)Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(7)),child:Text(badge,style:TextStyle(color:muted,fontSize:8))),
   const SizedBox(width:5),Glyph('chevron',color:muted,size:14),
  ])),
 );

 @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.fromLTRB(16,14,16,30),children:[
  CardSurface(padding:const EdgeInsets.all(15),child:Column(children:[
   Center(child:GestureDetector(
    onTap:()async{
     final path=await Navigator.push<String>(c,MaterialPageRoute(builder:(_)=>const CameraStoryPage(avatarMode:true)));
     if(path!=null){efirProfileAvatar.value=path;final prefs=await SharedPreferences.getInstance();await prefs.setString('efir_profile_avatar_path',path);}
    },
    child:ValueListenableBuilder<String?>(valueListenable:efirProfileAvatar,builder:(context,path,_)=>Container(
     width:82,height:82,padding:const EdgeInsets.all(2),
     decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:teal,width:2)),
     child:ClipOval(child:path!=null&&File(path).existsSync()?Image.file(File(path),fit:BoxFit.cover):Image.asset('assets/mountain_cover.jpg',fit:BoxFit.cover)),
    )),
   )),
   const SizedBox(height:9),
   Text('Eugeni Che',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w800)),
   const SizedBox(height:3),Text('● В сети',style:TextStyle(color:teal,fontSize:9)),
   const SizedBox(height:13),
   Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
    _stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей'),
   ]),
   const SizedBox(height:12),
   SizedBox(width:double.infinity,child:OutlinedButton(
    onPressed:onSettings,style:OutlinedButton.styleFrom(foregroundColor:teal,side:BorderSide(color:line),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10))),
    child:const Text('Редактировать профиль',style:TextStyle(fontSize:10,fontWeight:FontWeight.w600)),
   )),
  ])),
  _group('МОЯ МЕДИАТЕКА','Личные коллекции и сохранённый контент',[
   _row('list','Плейлисты','Созданные и сохранённые подборки',onPlaylists),
   Divider(height:1,color:line),
   _row('heart','Избранное','Любимые треки и материалы',onPlaylists),
   Divider(height:1,color:line),
   _row('download','Мои загрузки','Сохранённые материалы на устройстве',onPlaylists),
  ]),
  _group('МОИ ПРОЕКТЫ','Управление публикациями и каналами',[
   _row('music','Музыка','Мои треки, релизы и альбомы',onStudio),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Шоу, выпуски и подписки',onStudio),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Мои короткие видео и публикации',onStudio),
   Divider(height:1,color:line),
   _row('group','Сообщества','Группы, каналы и чаты',onStudio),
  ]),
  _group('НАСТРОЙКИ СЕРВИСОВ','Каждый раздел будет иметь собственные категории и параметры',[
   _row('music','Музыка','Плеер, воспроизведение и библиотека',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Выпуски, воспроизведение и подписки',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Лента, автозапуск, трафик и публикации',onShortsSettings),
   Divider(height:1,color:line),
   _row('chat','Чаты','Сообщения, медиа, фон и поведение',onServiceSettings),
  ]),
  _group('ДЛЯ АВТОРОВ И КОМПАНИЙ','Отдельные рабочие пространства и инструменты',[
   _row('compose','Кабинет автора','Публикации, аудитория и инструменты автора',onStudio),
   Divider(height:1,color:line),
   _row('briefcase','Рекламный кабинет','Кампании, размещения и рекламные материалы',onStudio),
   Divider(height:1,color:line),
   _row('chart','Монетизация и доходы','Статистика, начисления и выплаты',onStudio),
  ]),
  _group('ФИНАНСЫ','Платежи, баланс и история операций',[
   _row('wallet','Кошелёк Эфира','Баланс и способы оплаты',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
   Divider(height:1,color:line),
   _row('card','Платежи и подписки','История операций и активные подписки',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
  ]),
  _group('АККАУНТ И ПРИЛОЖЕНИЕ','Личные данные, безопасность и общие параметры',[
   _row('user','Профиль и личные данные','Имя, фотография и информация о себе',onSettings),
   Divider(height:1,color:line),
   _row('lock','Конфиденциальность','Безопасность и доступ к аккаунту',onSettings),
   Divider(height:1,color:line),
   _row('settings','Общие настройки','Оформление, уведомления и память',onSettings),
  ]),
 ]);
 Widget _stat(String n,String t)=>Column(children:[
  Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w800)),
  const SizedBox(height:2),Text(t,style:TextStyle(color:muted,fontSize:9)),
 ]);
}

class EfirServiceSettingsHubPage extends StatelessWidget{
 const EfirServiceSettingsHubPage({super.key});
 Widget _item(BuildContext c,String icon,String title,String subtitle,Widget page)=>Padding(
  padding:const EdgeInsets.only(bottom:9),
  child:CardSurface(child:InkWell(onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>page)),
   child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),child:Row(children:[
    Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(11)),child:Center(child:Glyph(icon,color:teal,size:19))),
    const SizedBox(width:11),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
     const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
    ])),Glyph('chevron',color:muted,size:14),
   ]))),
  ),
 );
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки сервисов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text('У каждого направления «Эфира» — собственные параметры и управление.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:16),Section('МЕДИА И КОНТЕНТ'),
   _item(c,'music','Музыка','Воспроизведение, управление библиотекой и загрузками',const EfirMediaPreferencesPage(service:'music')),
   _item(c,'mic','Подкасты','Выпуски, подписки и параметры прослушивания',const EfirMediaPreferencesPage(service:'podcasts')),
   _item(c,'shorts','Shorts','Лента, автозапуск, трафик и публикации',const ShortsSettingsPage()),
   const SizedBox(height:7),Section('ОБЩЕНИЕ'),
   _item(c,'chat','Чаты','Оформление, уведомления, медиа и поведение',const EfirChatSettingsPage()),
  ]),
 );
}

class EfirMediaPreferencesPage extends StatefulWidget{
 final String service;
 const EfirMediaPreferencesPage({super.key,required this.service});
 @override State<EfirMediaPreferencesPage> createState()=>_EfirMediaPreferencesPageState();
}
class _EfirMediaPreferencesPageState extends State<EfirMediaPreferencesPage>{
 late final Map<String,bool> values;
 late final Map<String,String> labels;
 bool loading=true;
 bool get isMusic=>widget.service=='music';
 String get prefix=>'efir_${widget.service}_';
 @override void initState(){
  super.initState();
  values=isMusic
   ?{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next':true,'download_wifi_only':false,'normalize_volume':false,'remember_queue':true}
   :{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next_episode':false,'download_wifi_only':true,'new_episode_alerts':true,'remember_position':true,'auto_remove_finished':false};
  labels=isMusic
   ?{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next':'Автоматически включать следующий трек','download_wifi_only':'Загружать только по Wi-Fi','normalize_volume':'Выравнивание громкости','remember_queue':'Запоминать очередь'}
   :{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next_episode':'Автоматически включать следующий выпуск','download_wifi_only':'Загружать только по Wi-Fi','new_episode_alerts':'Уведомлять о новых выпусках','remember_position':'Запоминать позицию прослушивания','auto_remove_finished':'Удалять прослушанные выпуски'};
  _load();
 }
 Future<void> _load()async{
  final prefs=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=prefs.getBool(prefix+k)??values[k]!;}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String key,bool value)async{
  setState(()=>values[key]=value);
  final prefs=await SharedPreferences.getInstance();
  await prefs.setBool(prefix+key,value);
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text(isMusic?'Настройки музыки':'Настройки подкастов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text(isMusic?'Параметры музыкального плеера и управления библиотекой.':'Параметры прослушивания подкастов и управления выпусками.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:12),
   ValueListenableBuilder<bool?>(
    valueListenable:efirBackgroundAudioReady,
    builder:(context,ready,_)=>CardSurface(
     child:ListTile(
      dense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
      leading:Icon(ready==true?Icons.headphones:ready==false?Icons.warning_amber_rounded:Icons.schedule,color:ready==true?teal:muted,size:18),
      title:Text('Системное аудиоуправление',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),
      subtitle:Text(
       ready==true?'Служба плеера подключена. Доступны системные элементы управления.':
       ready==false?'Служба не запустилась. Фоновое управление может быть недоступно.':
       'Определяем состояние службы…',
       style:TextStyle(color:muted,fontSize:9,height:1.35),
      ),
     ),
    ),
   ),
   const SizedBox(height:8),
   ValueListenableBuilder<String>(valueListenable:efirAudioOutputStatus,builder:(context,status,_)=>CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),leading:Glyph('headphones',color:teal,size:17),title:Text('Текущий аудиовыход',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text(status,style:TextStyle(color:muted,fontSize:9))))),
   const SizedBox(height:16),Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.take(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:16),Section(isMusic?'БИБЛИОТЕКА И ЗВУК':'ЗАГРУЗКИ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.skip(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:12),Text('Фоновое воспроизведение уже управляет поведением плеера при сворачивании приложения. Остальные параметры будут подключаться к соответствующим функциям по мере реализации.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
  ]),
 );
}

class EfirWalletPage extends StatelessWidget{
 const EfirWalletPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Кошелёк и платежи',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,10,16,24),children:[
   CardSurface(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('КОШЕЛЁК ЭФИРА',style:TextStyle(color:muted,fontSize:9,fontWeight:FontWeight.w700,letterSpacing:1)),
    const SizedBox(height:12),Text('Платёжный раздел готовится',style:TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w800)),
    const SizedBox(height:6),Text('Баланс, пополнение и выплаты появятся после подключения платёжного провайдера и серверной финансовой системы.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   ])),
   const SizedBox(height:16),Section('УПРАВЛЕНИЕ ФИНАНСАМИ'),
   CardSurface(child:Column(children:[
    ListTile(leading:Glyph('card',color:teal,size:19),title:Text('Способы оплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Банковские карты и другие методы',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('history',color:teal,size:19),title:Text('История операций',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Платежи, возвраты и начисления',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('chart',color:teal,size:19),title:Text('Доходы и выплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Для авторов и компаний',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
   ])),
  ]),
 );
 Future<void> _info(BuildContext c)=>showDialog<void>(context:c,builder:(_)=>AlertDialog(
  backgroundColor:surface,title:Text('Раздел готовится',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  content:Text('Финансовые операции пока не выполняются. Для них потребуется защищённый сервер и подключение платёжного провайдера.',style:TextStyle(color:muted,fontSize:10,height:1.4)),
  actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text('Понятно',style:TextStyle(color:teal)))],
 ));
}

class EfirWorkspaceHubPage extends StatelessWidget {
  const EfirWorkspaceHubPage({super.key});

  Widget _workspaceTile(
    BuildContext context, {
    required String icon,
    required String title,
    required String subtitle,
    required String status,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CardSurface(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: teal.withOpacity(.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(child: Glyph(icon, color: teal, size: 20)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(
                  color: ink, fontSize: 12, fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(
                  color: muted, fontSize: 9, height: 1.35,
                )),
                const SizedBox(height: 6),
                Text(status, style: TextStyle(
                  color: teal, fontSize: 8, fontWeight: FontWeight.w700,
                )),
              ],
            )),
            Glyph('chevron', color: muted, size: 14),
          ]),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Рабочие пространства', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Раздельные кабинеты для личных публикаций и работы организации.',
          style: TextStyle(color: muted, fontSize: 10, height: 1.45),
        ),
        const SizedBox(height: 16),
        Section('ЛИЧНОЕ ТВОРЧЕСТВО'),
        _workspaceTile(
          context,
          icon: 'compose',
          title: 'Кабинет автора',
          subtitle: 'Музыка, подкасты, Shorts, публикации и черновики.',
          status: 'Локальная подготовка материалов доступна',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirStudioPage(),
          )),
        ),
        const SizedBox(height: 8),
        Section('ДЛЯ ОРГАНИЗАЦИЙ'),
        _workspaceTile(
          context,
          icon: 'briefcase',
          title: 'Кабинет компании',
          subtitle: 'Профиль организации, сотрудники, кампании и документы.',
          status: 'Подготовка локальных черновиков',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirBusinessWorkspacePage(),
          )),
        ),
        const SizedBox(height: 8),
        CardSurface(padding: const EdgeInsets.all(13), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Glyph('lock', color: muted, size: 16),
            const SizedBox(width: 9),
            Expanded(child: Text(
              'Права доступа к рабочим пространствам должны подтверждаться сервером. '
              'Назначение ролей и доступ к финансовым операциям пока не включены.',
              style: TextStyle(color: muted, fontSize: 9, height: 1.45),
            )),
          ],
        )),
      ],
    ),
  );
}

class EfirBusinessWorkspacePage extends StatefulWidget {
  const EfirBusinessWorkspacePage({super.key});

  @override
  State<EfirBusinessWorkspacePage> createState() =>
      _EfirBusinessWorkspacePageState();
}

class _EfirBusinessWorkspacePageState
    extends State<EfirBusinessWorkspacePage> {
  static const _storageKey = 'efir_business_workspace_drafts_v1';
  final _companyName = TextEditingController();
  final _description = TextEditingController();
  final _campaignName = TextEditingController();
  final _campaignGoal = TextEditingController();
  final List<Map<String, dynamic>> _drafts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  @override
  void dispose() {
    _companyName.dispose();
    _description.dispose();
    _campaignName.dispose();
    _campaignGoal.dispose();
    super.dispose();
  }

  Future<void> _loadDrafts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as List;
        _drafts.addAll(decoded.map(
          (entry) => Map<String, dynamic>.from(entry as Map),
        ));
      }
      _companyName.text = prefs.getString('efir_business_name') ?? '';
      _description.text = prefs.getString('efir_business_description') ?? '';
    } catch (error) {
      debugPrint('Business workspace restore failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveCompany() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('efir_business_name', _companyName.text.trim());
    await prefs.setString(
      'efir_business_description', _description.text.trim(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Черновик профиля компании сохранён на устройстве'),
    ));
  }

  Future<void> _createCampaign() async {
    _campaignName.clear();
    _campaignGoal.clear();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новая кампания', style: TextStyle(
          color: ink, fontSize: 14, fontWeight: FontWeight.w700,
        )),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _campaignName,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Название кампании'),
            ),
            TextField(
              controller: _campaignGoal,
              maxLines: 3,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Цель и описание'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Отмена', style: TextStyle(color: muted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Сохранить', style: TextStyle(color: teal)),
          ),
        ],
      ),
    );
    if (confirmed != true || _campaignName.text.trim().isEmpty) return;
    _drafts.insert(0, {
      'title': _campaignName.text.trim(),
      'goal': _campaignGoal.text.trim(),
      'createdAt': DateTime.now().toIso8601String(),
      'status': 'Черновик',
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_drafts));
    if (mounted) setState(() {});
  }

  Widget _sectionCard(String title, String subtitle, Widget child) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CardSurface(padding: const EdgeInsets.all(13), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(
              color: ink, fontSize: 11, fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(
              color: muted, fontSize: 9, height: 1.35,
            )),
            const SizedBox(height: 10),
            child,
          ],
        )),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Кабинет компании', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: teal))
      : ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _sectionCard(
            'ПРОФИЛЬ ОРГАНИЗАЦИИ',
            'Черновик сведений о компании хранится только на этом устройстве.',
            Column(children: [
              TextField(
                controller: _companyName,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Название компании'),
              ),
              TextField(
                controller: _description,
                maxLines: 3,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Описание деятельности'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saveCompany,
                  child: Text('Сохранить черновик', style: TextStyle(color: teal)),
                ),
              ),
            ]),
          ),
          _sectionCard(
            'КОМАНДА И ДОСТУПЫ',
            'Приглашения сотрудников и назначение полномочий появятся после подключения авторизации и серверной модели ролей.',
            Row(children: [
              Glyph('group', color: muted, size: 17),
              const SizedBox(width: 8),
              Expanded(child: Text(
                'Управление участниками пока недоступно',
                style: TextStyle(color: muted, fontSize: 9),
              )),
            ]),
          ),
          _sectionCard(
            'РЕКЛАМНЫЕ КАМПАНИИ',
            'Подготовьте описание кампании. Создание заявки не запускает рекламу и не списывает деньги.',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              OutlinedButton.icon(
                onPressed: _createCampaign,
                icon: Glyph('plus', color: teal, size: 15),
                label: Text('Создать черновик кампании', style: TextStyle(
                  color: teal, fontSize: 10,
                )),
              ),
              const SizedBox(height: 6),
              if (_drafts.isEmpty)
                Text('Черновиков пока нет.', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              ..._drafts.map((draft) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Glyph('compose', color: teal, size: 16),
                title: Text(
                  (draft['title'] ?? 'Без названия').toString(),
                  style: TextStyle(color: ink, fontSize: 10),
                ),
                subtitle: Text('Черновик · не опубликовано', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              )),
            ]),
          ),
        ],
      ),
  );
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
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
   if(!saved)throw StateError('Studio draft was not saved');
   if(mounted)setState((){});
  } catch(error) {
   drafts.remove(draft);
   debugPrint('Эфир studio draft save failed: $error');
   if(mounted) {
    setState((){});
    ScaffoldMessenger.of(context).showSnackBar(
     const SnackBar(content:Text('Не удалось сохранить черновик. Попробуйте ещё раз.')),
    );
   }
  }
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)Padding(padding:EdgeInsets.only(top:20),child:Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    SizedBox(height:5),Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
    Row(children:[Glyph('info',color:teal,size:17),SizedBox(width:8),Expanded(child:Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    SizedBox(height:5),Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир module settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  final previous=values[key]!;
  setState(()=>values[key]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_'+key,v);
   if(!saved)throw StateError('Module preference was not saved');
  } catch(error) {
   debugPrint('Эфир module setting save failed: $error');
   if(mounted)setState(()=>values[key]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку.')));
  }
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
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
   Padding(padding:EdgeInsets.only(top:12),child:Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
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
        SnackBar(content:Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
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
  @override
Widget build(BuildContext c) => Scaffold(
 appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,28),children:[
  CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:5),leading:CircleAvatar(radius:25,backgroundColor:tile,child:Glyph('user',color:teal,size:22)),title:Text('Мой профиль',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),subtitle:Text('Имя, фотография и информация о себе',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:15),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirAccountSettingsPage())))),
  const SizedBox(height:16),
  Section('АККАУНТ'),
  _settingsLink(c,'lock','Конфиденциальность и безопасность','Код-пароль, доступ и защита приложения',const EfirSecuritySettingsPage()),
  _settingsLink(c,'bell','Уведомления и звуки','Личные сообщения, группы и системные сигналы',const EfirNotificationSettingsPage()),
  Section('НАСТРОЙКИ ПРИЛОЖЕНИЯ'),
  _settingsLink(c,'chat','Настройки чатов','Список, оформление сообщений, медиа и поведение',const EfirChatSettingsPage()),
  _settingsLink(c,'download','Данные и память','Использование хранилища и очистка временных файлов',const EfirStorageSettingsPage()),
  _settingsLink(c,'palette','Оформление','Тема, цветовой акцент, обои и параметры интерфейса',const EfirAppearanceSettingsPage()),
  Section('ВОСПРОИЗВЕДЕНИЕ'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('eq',color:teal,size:18),title:Text('Громкость музыки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Отдельная громкость аудиоплеера',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(_,snap)=>Slider(value:(snap.data??1).clamp(0,1).toDouble(),onChanged:(v){widget.audio.setVolume(v);unawaited(_saveEfirMusicVolume(v));},activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Готово',style:TextStyle(color:teal)))])))),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('clock',color:teal,size:18),title:Text('Таймер сна',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Остановка музыки: $efirSleepLabel',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[...[15,30,45,60,90].map((m)=>ListTile(title:Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);})),ListTile(title:Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})]))))),
  Section('СИСТЕМА'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('download',color:teal,size:18),title:Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Обновление приложения',style:TextStyle(color:muted,fontSize:9)),trailing:_checkingUpdates?SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Glyph('chevron',color:muted,size:14),onTap:_checkingUpdates?null:_checkUpdates)),
  const SizedBox(height:14),Center(child:Text('Эфир · настройки устройства',style:TextStyle(color:muted,fontSize:9)))
 ]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged),
);
}

class EfirAppearanceSettingsPage extends StatefulWidget {
 const EfirAppearanceSettingsPage({super.key});
 @override State<EfirAppearanceSettingsPage> createState()=>_EfirAppearanceSettingsPageState();
}
class _EfirAppearanceSettingsPageState extends State<EfirAppearanceSettingsPage> {
 Future<void> _chooseWallpaper() async {
  final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
  if(result==null||result.files.single.path==null)return;
  final source=File(result.files.single.path!);
  final directory=await getApplicationDocumentsDirectory();
  final folder=Directory('${directory.path}/wallpapers');
  await folder.create(recursive:true);
  final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
  final saved=await source.copy('${folder.path}/efir_wallpaper${ext}');
  wallpaperPath=saved.path;
  await saveAppearance();
  if(mounted)setState((){});
 }
 Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Row(children:[Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text(value,style:TextStyle(color:muted,fontSize:9))]),
  Slider(value:v.clamp(min,max),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
 ]);
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Оформление',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Section('ТЕМА ОФОРМЛЕНИЯ'),
   CardSurface(child:Column(children:List.generate(themeNames.length,(i)=>RadioListTile<int>(
    dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:i,groupValue:selectedTheme,
    title:Text(themeNames[i],style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),
    subtitle:Text(i==0?'Светлая тема в стиле Telegram':'Тёмная тема в стиле Telegram',style:TextStyle(color:muted,fontSize:9)),
    onChanged:(v)async{if(v==null)return;applyPalette(v,selectedAccent);await savePalette();if(mounted)setState((){});},
   )))),
   Section('ЦВЕТОВОЙ АКЦЕНТ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(14),child:Wrap(spacing:14,runSpacing:14,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()async{applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});},
    child:Container(width:34,height:34,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?const Icon(Icons.check,color:Colors.white,size:17):null),
   ))))),
   Section('ОБОИ ЧАТОВ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Фон переписки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:10),
    GridView.builder(
     shrinkWrap:true,
     physics:const NeverScrollableScrollPhysics(),
     itemCount:chatWallpaperGradients.length,
     gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:3,mainAxisSpacing:9,crossAxisSpacing:9,childAspectRatio:1.22),
     itemBuilder:(context,i)=>GestureDetector(
      onTap:()async{chatWallpaperPreset=i;await saveAppearance();if(mounted)setState((){});},
      child:ClipRRect(
       borderRadius:BorderRadius.circular(9),
       child:Stack(fit:StackFit.expand,children:[
        DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:chatWallpaperGradients[i]))),
        CustomPaint(painter:ChatWallpaperPatternPainter(dark:i==1||i==2||i==3||i==4||i==5||i==6||i==7||i==9,preset:i)),
        if(chatWallpaperPreset==i)Container(decoration:BoxDecoration(border:Border.all(color:teal,width:3),borderRadius:BorderRadius.circular(9)),child:const Align(alignment:Alignment.topRight,child:Padding(padding:EdgeInsets.all(4),child:Icon(Icons.check_circle,color:Colors.white,size:16)))),
        Positioned(left:5,bottom:4,child:Text((i+1).toString(),style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700,shadows:[Shadow(color:Colors.black54,blurRadius:3)]))),
       ]),
      ),
     ),
    ),
    const SizedBox(height:8),
    Text('10 вариантов узоров для переписки. Выбор сохраняется и применяется ко всем локальным чатам.',style:TextStyle(color:muted,fontSize:9,height:1.35)),
   ]))),
   Section('ОБОИ И ИНТЕРФЕЙС'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.file(File(wallpaperPath!),height:120,width:double.infinity,fit:BoxFit.cover)),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('image',color:teal,size:18),title:Text('Собственные обои',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text(wallpaperPath==null?'Используется фон выбранной темы':'Изображение сохранено на устройстве',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseWallpaper),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{wallpaperPath=null;await saveAppearance();if(mounted)setState((){});},child:Text('Убрать обои',style:TextStyle(color:muted,fontSize:10)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ]))),
   const SizedBox(height:12),
   OutlinedButton.icon(onPressed:()async{applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;chatWallpaperPreset=0;interfaceTextScale=1;cardCornerRadius=12;await savePalette();await saveAppearance();if(mounted)setState((){});},icon:Glyph('refresh',color:teal,size:15),label:Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
  ]),
 );
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);


class EfirChatSettingsPage extends StatefulWidget {
 const EfirChatSettingsPage({super.key});
 @override State<EfirChatSettingsPage> createState()=>_EfirChatSettingsPageState();
}

class _EfirChatSettingsPageState extends State<EfirChatSettingsPage> {
 final Map<String,bool> switches = {
  'night_theme': false,
  'day_theme': false,
  'in_app_browser': true,
  'animations': true,
  'stickers_emoji': true,
  'media_swipe': true,
  'proximity_listen': false,
  'proximity_record': false,
  'pause_recording': true,
  'pause_media': false,
  'microphone': true,
  'direct_share': true,
  'adult_content': false,
  'send_enter': false,
  'message_preview': true,
 };
 String chatRows='Двухстрочный';
 String swipeAction='Архивировать';
 String distance='Километры';
 double messageTextSize=1.0;
 String wallpaperMode='По умолчанию';
 int chatNameColor=0;
 int chatThemeColor=0;
 double bubbleRadius=12;
 bool loading=true;
 // Serialize preference writes so rapid setting changes cannot be persisted
 // out of order when the user taps a switch repeatedly.
 Future<void> _settingsWriteQueue=Future<void>.value();
 final Map<String,int> _switchRevisions=<String,int>{};

 Future<void> _enqueueSettingsWrite(String key,Future<void> Function(SharedPreferences) action) {
  final next=_settingsWriteQueue.then((_) async {
   final prefs=await SharedPreferences.getInstance();
   await action(prefs);
  });
  _settingsWriteQueue=next.catchError((Object error,StackTrace stack){
   debugPrint('Эфир chat setting "$key" save failed: $error\\n$stack');
  });
  return _settingsWriteQueue;
 }

 T _readChatPreference<T>(SharedPreferences prefs,String key,T fallback,T? Function() read) {
  try { return read() ?? fallback; }
  catch(error) {
   debugPrint('Эфир chat setting "$key" is invalid; using default: $error');
   return fallback;
  }
 }

 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in switches.keys){
    switches[k]=_readChatPreference<bool>(p,k,switches[k]!,()=>p.getBool('efir_chat_global_'+k));
   }
   final savedRows=_readChatPreference<String>(p,'rows',chatRows,()=>p.getString('efir_chat_global_rows'));
   chatRows=['Однострочный','Двухстрочный','Трёхстрочный'].contains(savedRows)?savedRows:'Двухстрочный';
   final savedSwipe=_readChatPreference<String>(p,'swipe',swipeAction,()=>p.getString('efir_chat_global_swipe'));
   swipeAction=['Архивировать','Удалить','Закрепить','Отключить уведомления'].contains(savedSwipe)?savedSwipe:'Архивировать';
   final savedDistance=_readChatPreference<String>(p,'distance',distance,()=>p.getString('efir_chat_global_distance'));
   distance=['Километры','Мили'].contains(savedDistance)?savedDistance:'Километры';
   messageTextSize=_readChatPreference<double>(p,'text_size',messageTextSize,()=>p.getDouble('efir_chat_global_text_size')).clamp(.8,1.5).toDouble();
   final savedWallpaper=_readChatPreference<String>(p,'wallpaper',wallpaperMode,()=>p.getString('efir_chat_global_wallpaper'));
   wallpaperMode=['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'].contains(savedWallpaper)?savedWallpaper:'По умолчанию';
   chatNameColor=_readChatPreference<int>(p,'name_color',chatNameColor,()=>p.getInt('efir_chat_global_name_color')).clamp(0,accentColors.length-1).toInt();
   chatThemeColor=_readChatPreference<int>(p,'theme_color',chatThemeColor,()=>p.getInt('efir_chat_global_theme_color')).clamp(0,accentColors.length-1).toInt();
   bubbleRadius=_readChatPreference<double>(p,'bubble_radius',bubbleRadius,()=>p.getDouble('efir_chat_global_bubble_radius')).clamp(4,24).toDouble();
  } catch(error,stack) {
   debugPrint('Эфир chat settings load failed: $error\\n$stack');
  } finally {
   if(mounted)setState(()=>loading=false);
  }
 }
 Future<void> _toggle(String k,bool v) async {
  // Day and night chat themes are mutually exclusive.
  final revision=(_switchRevisions[k]??0)+1;
  _switchRevisions[k]=revision;
  setState((){
   switches[k]=v;
   if(v && k=='night_theme') switches['day_theme']=false;
   if(v && k=='day_theme') switches['night_theme']=false;
  });
  await _enqueueSettingsWrite(k,(p) async {
   if(_switchRevisions[k]!=revision)return;
   await p.setBool('efir_chat_global_'+k,v);
   if(v && k=='night_theme') await p.setBool('efir_chat_global_day_theme',false);
   if(v && k=='day_theme') await p.setBool('efir_chat_global_night_theme',false);
   if(k=='message_preview') await p.setBool('efir_chat_global_message_preview',v);
  });
 }
 Future<void> _saveString(String k,String v) async {
  setState((){
   if(k=='rows')chatRows=v;
   if(k=='swipe')swipeAction=v;
   if(k=='distance')distance=v;
   if(k=='wallpaper')wallpaperMode=v;
  });
  await _enqueueSettingsWrite(k,(p) async {
   await p.setString('efir_chat_global_'+k,v);
  });
 }
 Future<void> _saveTextSize(double v) async {
  setState(()=>messageTextSize=v);
  await _enqueueSettingsWrite('text_size',(p) async {
   await p.setDouble('efir_chat_global_text_size',v);
  });
 }
 Future<void> _saveChatColor(String key,int v) async {
  setState((){if(key=='name_color')chatNameColor=v;else chatThemeColor=v;});
  await _enqueueSettingsWrite(key,(p) async {
   await p.setInt('efir_chat_global_'+key,v);
  });
 }
 Future<void> _saveBubbleRadius(double v) async {
  setState(()=>bubbleRadius=v);
  await _enqueueSettingsWrite('bubble_radius',(p) async {
   await p.setDouble('efir_chat_global_bubble_radius',v);
  });
 }
 Widget _colorChoices(String title,int selected,String key)=>Padding(
  padding:const EdgeInsets.fromLTRB(10,10,10,12),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
   const SizedBox(height:10),
   Wrap(spacing:12,runSpacing:10,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()=>_saveChatColor(key,i),
    child:Container(width:27,height:27,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selected==i?ink:line,width:selected==i?2.5:1)),
     child:selected==i?const Icon(Icons.check,color:Colors.white,size:14):null),
   ))),
  ]),
 );
 Widget _section(String title)=>Padding(
  padding:const EdgeInsets.fromLTRB(2,18,2,7),
  child:Text(title.toUpperCase(),style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w600,letterSpacing:.35)),
 );
 Widget _switch(String key,String title,{String? subtitle})=>SwitchListTile(
  dense:false,contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:3),
  activeThumbColor:teal,value:switches[key]??false,onChanged:(v)=>_toggle(key,v),
  title:Text(title,style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w500)),
  subtitle:subtitle==null?null:Text(subtitle,style:TextStyle(color:muted,fontSize:12,height:1.3)),
 );
 Widget _choice(String title,String value,List<String> options,String key)=>ListTile(
  dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),
  title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
  subtitle:Text(value,style:TextStyle(color:muted,fontSize:9)),
  trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>showModalBottomSheet(context:context,backgroundColor:surface,
   shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(16))),
   builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    Padding(padding:const EdgeInsets.all(14),child:Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),
    ...options.map((v)=>ListTile(dense:true,title:Text(v,style:TextStyle(color:ink,fontSize:14)),trailing:value==v?Glyph('check',color:teal,size:16):null,onTap:(){_saveString(key,v);Navigator.pop(ctx);})),
   ]))),
 );
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,
   leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),
   title:Text('Настройки чатов',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(
   padding:const EdgeInsets.fromLTRB(16,6,16,24),
   children:[
    _section('Список чатов'),
    CardSurface(child:Column(children:[
     _choice('Количество строк в чате',chatRows,['Двухстрочный','Трёхстрочный'],'rows'),
     Divider(height:1,color:line),
     _choice('Смахивание влево',swipeAction,['Архивировать','Удалить','Закрепить','Отключить уведомления'],'swipe'),
     Divider(height:1,color:line),
     _switch('night_theme','Смена темы ночью',subtitle:'Автоматически переключать оформление в ночное время'),
     _switch('in_app_browser','Встроенный браузер',subtitle:'Открывать ссылки внутри приложения'),
     _switch('animations','Анимации',subtitle:'Настройки анимации и экономии заряда'),
     _switch('stickers_emoji','Стикеры и эмодзи',subtitle:'Управление панелью эмодзи и реакциями'),
    ])),
    _section('Медиафайлы и звук'),
    CardSurface(child:Column(children:[
     _switch('media_swipe','Листать медиафайлы по нажатию',subtitle:'Переключать фото нажатием у края экрана'),
     _switch('proximity_listen','Поднести и слушать',subtitle:'Переключать звук на верхний динамик при поднесении телефона'),
     _switch('proximity_record','Поднести и говорить',subtitle:'Записывать голосовое сообщение при поднесении телефона'),
     _switch('pause_recording','Пауза музыки при записи',subtitle:'Приостанавливать воспроизведение во время записи видеосообщения'),
     _switch('pause_media','Пауза музыки при запуске медиа',subtitle:'Приостанавливать музыку при воспроизведении медиа'),
     _switch('microphone','Микрофон',subtitle:'Записывать звук с микрофона при съёмке видео'),
    ])),
    _section('Прочие настройки'),
    CardSurface(child:Column(children:[
     _switch('direct_share','Direct Share',subtitle:'Показывать недавние чаты в системном меню отправки'),
     _switch('adult_content','Показ материалов 18+',subtitle:'Не скрывать материалы, предназначенные только для взрослых'),
     _switch('send_enter','Отправка по Enter',subtitle:'Отправлять сообщение нажатием Enter вместо переноса строки'),
     _choice('Мера расстояния',distance,['Километры','Мили'],'distance'),
    ])),
    _section('Внешний вид переписки'),
    CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Padding(padding:const EdgeInsets.fromLTRB(10,12,10,0),child:Row(children:[
      Expanded(child:Text('Размер текста сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),
      Text('${(messageTextSize*100).round()}%',style:TextStyle(color:muted,fontSize:9)),
     ])),
     Slider(value:messageTextSize.clamp(.8,1.5),min:.8,max:1.5,divisions:14,activeColor:teal,inactiveColor:line,onChanged:_saveTextSize),
     _switch('message_preview','Предварительный просмотр сообщений'),
     _choice('Обои чатов',wallpaperMode,['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'],'wallpaper'),
     Divider(height:1,color:line),
     _colorChoices('Цвет имени',chatNameColor,'name_color'),
     Divider(height:1,color:line),
     _colorChoices('Цветовая тема',chatThemeColor,'theme_color'),
     _switch('day_theme','Переключение на дневную тему'),
     ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      title: Text('Настройки темы', style: TextStyle(color: ink, fontSize: 11)),
      trailing: Glyph('chevron', color: muted, size: 14),
      onTap: () {
       showModalBottomSheet<void>(
        context: context,
        backgroundColor: surface,
        builder: (ctx) => SafeArea(
         child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
           mainAxisSize: MainAxisSize.min,
           children: [
            Text('Настройки темы', style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Цветовая тема и цвет имени задаются выше.', style: TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 8),
            TextButton(
             onPressed: () => Navigator.pop(ctx),
             child: Text('Готово', style: TextStyle(color: teal)),
            ),
           ],
          ),
         ),
        ),
       );
      },
     ),
     Padding(padding:const EdgeInsets.fromLTRB(10,10,10,0),child:Row(children:[Expanded(child:Text('Углы блоков сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text('${bubbleRadius.round()} px',style:TextStyle(color:muted,fontSize:9))])),
     Slider(value:bubbleRadius.clamp(4,24),min:4,max:24,divisions:20,activeColor:teal,inactiveColor:line,onChanged:_saveBubbleRadius),
    ])),
    Padding(padding:const EdgeInsets.only(top:12),child:Text('Выбранные параметры сохраняются на этом устройстве.',style:TextStyle(color:muted,fontSize:9))),
   ],
  ),
 );
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const SizedBox(height:12),SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 bool lockEnabled=false,hasPin=false,biometricAvailable=false,loading=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}
  final pin=await efirSecureStorage.read(key:'efir_app_pin');
  lockEnabled=(p.getBool('efir_app_lock_enabled')??false)&&pin!=null&&pin.isNotEmpty;
  hasPin=pin!=null&&pin.isNotEmpty;efirAppLockState.value=lockEnabled;
  try{biometricAvailable=await efirLocalAuth.isDeviceSupported();}catch(_){}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Future<void> _setupPin()async{
  final one=TextEditingController(),two=TextEditingController();
  final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Настроить PIN-код',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),content:Column(mainAxisSize:MainAxisSize.min,children:[
   Text('Придумай код из 4–6 цифр. Он будет храниться в зашифрованном хранилище устройства.',style:TextStyle(color:muted,fontSize:10)),
   const SizedBox(height:12),TextField(controller:one,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Новый PIN-код',counterText:'')),
   TextField(controller:two,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Повтори PIN-код',counterText:'')),
  ]),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),FilledButton(onPressed:(){if(one.text.length<4||one.text.length>6||one.text!=two.text){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Коды не совпадают или имеют неверную длину')));return;}Navigator.pop(d,true);},style:FilledButton.styleFrom(backgroundColor:teal),child:const Text('Сохранить'))]));
  if(result==true){
   try{await efirSecureStorage.write(key:'efir_app_pin',value:one.text);final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',true);efirAppLockState.value=true;if(mounted)setState((){hasPin=true;lockEnabled=true;});}
   catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить PIN в защищённом хранилище')));}
  }
  one.dispose();two.dispose();
 }
 Future<void> _disableLock()async{
  final pin=TextEditingController();
  final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Отключить блокировку',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:pin,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Текущий PIN-код',counterText:'')),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:Text('Продолжить',style:TextStyle(color:teal))) ]));
  if(ok==true){final saved=await efirSecureStorage.read(key:'efir_app_pin');if(saved==pin.text){await efirSecureStorage.delete(key:'efir_app_pin');final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',false);efirAppLockState.value=false;if(mounted)setState((){hasPin=false;lockEnabled=false;});}else if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Неверный PIN-код')));}}
  pin.dispose();
 }
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),if(lockEnabled)Icon(Icons.verified_user_outlined,color:teal,size:17)]),
   const SizedBox(height:5),Text(loading?'Проверяем защищённое хранилище…':lockEnabled?'PIN-код включён. При возвращении в приложение потребуется разблокировка.': 'Блокировка выключена. Включение не затрагивает музыку, переписки и настройки.',style:TextStyle(color:muted,fontSize:9,height:1.45)),
   const SizedBox(height:10),SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:loading?null:lockEnabled?_disableLock:_setupPin,icon:Icon(lockEnabled?Icons.lock_open_outlined:Icons.lock_outline,color:teal,size:16),label:Text(loading?'Подождите':lockEnabled?'Отключить блокировку':hasPin?'Включить блокировку':'Настроить PIN-код',style:TextStyle(color:teal,fontSize:10)))),
   if(biometricAvailable)Padding(padding:const EdgeInsets.only(top:4),child:Text('Можно разблокировать через биометрию или системный PIN-код телефона.',style:TextStyle(color:muted,fontSize:8.5)))
  ]))),
  Section('ВАЖНО'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('PIN хранится через Android Keystore в зашифрованном хранилище. Биометрия проверяется системным механизмом Android. Это локальная защита устройства; серверная авторизация и сквозное шифрование переписки требуют отдельного этапа.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир notification settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String k,bool v) async {
  final previous=values[k]!;
  setState(()=>values[k]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_notif_'+k,v);
   if(!saved)throw StateError('Notification preference was not saved');
  } catch(error) {
   debugPrint('Эфир notification setting save failed: $error');
   if(mounted)setState(()=>values[k]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку уведомлений.')));
  }
 }
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   Padding(padding:const EdgeInsets.only(top:12),child:Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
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
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final Map<String,Map<String,dynamic>> listeningStats;final ValueChanged<int> onPlay;final ValueChanged<String> onPlayPlaylist;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.listeningStats,required this.onPlay,required this.onPlayPlaylist,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[Padding(padding:EdgeInsets.all(16),child:Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();final playlistSeconds=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0));final playlistPlays=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['plays'] as int? ?? 0));
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),SizedBox(height:8),Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),SizedBox(height:4),Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover(widget.tracks.firstWhere((t)=>e.value.contains(t.path),orElse:()=>Track('', '')).artworkPath??'assets/chill_morning.jpg',size:48,radius:8),title:Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:Text('${e.value.length} треков · ${e.value.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0))~/60} мин прослушивания',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)Padding(padding:EdgeInsets.all(18),child:Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[Expanded(child:Text('${items.length} треков · ${(playlistSeconds/3600).floor()} ч ${((playlistSeconds%3600)/60).floor()} мин · $playlistPlays запусков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:items.isEmpty?null:()=>widget.onPlayPlaylist(name!),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:10))),TextButton(onPressed:_addTrack,child:Text('Добавить',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)Padding(padding:EdgeInsets.all(20),child:Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final Map<String,Map<String,dynamic>> listeningStats;final Map<String,String> trackGenres;final Future<void> Function(String,String?) onSetGenre;final ValueChanged<int> onPlay;final ValueChanged<List<Track>> onPlayCollection;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.listeningStats,required this.trackGenres,required this.onSetGenre,required this.onPlay,required this.onPlayCollection,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();String? selectedGenre;static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Классика','Relax','Подкаст'];
 List<String> get _availableGenres=>(<String>{...tags,...widget.trackGenres.values}).toList()..sort();
  Future<void> _chooseGenre(Track track) async {final value=await showModalBottomSheet<String?>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(context)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[Padding(padding:EdgeInsets.all(16),child:Text('Жанр: ${track.title}',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),..._availableGenres.map((tag)=>ListTile(dense:true,title:Text(tag,style:TextStyle(color:ink,fontSize:11)),trailing:widget.trackGenres[track.path]==tag?Icon(Icons.check,color:teal,size:18):null,onTap:()=>Navigator.pop(context,tag))),ListTile(dense:true,title:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)),onTap:()=>Navigator.pop(context,'__none__'))])));if(value!=null)await widget.onSetGenre(track.path,value=='__none__'?null:value);}
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){
  final q=input.text.trim().toLowerCase();
  final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)&&(selectedGenre==null||widget.trackGenres[e.value.path]==selectedGenre)).toList();
  final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
  final genreTracks=widget.tracks.where((t)=>widget.trackGenres[t.path]==selectedGenre).toList();
  final totalSeconds=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['seconds'] as int? ?? 0));
  final totalPlays=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['plays'] as int? ?? 0));
  final topTracks=widget.tracks.where((t)=>widget.listeningStats.containsKey(t.path)).toList()..sort((a,b)=>(widget.listeningStats[b.path]?['seconds'] as int? ?? 0).compareTo(widget.listeningStats[a.path]?['seconds'] as int? ?? 0));

 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Статистика прослушивания'),
  Container(padding:EdgeInsets.all(14),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(16),border:Border.all(color:line.withOpacity(.7))),child:Row(children:[
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${(totalSeconds/3600).floor()} ч ${((totalSeconds%3600)/60).floor()} мин',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Время прослушивания',style:TextStyle(color:muted,fontSize:9))])),
   Container(width:1,height:32,color:line),
   Expanded(child:Padding(padding:EdgeInsets.only(left:14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$totalPlays',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Запусков треков',style:TextStyle(color:muted,fontSize:9))])))
  ])),
  Section('Чаще всего слушали'),
  if(topTracks.isEmpty)Padding(padding:EdgeInsets.all(10),child:Text('Статистика появится по мере прослушивания музыки.',style:TextStyle(color:muted,fontSize:10))) else ...topTracks.take(5).map((t)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(t.artworkPath??'assets/mountain_cover.jpg',size:34),title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('${((widget.listeningStats[t.path]?['seconds'] as int? ?? 0)/60).floor()} мин · ${widget.listeningStats[t.path]?['plays']??0} запусков',style:TextStyle(color:muted,fontSize:9)),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)))),
  Section('Жанровая статистика'),
  ..._availableGenres.map((genre){final genrePaths=widget.trackGenres.entries.where((e)=>e.value==genre).map((e)=>e.key).toSet();final seconds=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0));final plays=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['plays'] as int? ?? 0));final count=genrePaths.length;return count==0?const SizedBox.shrink():Padding(padding:EdgeInsets.only(bottom:7),child:InkWell(onTap:()=>setState(()=>selectedGenre=selectedGenre==genre?null:genre),borderRadius:BorderRadius.circular(12),child:Container(padding:EdgeInsets.symmetric(horizontal:11,vertical:9),decoration:BoxDecoration(color:selectedGenre==genre?teal.withOpacity(.14):tile,borderRadius:BorderRadius.circular(12)),child:Row(children:[Expanded(child:Text(genre,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),Text('$count тр. · ${(seconds/60).floor()} мин · $plays запусков',style:TextStyle(color:muted,fontSize:9))]))));}),
  Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:_availableGenres.map((s)=>ActionChip(label:Text(s,style:TextStyle(color:selectedGenre==s?Colors.white:ink,fontSize:9)),backgroundColor:selectedGenre==s?teal:tile,side:BorderSide.none,onPressed:(){setState(()=>selectedGenre=selectedGenre==s?null:s);})).toList()),if(selectedGenre!=null)...[Row(children:[Expanded(child:Section('Жанр: $selectedGenre')),TextButton(onPressed:()=>setState(()=>selectedGenre=null),child:Text('Сбросить',style:TextStyle(color:teal,fontSize:9)))]),if(genreTracks.isEmpty)Text('В этом жанре пока нет треков. Назначь жанр через результаты поиска.',style:TextStyle(color:muted,fontSize:10)) else ...genreTracks.map((t)=>ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('play',color:teal,size:14),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)),onLongPress:()=>_chooseGenre(t)))],
 Row(children:[Expanded(child:Section('Недавно слушали')),if(recent.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(recent.map((i)=>widget.tracks[i]).toList()),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),if(recent.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/chill_morning.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('Прослушиваний: ${widget.listeningStats[widget.tracks[i].path]?['plays']??0} · ${((widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0)/60).floor()} мин.',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 ValueListenableBuilder<int>(valueListenable:efirFavoritesRevision,builder:(context,revision,_){
  final favoriteEntries=widget.tracks.asMap().entries.where((entry)=>widget.favorites.contains(entry.value.path)).take(8).toList();
  final favoriteTracks=widget.tracks.where((track)=>widget.favorites.contains(track.path)).toList();
  return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Section('Избранное')),if(favoriteTracks.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(favoriteTracks),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),
   if(favoriteEntries.isEmpty)Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10))
   else ...favoriteEntries.map((entry)=>ListTile(dense:true,title:Text(entry.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(entry.key))),
  ]);
 }),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover(e.value.artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text(widget.trackGenres[e.value.path]??'Жанр не задан',style:TextStyle(color:muted,fontSize:9)),trailing:PopupMenuButton<String>(icon:Glyph('more',color:muted,size:15),color:surface,onSelected:(value)=>widget.onSetGenre(e.value.path,value=='__none__'?null:value),itemBuilder:(_)=>[..._availableGenres.map((tag)=>PopupMenuItem(value:tag,child:Text(tag,style:TextStyle(color:ink,fontSize:11)))),PopupMenuItem(value:'__none__',child:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)))]),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),SizedBox(height:13),
  Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),SizedBox(height:15),
  Row(children:[Text('12:34',style:TextStyle(color:ink,fontSize:9)),Expanded(child:Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
},multiLine:true).firstMatch(message);
    if(match==null)return;
    try {
      final appDir=await getApplicationDocumentsDirectory();
      final mediaDir=Directory('${appDir.path}${Platform.pathSeparator}efir_chat_media').absolute;
      final file=File(match.group(1)!.trim()).absolute;
      // Only remove files created inside Эфир's own chat-media folder.
      if(file.parent.path!=mediaDir.path)return;
      if(await file.exists())await file.delete();
    } catch(error) {
      debugPrint('Эфир chat attachment cleanup failed: $error');
    }
  }

  // Keep index-based message metadata aligned when a message is removed.
  void _removeMessageAt(int index) {
    if (index < 0 || index >= widget.messages.length) return;
    final removedMessage=widget.messages[index];
    // File cleanup is independent of the synchronous message-list update.
    unawaited(_cleanupMessageAttachment(removedMessage));
    widget.messages.removeAt(index);
    final updatedReactions = <int, String>{};
    for (final entry in reactions.entries) {
      if (entry.key < index) updatedReactions[entry.key] = entry.value;
      if (entry.key > index) updatedReactions[entry.key - 1] = entry.value;
    }
    reactions
      ..clear()
      ..addAll(updatedReactions);
    if (pinnedIndex == index) {
      pinnedIndex = null;
    } else if (pinnedIndex != null && pinnedIndex! > index) {
      pinnedIndex = pinnedIndex! - 1;
    }
    final updatedSelection = selectedMessages
        .where((selected) => selected != index)
        .map((selected) => selected > index ? selected - 1 : selected)
        .toSet();
    selectedMessages
      ..clear()
      ..addAll(updatedSelection);
  }

  void _toggleMessageSelection(int index){
    if(!mounted||index<0||index>=widget.messages.length)return;
    setState(()=>selectedMessages.contains(index)?selectedMessages.remove(index):selectedMessages.add(index));
  }
  Future<void> _deleteSelectedMessages() async {
    if(selectedMessages.isEmpty)return;
    final snapshot=<int,String>{
      for(final index in selectedMessages)
        if(index>=0&&index<widget.messages.length) index:widget.messages[index],
    };
    if(snapshot.isEmpty)return;
    final count=snapshot.length;
    final ok=await showDialog<bool>(context:context,builder:(dialog)=>AlertDialog(
      backgroundColor:surface,title:Text('Удалить '+count.toString()+' сообщений?',style:TextStyle(color:ink,fontSize:14)),
      content:Text('Сообщения будут удалены из этой переписки на этом устройстве.',style:TextStyle(color:muted,fontSize:11)),
      actions:[TextButton(onPressed:()=>Navigator.pop(dialog,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(dialog,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))],
    ));
    if(ok==true&&mounted){
      final indices=snapshot.keys.where((index)=>
        index>=0&&index<widget.messages.length&&widget.messages[index]==snapshot[index]
      ).toList()..sort((a,b)=>b.compareTo(a));
      setState((){
        for(final index in indices){_removeMessageAt(index);}
        selectedMessages.clear();
      });
      if(indices.length!=snapshot.length){
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Некоторые сообщения уже изменились и не были удалены.')));
      }
      if(indices.isNotEmpty){await _saveSettings();_changed();}
    }
  }

  Future<void> _messageActions(int index) async {
    if (index < 0 || index >= widget.messages.length) return;
    final message = widget.messages[index];
    final action = await showModalBottomSheet<String>(
      context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => SafeArea(child: Column(mainAxisSize: MainAxisSize.min, children: [
        Padding(padding: const EdgeInsets.all(14), child: Text(message.split('\n').first, maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 11, fontWeight: FontWeight.w600))),
        _actionTile(sheet, 'reply', Icons.reply_rounded, 'Ответить'),
        _actionTile(sheet, 'copy', Icons.copy_rounded, 'Копировать'),
        if (message.startsWith('Вы: ')) _actionTile(sheet, 'edit', Icons.edit_outlined, 'Изменить'),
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
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Clipboard.setData(ClipboardData(text: message));
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Текст скопирован')));
        } catch (error) {
          debugPrint('Эфир chat message copy failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось скопировать текст.')),
          );
        }
        break;
      case 'edit':
        final controller = TextEditingController(
          text: message.startsWith('Вы: ') ? message.substring(4) : message,
        );
        final edited = await showDialog<String>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Изменить сообщение', style: TextStyle(color: ink, fontSize: 14)),
          content: TextField(controller: controller, autofocus: true, maxLines: 4, style: TextStyle(color: ink, fontSize: 12)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, controller.text.trim()), child: Text('Сохранить', style: TextStyle(color: teal))),
          ],
        ));
        controller.dispose();
        if (edited != null && edited.isNotEmpty && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => widget.messages[index] = message.startsWith('Вы: ') ? 'Вы: $edited' : edited);
          _changed();
        }
        break;
      case 'forward':
        if(!isOriginalMessage()){showStaleMessageNotice();break;}
        try {
          await Share.share(message, subject: 'Сообщение из Эфира');
        } catch (error) {
          debugPrint('Эфир chat forward failed: $error');
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Не удалось открыть меню пересылки.')),
          );
        }
        break;
      case 'react':
        final emoji = await showModalBottomSheet<String>(context: context, backgroundColor: surface, builder: (sheet) => SafeArea(
          child: Padding(padding: const EdgeInsets.all(18), child: Wrap(alignment: WrapAlignment.spaceAround, children: ['❤️','👍','😂','🔥','👏','🎵'].map((e) => IconButton(onPressed: () => Navigator.pop(sheet, e), icon: Text(e, style: const TextStyle(fontSize: 25)))).toList())),
        ));
        if (emoji != null) {
          if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
            if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
            break;
          }
          setState(() => reactions[index] = emoji);
          await _saveSettings();
        }
        break;
      case 'pin':
        if (!mounted || index < 0 || index >= widget.messages.length || widget.messages[index] != message) {
          if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Сообщение изменилось или уже удалено.')));
          break;
        }
        setState(() => pinnedIndex = pinnedIndex == index ? null : index);
        await _saveSettings();
        break;
      case 'delete':
        final ok = await showDialog<bool>(context: context, builder: (dialog) => AlertDialog(
          backgroundColor: surface, title: Text('Удалить сообщение?', style: TextStyle(color: ink, fontSize: 14)),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialog, false), child: Text('Отмена', style: TextStyle(color: muted))),
            TextButton(onPressed: () => Navigator.pop(dialog, true), child: const Text('Удалить', style: TextStyle(color: Colors.redAccent))),
          ],
        ));
        if (ok == true && mounted) {
          if(!isOriginalMessage()){showStaleMessageNotice();break;}
          setState(() => _removeMessageAt(index));
          await _saveSettings(); _changed();
        }
        break;
    }
  }

  Future<void> _openChatSettings() async {
    await showModalBottomSheet<void>(context: context, backgroundColor: surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
      builder: (sheet) => StatefulBuilder(builder: (sheet, refresh) => SafeArea(child: Padding(
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 22),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Настройки чата', style: TextStyle(color: ink, fontSize: 15, fontWeight: FontWeight.w700)),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Без уведомлений', style: TextStyle(color: ink, fontSize: 11)), value: mutedChat, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => mutedChat = v); refresh(() {}); await _saveSettings(); }),
          SwitchListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('Компактные сообщения', style: TextStyle(color: ink, fontSize: 11)), value: compactMode, activeColor: teal, onChanged: (v) async { if(!mounted)return; setState(() => compactMode = v); refresh(() {}); await _saveSettings(); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.cleaning_services_outlined, color: Colors.redAccent, size: 18), title: const Text('Очистить историю', style: TextStyle(color: Colors.redAccent, fontSize: 11)), onTap: () async {
            final ok = await showDialog<bool>(context: sheet, builder: (d) => AlertDialog(backgroundColor: surface,
              title: Text('Очистить переписку?', style: TextStyle(color: ink, fontSize: 14)),
              content: Text('Все сообщения этого чата будут удалены на этом устройстве.', style: TextStyle(color: muted, fontSize: 11)),
              actions: [
                TextButton(onPressed: () => Navigator.pop(d, false), child: Text('Отмена', style: TextStyle(color: muted))),
                TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Очистить', style: TextStyle(color: Colors.redAccent))),
              ]));
            if (ok == true && mounted) {
              final previousMessages = List<String>.from(widget.messages);
              setState(() {
                widget.messages.clear();
                pinnedIndex = null;
                reactions.clear();
                selectedMessages.clear();
                replyTo = null;
              });
              unawaited(Future.wait(previousMessages.map(_cleanupMessageAttachment)));
              await _saveSettings();
              if (!mounted) return;
              _changed();
              Navigator.pop(sheet);
            }
          }),
          const Divider(height: 18),
          Text('ДОПОЛНИТЕЛЬНЫЕ НАСТРОЙКИ', style: TextStyle(color: muted, fontSize: 9, fontWeight: FontWeight.w700)),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.notifications_active_outlined, color: teal, size: 18), title: Text('Звук и вибрация', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Звук и вибрация', 'Выбор отдельного звука, вибрации и режима уведомлений будет доступен после внедрения системных уведомлений.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.visibility_outlined, color: teal, size: 18), title: Text('Предпросмотр сообщений', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Предпросмотр сообщений', 'Здесь появится управление показом текста сообщений в уведомлениях.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.download_outlined, color: teal, size: 18), title: Text('Автозагрузка медиа', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Автозагрузка медиа', 'Можно будет выбрать, какие фото, видео и документы загружать автоматически по Wi-Fi или мобильной сети.'); }),
          ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: Icon(Icons.group_outlined, color: teal, size: 18), title: Text('Права участников', style: TextStyle(color: ink, fontSize: 11)), onTap: () { Navigator.pop(sheet); _comingSoon('Права участников', 'Управление администраторами, приглашениями и разрешениями группы появится для групповых чатов.'); }),
          Text('Локальные настройки сохраняются на этом устройстве. Серверные функции пока представлены заглушками.', style: TextStyle(color: muted, fontSize: 9)),
        ]),
      ))),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pinned = pinnedIndex != null && pinnedIndex! < widget.messages.length ? widget.messages[pinnedIndex!] : null;
    // Apply the selected chat-wide theme locally without changing the app palette.
    final bg = _chatBackgroundColor;
    final tile = _chatSurfaceColor;
    final ink = _chatTextColor;
    final muted = _chatMutedColor;
    final surface = _chatDialogSurface;
    final chatBackground = bg;
    return Scaffold(
      backgroundColor: chatBackground,
      appBar: AppBar(backgroundColor: chatBackground, elevation: 0,
        leading: IconButton(onPressed: () => Navigator.pop(context), icon: Glyph('back', size: 18)),
        title: Row(children:[UserAvatar(label:widget.name,radius:17),const SizedBox(width:9),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
          Text(widget.name, style: TextStyle(color: _chatNameTint, fontSize: 14, fontWeight: FontWeight.w700)),
          Text(mutedChat ? 'Уведомления отключены' : 'Локальный чат', style: TextStyle(color: muted, fontSize: 9)),
        ]))]),
        actions: selectedMessages.isNotEmpty ? [
          Center(child:Text(selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),
          IconButton(tooltip:'Выбрать все',onPressed:()=>setState(()=>selectedMessages..clear()..addAll(List.generate(widget.messages.length,(i)=>i))),icon:Icon(Icons.select_all,color:teal)),
          IconButton(tooltip:'Копировать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Clipboard.setData(ClipboardData(text:snapshot.join('\\n')));if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Выбранные сообщения скопированы')));}catch(error){debugPrint('Эфир selected chat copy failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось скопировать выбранные сообщения.')));}},icon:Icon(Icons.copy,color:teal)),
          IconButton(tooltip:'Переслать выбранное',onPressed:()async{final ids=selectedMessages.where((i)=>i>=0&&i<widget.messages.length).toList()..sort();if(ids.isEmpty)return;final snapshot=ids.map((i)=>widget.messages[i]).toList(growable:false);try{await Share.share(snapshot.join('\\n'));}catch(error){debugPrint('Эфир selected chat forward failed: $error');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть меню пересылки.')));}},icon:Icon(Icons.forward,color:teal)),
          IconButton(tooltip:'Удалить выбранное',onPressed:_deleteSelectedMessages,icon:Icon(Icons.delete_outline,color:Colors.redAccent)),
          IconButton(tooltip:'Отменить выделение',onPressed:()=>setState(()=>selectedMessages.clear()),icon:Icon(Icons.close,color:muted)),
        ] : [
          IconButton(tooltip: 'Поиск по переписке', onPressed: _searchMessages, icon: Icon(Icons.search_rounded, color: teal, size: 19)),
          IconButton(tooltip: 'Аудиозвонок', onPressed: () => _callPlaceholder(false), icon: Icon(Icons.call_outlined, color: teal, size: 18)),
          IconButton(tooltip: 'Видеозвонок', onPressed: () => _callPlaceholder(true), icon: Icon(Icons.videocam_outlined, color: teal, size: 19)),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: teal, size: 20),
            color: surface,
            onSelected: (v) { if (v == 'settings') _openChatSettings(); else _openChatTools(); },
            itemBuilder: (_) => [
              PopupMenuItem(value: 'tools', child: Text('Дополнительные функции', style: TextStyle(color: ink, fontSize: 11))),
              PopupMenuItem(value: 'settings', child: Text('Настройки чата', style: TextStyle(color: ink, fontSize: 11))),
            ],
          ),
        ],
      ),
      body: Stack(fit:StackFit.expand,children:[
        Positioned.fill(child:Builder(builder:(context){
          final preset=chatWallpaperGradients[chatWallpaperPreset.clamp(0,chatWallpaperGradients.length-1).toInt()];
          final customWallpaper=wallpaperPath!=null&&File(wallpaperPath!).existsSync();
          final noWallpaper=wallpaperMode=='Без обоев';
          final lightHaze=wallpaperMode=='Светлая дымка';
          final darkHaze=wallpaperMode=='Тёмная дымка';
          final warmGraphite=wallpaperMode=='Тёплый графит';
          final darkPattern=nightChatTheme||darkHaze||warmGraphite||selectedTheme==1;
          return Stack(fit:StackFit.expand,children:[
            if(noWallpaper)
              ColoredBox(color:_chatBackgroundColor)
            else if(lightHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFFF7FAFC),Color(0xFFE7EEF3)])))
            else if(darkHaze)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0xFF253544),Color(0xFF17212B)])))
            else if(warmGraphite)
              const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:[Color(0xFF49433F),Color(0xFF292A2D)])))
            else if(customWallpaper)
              Image.file(File(wallpaperPath!),fit:BoxFit.cover)
            else
              DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:preset))),
            if(!noWallpaper)Positioned.fill(child:CustomPaint(painter:ChatWallpaperPatternPainter(dark:darkPattern,preset:chatWallpaperPreset))),
            if(!noWallpaper&&!lightHaze&&!darkHaze&&!warmGraphite&&customWallpaper&&wallpaperDim>0)
              DecoratedBox(decoration:BoxDecoration(color:Colors.black.withOpacity(wallpaperDim.clamp(0,.8)))),
          ]);
        })),
        Column(children: [
        if (pinned != null) Material(color: tile, child: Padding(padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5), child: Row(children: [
          Icon(Icons.push_pin, color: teal, size: 15), const SizedBox(width: 8),
          Expanded(child: Text(pinned, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () async { setState(() => pinnedIndex = null); await _saveSettings(); }, icon: Icon(Icons.close, color: muted, size: 15)),
        ]))),
        Expanded(child: ListView.builder(padding: const EdgeInsets.all(14), itemCount: widget.messages.length, itemBuilder: (context, index) {
          final message = widget.messages[index];
          final selected=selectedMessages.contains(index);
          return Dismissible(
            key:ValueKey('chat-message-'+index.toString()+'-'+message.hashCode.toString()),
            direction:DismissDirection.endToStart,
            background:Container(margin:EdgeInsets.only(bottom:compactMode?4:8),alignment:Alignment.centerRight,padding:const EdgeInsets.only(right:18),decoration:BoxDecoration(color:Colors.redAccent,borderRadius:BorderRadius.circular(13)),child:const Row(mainAxisAlignment:MainAxisAlignment.end,children:[Icon(Icons.delete_outline,color:Colors.white),SizedBox(width:7),Text('Удалить',style:TextStyle(color:Colors.white,fontSize:11,fontWeight:FontWeight.w700))])),
            confirmDismiss:(_)=>showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Удалить сообщение?',style:TextStyle(color:ink,fontSize:14)),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:const Text('Удалить',style:TextStyle(color:Colors.redAccent)))])),
            onDismissed:(_) async {
              if (!mounted || index >= widget.messages.length ||
                  widget.messages[index] != message) {
                if (mounted) setState(() {});
                return;
              }
              setState(() => _removeMessageAt(index));
              await _saveSettings();
              _changed();
            },
            child:GestureDetector(
              onLongPress:()=>_toggleMessageSelection(index),
              onDoubleTap:()=>_messageActions(index),
              onTap:selectedMessages.isNotEmpty?()=>_toggleMessageSelection(index): (RegExp(r'https?://[^\s<>()]+',caseSensitive:false).hasMatch(message)?()=>_openMessageLink(message):null),
              child:Align(
                alignment:message.startsWith('Вы: ')?Alignment.centerRight:Alignment.centerLeft,
                child:Row(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.end,children:[
                  if(!message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(right:6,bottom:8),child:UserAvatar(label:widget.name,radius:13)),
                  AnimatedContainer(
                    duration: animationsEnabled ? const Duration(milliseconds: 180) : Duration.zero,
                    curve: Curves.easeOut,
                    constraints:BoxConstraints(maxWidth:MediaQuery.of(context).size.width*.70),
                    margin:EdgeInsets.only(bottom:compactMode?4:8),padding:EdgeInsets.all(compactMode?8:11),
                    decoration:BoxDecoration(color:selected?teal.withOpacity(.22):(nightChatTheme?(message.startsWith('Вы: ')?const Color(0xFF2B5278):const Color(0xFF263442)):(message.startsWith('Вы: ')?const Color(0xFFE2FFC7):Colors.white)),borderRadius:BorderRadius.only(topLeft:Radius.circular(bubbleRadius),topRight:Radius.circular(bubbleRadius),bottomLeft:Radius.circular(message.startsWith('Вы: ')?bubbleRadius:4),bottomRight:Radius.circular(message.startsWith('Вы: ')?4:bubbleRadius)),border:selected?Border.all(color:teal,width:1.2):(pinnedIndex==index?Border.all(color:teal,width:1.2):null),boxShadow:nightChatTheme?const []:[BoxShadow(color:Colors.black.withOpacity(.035),blurRadius:2,offset:const Offset(0,1))]),
                    child:Column(crossAxisAlignment:CrossAxisAlignment.end,children:[
                      Align(alignment:Alignment.centerLeft,child:Text((!adultContentEnabled&&RegExp(r'(\[18\+\]|\[NSFW\])',caseSensitive:false).hasMatch(message))?'🔞 Контент 18+ скрыт настройкой':message.replaceAll(RegExp(r'\[(18\+|NSFW)\]\s*',caseSensitive:false),''),style:TextStyle(color:nightChatTheme?const Color(0xFFF1F3F5):const Color(0xFF17212B),fontSize:(compactMode?10:11)*messageTextSize))),
                      if(reactions.containsKey(index))Padding(padding:const EdgeInsets.only(top:4),child:Text(reactions[index]!,style:const TextStyle(fontSize:15))),
                    ]),
                  ),
                  if(message.startsWith('Вы: '))Padding(padding:const EdgeInsets.only(left:6,bottom:8),child:UserAvatar(label:'Вы',radius:13,own:true)),
                ]),
              ),
            ),
          );
        })),
        if (selectedMessages.isNotEmpty) Container(color:tile,padding:const EdgeInsets.symmetric(horizontal:14,vertical:8),child:Row(children:[Icon(Icons.check_circle,color:teal,size:16),const SizedBox(width:8),Expanded(child:Text('Выбрано сообщений: '+selectedMessages.length.toString(),style:TextStyle(color:ink,fontSize:10))),TextButton(onPressed:_deleteSelectedMessages,child:const Text('Удалить',style:TextStyle(color:Colors.redAccent,fontSize:10))),TextButton(onPressed:()=>setState(()=>selectedMessages.clear()),child:Text('Отмена',style:TextStyle(color:muted,fontSize:10)))])),
        if (replyTo != null) Container(color: tile, padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6), child: Row(children: [
          Icon(Icons.reply, color: teal, size: 16), const SizedBox(width: 8),
          Expanded(child: Text(replyTo!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(color: ink, fontSize: 10))),
          IconButton(onPressed: () => setState(() => replyTo = null), icon: Icon(Icons.close, color: muted, size: 15)),
        ])),
        Padding(padding: const EdgeInsets.fromLTRB(8, 6, 12, 12), child: Row(children: [
          IconButton(onPressed: _attachmentOptions, icon: Icon(Icons.attach_file_rounded, color: teal, size: 19)),
          Expanded(child: TextField(controller: input, minLines: 1, maxLines: 4, textInputAction: sendByEnter ? TextInputAction.send : TextInputAction.newline, style: TextStyle(color: ink, fontSize: 11),
             decoration: InputDecoration(hintText: 'Сообщение...', hintStyle: TextStyle(fontSize: 10, color: muted), filled: true, fillColor: surface, isDense: true,
               contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
               border: OutlineInputBorder(borderRadius: BorderRadius.circular(22), borderSide: BorderSide.none)),
             onSubmitted: (_) { if (sendByEnter) _send(); })),
          const SizedBox(width: 8),
          IconButton(tooltip: 'Голосовое сообщение', onPressed: _voiceMessagePlaceholder, icon: Icon(Icons.mic_none_rounded, color: teal, size: 20)),
          GestureDetector(onTap: _send, child: CircleAvatar(radius: 18, backgroundColor: teal, child: Glyph('send', color: Colors.white, size: 15))),
        ])),
        ]),
      ]),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;
 final VoidCallback onSettings,onPlaylists,onShortsSettings,onStudio,onServiceSettings;
 const ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists,required this.onShortsSettings,required this.onStudio,required this.onServiceSettings});

 Widget _group(String title,String subtitle,List<Widget> children)=>Padding(
  padding:const EdgeInsets.only(top:18),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Padding(padding:const EdgeInsets.only(left:3,bottom:8),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w800,letterSpacing:.35)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   CardSurface(padding:const EdgeInsets.symmetric(horizontal:12,vertical:4),child:Column(children:children)),
  ]),
 );
 Widget _row(String icon,String title,String subtitle,VoidCallback action,{String? badge})=>InkWell(
  onTap:action,
  child:Padding(padding:const EdgeInsets.symmetric(vertical:11),child:Row(children:[
   Container(width:36,height:36,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:18))),
   const SizedBox(width:11),
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
   ])),
   if(badge!=null)Container(padding:const EdgeInsets.symmetric(horizontal:7,vertical:4),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(7)),child:Text(badge,style:TextStyle(color:muted,fontSize:8))),
   const SizedBox(width:5),Glyph('chevron',color:muted,size:14),
  ])),
 );

 @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.fromLTRB(16,14,16,30),children:[
  CardSurface(padding:const EdgeInsets.all(15),child:Column(children:[
   Center(child:GestureDetector(
    onTap:()async{
     final path=await Navigator.push<String>(c,MaterialPageRoute(builder:(_)=>const CameraStoryPage(avatarMode:true)));
     if(path!=null){efirProfileAvatar.value=path;final prefs=await SharedPreferences.getInstance();await prefs.setString('efir_profile_avatar_path',path);}
    },
    child:ValueListenableBuilder<String?>(valueListenable:efirProfileAvatar,builder:(context,path,_)=>Container(
     width:82,height:82,padding:const EdgeInsets.all(2),
     decoration:BoxDecoration(shape:BoxShape.circle,border:Border.all(color:teal,width:2)),
     child:ClipOval(child:path!=null&&File(path).existsSync()?Image.file(File(path),fit:BoxFit.cover):Image.asset('assets/mountain_cover.jpg',fit:BoxFit.cover)),
    )),
   )),
   const SizedBox(height:9),
   Text('Eugeni Che',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w800)),
   const SizedBox(height:3),Text('● В сети',style:TextStyle(color:teal,fontSize:9)),
   const SizedBox(height:13),
   Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[
    _stat(trackCount.toString(),'Треков'),_stat(favoriteCount.toString(),'Избранное'),_stat('12','Друзей'),
   ]),
   const SizedBox(height:12),
   SizedBox(width:double.infinity,child:OutlinedButton(
    onPressed:onSettings,style:OutlinedButton.styleFrom(foregroundColor:teal,side:BorderSide(color:line),shape:RoundedRectangleBorder(borderRadius:BorderRadius.circular(10))),
    child:const Text('Редактировать профиль',style:TextStyle(fontSize:10,fontWeight:FontWeight.w600)),
   )),
  ])),
  _group('МОЯ МЕДИАТЕКА','Личные коллекции и сохранённый контент',[
   _row('list','Плейлисты','Созданные и сохранённые подборки',onPlaylists),
   Divider(height:1,color:line),
   _row('heart','Избранное','Любимые треки и материалы',onPlaylists),
   Divider(height:1,color:line),
   _row('download','Мои загрузки','Сохранённые материалы на устройстве',onPlaylists),
  ]),
  _group('МОИ ПРОЕКТЫ','Управление публикациями и каналами',[
   _row('music','Музыка','Мои треки, релизы и альбомы',onStudio),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Шоу, выпуски и подписки',onStudio),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Мои короткие видео и публикации',onStudio),
   Divider(height:1,color:line),
   _row('group','Сообщества','Группы, каналы и чаты',onStudio),
  ]),
  _group('НАСТРОЙКИ СЕРВИСОВ','Каждый раздел будет иметь собственные категории и параметры',[
   _row('music','Музыка','Плеер, воспроизведение и библиотека',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('mic','Подкасты','Выпуски, воспроизведение и подписки',onServiceSettings,badge:'Настроить'),
   Divider(height:1,color:line),
   _row('shorts','Shorts','Лента, автозапуск, трафик и публикации',onShortsSettings),
   Divider(height:1,color:line),
   _row('chat','Чаты','Сообщения, медиа, фон и поведение',onServiceSettings),
  ]),
  _group('ДЛЯ АВТОРОВ И КОМПАНИЙ','Отдельные рабочие пространства и инструменты',[
   _row('compose','Кабинет автора','Публикации, аудитория и инструменты автора',onStudio),
   Divider(height:1,color:line),
   _row('briefcase','Рекламный кабинет','Кампании, размещения и рекламные материалы',onStudio),
   Divider(height:1,color:line),
   _row('chart','Монетизация и доходы','Статистика, начисления и выплаты',onStudio),
  ]),
  _group('ФИНАНСЫ','Платежи, баланс и история операций',[
   _row('wallet','Кошелёк Эфира','Баланс и способы оплаты',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
   Divider(height:1,color:line),
   _row('card','Платежи и подписки','История операций и активные подписки',()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirWalletPage()))),
  ]),
  _group('АККАУНТ И ПРИЛОЖЕНИЕ','Личные данные, безопасность и общие параметры',[
   _row('user','Профиль и личные данные','Имя, фотография и информация о себе',onSettings),
   Divider(height:1,color:line),
   _row('lock','Конфиденциальность','Безопасность и доступ к аккаунту',onSettings),
   Divider(height:1,color:line),
   _row('settings','Общие настройки','Оформление, уведомления и память',onSettings),
  ]),
 ]);
 Widget _stat(String n,String t)=>Column(children:[
  Text(n,style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w800)),
  const SizedBox(height:2),Text(t,style:TextStyle(color:muted,fontSize:9)),
 ]);
}

class EfirServiceSettingsHubPage extends StatelessWidget{
 const EfirServiceSettingsHubPage({super.key});
 Widget _item(BuildContext c,String icon,String title,String subtitle,Widget page)=>Padding(
  padding:const EdgeInsets.only(bottom:9),
  child:CardSurface(child:InkWell(onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>page)),
   child:Padding(padding:const EdgeInsets.symmetric(horizontal:12,vertical:13),child:Row(children:[
    Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.10),borderRadius:BorderRadius.circular(11)),child:Center(child:Glyph(icon,color:teal,size:19))),
    const SizedBox(width:11),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
     const SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9)),
    ])),Glyph('chevron',color:muted,size:14),
   ]))),
  ),
 );
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки сервисов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text('У каждого направления «Эфира» — собственные параметры и управление.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:16),Section('МЕДИА И КОНТЕНТ'),
   _item(c,'music','Музыка','Воспроизведение, управление библиотекой и загрузками',const EfirMediaPreferencesPage(service:'music')),
   _item(c,'mic','Подкасты','Выпуски, подписки и параметры прослушивания',const EfirMediaPreferencesPage(service:'podcasts')),
   _item(c,'shorts','Shorts','Лента, автозапуск, трафик и публикации',const ShortsSettingsPage()),
   const SizedBox(height:7),Section('ОБЩЕНИЕ'),
   _item(c,'chat','Чаты','Оформление, уведомления, медиа и поведение',const EfirChatSettingsPage()),
  ]),
 );
}

class EfirMediaPreferencesPage extends StatefulWidget{
 final String service;
 const EfirMediaPreferencesPage({super.key,required this.service});
 @override State<EfirMediaPreferencesPage> createState()=>_EfirMediaPreferencesPageState();
}
class _EfirMediaPreferencesPageState extends State<EfirMediaPreferencesPage>{
 late final Map<String,bool> values;
 late final Map<String,String> labels;
 bool loading=true;
 bool get isMusic=>widget.service=='music';
 String get prefix=>'efir_${widget.service}_';
 @override void initState(){
  super.initState();
  values=isMusic
   ?{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next':true,'download_wifi_only':false,'normalize_volume':false,'remember_queue':true}
   :{'background_playback':true,'pause_on_disconnect':true,'resume_after_calls':true,'auto_next_episode':false,'download_wifi_only':true,'new_episode_alerts':true,'remember_position':true,'auto_remove_finished':false};
  labels=isMusic
   ?{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next':'Автоматически включать следующий трек','download_wifi_only':'Загружать только по Wi-Fi','normalize_volume':'Выравнивание громкости','remember_queue':'Запоминать очередь'}
   :{'background_playback':'Фоновое воспроизведение','pause_on_disconnect':'Ставить на паузу при отключении гарнитуры','resume_after_calls':'Возобновлять после звонка','auto_next_episode':'Автоматически включать следующий выпуск','download_wifi_only':'Загружать только по Wi-Fi','new_episode_alerts':'Уведомлять о новых выпусках','remember_position':'Запоминать позицию прослушивания','auto_remove_finished':'Удалять прослушанные выпуски'};
  _load();
 }
 Future<void> _load()async{
  final prefs=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=prefs.getBool(prefix+k)??values[k]!;}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String key,bool value)async{
  setState(()=>values[key]=value);
  final prefs=await SharedPreferences.getInstance();
  await prefs.setBool(prefix+key,value);
 }
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text(isMusic?'Настройки музыки':'Настройки подкастов',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Text(isMusic?'Параметры музыкального плеера и управления библиотекой.':'Параметры прослушивания подкастов и управления выпусками.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   const SizedBox(height:12),
   ValueListenableBuilder<bool?>(
    valueListenable:efirBackgroundAudioReady,
    builder:(context,ready,_)=>CardSurface(
     child:ListTile(
      dense:true,
      contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
      leading:Icon(ready==true?Icons.headphones:ready==false?Icons.warning_amber_rounded:Icons.schedule,color:ready==true?teal:muted,size:18),
      title:Text('Системное аудиоуправление',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),
      subtitle:Text(
       ready==true?'Служба плеера подключена. Доступны системные элементы управления.':
       ready==false?'Служба не запустилась. Фоновое управление может быть недоступно.':
       'Определяем состояние службы…',
       style:TextStyle(color:muted,fontSize:9,height:1.35),
      ),
     ),
    ),
   ),
   const SizedBox(height:8),
   ValueListenableBuilder<String>(valueListenable:efirAudioOutputStatus,builder:(context,status,_)=>CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),leading:Glyph('headphones',color:teal,size:17),title:Text('Текущий аудиовыход',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text(status,style:TextStyle(color:muted,fontSize:9))))),
   const SizedBox(height:16),Section('ВОСПРОИЗВЕДЕНИЕ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.take(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:16),Section(isMusic?'БИБЛИОТЕКА И ЗВУК':'ЗАГРУЗКИ И УВЕДОМЛЕНИЯ'),
   CardSurface(child:Column(children:[
    for(final key in values.keys.skip(3))SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeThumbColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(labels[key]!,style:TextStyle(color:ink,fontSize:10))),
   ])),
   const SizedBox(height:12),Text('Фоновое воспроизведение уже управляет поведением плеера при сворачивании приложения. Остальные параметры будут подключаться к соответствующим функциям по мере реализации.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
  ]),
 );
}

class EfirWalletPage extends StatelessWidget{
 const EfirWalletPage({super.key});
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Кошелёк и платежи',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,10,16,24),children:[
   CardSurface(padding:const EdgeInsets.all(18),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('КОШЕЛЁК ЭФИРА',style:TextStyle(color:muted,fontSize:9,fontWeight:FontWeight.w700,letterSpacing:1)),
    const SizedBox(height:12),Text('Платёжный раздел готовится',style:TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w800)),
    const SizedBox(height:6),Text('Баланс, пополнение и выплаты появятся после подключения платёжного провайдера и серверной финансовой системы.',style:TextStyle(color:muted,fontSize:10,height:1.45)),
   ])),
   const SizedBox(height:16),Section('УПРАВЛЕНИЕ ФИНАНСАМИ'),
   CardSurface(child:Column(children:[
    ListTile(leading:Glyph('card',color:teal,size:19),title:Text('Способы оплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Банковские карты и другие методы',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('history',color:teal,size:19),title:Text('История операций',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Платежи, возвраты и начисления',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
    Divider(height:1,color:line),
    ListTile(leading:Glyph('chart',color:teal,size:19),title:Text('Доходы и выплаты',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Для авторов и компаний',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>_info(c)),
   ])),
  ]),
 );
 Future<void> _info(BuildContext c)=>showDialog<void>(context:c,builder:(_)=>AlertDialog(
  backgroundColor:surface,title:Text('Раздел готовится',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  content:Text('Финансовые операции пока не выполняются. Для них потребуется защищённый сервер и подключение платёжного провайдера.',style:TextStyle(color:muted,fontSize:10,height:1.4)),
  actions:[TextButton(onPressed:()=>Navigator.pop(c),child:Text('Понятно',style:TextStyle(color:teal)))],
 ));
}

class EfirWorkspaceHubPage extends StatelessWidget {
  const EfirWorkspaceHubPage({super.key});

  Widget _workspaceTile(
    BuildContext context, {
    required String icon,
    required String title,
    required String subtitle,
    required String status,
    required VoidCallback onTap,
  }) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: CardSurface(
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Row(children: [
            Container(
              width: 42,
              height: 42,
              decoration: BoxDecoration(
                color: teal.withOpacity(.10),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Center(child: Glyph(icon, color: teal, size: 20)),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: TextStyle(
                  color: ink, fontSize: 12, fontWeight: FontWeight.w700,
                )),
                const SizedBox(height: 4),
                Text(subtitle, style: TextStyle(
                  color: muted, fontSize: 9, height: 1.35,
                )),
                const SizedBox(height: 6),
                Text(status, style: TextStyle(
                  color: teal, fontSize: 8, fontWeight: FontWeight.w700,
                )),
              ],
            )),
            Glyph('chevron', color: muted, size: 14),
          ]),
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Рабочие пространства', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        Text(
          'Раздельные кабинеты для личных публикаций и работы организации.',
          style: TextStyle(color: muted, fontSize: 10, height: 1.45),
        ),
        const SizedBox(height: 16),
        Section('ЛИЧНОЕ ТВОРЧЕСТВО'),
        _workspaceTile(
          context,
          icon: 'compose',
          title: 'Кабинет автора',
          subtitle: 'Музыка, подкасты, Shorts, публикации и черновики.',
          status: 'Локальная подготовка материалов доступна',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirStudioPage(),
          )),
        ),
        const SizedBox(height: 8),
        Section('ДЛЯ ОРГАНИЗАЦИЙ'),
        _workspaceTile(
          context,
          icon: 'briefcase',
          title: 'Кабинет компании',
          subtitle: 'Профиль организации, сотрудники, кампании и документы.',
          status: 'Подготовка локальных черновиков',
          onTap: () => Navigator.push(context, MaterialPageRoute(
            builder: (_) => const EfirBusinessWorkspacePage(),
          )),
        ),
        const SizedBox(height: 8),
        CardSurface(padding: const EdgeInsets.all(13), child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Glyph('lock', color: muted, size: 16),
            const SizedBox(width: 9),
            Expanded(child: Text(
              'Права доступа к рабочим пространствам должны подтверждаться сервером. '
              'Назначение ролей и доступ к финансовым операциям пока не включены.',
              style: TextStyle(color: muted, fontSize: 9, height: 1.45),
            )),
          ],
        )),
      ],
    ),
  );
}

class EfirBusinessWorkspacePage extends StatefulWidget {
  const EfirBusinessWorkspacePage({super.key});

  @override
  State<EfirBusinessWorkspacePage> createState() =>
      _EfirBusinessWorkspacePageState();
}

class _EfirBusinessWorkspacePageState
    extends State<EfirBusinessWorkspacePage> {
  static const _storageKey = 'efir_business_workspace_drafts_v1';
  final _companyName = TextEditingController();
  final _description = TextEditingController();
  final _campaignName = TextEditingController();
  final _campaignGoal = TextEditingController();
  final List<Map<String, dynamic>> _drafts = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadDrafts();
  }

  @override
  void dispose() {
    _companyName.dispose();
    _description.dispose();
    _campaignName.dispose();
    _campaignGoal.dispose();
    super.dispose();
  }

  Future<void> _loadDrafts() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey);
      if (raw != null) {
        final decoded = jsonDecode(raw) as List;
        _drafts.addAll(decoded.map(
          (entry) => Map<String, dynamic>.from(entry as Map),
        ));
      }
      _companyName.text = prefs.getString('efir_business_name') ?? '';
      _description.text = prefs.getString('efir_business_description') ?? '';
    } catch (error) {
      debugPrint('Business workspace restore failed: $error');
    }
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _saveCompany() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('efir_business_name', _companyName.text.trim());
    await prefs.setString(
      'efir_business_description', _description.text.trim(),
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Черновик профиля компании сохранён на устройстве'),
    ));
  }

  Future<void> _createCampaign() async {
    _campaignName.clear();
    _campaignGoal.clear();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: surface,
        title: Text('Новая кампания', style: TextStyle(
          color: ink, fontSize: 14, fontWeight: FontWeight.w700,
        )),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _campaignName,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Название кампании'),
            ),
            TextField(
              controller: _campaignGoal,
              maxLines: 3,
              style: TextStyle(color: ink, fontSize: 11),
              decoration: const InputDecoration(labelText: 'Цель и описание'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text('Отмена', style: TextStyle(color: muted)),
          ),
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text('Сохранить', style: TextStyle(color: teal)),
          ),
        ],
      ),
    );
    if (confirmed != true || _campaignName.text.trim().isEmpty) return;
    _drafts.insert(0, {
      'title': _campaignName.text.trim(),
      'goal': _campaignGoal.text.trim(),
      'createdAt': DateTime.now().toIso8601String(),
      'status': 'Черновик',
    });
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_storageKey, jsonEncode(_drafts));
    if (mounted) setState(() {});
  }

  Widget _sectionCard(String title, String subtitle, Widget child) =>
      Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: CardSurface(padding: const EdgeInsets.all(13), child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(title, style: TextStyle(
              color: ink, fontSize: 11, fontWeight: FontWeight.w700,
            )),
            const SizedBox(height: 4),
            Text(subtitle, style: TextStyle(
              color: muted, fontSize: 9, height: 1.35,
            )),
            const SizedBox(height: 10),
            child,
          ],
        )),
      );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      backgroundColor: Colors.transparent,
      elevation: 0,
      leading: IconButton(
        onPressed: () => Navigator.pop(context),
        icon: Glyph('back', size: 18),
      ),
      title: Text('Кабинет компании', style: TextStyle(
        color: ink, fontSize: 15, fontWeight: FontWeight.w700,
      )),
    ),
    body: _loading
      ? Center(child: CircularProgressIndicator(color: teal))
      : ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
        children: [
          _sectionCard(
            'ПРОФИЛЬ ОРГАНИЗАЦИИ',
            'Черновик сведений о компании хранится только на этом устройстве.',
            Column(children: [
              TextField(
                controller: _companyName,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Название компании'),
              ),
              TextField(
                controller: _description,
                maxLines: 3,
                style: TextStyle(color: ink, fontSize: 11),
                decoration: const InputDecoration(labelText: 'Описание деятельности'),
              ),
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: TextButton(
                  onPressed: _saveCompany,
                  child: Text('Сохранить черновик', style: TextStyle(color: teal)),
                ),
              ),
            ]),
          ),
          _sectionCard(
            'КОМАНДА И ДОСТУПЫ',
            'Приглашения сотрудников и назначение полномочий появятся после подключения авторизации и серверной модели ролей.',
            Row(children: [
              Glyph('group', color: muted, size: 17),
              const SizedBox(width: 8),
              Expanded(child: Text(
                'Управление участниками пока недоступно',
                style: TextStyle(color: muted, fontSize: 9),
              )),
            ]),
          ),
          _sectionCard(
            'РЕКЛАМНЫЕ КАМПАНИИ',
            'Подготовьте описание кампании. Создание заявки не запускает рекламу и не списывает деньги.',
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              OutlinedButton.icon(
                onPressed: _createCampaign,
                icon: Glyph('plus', color: teal, size: 15),
                label: Text('Создать черновик кампании', style: TextStyle(
                  color: teal, fontSize: 10,
                )),
              ),
              const SizedBox(height: 6),
              if (_drafts.isEmpty)
                Text('Черновиков пока нет.', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              ..._drafts.map((draft) => ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                leading: Glyph('compose', color: teal, size: 16),
                title: Text(
                  (draft['title'] ?? 'Без названия').toString(),
                  style: TextStyle(color: ink, fontSize: 10),
                ),
                subtitle: Text('Черновик · не опубликовано', style: TextStyle(
                  color: muted, fontSize: 9,
                )),
              )),
            ]),
          ),
        ],
      ),
  );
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
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setString('efir_studio_drafts_v1',jsonEncode(drafts));
   if(!saved)throw StateError('Studio draft was not saved');
   if(mounted)setState((){});
  } catch(error) {
   drafts.remove(draft);
   debugPrint('Эфир studio draft save failed: $error');
   if(mounted) {
    setState((){});
    ScaffoldMessenger.of(context).showSnackBar(
     const SnackBar(content:Text('Не удалось сохранить черновик. Попробуйте ещё раз.')),
    );
   }
  }
 }
 Future<void> _createDraft(String category,{bool advertiser=false}) async {
  final title=TextEditingController();
  final description=TextEditingController();
  final budget=TextEditingController();
  String? mediaPath;
  final result=await showDialog<bool>(context:context,builder:(dialogContext)=>StatefulBuilder(builder:(dialogContext,refresh)=>AlertDialog(
   backgroundColor:surface,
   title:Text(advertiser?'Новая рекламная кампания':'Новый материал: '+category,style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
   content:SingleChildScrollView(child:Column(mainAxisSize:MainAxisSize.min,children:[
    TextField(controller:title,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:advertiser?'Название кампании':'Название',labelStyle:TextStyle(color:muted,fontSize:10))),
    TextField(controller:description,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Описание и детали',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(advertiser)TextField(controller:budget,keyboardType:TextInputType.number,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'Планируемый бюджет (не списывается)',labelStyle:TextStyle(color:muted,fontSize:10))),
    if(category=='Shorts')Padding(padding:EdgeInsets.only(top:10),child:OutlinedButton.icon(
     onPressed:()async{final f=await FilePicker.platform.pickFiles(type:FileType.video,allowMultiple:false);if(f!=null){mediaPath=f.files.single.path;refresh((){});}},
     icon:Glyph('plus',color:teal,size:15),label:Text(mediaPath==null?'Выбрать видео':'Видео выбрано',style:TextStyle(color:teal,fontSize:10)))),
    if(mediaPath!=null)Text(mediaPath!.split(Platform.pathSeparator).last,style:TextStyle(color:muted,fontSize:9)),
   ])),
   actions:[
    TextButton(onPressed:()=>Navigator.pop(dialogContext,false),child:Text('Отмена',style:TextStyle(color:muted))),
    TextButton(onPressed:()=>Navigator.pop(dialogContext,true),child:Text('Сохранить черновик',style:TextStyle(color:teal))),
   ],
  )));
  if(result==true&&title.text.trim().isNotEmpty){
   await _saveDraft({'category':category,'title':title.text.trim(),'description':description.text.trim(),'budget':budget.text.trim(),'mediaPath':mediaPath??'','advertiser':advertiser,'createdAt':DateTime.now().toIso8601String(),'status':'Черновик'});
  }
  title.dispose();description.dispose();budget.dispose();
 }
 Widget _tile(String icon,String title,String subtitle,VoidCallback onTap)=>Padding(padding:EdgeInsets.only(bottom:8),child:CardSurface(child:InkWell(onTap:onTap,child:Row(children:[
  Container(width:40,height:40,decoration:BoxDecoration(color:teal.withOpacity(.12),borderRadius:BorderRadius.circular(10)),child:Center(child:Glyph(icon,color:teal,size:19))),
  SizedBox(width:10),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),SizedBox(height:3),Text(subtitle,style:TextStyle(color:muted,fontSize:9))])),Glyph('chevron',color:muted,size:14),
 ]))));
 void _showDrafts()=>showModalBottomSheet(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(_)=>SafeArea(child:ListView(padding:EdgeInsets.all(18),shrinkWrap:true,children:[
  Text('Мои материалы',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),
  if(drafts.isEmpty)Padding(padding:EdgeInsets.only(top:20),child:Text('Пока нет сохранённых черновиков.',style:TextStyle(color:muted,fontSize:10))),
  ...drafts.map((d)=>ListTile(dense:true,leading:Glyph(d['advertiser']==true?'compose':'list',color:teal,size:17),title:Text((d['title']??'Без названия').toString(),style:TextStyle(color:ink,fontSize:10)),subtitle:Text(d['category'].toString()+' · Черновик',style:TextStyle(color:muted,fontSize:9))))
 ])));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Эфир — Студия',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Единое пространство для авторов и рекламодателей',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    SizedBox(height:5),Text('Готовьте публикации и рекламные кампании. Сейчас материалы сохраняются как черновики на этом устройстве.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
    Row(children:[Glyph('info',color:teal,size:17),SizedBox(width:8),Expanded(child:Text('Платные тарифы, рекламный бюджет и выплаты подключим отдельным этапом.',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)))]),
    SizedBox(height:5),Text('Сейчас оплата и фактический запуск рекламы не выполняются. Здесь можно подготовить и сохранить черновики.',style:TextStyle(color:muted,fontSize:9,height:1.4)),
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
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир module settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String key,bool v) async {
  final previous=values[key]!;
  setState(()=>values[key]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_'+key,v);
   if(!saved)throw StateError('Module preference was not saved');
  } catch(error) {
   debugPrint('Эфир module setting save failed: $error');
   if(mounted)setState(()=>values[key]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку.')));
  }
 }
 Widget _toggle(String key,String title,String subtitle)=>SwitchListTile(contentPadding:EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:values[key]!,onChanged:(v)=>_set(key,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки Shorts',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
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
   Padding(padding:EdgeInsets.only(top:12),child:Text('Настройки сохраняются на устройстве. Часть параметров начнёт влиять на работу Shorts после подключения видеоплатформы.',style:TextStyle(color:muted,fontSize:9,height:1.4))),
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
        SnackBar(content:Text('Не удалось проверить обновления. Проверьте интернет и попробуйте ещё раз.')),
      );
      debugPrint('Эфир update check: $e');
    } finally {
      if(mounted)setState(()=>_checkingUpdates=false);
    }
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
  @override
Widget build(BuildContext c) => Scaffold(
 appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Настройки',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,28),children:[
  CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:5),leading:CircleAvatar(radius:25,backgroundColor:tile,child:Glyph('user',color:teal,size:22)),title:Text('Мой профиль',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),subtitle:Text('Имя, фотография и информация о себе',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:15),onTap:()=>Navigator.push(c,MaterialPageRoute(builder:(_)=>const EfirAccountSettingsPage())))),
  const SizedBox(height:16),
  Section('АККАУНТ'),
  _settingsLink(c,'lock','Конфиденциальность и безопасность','Код-пароль, доступ и защита приложения',const EfirSecuritySettingsPage()),
  _settingsLink(c,'bell','Уведомления и звуки','Личные сообщения, группы и системные сигналы',const EfirNotificationSettingsPage()),
  Section('НАСТРОЙКИ ПРИЛОЖЕНИЯ'),
  _settingsLink(c,'chat','Настройки чатов','Список, оформление сообщений, медиа и поведение',const EfirChatSettingsPage()),
  _settingsLink(c,'download','Данные и память','Использование хранилища и очистка временных файлов',const EfirStorageSettingsPage()),
  _settingsLink(c,'palette','Оформление','Тема, цветовой акцент, обои и параметры интерфейса',const EfirAppearanceSettingsPage()),
  Section('ВОСПРОИЗВЕДЕНИЕ'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('eq',color:teal,size:18),title:Text('Громкость музыки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Отдельная громкость аудиоплеера',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Громкость',style:TextStyle(color:ink,fontSize:14)),content:StreamBuilder<double>(stream:widget.audio.volumeStream,builder:(_,snap)=>Slider(value:(snap.data??1).clamp(0,1).toDouble(),onChanged:(v){widget.audio.setVolume(v);unawaited(_saveEfirMusicVolume(v));},activeColor:teal,inactiveColor:line)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Готово',style:TextStyle(color:teal)))])))),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('clock',color:teal,size:18),title:Text('Таймер сна',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Остановка музыки: $efirSleepLabel',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>showModalBottomSheet<void>(context:c,backgroundColor:surface,builder:(d)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[...[15,30,45,60,90].map((m)=>ListTile(title:Text('$m минут',style:TextStyle(color:ink,fontSize:11)),onTap:(){setSleepTimer(Duration(minutes:m));Navigator.pop(d);})),ListTile(title:Text('Отключить таймер',style:TextStyle(color:teal,fontSize:11)),onTap:(){setSleepTimer(null);Navigator.pop(d);})]))))),
  Section('СИСТЕМА'),
  CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('download',color:teal,size:18),title:Text('Проверить обновления',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text('Обновление приложения',style:TextStyle(color:muted,fontSize:9)),trailing:_checkingUpdates?SizedBox(width:18,height:18,child:CircularProgressIndicator(strokeWidth:2,color:teal)):Glyph('chevron',color:muted,size:14),onTap:_checkingUpdates?null:_checkUpdates)),
  const SizedBox(height:14),Center(child:Text('Эфир · настройки устройства',style:TextStyle(color:muted,fontSize:9)))
 ]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged),
);
}

class EfirAppearanceSettingsPage extends StatefulWidget {
 const EfirAppearanceSettingsPage({super.key});
 @override State<EfirAppearanceSettingsPage> createState()=>_EfirAppearanceSettingsPageState();
}
class _EfirAppearanceSettingsPageState extends State<EfirAppearanceSettingsPage> {
 Future<void> _chooseWallpaper() async {
  final result=await FilePicker.platform.pickFiles(type:FileType.image,allowMultiple:false);
  if(result==null||result.files.single.path==null)return;
  final source=File(result.files.single.path!);
  final directory=await getApplicationDocumentsDirectory();
  final folder=Directory('${directory.path}/wallpapers');
  await folder.create(recursive:true);
  final ext=source.path.contains('.')?source.path.substring(source.path.lastIndexOf('.')):'.jpg';
  final saved=await source.copy('${folder.path}/efir_wallpaper${ext}');
  wallpaperPath=saved.path;
  await saveAppearance();
  if(mounted)setState((){});
 }
 Widget _slider(String title,String value,double v,double min,double max,ValueChanged<double> onChanged)=>Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
  Row(children:[Expanded(child:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text(value,style:TextStyle(color:muted,fontSize:9))]),
  Slider(value:v.clamp(min,max),min:min,max:max,onChanged:onChanged,activeColor:teal,inactiveColor:line),
 ]);
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Оформление',style:TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(16,8,16,24),children:[
   Section('ТЕМА ОФОРМЛЕНИЯ'),
   CardSurface(child:Column(children:List.generate(themeNames.length,(i)=>RadioListTile<int>(
    dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),activeColor:teal,value:i,groupValue:selectedTheme,
    title:Text(themeNames[i],style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),
    subtitle:Text(i==0?'Светлая тема в стиле Telegram':'Тёмная тема в стиле Telegram',style:TextStyle(color:muted,fontSize:9)),
    onChanged:(v)async{if(v==null)return;applyPalette(v,selectedAccent);await savePalette();if(mounted)setState((){});},
   )))),
   Section('ЦВЕТОВОЙ АКЦЕНТ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(14),child:Wrap(spacing:14,runSpacing:14,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()async{applyPalette(selectedTheme,i);await savePalette();if(mounted)setState((){});},
    child:Container(width:34,height:34,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selectedAccent==i?ink:surface,width:selectedAccent==i?3:1)),child:selectedAccent==i?const Icon(Icons.check,color:Colors.white,size:17):null),
   ))))),
   Section('ОБОИ ЧАТОВ'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Фон переписки',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
    const SizedBox(height:10),
    GridView.builder(
     shrinkWrap:true,
     physics:const NeverScrollableScrollPhysics(),
     itemCount:chatWallpaperGradients.length,
     gridDelegate:const SliverGridDelegateWithFixedCrossAxisCount(crossAxisCount:3,mainAxisSpacing:9,crossAxisSpacing:9,childAspectRatio:1.22),
     itemBuilder:(context,i)=>GestureDetector(
      onTap:()async{chatWallpaperPreset=i;await saveAppearance();if(mounted)setState((){});},
      child:ClipRRect(
       borderRadius:BorderRadius.circular(9),
       child:Stack(fit:StackFit.expand,children:[
        DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topLeft,end:Alignment.bottomRight,colors:chatWallpaperGradients[i]))),
        CustomPaint(painter:ChatWallpaperPatternPainter(dark:i==1||i==2||i==3||i==4||i==5||i==6||i==7||i==9,preset:i)),
        if(chatWallpaperPreset==i)Container(decoration:BoxDecoration(border:Border.all(color:teal,width:3),borderRadius:BorderRadius.circular(9)),child:const Align(alignment:Alignment.topRight,child:Padding(padding:EdgeInsets.all(4),child:Icon(Icons.check_circle,color:Colors.white,size:16)))),
        Positioned(left:5,bottom:4,child:Text((i+1).toString(),style:const TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700,shadows:[Shadow(color:Colors.black54,blurRadius:3)]))),
       ]),
      ),
     ),
    ),
    const SizedBox(height:8),
    Text('10 вариантов узоров для переписки. Выбор сохраняется и применяется ко всем локальным чатам.',style:TextStyle(color:muted,fontSize:9,height:1.35)),
   ]))),
   Section('ОБОИ И ИНТЕРФЕЙС'),
   CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    if(wallpaperPath!=null&&File(wallpaperPath!).existsSync())ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.file(File(wallpaperPath!),height:120,width:double.infinity,fit:BoxFit.cover)),
    ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Glyph('image',color:teal,size:18),title:Text('Собственные обои',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600)),subtitle:Text(wallpaperPath==null?'Используется фон выбранной темы':'Изображение сохранено на устройстве',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:_chooseWallpaper),
    if(wallpaperPath!=null)Align(alignment:Alignment.centerRight,child:TextButton(onPressed:()async{wallpaperPath=null;await saveAppearance();if(mounted)setState((){});},child:Text('Убрать обои',style:TextStyle(color:muted,fontSize:10)))),
    _slider('Затемнение обоев','${(wallpaperDim*100).round()}%',wallpaperDim,0,.8,(v)async{setState(()=>wallpaperDim=v);await saveAppearance();}),
    _slider('Размер текста','${(interfaceTextScale*100).round()}%',interfaceTextScale,.85,1.3,(v)async{setState(()=>interfaceTextScale=v);await saveAppearance();}),
    _slider('Скругление карточек','${cardCornerRadius.round()} px',cardCornerRadius,4,24,(v)async{setState(()=>cardCornerRadius=v);await saveAppearance();}),
   ]))),
   const SizedBox(height:12),
   OutlinedButton.icon(onPressed:()async{applyPalette(0,0);wallpaperPath=null;wallpaperDim=.28;chatWallpaperPreset=0;interfaceTextScale=1;cardCornerRadius=12;await savePalette();await saveAppearance();if(mounted)setState((){});},icon:Glyph('refresh',color:teal,size:15),label:Text('Сбросить оформление',style:TextStyle(color:teal,fontSize:10))),
  ]),
 );
}

Widget _settingsLink(BuildContext context,String icon,String title,String subtitle,Widget page)=>Padding(
 padding:const EdgeInsets.only(bottom:7),
 child:CardSurface(child:ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10,vertical:2),
  leading:Glyph(icon,color:teal,size:19),title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),
  subtitle:Text(subtitle,style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>Navigator.push(context,MaterialPageRoute(builder:(_)=>page)))),
);


class EfirChatSettingsPage extends StatefulWidget {
 const EfirChatSettingsPage({super.key});
 @override State<EfirChatSettingsPage> createState()=>_EfirChatSettingsPageState();
}

class _EfirChatSettingsPageState extends State<EfirChatSettingsPage> {
 final Map<String,bool> switches = {
  'night_theme': false,
  'day_theme': false,
  'in_app_browser': true,
  'animations': true,
  'stickers_emoji': true,
  'media_swipe': true,
  'proximity_listen': false,
  'proximity_record': false,
  'pause_recording': true,
  'pause_media': false,
  'microphone': true,
  'direct_share': true,
  'adult_content': false,
  'send_enter': false,
  'message_preview': true,
 };
 String chatRows='Двухстрочный';
 String swipeAction='Архивировать';
 String distance='Километры';
 double messageTextSize=1.0;
 String wallpaperMode='По умолчанию';
 int chatNameColor=0;
 int chatThemeColor=0;
 double bubbleRadius=12;
 bool loading=true;
 // Serialize preference writes so rapid setting changes cannot be persisted
 // out of order when the user taps a switch repeatedly.
 Future<void> _settingsWriteQueue=Future<void>.value();
 final Map<String,int> _switchRevisions=<String,int>{};

 Future<void> _enqueueSettingsWrite(String key,Future<void> Function(SharedPreferences) action) {
  final next=_settingsWriteQueue.then((_) async {
   final prefs=await SharedPreferences.getInstance();
   await action(prefs);
  });
  _settingsWriteQueue=next.catchError((Object error,StackTrace stack){
   debugPrint('Эфир chat setting "$key" save failed: $error\\n$stack');
  });
  return _settingsWriteQueue;
 }

 T _readChatPreference<T>(SharedPreferences prefs,String key,T fallback,T? Function() read) {
  try { return read() ?? fallback; }
  catch(error) {
   debugPrint('Эфир chat setting "$key" is invalid; using default: $error');
   return fallback;
  }
 }

 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in switches.keys){
    switches[k]=_readChatPreference<bool>(p,k,switches[k]!,()=>p.getBool('efir_chat_global_'+k));
   }
   final savedRows=_readChatPreference<String>(p,'rows',chatRows,()=>p.getString('efir_chat_global_rows'));
   chatRows=['Однострочный','Двухстрочный','Трёхстрочный'].contains(savedRows)?savedRows:'Двухстрочный';
   final savedSwipe=_readChatPreference<String>(p,'swipe',swipeAction,()=>p.getString('efir_chat_global_swipe'));
   swipeAction=['Архивировать','Удалить','Закрепить','Отключить уведомления'].contains(savedSwipe)?savedSwipe:'Архивировать';
   final savedDistance=_readChatPreference<String>(p,'distance',distance,()=>p.getString('efir_chat_global_distance'));
   distance=['Километры','Мили'].contains(savedDistance)?savedDistance:'Километры';
   messageTextSize=_readChatPreference<double>(p,'text_size',messageTextSize,()=>p.getDouble('efir_chat_global_text_size')).clamp(.8,1.5).toDouble();
   final savedWallpaper=_readChatPreference<String>(p,'wallpaper',wallpaperMode,()=>p.getString('efir_chat_global_wallpaper'));
   wallpaperMode=['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'].contains(savedWallpaper)?savedWallpaper:'По умолчанию';
   chatNameColor=_readChatPreference<int>(p,'name_color',chatNameColor,()=>p.getInt('efir_chat_global_name_color')).clamp(0,accentColors.length-1).toInt();
   chatThemeColor=_readChatPreference<int>(p,'theme_color',chatThemeColor,()=>p.getInt('efir_chat_global_theme_color')).clamp(0,accentColors.length-1).toInt();
   bubbleRadius=_readChatPreference<double>(p,'bubble_radius',bubbleRadius,()=>p.getDouble('efir_chat_global_bubble_radius')).clamp(4,24).toDouble();
  } catch(error,stack) {
   debugPrint('Эфир chat settings load failed: $error\\n$stack');
  } finally {
   if(mounted)setState(()=>loading=false);
  }
 }
 Future<void> _toggle(String k,bool v) async {
  // Day and night chat themes are mutually exclusive.
  final revision=(_switchRevisions[k]??0)+1;
  _switchRevisions[k]=revision;
  setState((){
   switches[k]=v;
   if(v && k=='night_theme') switches['day_theme']=false;
   if(v && k=='day_theme') switches['night_theme']=false;
  });
  await _enqueueSettingsWrite(k,(p) async {
   if(_switchRevisions[k]!=revision)return;
   await p.setBool('efir_chat_global_'+k,v);
   if(v && k=='night_theme') await p.setBool('efir_chat_global_day_theme',false);
   if(v && k=='day_theme') await p.setBool('efir_chat_global_night_theme',false);
   if(k=='message_preview') await p.setBool('efir_chat_global_message_preview',v);
  });
 }
 Future<void> _saveString(String k,String v) async {
  setState((){
   if(k=='rows')chatRows=v;
   if(k=='swipe')swipeAction=v;
   if(k=='distance')distance=v;
   if(k=='wallpaper')wallpaperMode=v;
  });
  await _enqueueSettingsWrite(k,(p) async {
   await p.setString('efir_chat_global_'+k,v);
  });
 }
 Future<void> _saveTextSize(double v) async {
  setState(()=>messageTextSize=v);
  await _enqueueSettingsWrite('text_size',(p) async {
   await p.setDouble('efir_chat_global_text_size',v);
  });
 }
 Future<void> _saveChatColor(String key,int v) async {
  setState((){if(key=='name_color')chatNameColor=v;else chatThemeColor=v;});
  await _enqueueSettingsWrite(key,(p) async {
   await p.setInt('efir_chat_global_'+key,v);
  });
 }
 Future<void> _saveBubbleRadius(double v) async {
  setState(()=>bubbleRadius=v);
  await _enqueueSettingsWrite('bubble_radius',(p) async {
   await p.setDouble('efir_chat_global_bubble_radius',v);
  });
 }
 Widget _colorChoices(String title,int selected,String key)=>Padding(
  padding:const EdgeInsets.fromLTRB(10,10,10,12),
  child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
   const SizedBox(height:10),
   Wrap(spacing:12,runSpacing:10,children:List.generate(accentColors.length,(i)=>GestureDetector(
    onTap:()=>_saveChatColor(key,i),
    child:Container(width:27,height:27,decoration:BoxDecoration(color:accentColors[i],shape:BoxShape.circle,border:Border.all(color:selected==i?ink:line,width:selected==i?2.5:1)),
     child:selected==i?const Icon(Icons.check,color:Colors.white,size:14):null),
   ))),
  ]),
 );
 Widget _section(String title)=>Padding(
  padding:const EdgeInsets.fromLTRB(2,18,2,7),
  child:Text(title.toUpperCase(),style:TextStyle(color:muted,fontSize:11,fontWeight:FontWeight.w600,letterSpacing:.35)),
 );
 Widget _switch(String key,String title,{String? subtitle})=>SwitchListTile(
  dense:false,contentPadding:const EdgeInsets.symmetric(horizontal:12,vertical:3),
  activeThumbColor:teal,value:switches[key]??false,onChanged:(v)=>_toggle(key,v),
  title:Text(title,style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w500)),
  subtitle:subtitle==null?null:Text(subtitle,style:TextStyle(color:muted,fontSize:12,height:1.3)),
 );
 Widget _choice(String title,String value,List<String> options,String key)=>ListTile(
  dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:10),
  title:Text(title,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w500)),
  subtitle:Text(value,style:TextStyle(color:muted,fontSize:9)),
  trailing:Glyph('chevron',color:muted,size:14),
  onTap:()=>showModalBottomSheet(context:context,backgroundColor:surface,
   shape:const RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(16))),
   builder:(ctx)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[
    Padding(padding:const EdgeInsets.all(14),child:Text(title,style:TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),
    ...options.map((v)=>ListTile(dense:true,title:Text(v,style:TextStyle(color:ink,fontSize:14)),trailing:value==v?Glyph('check',color:teal,size:16):null,onTap:(){_saveString(key,v);Navigator.pop(ctx);})),
   ]))),
 );
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,
   leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),
   title:Text('Настройки чатов',style:TextStyle(color:ink,fontSize:20,fontWeight:FontWeight.w700))),
  body:loading?Center(child:CircularProgressIndicator(color:teal)):ListView(
   padding:const EdgeInsets.fromLTRB(16,6,16,24),
   children:[
    _section('Список чатов'),
    CardSurface(child:Column(children:[
     _choice('Количество строк в чате',chatRows,['Двухстрочный','Трёхстрочный'],'rows'),
     Divider(height:1,color:line),
     _choice('Смахивание влево',swipeAction,['Архивировать','Удалить','Закрепить','Отключить уведомления'],'swipe'),
     Divider(height:1,color:line),
     _switch('night_theme','Смена темы ночью',subtitle:'Автоматически переключать оформление в ночное время'),
     _switch('in_app_browser','Встроенный браузер',subtitle:'Открывать ссылки внутри приложения'),
     _switch('animations','Анимации',subtitle:'Настройки анимации и экономии заряда'),
     _switch('stickers_emoji','Стикеры и эмодзи',subtitle:'Управление панелью эмодзи и реакциями'),
    ])),
    _section('Медиафайлы и звук'),
    CardSurface(child:Column(children:[
     _switch('media_swipe','Листать медиафайлы по нажатию',subtitle:'Переключать фото нажатием у края экрана'),
     _switch('proximity_listen','Поднести и слушать',subtitle:'Переключать звук на верхний динамик при поднесении телефона'),
     _switch('proximity_record','Поднести и говорить',subtitle:'Записывать голосовое сообщение при поднесении телефона'),
     _switch('pause_recording','Пауза музыки при записи',subtitle:'Приостанавливать воспроизведение во время записи видеосообщения'),
     _switch('pause_media','Пауза музыки при запуске медиа',subtitle:'Приостанавливать музыку при воспроизведении медиа'),
     _switch('microphone','Микрофон',subtitle:'Записывать звук с микрофона при съёмке видео'),
    ])),
    _section('Прочие настройки'),
    CardSurface(child:Column(children:[
     _switch('direct_share','Direct Share',subtitle:'Показывать недавние чаты в системном меню отправки'),
     _switch('adult_content','Показ материалов 18+',subtitle:'Не скрывать материалы, предназначенные только для взрослых'),
     _switch('send_enter','Отправка по Enter',subtitle:'Отправлять сообщение нажатием Enter вместо переноса строки'),
     _choice('Мера расстояния',distance,['Километры','Мили'],'distance'),
    ])),
    _section('Внешний вид переписки'),
    CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
     Padding(padding:const EdgeInsets.fromLTRB(10,12,10,0),child:Row(children:[
      Expanded(child:Text('Размер текста сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),
      Text('${(messageTextSize*100).round()}%',style:TextStyle(color:muted,fontSize:9)),
     ])),
     Slider(value:messageTextSize.clamp(.8,1.5),min:.8,max:1.5,divisions:14,activeColor:teal,inactiveColor:line,onChanged:_saveTextSize),
     _switch('message_preview','Предварительный просмотр сообщений'),
     _choice('Обои чатов',wallpaperMode,['По умолчанию','Без обоев','Светлая дымка','Тёмная дымка','Тёплый графит'],'wallpaper'),
     Divider(height:1,color:line),
     _colorChoices('Цвет имени',chatNameColor,'name_color'),
     Divider(height:1,color:line),
     _colorChoices('Цветовая тема',chatThemeColor,'theme_color'),
     _switch('day_theme','Переключение на дневную тему'),
     ListTile(
      dense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      title: Text('Настройки темы', style: TextStyle(color: ink, fontSize: 11)),
      trailing: Glyph('chevron', color: muted, size: 14),
      onTap: () {
       showModalBottomSheet<void>(
        context: context,
        backgroundColor: surface,
        builder: (ctx) => SafeArea(
         child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
           mainAxisSize: MainAxisSize.min,
           children: [
            Text('Настройки темы', style: TextStyle(color: ink, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Text('Цветовая тема и цвет имени задаются выше.', style: TextStyle(color: muted, fontSize: 10)),
            const SizedBox(height: 8),
            TextButton(
             onPressed: () => Navigator.pop(ctx),
             child: Text('Готово', style: TextStyle(color: teal)),
            ),
           ],
          ),
         ),
        ),
       );
      },
     ),
     Padding(padding:const EdgeInsets.fromLTRB(10,10,10,0),child:Row(children:[Expanded(child:Text('Углы блоков сообщений',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w600))),Text('${bubbleRadius.round()} px',style:TextStyle(color:muted,fontSize:9))])),
     Slider(value:bubbleRadius.clamp(4,24),min:4,max:24,divisions:20,activeColor:teal,inactiveColor:line,onChanged:_saveBubbleRadius),
    ])),
    Padding(padding:const EdgeInsets.only(top:12),child:Text('Выбранные параметры сохраняются на этом устройстве.',style:TextStyle(color:muted,fontSize:9))),
   ],
  ),
 );
}

class EfirAccountSettingsPage extends StatefulWidget{const EfirAccountSettingsPage({super.key});@override State<EfirAccountSettingsPage> createState()=>_EfirAccountSettingsPageState();}
class _EfirAccountSettingsPageState extends State<EfirAccountSettingsPage>{
 final name=TextEditingController();final about=TextEditingController();
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{final p=await SharedPreferences.getInstance();name.text=p.getString('efir_account_name')??'Пользователь Эфира';about.text=p.getString('efir_account_about')??'';if(mounted)setState((){});}
 Future<void> _save()async{final p=await SharedPreferences.getInstance();await p.setString('efir_account_name',name.text.trim());await p.setString('efir_account_about',about.text.trim());if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Данные профиля сохранены на устройстве')));}
 @override void dispose(){name.dispose();about.dispose();super.dispose();}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Аккаунт',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  CardSurface(child:Column(children:[TextField(controller:name,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(labelText:'Имя в Эфире',labelStyle:TextStyle(color:muted,fontSize:10))),TextField(controller:about,maxLines:3,style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(labelText:'О себе',labelStyle:TextStyle(color:muted,fontSize:10))),const SizedBox(height:12),SizedBox(width:double.infinity,child:FilledButton(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:_save,child:const Text('Сохранить профиль')))])),
  Section('СОСТОЯНИЕ АККАУНТА'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Профиль пока хранится только на этом устройстве. Вход по номеру телефона, восстановление аккаунта и синхронизация между устройствами будут доступны после подключения серверной части.',style:TextStyle(color:muted,fontSize:10,height:1.5))))
 ]));}

class EfirSecuritySettingsPage extends StatefulWidget{const EfirSecuritySettingsPage({super.key});@override State<EfirSecuritySettingsPage> createState()=>_EfirSecuritySettingsPageState();}
class _EfirSecuritySettingsPageState extends State<EfirSecuritySettingsPage>{
 final Map<String,bool> values={'profile_private':false,'show_activity':true,'allow_messages':true,'personalized_ads':false};
 bool lockEnabled=false,hasPin=false,biometricAvailable=false,loading=true;
 @override void initState(){super.initState();_load();}
 Future<void> _load()async{
  final p=await SharedPreferences.getInstance();
  for(final k in values.keys){values[k]=p.getBool('efir_sec_'+k)??values[k]!;}
  final pin=await efirSecureStorage.read(key:'efir_app_pin');
  lockEnabled=(p.getBool('efir_app_lock_enabled')??false)&&pin!=null&&pin.isNotEmpty;
  hasPin=pin!=null&&pin.isNotEmpty;efirAppLockState.value=lockEnabled;
  try{biometricAvailable=await efirLocalAuth.isDeviceSupported();}catch(_){}
  if(mounted)setState(()=>loading=false);
 }
 Future<void> _set(String k,bool v)async{setState(()=>values[k]=v);final p=await SharedPreferences.getInstance();await p.setBool('efir_sec_'+k,v);}
 Future<void> _setupPin()async{
  final one=TextEditingController(),two=TextEditingController();
  final result=await showDialog<bool>(context:context,barrierDismissible:false,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Настроить PIN-код',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700)),content:Column(mainAxisSize:MainAxisSize.min,children:[
   Text('Придумай код из 4–6 цифр. Он будет храниться в зашифрованном хранилище устройства.',style:TextStyle(color:muted,fontSize:10)),
   const SizedBox(height:12),TextField(controller:one,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Новый PIN-код',counterText:'')),
   TextField(controller:two,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Повтори PIN-код',counterText:'')),
  ]),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),FilledButton(onPressed:(){if(one.text.length<4||one.text.length>6||one.text!=two.text){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Коды не совпадают или имеют неверную длину')));return;}Navigator.pop(d,true);},style:FilledButton.styleFrom(backgroundColor:teal),child:const Text('Сохранить'))]));
  if(result==true){
   try{await efirSecureStorage.write(key:'efir_app_pin',value:one.text);final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',true);efirAppLockState.value=true;if(mounted)setState((){hasPin=true;lockEnabled=true;});}
   catch(_){if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить PIN в защищённом хранилище')));}
  }
  one.dispose();two.dispose();
 }
 Future<void> _disableLock()async{
  final pin=TextEditingController();
  final ok=await showDialog<bool>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Отключить блокировку',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:pin,obscureText:true,maxLength:6,keyboardType:TextInputType.number,decoration:const InputDecoration(labelText:'Текущий PIN-код',counterText:'')),actions:[TextButton(onPressed:()=>Navigator.pop(d,false),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,true),child:Text('Продолжить',style:TextStyle(color:teal))) ]));
  if(ok==true){final saved=await efirSecureStorage.read(key:'efir_app_pin');if(saved==pin.text){await efirSecureStorage.delete(key:'efir_app_pin');final p=await SharedPreferences.getInstance();await p.setBool('efir_app_lock_enabled',false);efirAppLockState.value=false;if(mounted)setState((){hasPin=false;lockEnabled=false;});}else if(mounted){ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Неверный PIN-код')));}}
  pin.dispose();
 }
 Widget _toggle(String k,String title,String sub)=>SwitchListTile(contentPadding:const EdgeInsets.symmetric(horizontal:8),activeColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(title,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600)),subtitle:Text(sub,style:TextStyle(color:muted,fontSize:8.5)));
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Безопасность',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('КОНФИДЕНЦИАЛЬНОСТЬ'),CardSurface(child:Column(children:[_toggle('profile_private','Закрытый профиль','Ограничение видимости профиля в будущих социальных функциях'),_toggle('show_activity','Показывать статус активности','Настройка отображения статуса онлайн'),_toggle('allow_messages','Разрешить сообщения','Настройка для будущих чатов'),_toggle('personalized_ads','Персонализированные предложения','Использовать интересы для подбора предложений') ])),
  Section('ЗАЩИТА ПРИЛОЖЕНИЯ'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Text('Блокировка приложения',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700))),if(lockEnabled)Icon(Icons.verified_user_outlined,color:teal,size:17)]),
   const SizedBox(height:5),Text(loading?'Проверяем защищённое хранилище…':lockEnabled?'PIN-код включён. При возвращении в приложение потребуется разблокировка.': 'Блокировка выключена. Включение не затрагивает музыку, переписки и настройки.',style:TextStyle(color:muted,fontSize:9,height:1.45)),
   const SizedBox(height:10),SizedBox(width:double.infinity,child:OutlinedButton.icon(onPressed:loading?null:lockEnabled?_disableLock:_setupPin,icon:Icon(lockEnabled?Icons.lock_open_outlined:Icons.lock_outline,color:teal,size:16),label:Text(loading?'Подождите':lockEnabled?'Отключить блокировку':hasPin?'Включить блокировку':'Настроить PIN-код',style:TextStyle(color:teal,fontSize:10)))),
   if(biometricAvailable)Padding(padding:const EdgeInsets.only(top:4),child:Text('Можно разблокировать через биометрию или системный PIN-код телефона.',style:TextStyle(color:muted,fontSize:8.5)))
  ]))),
  Section('ВАЖНО'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('PIN хранится через Android Keystore в зашифрованном хранилище. Биометрия проверяется системным механизмом Android. Это локальная защита устройства; серверная авторизация и сквозное шифрование переписки требуют отдельного этапа.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
 ]));}

class EfirNotificationSettingsPage extends StatefulWidget {
 const EfirNotificationSettingsPage({super.key});
 @override State<EfirNotificationSettingsPage> createState()=>_EfirNotificationSettingsPageState();
}
class _EfirNotificationSettingsPageState extends State<EfirNotificationSettingsPage> {
 final Map<String,bool> values={'music_controls':true,'new_releases':true,'shorts_activity':true,'chat_messages':true,'group_activity':true,'podcast_updates':true,'sound':true,'vibration':true};
 final Map<String,String> labels={'music_controls':'Управление воспроизведением','new_releases':'Новые релизы и подкасты','shorts_activity':'Реакции и комментарии Shorts','chat_messages':'Личные сообщения','group_activity':'Группы и сообщества','podcast_updates':'Новые выпуски подкастов','sound':'Звук уведомлений','vibration':'Вибрация'};
 @override void initState(){super.initState();_load();}
 Future<void> _load() async {
  try {
   final p=await SharedPreferences.getInstance();
   for(final k in values.keys){values[k]=p.getBool('efir_notif_'+k)??values[k]!;}
  } catch(error) {
   debugPrint('Эфир notification settings load failed: $error');
  }
  if(mounted)setState((){});
 }
 Future<void> _set(String k,bool v) async {
  final previous=values[k]!;
  setState(()=>values[k]=v);
  try {
   final p=await SharedPreferences.getInstance();
   final saved=await p.setBool('efir_notif_'+k,v);
   if(!saved)throw StateError('Notification preference was not saved');
  } catch(error) {
   debugPrint('Эфир notification setting save failed: $error');
   if(mounted)setState(()=>values[k]=previous);
   if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось сохранить настройку уведомлений.')));
  }
 }
 Widget _tile(String k)=>SwitchListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:8),activeThumbColor:teal,value:values[k]!,onChanged:(v)=>_set(k,v),title:Text(labels[k]!,style:TextStyle(color:ink,fontSize:10)));
 @override Widget build(BuildContext c)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Уведомления',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.all(18),children:[
   Section('СОБЫТИЯ'),
   CardSurface(child:Column(children:values.keys.where((k)=>k!='sound'&&k!='vibration').map(_tile).toList())),
   Section('ЗВУК И ВИБРАЦИЯ'),
   CardSurface(child:Column(children:['sound','vibration'].map(_tile).toList())),
   Padding(padding:const EdgeInsets.only(top:12),child:Text('Параметры сохраняются на устройстве. Для системных уведомлений также проверь разрешения приложения в настройках Android.',style:TextStyle(color:muted,fontSize:9,height:1.45))),
  ]),
 );

}
class EfirStorageSettingsPage extends StatefulWidget{const EfirStorageSettingsPage({super.key});@override State<EfirStorageSettingsPage> createState()=>_EfirStorageSettingsPageState();}
class _EfirStorageSettingsPageState extends State<EfirStorageSettingsPage>{int docsBytes=0,cacheBytes=0;bool loading=true;@override void initState(){super.initState();_refresh();}
 Future<int> _size(Directory d)async{if(!await d.exists())return 0;int total=0;try{await for(final e in d.list(recursive:true,followLinks:false)){if(e is File){try{total+=await e.length();}catch(_){}}}}catch(_){}return total;}
 String _fmt(int b){if(b<1024)return '$b Б';if(b<1024*1024)return '${(b/1024).toStringAsFixed(1)} КБ';if(b<1024*1024*1024)return '${(b/1024/1024).toStringAsFixed(1)} МБ';return '${(b/1024/1024/1024).toStringAsFixed(2)} ГБ';}
 Future<void> _refresh()async{setState(()=>loading=true);final d=await getApplicationDocumentsDirectory();final t=await getTemporaryDirectory();final a=await _size(d),b=await _size(t);if(mounted)setState((){docsBytes=a;cacheBytes=b;loading=false;});}
 Future<void> _clearCache()async{final t=await getTemporaryDirectory();if(await t.exists()){await for(final e in t.list(followLinks:false)){try{await e.delete(recursive:true);}catch(_){}}}await _refresh();if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Временный кэш очищен. Личные файлы не затронуты.')));}
 @override Widget build(BuildContext c)=>Scaffold(appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Данные и память',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),body:ListView(padding:const EdgeInsets.all(18),children:[
  Section('ИСПОЛЬЗОВАНИЕ ПАМЯТИ'),CardSurface(child:Column(children:[ListTile(dense:true,title:Text('Файлы приложения',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(docsBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),Divider(color:line,height:1),ListTile(dense:true,title:Text('Временный кэш',style:TextStyle(color:ink,fontSize:10)),trailing:Text(loading?'…':_fmt(cacheBytes),style:TextStyle(color:teal,fontSize:10,fontWeight:FontWeight.w700))),TextButton.icon(onPressed:loading?null:_refresh,icon:Glyph('refresh',color:teal,size:14),label:Text('Обновить данные',style:TextStyle(color:teal,fontSize:10)))])),
  Section('ОЧИСТКА'),CardSurface(child:ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:10),leading:Glyph('delete',color:teal,size:18),title:Text('Очистить временный кэш',style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),subtitle:Text('Загруженные материалы и настройки не удаляются',style:TextStyle(color:muted,fontSize:8.5)),trailing:Glyph('chevron',color:muted,size:14),onTap:loading?null:()=>showDialog(context:c,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Очистить кэш?',style:TextStyle(color:ink,fontSize:13)),content:Text('Будут удалены только временные файлы. Музыка, обои и настройки останутся.',style:TextStyle(color:muted,fontSize:10)),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()async{Navigator.pop(d);await _clearCache();},child:Text('Очистить',style:TextStyle(color:teal)))])))),
  Section('ЗАГРУЗКИ И ТРАФИК'),CardSurface(child:Padding(padding:const EdgeInsets.all(12),child:Text('Автоматическая загрузка музыки и видео, лимиты мобильного трафика и управление офлайн-файлами подключим вместе с полноценным каталогом и серверной библиотекой.',style:TextStyle(color:muted,fontSize:9,height:1.5))))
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
  if(mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Изменения сохранены на устройстве')));
 }
 @override Widget build(BuildContext context)=>Scaffold(
  appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(context),icon:Glyph('back',size:18)),title:Text('Редактор приложения',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
  body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,24),children:[
   CardSurface(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
    Text('Главная карточка каталога',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),
    const SizedBox(height:9),
    TextField(controller:titleController,maxLines:2,decoration:InputDecoration(labelText:'Текст на обложке',labelStyle:TextStyle(color:muted,fontSize:10)),style:TextStyle(color:ink,fontSize:12)),
   ])),
   Section('ВИДИМОСТЬ БЛОКОВ КАТАЛОГА'),
   CardSurface(child:Column(children:[
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Жанры',style:TextStyle(color:ink,fontSize:11)),value:showCatalogGenres,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogGenres=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Плейлисты',style:TextStyle(color:ink,fontSize:11)),value:showCatalogPlaylists,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogPlaylists=v)),
    Divider(color:line,height:1),
    SwitchListTile(dense:true,contentPadding:EdgeInsets.zero,title:Text('Моя музыка',style:TextStyle(color:ink,fontSize:11)),value:showCatalogLocalMusic,activeColor:teal,onChanged:(v)=>setState(()=>showCatalogLocalMusic=v)),
   ])),
   const SizedBox(height:12),
   FilledButton.icon(style:FilledButton.styleFrom(backgroundColor:teal),onPressed:save,icon:const Icon(Icons.save_outlined,size:16),label:const Text('Сохранить изменения')),
  ]));
}
class PlaylistsPage extends StatefulWidget{
 final List<Track> tracks;final Map<String,List<String>> playlists;final Map<String,Map<String,dynamic>> listeningStats;final ValueChanged<int> onPlay;final ValueChanged<String> onPlayPlaylist;final ValueChanged<String> onCreate;final void Function(String,int) onAddTrack;final ValueChanged<int> onTabChanged;
 PlaylistsPage({super.key,required this.tracks,required this.playlists,required this.listeningStats,required this.onPlay,required this.onPlayPlaylist,required this.onCreate,required this.onAddTrack,required this.onTabChanged});
 @override State<PlaylistsPage> createState()=>_PlaylistsPageState();
}
class _PlaylistsPageState extends State<PlaylistsPage>{
 String? selected;
 Future<void> _newPlaylist() async {final input=TextEditingController();final name=await showDialog<String>(context:context,builder:(d)=>AlertDialog(backgroundColor:surface,title:Text('Новый плейлист',style:TextStyle(color:ink,fontSize:14)),content:TextField(controller:input,autofocus:true,style:TextStyle(color:ink,fontSize:12),decoration:InputDecoration(hintText:'Название плейлиста',hintStyle:TextStyle(color:muted,fontSize:10))),actions:[TextButton(onPressed:()=>Navigator.pop(d),child:Text('Отмена',style:TextStyle(color:muted))),TextButton(onPressed:()=>Navigator.pop(d,input.text.trim()),child:Text('Создать',style:TextStyle(color:teal)))]));input.dispose();if(name!=null&&name.trim().isNotEmpty){widget.onCreate(name);setState(()=>selected=name.trim());}}
 Future<void> _addTrack() async {final name=selected;if(name==null)return;await showModalBottomSheet<void>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(d)=>SafeArea(child:SizedBox(height:MediaQuery.of(context).size.height*.65,child:Column(children:[Padding(padding:EdgeInsets.all(16),child:Text('Добавить трек',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),Expanded(child:ListView.builder(itemCount:widget.tracks.length,itemBuilder:(c,i){final t=widget.tracks[i];final exists=(widget.playlists[name]??[]).contains(t.path);return ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text('Локальная музыка',style:TextStyle(color:muted,fontSize:9)),trailing:Icon(exists?Icons.check_circle:Icons.add_circle_outline,color:exists?teal:muted,size:19),onTap:exists?null:(){widget.onAddTrack(name,i);Navigator.pop(d);});}))]))));}
 @override Widget build(BuildContext c){final name=selected;final paths=name==null?const <String>[]:(widget.playlists[name]??const <String>[]);final items=paths.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();final playlistSeconds=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0));final playlistPlays=items.fold<int>(0,(sum,i)=>sum+(widget.listeningStats[widget.tracks[i].path]?['plays'] as int? ?? 0));
 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>name==null?Navigator.pop(c):setState(()=>selected=null),icon:Glyph('back',size:18)),title:Text(name??'Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:[if(name!=null)IconButton(onPressed:_addTrack,icon:Glyph('plus',color:teal,size:18)) else IconButton(onPressed:_newPlaylist,icon:Glyph('plus',color:teal,size:18))]),
 body:name==null?ListView(padding:EdgeInsets.all(16),children:[
 if(widget.playlists.isEmpty)CardSurface(child:Padding(padding:EdgeInsets.all(18),child:Column(children:[Glyph('list',color:teal,size:28),SizedBox(height:8),Text('Создай первый плейлист',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700)),SizedBox(height:4),Text('Собирай музыку под настроение, поездку или тренировку.',textAlign:TextAlign.center,style:TextStyle(color:muted,fontSize:10)),TextButton(onPressed:_newPlaylist,child:Text('Создать плейлист',style:TextStyle(color:teal,fontSize:10)))]))),
 ...widget.playlists.entries.map((e)=>ListTile(contentPadding:EdgeInsets.symmetric(horizontal:4,vertical:4),leading:Cover(widget.tracks.firstWhere((t)=>e.value.contains(t.path),orElse:()=>Track('', '')).artworkPath??'assets/chill_morning.jpg',size:48,radius:8),title:Text(e.key,style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:Text('${e.value.length} треков · ${e.value.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0))~/60} мин прослушивания',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('chevron',color:muted,size:14),onTap:()=>setState(()=>selected=e.key))),
 Section('Музыка с телефона'),if(widget.tracks.isEmpty)Padding(padding:EdgeInsets.all(18),child:Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...widget.tracks.asMap().entries.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:Glyph('play',color:teal,size:15)))),
 ]):ListView(padding:EdgeInsets.all(16),children:[Row(children:[Expanded(child:Text('${items.length} треков · ${(playlistSeconds/3600).floor()} ч ${((playlistSeconds%3600)/60).floor()} мин · $playlistPlays запусков',style:TextStyle(color:muted,fontSize:10))),TextButton(onPressed:items.isEmpty?null:()=>widget.onPlayPlaylist(name!),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:10))),TextButton(onPressed:_addTrack,child:Text('Добавить',style:TextStyle(color:teal,fontSize:10)))]),if(items.isEmpty)Padding(padding:EdgeInsets.all(20),child:Text('Плейлист пока пуст. Добавь в него свои треки.',style:TextStyle(color:muted,fontSize:10))) else ...items.map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>widget.onPlay(i),child:Glyph('play',color:teal,size:15))))]),
 bottomNavigationBar:BottomBar(index:4,onChange:widget.onTabChanged));}
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final Set<String> favorites;final List<String> recentHistory;final Map<String,Map<String,dynamic>> listeningStats;final Map<String,String> trackGenres;final Future<void> Function(String,String?) onSetGenre;final ValueChanged<int> onPlay;final ValueChanged<List<Track>> onPlayCollection;final ValueChanged<int> onTabChanged;SearchPage({super.key,required this.tracks,required this.favorites,required this.recentHistory,required this.listeningStats,required this.trackGenres,required this.onSetGenre,required this.onPlay,required this.onPlayCollection,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();String? selectedGenre;static const tags=['Поп','Рок','Электроника','Хип-хоп','Джаз','Классика','Relax','Подкаст'];
 List<String> get _availableGenres=>(<String>{...tags,...widget.trackGenres.values}).toList()..sort();
  Future<void> _chooseGenre(Track track) async {final value=await showModalBottomSheet<String?>(context:context,backgroundColor:surface,shape:RoundedRectangleBorder(borderRadius:BorderRadius.vertical(top:Radius.circular(18))),builder:(context)=>SafeArea(child:Column(mainAxisSize:MainAxisSize.min,children:[Padding(padding:EdgeInsets.all(16),child:Text('Жанр: ${track.title}',style:TextStyle(color:ink,fontSize:12,fontWeight:FontWeight.w700))),..._availableGenres.map((tag)=>ListTile(dense:true,title:Text(tag,style:TextStyle(color:ink,fontSize:11)),trailing:widget.trackGenres[track.path]==tag?Icon(Icons.check,color:teal,size:18):null,onTap:()=>Navigator.pop(context,tag))),ListTile(dense:true,title:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)),onTap:()=>Navigator.pop(context,'__none__'))])));if(value!=null)await widget.onSetGenre(track.path,value=='__none__'?null:value);}
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){
  final q=input.text.trim().toLowerCase();
  final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)&&(selectedGenre==null||widget.trackGenres[e.value.path]==selectedGenre)).toList();
  final recent=widget.recentHistory.map((p)=>widget.tracks.indexWhere((t)=>t.path==p)).where((i)=>i>=0).toList();
  final genreTracks=widget.tracks.where((t)=>widget.trackGenres[t.path]==selectedGenre).toList();
  final totalSeconds=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['seconds'] as int? ?? 0));
  final totalPlays=widget.listeningStats.values.fold<int>(0,(sum,item)=>sum+(item['plays'] as int? ?? 0));
  final topTracks=widget.tracks.where((t)=>widget.listeningStats.containsKey(t.path)).toList()..sort((a,b)=>(widget.listeningStats[b.path]?['seconds'] as int? ?? 0).compareTo(widget.listeningStats[a.path]?['seconds'] as int? ?? 0));

 return Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Поиск музыки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.all(18),children:[
 TextField(controller:input,onChanged:(_)=>setState((){}),style:TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),suffixIcon:input.text.isEmpty?null:IconButton(onPressed:(){input.clear();setState((){});},icon:Icon(Icons.close,color:muted,size:16)),hintText:'Трек или исполнитель...',hintStyle:TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
 if(q.isEmpty)...[
 Section('Статистика прослушивания'),
  Container(padding:EdgeInsets.all(14),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(16),border:Border.all(color:line.withOpacity(.7))),child:Row(children:[
   Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('${(totalSeconds/3600).floor()} ч ${((totalSeconds%3600)/60).floor()} мин',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Время прослушивания',style:TextStyle(color:muted,fontSize:9))])),
   Container(width:1,height:32,color:line),
   Expanded(child:Padding(padding:EdgeInsets.only(left:14),child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('$totalPlays',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),SizedBox(height:3),Text('Запусков треков',style:TextStyle(color:muted,fontSize:9))])))
  ])),
  Section('Чаще всего слушали'),
  if(topTracks.isEmpty)Padding(padding:EdgeInsets.all(10),child:Text('Статистика появится по мере прослушивания музыки.',style:TextStyle(color:muted,fontSize:10))) else ...topTracks.take(5).map((t)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(t.artworkPath??'assets/mountain_cover.jpg',size:34),title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('${((widget.listeningStats[t.path]?['seconds'] as int? ?? 0)/60).floor()} мин · ${widget.listeningStats[t.path]?['plays']??0} запусков',style:TextStyle(color:muted,fontSize:9)),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)))),
  Section('Жанровая статистика'),
  ..._availableGenres.map((genre){final genrePaths=widget.trackGenres.entries.where((e)=>e.value==genre).map((e)=>e.key).toSet();final seconds=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['seconds'] as int? ?? 0));final plays=genrePaths.fold<int>(0,(sum,path)=>sum+(widget.listeningStats[path]?['plays'] as int? ?? 0));final count=genrePaths.length;return count==0?const SizedBox.shrink():Padding(padding:EdgeInsets.only(bottom:7),child:InkWell(onTap:()=>setState(()=>selectedGenre=selectedGenre==genre?null:genre),borderRadius:BorderRadius.circular(12),child:Container(padding:EdgeInsets.symmetric(horizontal:11,vertical:9),decoration:BoxDecoration(color:selectedGenre==genre?teal.withOpacity(.14):tile,borderRadius:BorderRadius.circular(12)),child:Row(children:[Expanded(child:Text(genre,style:TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w600))),Text('$count тр. · ${(seconds/60).floor()} мин · $plays запусков',style:TextStyle(color:muted,fontSize:9))]))));}),
  Section('Жанры'),Wrap(spacing:7,runSpacing:7,children:_availableGenres.map((s)=>ActionChip(label:Text(s,style:TextStyle(color:selectedGenre==s?Colors.white:ink,fontSize:9)),backgroundColor:selectedGenre==s?teal:tile,side:BorderSide.none,onPressed:(){setState(()=>selectedGenre=selectedGenre==s?null:s);})).toList()),if(selectedGenre!=null)...[Row(children:[Expanded(child:Section('Жанр: $selectedGenre')),TextButton(onPressed:()=>setState(()=>selectedGenre=null),child:Text('Сбросить',style:TextStyle(color:teal,fontSize:9)))]),if(genreTracks.isEmpty)Text('В этом жанре пока нет треков. Назначь жанр через результаты поиска.',style:TextStyle(color:muted,fontSize:10)) else ...genreTracks.map((t)=>ListTile(dense:true,title:Text(t.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('play',color:teal,size:14),onTap:()=>widget.onPlay(widget.tracks.indexOf(t)),onLongPress:()=>_chooseGenre(t)))],
 Row(children:[Expanded(child:Section('Недавно слушали')),if(recent.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(recent.map((i)=>widget.tracks[i]).toList()),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),if(recent.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('История появится после первых прослушиваний.',style:TextStyle(color:muted,fontSize:10))) else ...recent.take(12).map((i)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:Cover(widget.tracks[i].artworkPath??'assets/chill_morning.jpg',size:38),title:Text(widget.tracks[i].title,style:TextStyle(color:ink,fontSize:10)),subtitle:Text('Прослушиваний: ${widget.listeningStats[widget.tracks[i].path]?['plays']??0} · ${((widget.listeningStats[widget.tracks[i].path]?['seconds'] as int? ?? 0)/60).floor()} мин.',style:TextStyle(color:muted,fontSize:9)),trailing:Glyph('play',color:teal,size:15),onTap:()=>widget.onPlay(i))),
 ValueListenableBuilder<int>(valueListenable:efirFavoritesRevision,builder:(context,revision,_){
  final favoriteEntries=widget.tracks.asMap().entries.where((entry)=>widget.favorites.contains(entry.value.path)).take(8).toList();
  final favoriteTracks=widget.tracks.where((track)=>widget.favorites.contains(track.path)).toList();
  return Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   Row(children:[Expanded(child:Section('Избранное')),if(favoriteTracks.isNotEmpty)TextButton(onPressed:()=>widget.onPlayCollection(favoriteTracks),child:Text('Играть всё',style:TextStyle(color:teal,fontSize:9)))]),
   if(favoriteEntries.isEmpty)Text('Добавляй любимые треки сердечком в плеере.',style:TextStyle(color:muted,fontSize:10))
   else ...favoriteEntries.map((entry)=>ListTile(dense:true,title:Text(entry.value.title,style:TextStyle(color:ink,fontSize:10)),trailing:Glyph('heart',color:teal,size:14),onTap:()=>widget.onPlay(entry.key))),
  ]);
 }),
 ] else ...[
 Section('Результаты поиска'),if(found.isEmpty)Padding(padding:EdgeInsets.all(12),child:Text('Ничего не найдено в локальной библиотеке.',style:TextStyle(color:muted,fontSize:10))) else ...found.map((e)=>ListTile(dense:true,leading:Cover(e.value.artworkPath??'assets/mountain_cover.jpg',size:38),title:Text(e.value.title,style:TextStyle(color:ink,fontSize:11)),subtitle:Text(widget.trackGenres[e.value.path]??'Жанр не задан',style:TextStyle(color:muted,fontSize:9)),trailing:PopupMenuButton<String>(icon:Glyph('more',color:muted,size:15),color:surface,onSelected:(value)=>widget.onSetGenre(e.value.path,value=='__none__'?null:value),itemBuilder:(_)=>[..._availableGenres.map((tag)=>PopupMenuItem(value:tag,child:Text(tag,style:TextStyle(color:ink,fontSize:11)))),PopupMenuItem(value:'__none__',child:Text('Без жанра',style:TextStyle(color:muted,fontSize:11)))]),onTap:()=>widget.onPlay(e.key))),
 ]
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:Colors.transparent,appBar:AppBar(backgroundColor:Colors.transparent,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:Glyph('back',size:18)),title:Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),SizedBox(height:13),
  Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),Center(child:Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),SizedBox(height:15),
  Row(children:[Text('12:34',style:TextStyle(color:ink,fontSize:9)),Expanded(child:Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  SizedBox(height:15),Center(child:Glyph('pause',color:teal,size:34)),SizedBox(height:16),
  Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  Section('Описание'),Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
}