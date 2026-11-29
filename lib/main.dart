import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

const bg=Color(0xFFD8DADB), surface=Color(0xFFF0F2F3), tile=Color(0xFFE8ECEE);
const ink=Color(0xFF203643), muted=Color(0xFF788991), teal=Color(0xFF5B858B), line=Color(0xFFD0D6D9);

Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();
 try { await JustAudioBackground.init(androidNotificationChannelId:'ru.efir.music.playback',androidNotificationChannelName:'Эфир',androidNotificationChannelDescription:'Музыка и подкасты',androidNotificationOngoing:true,androidStopForegroundOnPause:true).timeout(const Duration(seconds:6)); } catch(e){debugPrint('Audio init: $e');}
 runApp(const EfirApp());
}
class Track { final String title,path; const Track(this.title,this.path); }
class EfirApp extends StatelessWidget {
 const EfirApp({super.key});
 @override Widget build(BuildContext c)=>MaterialApp(title:'Эфир',debugShowCheckedModeBanner:false,
  theme:ThemeData(useMaterial3:true,scaffoldBackgroundColor:bg,colorScheme:ColorScheme.fromSeed(seedColor:teal,brightness:Brightness.light),visualDensity:VisualDensity.compact,fontFamily:'Roboto'),
  home:const SplashGate());
}
class SplashGate extends StatefulWidget {
  const SplashGate({super.key});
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
    await Future.delayed(const Duration(milliseconds: 900));
    if (!mounted) return;
    setState(() => phase = 1);
    await Future.delayed(const Duration(milliseconds: 750));
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => const EfirHome()));
  }
  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: bg,
    body: Stack(
      fit: StackFit.expand,
      children: [
        Positioned(left: -125, top: -135, child: Container(
          width: 360, height: 360,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x66FFFFFF), width: 28)),
        )),
        Positioned(right: -150, bottom: -180, child: Container(
          width: 410, height: 410,
          decoration: BoxDecoration(shape: BoxShape.circle, border: Border.all(color: const Color(0x55FFFFFF), width: 34)),
        )),
        SafeArea(child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Spacer(),
            const Glyph('eq', color: teal, size: 43),
            const SizedBox(height: 17),
            const Text('Э Ф И Р', style: TextStyle(color: ink, fontSize: 27, letterSpacing: 7, fontWeight: FontWeight.w400)),
            const SizedBox(height: 10),
            Text(
              phase == 0 ? 'Музыка. Подкасты. Shorts.' : 'СЛУШАЙ. ДУМАЙ. ЖИВИ.',
              style: const TextStyle(color: muted, fontSize: 10, letterSpacing: 1.1),
            ),
            const Spacer(),
            Container(width: 56, height: 2, decoration: BoxDecoration(color: teal.withOpacity(.55), borderRadius: BorderRadius.circular(2))),
            const SizedBox(height: 38),
          ],
        )),
      ],
    ),
  );
}

class EfirHome extends StatefulWidget { const EfirHome({super.key}); @override State<EfirHome> createState()=>_EfirHomeState(); }
class _EfirHomeState extends State<EfirHome>{
 final audio=AudioPlayer(handleInterruptions:true); final tracks=<Track>[]; final favorites=<String>{};
 int tab=0,current=0; bool shuffle=false; LoopMode loop=LoopMode.off;
 Track? get active=>tracks.isEmpty?null:tracks[current.clamp(0,tracks.length-1).toInt()];
 @override void dispose(){audio.dispose();super.dispose();}
 void open(Widget w)=>Navigator.push(context,MaterialPageRoute(builder:(_)=>w));
 void switchTab(int value){Navigator.of(context).pop();setState(()=>tab=value);}
 Future<void> add() async {
  final r=await FilePicker.platform.pickFiles(type:FileType.audio,allowMultiple:true); if(r==null)return;
  final known=tracks.map((e)=>e.path).toSet(); final a=r.files.where((f)=>f.path!=null&&!known.contains(f.path)).toList();
  if(a.isEmpty)return; setState(()=>tracks.addAll(a.map((f)=>Track(f.name,f.path!))));
  if(tracks.length==a.length)await play(0);
 }
 Future<void> play(int i) async {
  if(tracks.isEmpty)return; current=(i+tracks.length)%tracks.length; setState((){});
  try {
   final source=ConcatenatingAudioSource(children:tracks.map((t)=>AudioSource.uri(Uri.file(t.path),tag:MediaItem(id:t.path,title:t.title,artist:'Локальный файл',album:'Эфир'))).toList());
   await audio.setAudioSource(source,initialIndex:current); await audio.setShuffleModeEnabled(shuffle); await audio.setLoopMode(loop); await audio.play();
  } catch(e){debugPrint('Playback error: $e');if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Не удалось открыть аудиофайл')));}
  if(mounted)setState((){});
 }
 Future<void> toggle() async { if(active==null){await add();return;} if(audio.playing){await audio.pause();}else{await audio.play();} if(mounted)setState((){}); }
 Future<void> skip(int d)=>tracks.isEmpty?Future<void>.value():play(current+d);
 void favorite(){final t=active;if(t==null)return;setState(()=>favorites.contains(t.path)?favorites.remove(t.path):favorites.add(t.path));}
 void player()=>open(PlayerPage(audio:audio,track:active,favorites:favorites,onToggle:toggle,onSkip:skip,onFavorite:favorite,onAdd:add,shuffle:shuffle,loop:loop,
  onShuffle:()async{shuffle=!shuffle;await audio.setShuffleModeEnabled(shuffle);setState((){});},
  onLoop:()async{loop=loop==LoopMode.off?LoopMode.one:LoopMode.off;await audio.setLoopMode(loop);setState((){});}));
 @override Widget build(BuildContext c){
  final pages=<Widget>[
   CatalogPage(tracks:tracks,onAdd:add,onPlay:play,onPlayer:player,onSearch:()=>open(SearchPage(tracks:tracks,onPlay:play,onTabChanged:switchTab))),
   PodcastsPage(onEpisode:()=>open(EpisodePage(onTabChanged:switchTab)),onTabChanged:switchTab),const ShortsPage(),const ChatsPage(),
   ProfilePage(trackCount:tracks.length,favoriteCount:favorites.length,onSettings:()=>open(SettingsPage(onTabChanged:switchTab)),onPlaylists:()=>open(PlaylistsPage(tracks:tracks,onPlay:play,onTabChanged:switchTab))),
  ];
  return Scaffold(body:SafeArea(child:Column(children:[
   Expanded(child:IndexedStack(index:tab,children:pages)),
   if(active!=null)MiniPlayer(track:active!,audio:audio,onTap:player,onToggle:toggle,onNext:()=>skip(1)),
   BottomBar(index:tab,onChange:(v)=>setState(()=>tab=v)),
  ])));
 }
}

class Glyph extends StatelessWidget {
 final String name;final Color color;final double size;
 const Glyph(this.name,{super.key,this.color=ink,this.size=18});
 @override Widget build(BuildContext c)=>CustomPaint(size:Size.square(size),painter:_GlyphPainter(name,color));
}
class _GlyphPainter extends CustomPainter {
 final String n;final Color c;_GlyphPainter(this.n,this.c);
 @override void paint(Canvas canvas,Size s){
  final p=Paint()..color=c..style=PaintingStyle.stroke..strokeWidth=1.6..strokeCap=StrokeCap.round..strokeJoin=StrokeJoin.round;
  final f=Paint()..color=c;final w=s.width,h=s.height;final a=Path();
  switch(n){
   case 'music':a.moveTo(w*.4,h*.75);a.lineTo(w*.4,h*.23);a.lineTo(w*.78,h*.15);a.lineTo(w*.78,h*.65);canvas.drawPath(a,p);canvas.drawOval(Rect.fromCenter(center:Offset(w*.27,h*.77),width:w*.28,height:h*.18),f);canvas.drawOval(Rect.fromCenter(center:Offset(w*.66,h*.68),width:w*.28,height:h*.18),f);break;
   case 'mic':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.36,h*.1,w*.28,h*.54),Radius.circular(w*.15)),p);a.moveTo(w*.2,h*.42);a.quadraticBezierTo(w*.2,h*.8,w*.5,h*.8);a.quadraticBezierTo(w*.8,h*.8,w*.8,h*.42);a.moveTo(w*.5,h*.8);a.lineTo(w*.5,h*.95);canvas.drawPath(a,p);break;
   case 'shorts':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.2,h*.1,w*.6,h*.8),const Radius.circular(3)),p);a.moveTo(w*.42,h*.32);a.lineTo(w*.68,h*.5);a.lineTo(w*.42,h*.68);a.close();canvas.drawPath(a,p);break;
   case 'chat':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.12,h*.13,w*.76,h*.62),Radius.circular(3)),p);a.moveTo(w*.3,h*.75);a.lineTo(w*.22,h*.9);a.lineTo(w*.5,h*.75);canvas.drawPath(a,p);break;
   case 'user':canvas.drawCircle(Offset(w*.5,h*.3),w*.18,p);a.moveTo(w*.14,h*.9);a.quadraticBezierTo(w*.16,h*.58,w*.5,h*.58);a.quadraticBezierTo(w*.84,h*.58,w*.86,h*.9);canvas.drawPath(a,p);break;
   case 'search':canvas.drawCircle(Offset(w*.42,h*.42),w*.27,p);a.moveTo(w*.62,h*.62);a.lineTo(w*.9,h*.9);canvas.drawPath(a,p);break;
   case 'back':a.moveTo(w*.72,h*.14);a.lineTo(w*.3,h*.5);a.lineTo(w*.72,h*.86);canvas.drawPath(a,p);break;
   case 'play':a.moveTo(w*.34,h*.18);a.lineTo(w*.8,h*.5);a.lineTo(w*.34,h*.82);a.close();canvas.drawPath(a,f);break;
   case 'pause':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.25,h*.18,w*.17,h*.64),const Radius.circular(1)),f);canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.58,h*.18,w*.17,h*.64),const Radius.circular(1)),f);break;
   case 'heart':a.moveTo(w*.5,h*.86);a.cubicTo(w*.27,h*.68,w*.08,h*.49,w*.12,h*.3);a.cubicTo(w*.17,h*.08,w*.43,h*.1,w*.5,h*.3);a.cubicTo(w*.63,h*.08,w*.88,h*.1,w*.9,h*.3);a.cubicTo(w*.94,h*.51,w*.7,h*.7,w*.5,h*.86);canvas.drawPath(a,p);break;
   case 'download':a.moveTo(w*.5,h*.12);a.lineTo(w*.5,h*.68);a.moveTo(w*.28,h*.47);a.lineTo(w*.5,h*.7);a.lineTo(w*.72,h*.47);a.moveTo(w*.17,h*.86);a.lineTo(w*.83,h*.86);canvas.drawPath(a,p);break;
   case 'share':for(final o in [Offset(w*.76,h*.2),Offset(w*.24,h*.5),Offset(w*.76,h*.8)])canvas.drawCircle(o,w*.1,p);a.moveTo(w*.34,h*.45);a.lineTo(w*.65,h*.25);a.moveTo(w*.34,h*.55);a.lineTo(w*.65,h*.75);canvas.drawPath(a,p);break;
   case 'list':for(int i=0;i<3;i++){canvas.drawCircle(Offset(w*.16,h*(.25+i*.25)),w*.04,f);canvas.drawLine(Offset(w*.32,h*(.25+i*.25)),Offset(w*.88,h*(.25+i*.25)),p);}break;
   case 'eq':for(int i=0;i<4;i++){final x=w*(.2+i*.2);canvas.drawLine(Offset(x,h*.75),Offset(x,h*(.25+(i%2)*.2)),p);}break;
   case 'settings':canvas.drawCircle(Offset(w*.5,h*.5),w*.33,p);canvas.drawCircle(Offset(w*.5,h*.5),w*.12,p);for(int i=0;i<8;i++){final angle=i*3.14159/4;canvas.drawCircle(Offset(w*.5+_cos(angle)*w*.4,h*.5+_sin(angle)*h*.4),w*.035,f);}break;
   case 'plus':a.moveTo(w*.5,h*.18);a.lineTo(w*.5,h*.82);a.moveTo(w*.18,h*.5);a.lineTo(w*.82,h*.5);canvas.drawPath(a,p);break;
   case 'chevron':a.moveTo(w*.34,h*.18);a.lineTo(w*.67,h*.5);a.lineTo(w*.34,h*.82);canvas.drawPath(a,p);break;
   case 'bell':a.moveTo(w*.2,h*.73);a.quadraticBezierTo(w*.31,h*.6,w*.31,h*.38);a.quadraticBezierTo(w*.5,h*.02,w*.69,h*.38);a.quadraticBezierTo(w*.69,h*.6,w*.8,h*.73);a.close();canvas.drawPath(a,p);break;
   case 'lock':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.2,h*.42,w*.6,h*.46),const Radius.circular(3)),p);canvas.drawArc(Rect.fromLTWH(w*.31,h*.1,w*.38,h*.58),3.14,3.14,false,p);break;
   case 'info':canvas.drawCircle(Offset(w*.5,h*.5),w*.37,p);canvas.drawCircle(Offset(w*.5,h*.29),w*.035,f);canvas.drawLine(Offset(w*.5,h*.43),Offset(w*.5,h*.72),p);break;
   case 'group':canvas.drawCircle(Offset(w*.36,h*.32),w*.14,p);canvas.drawCircle(Offset(w*.7,h*.38),w*.11,p);a.moveTo(w*.1,h*.86);a.quadraticBezierTo(w*.13,h*.57,w*.39,h*.57);a.quadraticBezierTo(w*.64,h*.57,w*.68,h*.86);canvas.drawPath(a,p);break;
   case 'clock':canvas.drawCircle(Offset(w*.5,h*.5),w*.36,p);a.moveTo(w*.5,h*.25);a.lineTo(w*.5,h*.5);a.lineTo(w*.68,h*.62);canvas.drawPath(a,p);break;
   case 'compose':canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(w*.12,h*.12,w*.76,h*.76),const Radius.circular(3)),p);a.moveTo(w*.35,h*.65);a.lineTo(w*.68,h*.32);canvas.drawPath(a,p);break;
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
 const Header(this.title,{super.key,this.search,this.back,this.action});
 @override Widget build(BuildContext c)=>Padding(padding:const EdgeInsets.fromLTRB(19,12,17,11),child:Row(children:[
  if(back!=null)...[GestureDetector(onTap:back,child:const Glyph('back',size:18)),const SizedBox(width:13)],
  Expanded(child:Text(title,style:const TextStyle(color:ink,fontSize:19,fontWeight:FontWeight.w700))),
  if(search!=null)GestureDetector(onTap:search,child:const Glyph('search',size:18)),if(action!=null)action!,
 ]));
}
class Cover extends StatelessWidget{
 final String asset;final double size;final double radius;
 const Cover(this.asset,{super.key,this.size=50,this.radius=9});
 @override Widget build(BuildContext c)=>ClipRRect(borderRadius:BorderRadius.circular(radius),child:Image.asset(asset,width:size,height:size,fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(width:size,height:size,color:tile,child:const Center(child:Glyph('music',color:teal)))));
}
class CardSurface extends StatelessWidget{
 final Widget child;final EdgeInsets padding;
 const CardSurface({super.key,required this.child,this.padding=const EdgeInsets.all(9)});
 @override Widget build(BuildContext c)=>Container(padding:padding,decoration:BoxDecoration(color:surface,borderRadius:BorderRadius.circular(11),border:Border.all(color:const Color(0xFFF7F8F8),width:.5),boxShadow:[BoxShadow(color:ink.withOpacity(.04),blurRadius:8,offset:const Offset(0,3))]),child:child);
}
class Section extends StatelessWidget{
 final String title;final String? right;
 const Section(this.title,{super.key,this.right});
 @override Widget build(BuildContext c)=>Padding(padding:const EdgeInsets.fromLTRB(19,14,19,7),child:Row(children:[Expanded(child:Text(title,style:const TextStyle(color:ink,fontSize:13,fontWeight:FontWeight.w700))),if(right!=null)Text(right!,style:const TextStyle(color:muted,fontSize:9))]));
}
class BottomBar extends StatelessWidget{
 final int index;final ValueChanged<int> onChange;const BottomBar({super.key,required this.index,required this.onChange});
 static const labels=['Музыка','Подкаст','Shorts','Чаты','Профиль'],icons=['music','mic','shorts','chat','user'];
 @override Widget build(BuildContext c)=>Container(height:53,decoration:const BoxDecoration(color:surface,border:Border(top:BorderSide(color:line,width:.7))),child:Row(children:List.generate(5,(i)=>Expanded(child:InkWell(onTap:()=>onChange(i),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(icons[i],size:16,color:index==i?teal:muted),const SizedBox(height:3),Text(labels[i],style:TextStyle(fontSize:8.5,color:index==i?teal:muted))]))))));
}
class CatalogPage extends StatelessWidget{
 final List<Track> tracks;final VoidCallback onAdd,onPlayer,onSearch;final ValueChanged<int> onPlay;
 const CatalogPage({super.key,required this.tracks,required this.onAdd,required this.onPlayer,required this.onSearch,required this.onPlay});
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.zero,children:[
  Header('Эфир',search:onSearch),
  Padding(padding:const EdgeInsets.symmetric(horizontal:17),child:GestureDetector(onTap:onPlayer,child:ClipRRect(borderRadius:BorderRadius.circular(12),child:SizedBox(height:153,child:Stack(fit:StackFit.expand,children:[
   Image.asset('assets/deep_vibes.jpg',fit:BoxFit.cover),
   const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Colors.transparent,Color(0x990D2028)]))),
   const Positioned(left:13,bottom:12,child:Text('Лучшая музыка\nдля тебя',style:TextStyle(color:Colors.white,fontSize:14,height:1.12,fontWeight:FontWeight.w700))),
   Positioned(right:10,bottom:10,child:Container(width:25,height:25,decoration:const BoxDecoration(color:Color(0xFFF7F8F8),shape:BoxShape.circle),child:const Center(child:Glyph('play',color:teal,size:11)))),
  ]))))),
  const Section('Жанры',right:'Все ›'),
  Padding(padding:const EdgeInsets.symmetric(horizontal:17),child:LayoutBuilder(builder:(c,b)=>Wrap(spacing:7,runSpacing:7,children:[
   _genre('Поп','music',b.maxWidth),_genre('Рок','eq',b.maxWidth),_genre('Электроника','eq',b.maxWidth),_genre('Хип-хоп','music',b.maxWidth),_genre('Джаз','music',b.maxWidth),_genre('Relax','eq',b.maxWidth),
  ]))),
  const Section('Плейлисты',right:'Все ›'),
  Padding(padding:const EdgeInsets.symmetric(horizontal:17),child:Row(children:[
   Expanded(child:_playlist('Top-100','Эфир','assets/mountain_cover.jpg',onPlayer)),const SizedBox(width:8),Expanded(child:_playlist('Dreamer','NEON MUSIC','assets/chill_morning.jpg',onPlayer)),
  ])),
  const Section('Моя музыка'),
  if(tracks.isEmpty)Padding(padding:const EdgeInsets.fromLTRB(17,0,17,12),child:CardSurface(child:ListTile(contentPadding:EdgeInsets.zero,leading:const Glyph('music',color:teal),title:const Text('Добавить музыку с телефона',style:TextStyle(fontSize:11,color:ink)),trailing:TextButton(onPressed:onAdd,child:const Text('Выбрать',style:TextStyle(fontSize:10,color:teal))))))
  else ...tracks.asMap().entries.map((e)=>ListTile(dense:true,contentPadding:const EdgeInsets.symmetric(horizontal:18),leading:const Cover('assets/mountain_cover.jpg',size:39),title:Text(e.value.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(fontSize:11,color:ink,fontWeight:FontWeight.w600)),subtitle:const Text('Локальный файл',style:TextStyle(fontSize:9,color:muted)),trailing:GestureDetector(onTap:()=>onPlay(e.key),child:const Glyph('play',color:teal,size:16)))),
  const SizedBox(height:10),
 ]);
 Widget _genre(String label,String glyph,double width)=>Container(width:(width-14)/3,height:47,decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(10)),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Glyph(glyph,color:teal,size:14),const SizedBox(height:3),Text(label,style:const TextStyle(color:ink,fontSize:9))]));
 Widget _playlist(String title,String sub,String image,VoidCallback tap)=>GestureDetector(onTap:tap,child:CardSurface(padding:const EdgeInsets.all(6),child:Row(children:[Cover(image,size:36,radius:7),const SizedBox(width:6),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(title,style:const TextStyle(fontSize:10,color:ink,fontWeight:FontWeight.w700)),Text(sub,style:const TextStyle(fontSize:8,color:muted))])),const Glyph('play',color:teal,size:13)])));
}
class MiniPlayer extends StatelessWidget{
 final Track track;final AudioPlayer audio;final VoidCallback onTap,onToggle,onNext;
 const MiniPlayer({super.key,required this.track,required this.audio,required this.onTap,required this.onToggle,required this.onNext});
 @override Widget build(BuildContext c)=>InkWell(onTap:onTap,child:Container(height:48,color:surface,padding:const EdgeInsets.symmetric(horizontal:12),child:Row(children:[
  const Cover('assets/chill_morning.jpg',size:34,radius:6),const SizedBox(width:9),
  Expanded(child:Column(mainAxisAlignment:MainAxisAlignment.center,crossAxisAlignment:CrossAxisAlignment.start,children:[Text(track.title,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:ink,fontSize:10,fontWeight:FontWeight.w700)),const Text('Локальный файл',style:TextStyle(color:muted,fontSize:8))])),
  StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>GestureDetector(onTap:onToggle,child:Glyph(s.data?.playing==true?'pause':'play',color:teal,size:16))),
  const SizedBox(width:15),GestureDetector(onTap:onNext,child:const Glyph('chevron',color:teal,size:15)),
 ])));
}
class PlayerPage extends StatelessWidget{
 final AudioPlayer audio;final Track? track;final Set<String> favorites;final VoidCallback onToggle,onFavorite,onAdd,onShuffle,onLoop;final ValueChanged<int> onSkip;final bool shuffle;final LoopMode loop;
 const PlayerPage({super.key,required this.audio,required this.track,required this.favorites,required this.onToggle,required this.onFavorite,required this.onAdd,required this.onShuffle,required this.onLoop,required this.onSkip,required this.shuffle,required this.loop});
 String _time(Duration d)=>d.inMinutes.toString()+':'+(d.inSeconds%60).toString().padLeft(2,'0');
 @override Widget build(BuildContext c){
  final fav=track!=null&&favorites.contains(track!.path);
  return Scaffold(backgroundColor:bg,body:SafeArea(child:Column(children:[
   Header('',back:()=>Navigator.pop(c),action:GestureDetector(onTap:onAdd,child:const Glyph('compose',size:17))),
   Expanded(child:LayoutBuilder(builder:(c,b){
    final art=(b.maxWidth-38).clamp(210.0,340.0).toDouble();
    return ListView(padding:const EdgeInsets.fromLTRB(19,0,19,8),children:[
     Center(child:Cover('assets/mountain_cover.jpg',size:art,radius:14)),const SizedBox(height:14),
     Center(child:Text(track?.title??'Bequem_-_Sit_Back...',maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700))),
     const SizedBox(height:3),const Center(child:Text('Локальный файл',style:TextStyle(color:muted,fontSize:10))),const SizedBox(height:12),
     StreamBuilder<Duration>(stream:audio.positionStream,builder:(c,s){
      final pos=s.data??Duration.zero;final dur=audio.duration??Duration.zero;final max=dur.inMilliseconds.toDouble();
      final v=max<=0?0.0:pos.inMilliseconds.clamp(0,dur.inMilliseconds).toDouble();
      return Column(children:[
       SliderTheme(data:SliderTheme.of(c).copyWith(trackHeight:2,thumbShape:const RoundSliderThumbShape(enabledThumbRadius:3.5),overlayShape:const RoundSliderOverlayShape(overlayRadius:8)),child:Slider(value:v,max:max<=0?1:max,onChanged:max<=0?null:(x)=>audio.seek(Duration(milliseconds:x.round())),activeColor:teal,inactiveColor:line)),
       Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text(_time(pos),style:const TextStyle(fontSize:9,color:ink)),Text(_time(dur),style:const TextStyle(fontSize:9,color:ink))]),
      ]);
     }),
     const SizedBox(height:10),Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[
      GestureDetector(onTap:onShuffle,child:Glyph('eq',color:shuffle?teal:muted,size:17)),GestureDetector(onTap:()=>onSkip(-1),child:const Glyph('back',size:20)),
      StreamBuilder<PlayerState>(stream:audio.playerStateStream,builder:(c,s)=>GestureDetector(onTap:onToggle,child:Container(width:43,height:43,decoration:const BoxDecoration(color:teal,shape:BoxShape.circle),child:Center(child:Glyph(s.data?.playing==true?'pause':'play',color:Colors.white,size:18))))),
      GestureDetector(onTap:()=>onSkip(1),child:Transform.rotate(angle:3.14159,child:const Glyph('back',size:20))),GestureDetector(onTap:onLoop,child:Glyph('list',color:loop==LoopMode.one?teal:muted,size:17)),
     ]),
     const SizedBox(height:14),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[
      GestureDetector(onTap:onFavorite,child:Glyph('heart',color:fav?teal:muted,size:17)),const Glyph('eq',color:muted,size:17),
      GestureDetector(onTap:onAdd,child:const Glyph('download',color:muted,size:17)),const Glyph('share',color:muted,size:17),const Glyph('list',color:muted,size:17),
     ]),
     const SizedBox(height:12),Row(children:[const Glyph('music',color:muted,size:14),Expanded(child:StreamBuilder<double>(stream:audio.volumeStream,builder:(c,s)=>Slider(value:(s.data??.7).clamp(0,1).toDouble(),onChanged:(v)=>audio.setVolume(v),activeColor:teal,inactiveColor:line))),const Glyph('eq',color:muted,size:14)]),
    ]);
   })),
  ])));
 }
}

class PodcastsPage extends StatefulWidget {
  final VoidCallback onEpisode;
  final ValueChanged<int> onTabChanged;
  const PodcastsPage({super.key, required this.onEpisode, required this.onTabChanged});
  @override
  State<PodcastsPage> createState() => _PodcastsPageState();
}

class _PodcastsPageState extends State<PodcastsPage> {
  int selected = 0;
  static const names = [
    'Здоровье\nи баланс',
    'Технологии\nбудущего',
    'Психология\nсегодня',
    'Путешествия\nи мир',
    'Бизнес идеи',
  ];
  static const images = [
    'assets/chill_morning.jpg',
    'assets/electronic.jpg',
    'assets/deep_vibes.jpg',
    'assets/mountain_cover.jpg',
    'assets/electronic.jpg',
  ];

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: EdgeInsets.zero,
      children: [
        Header('Подкаст', search: widget.onEpisode),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 17),
          child: Row(
            children: List.generate(3, (i) {
              return Expanded(
                child: GestureDetector(
                  onTap: () => setState(() => selected = i),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(
                      color: selected == i ? const Color(0xFFD4DDE0) : Colors.transparent,
                      borderRadius: BorderRadius.circular(18),
                    ),
                    child: Center(
                      child: Text(
                        ['Популярные', 'Новинки', 'Категории'][i],
                        style: TextStyle(
                          fontSize: 9,
                          color: ink,
                          fontWeight: selected == i ? FontWeight.w700 : FontWeight.w400,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
        ...List.generate(5, (i) {
          return InkWell(
            onTap: widget.onEpisode,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(18, 8, 18, 8),
              child: Row(
                children: [
                  Cover(images[i], size: 47, radius: 9),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          names[i],
                          style: const TextStyle(
                            color: ink, fontSize: 11, height: 1.12, fontWeight: FontWeight.w700,
                          ),
                        ),
                        Text(
                          (12 + i * 2).toString() + ' выпусков',
                          style: const TextStyle(color: muted, fontSize: 9),
                        ),
                      ],
                    ),
                  ),
                  const Glyph('play', color: teal, size: 17),
                ],
              ),
            ),
          );
        }),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 10),
          child: CardSurface(
            child: Row(
              children: [
                const Cover('assets/chill_morning.jpg', size: 34, radius: 6),
                const SizedBox(width: 8),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Здоровье и баланс', style: TextStyle(color: ink, fontSize: 10, fontWeight: FontWeight.w700)),
                      Text('Выпуск 12', style: TextStyle(color: muted, fontSize: 8)),
                    ],
                  ),
                ),
                const Glyph('pause', color: teal, size: 14),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

class ShortsPage extends StatefulWidget{const ShortsPage({super.key});@override State<ShortsPage> createState()=>_ShortsPageState();}
class _ShortsPageState extends State<ShortsPage>{
 int index=0;final liked=<int>{};static const images=['assets/mountain_cover.jpg','assets/deep_vibes.jpg','assets/chill_morning.jpg'];static const captions=['В каждом мгновении\nсвоя музыка ♫','Открой новые ощущения','Музыка для твоего дня'];
 @override Widget build(BuildContext c)=>GestureDetector(onVerticalDragEnd:(d)=>setState(()=>index=(index+((d.primaryVelocity??0)<0?1:2))%3),child:Stack(fit:StackFit.expand,children:[
  Image.asset(images[index],fit:BoxFit.cover),const DecoratedBox(decoration:BoxDecoration(gradient:LinearGradient(begin:Alignment.topCenter,end:Alignment.bottomCenter,colors:[Color(0x330D2833),Colors.transparent,Color(0xCC0D2833)]))),
  const Positioned(left:18,top:16,child:Text('Shorts',style:TextStyle(color:Colors.white,fontSize:18,fontWeight:FontWeight.w700))),const Positioned(right:18,top:18,child:Glyph('search',color:Colors.white,size:18)),
  Positioned(right:12,bottom:105,child:Column(children:[
   _social('heart','125K',()=>setState(()=>liked.contains(index)?liked.remove(index):liked.add(index)),liked.contains(index)),
   _social('chat','342',(){},false),_social('share','12K',(){},false),_social('download','12K',(){},false),
  ])),
  Positioned(left:18,bottom:23,right:68,child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[
   const Text('@neon_music  ✓',style:TextStyle(color:Colors.white,fontSize:10,fontWeight:FontWeight.w700)),const SizedBox(height:6),
   Text(captions[index],style:const TextStyle(color:Colors.white,fontSize:12,height:1.3)),const SizedBox(height:7),
   const Text('♫  Imagine Dragons - Believer',style:TextStyle(color:Colors.white,fontSize:9)),
  ])),
 ]));
 Widget _social(String icon,String count,VoidCallback tap,bool on)=>Padding(padding:const EdgeInsets.only(bottom:15),child:GestureDetector(onTap:tap,child:Column(children:[Glyph(icon,color:on?const Color(0xFFFFE3E3):Colors.white,size:20),const SizedBox(height:3),Text(count,style:const TextStyle(color:Colors.white,fontSize:9,fontWeight:FontWeight.w600))])));
}

class ChatsPage extends StatefulWidget{const ChatsPage({super.key});@override State<ChatsPage> createState()=>_ChatsPageState();}
class _ChatsPageState extends State<ChatsPage>{
 int filter=0;final chats=<String,List<String>>{'Анна Смирнова':['Отличная песня! ♫'],'Музыкальный чат':['Давайте обсудим новинки! 🔊'],'Друзья':['Фото'],'Иван Петров':['Хорошо, увидимся!'],'Relax Music':['Отправил трек ♫']};
 final times=['19:32','18:46','17:20','16:50','15:23'];
 void openChat(String n)=>Navigator.push(context,MaterialPageRoute(builder:(_)=>ChatPage(name:n,messages:chats[n]!,onSend:(v)=>setState(()=>chats[n]!.add(v)))));
 @override Widget build(BuildContext c)=>ListView(padding:EdgeInsets.zero,children:[
  Header('Чаты',search:()=>{}),
  Padding(padding:const EdgeInsets.fromLTRB(18,0,18,8),child:Row(children:[_filter('Все',0),_filter('Личные',1),_filter('Группы',2),const Spacer(),const Glyph('compose',color:teal,size:18)])),
  ...chats.keys.toList().asMap().entries.map((e){
   final i=e.key,n=e.value;if(filter==1&&n=='Музыкальный чат')return const SizedBox.shrink();if(filter==2&&n!='Музыкальный чат'&&n!='Relax Music')return const SizedBox.shrink();
   return InkWell(onTap:()=>openChat(n),child:Padding(padding:const EdgeInsets.symmetric(horizontal:17,vertical:8),child:Row(children:[
    CircleAvatar(radius:21,backgroundColor:tile,child:Glyph(n=='Музыкальный чат'?'group':'user',color:teal,size:19)),const SizedBox(width:11),
    Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(n,style:const TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),const SizedBox(height:4),Text(chats[n]!.last,maxLines:1,overflow:TextOverflow.ellipsis,style:const TextStyle(color:muted,fontSize:9))])),
    Column(crossAxisAlignment:CrossAxisAlignment.end,children:[Text(times[i],style:const TextStyle(color:muted,fontSize:8)),if(i<2)Container(margin:const EdgeInsets.only(top:5),width:15,height:15,decoration:const BoxDecoration(color:teal,shape:BoxShape.circle),child:Center(child:Text(i==0?'3':'12',style:const TextStyle(color:Colors.white,fontSize:8))))]),
   ])));
  }),
 ]);
 Widget _filter(String s,int i)=>GestureDetector(onTap:()=>setState(()=>filter=i),child:Container(margin:const EdgeInsets.only(right:7),padding:const EdgeInsets.symmetric(horizontal:13,vertical:6),decoration:BoxDecoration(color:filter==i?const Color(0xFFD0D9DD):tile,borderRadius:BorderRadius.circular(18)),child:Text(s,style:const TextStyle(color:ink,fontSize:9))));
}
class ChatPage extends StatefulWidget {
  final String name;
  final List<String> messages;
  final ValueChanged<String> onSend;
  const ChatPage({super.key, required this.name, required this.messages, required this.onSend});
  @override
  State<ChatPage> createState() => _ChatPageState2();
}

class _ChatPageState2 extends State<ChatPage> {
  final input = TextEditingController();
  @override
  void dispose() {
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: bg,
      appBar: AppBar(
        backgroundColor: bg,
        elevation: 0,
        leading: IconButton(
          onPressed: () => Navigator.pop(context),
          icon: const Glyph('back', size: 18),
        ),
        title: Text(widget.name, style: const TextStyle(color: ink, fontSize: 14, fontWeight: FontWeight.w700)),
      ),
      body: Column(
        children: [
          Expanded(
            child: ListView(
              padding: const EdgeInsets.all(14),
              children: widget.messages.map<Widget>((message) {
                return Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    margin: const EdgeInsets.only(bottom: 7),
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: surface, borderRadius: BorderRadius.circular(11)),
                    child: Text(message, style: const TextStyle(color: ink, fontSize: 11)),
                  ),
                );
              }).toList(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 12, 12),
            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: input,
                    style: const TextStyle(color: ink, fontSize: 11),
                    decoration: InputDecoration(
                      hintText: 'Сообщение...',
                      hintStyle: const TextStyle(fontSize: 10, color: muted),
                      filled: true,
                      fillColor: surface,
                      isDense: true,
                      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(22),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 9),
                GestureDetector(
                  onTap: () {
                    final value = input.text.trim();
                    if (value.isNotEmpty) {
                      widget.onSend(value);
                      input.clear();
                      setState(() {});
                    }
                  },
                  child: const CircleAvatar(
                    radius: 18,
                    backgroundColor: teal,
                    child: Glyph('send', color: Colors.white, size: 15),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class ProfilePage extends StatelessWidget{
 final int trackCount,favoriteCount;final VoidCallback onSettings,onPlaylists;
 const ProfilePage({super.key,required this.trackCount,required this.favoriteCount,required this.onSettings,required this.onPlaylists});
 @override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.fromLTRB(18,8,18,15),children:[
  Align(alignment:Alignment.centerRight,child:GestureDetector(onTap:onSettings,child:const Glyph('settings',color:teal,size:18))),
  const SizedBox(height:4),Center(child:ClipOval(child:Cover('assets/mountain_cover.jpg',size:76,radius:50))),const SizedBox(height:8),
  const Center(child:Text('Eugeni Che',style:TextStyle(color:ink,fontSize:14,fontWeight:FontWeight.w700))),const Center(child:Text('● В сети',style:TextStyle(color:teal,fontSize:9))),
  const SizedBox(height:22),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[_stat('247','Треков'),_stat(favoriteCount==0?'128':favoriteCount.toString(),'Избранное'),_stat('12','Друзей')]),
  const SizedBox(height:18),_menu('list','Мои плейлисты',onPlaylists),_menu('trophy','Достижения',onSettings),_menu('settings','Настройки',onSettings),_menu('bell','Уведомления',onSettings),_menu('info','О приложении',onSettings),
 ]);
 Widget _stat(String n,String t)=>Column(children:[Text(n,style:const TextStyle(color:ink,fontSize:16,fontWeight:FontWeight.w700)),Text(t,style:const TextStyle(color:muted,fontSize:9))]);
 Widget _menu(String i,String t,VoidCallback f)=>InkWell(onTap:f,child:Padding(padding:const EdgeInsets.symmetric(vertical:11,horizontal:3),child:Row(children:[Glyph(i,color:teal,size:16),const SizedBox(width:15),Expanded(child:Text(t,style:const TextStyle(color:ink,fontSize:11))),const Glyph('chevron',color:muted,size:13)])));
}
class SettingsPage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 const SettingsPage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Glyph('back',size:18)),title:const Text('Настройки',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(18,8,18,18),children:[
  CardSurface(child:Row(children:[const CircleAvatar(radius:22,backgroundColor:tile,child:Glyph('user',color:teal,size:19)),const SizedBox(width:10),const Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text('Eugeni Che',style:TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),Text('neon_music@mail.com',style:TextStyle(color:muted,fontSize:9))])),const Glyph('chevron',color:muted,size:14)])),
  const Section('Аккаунт'),_setting('user','Редактировать профиль'),_setting('lock','Конфиденциальность'),_setting('bell','Уведомления'),
  const Section('Приложение'),_setting('settings','Тема оформления','Soft Graphite'),_setting('info','Язык','Русский'),_setting('info','О приложении'),
 ]),bottomNavigationBar:BottomBar(index:4,onChange:onTabChanged));
 Widget _setting(String i,String t,[String? v])=>Padding(padding:const EdgeInsets.symmetric(horizontal:3,vertical:11),child:Row(children:[Glyph(i,color:teal,size:15),const SizedBox(width:13),Expanded(child:Text(t,style:const TextStyle(color:ink,fontSize:10))),if(v!=null)Text(v,style:const TextStyle(color:muted,fontSize:9)),const SizedBox(width:8),const Glyph('chevron',color:muted,size:12)]));
}
class PlaylistsPage extends StatelessWidget{
 final List<Track> tracks;final ValueChanged<int> onPlay;final ValueChanged<int> onTabChanged;const PlaylistsPage({super.key,required this.tracks,required this.onPlay,required this.onTabChanged});
 static const names=['Любимая музыка','Для тренировок','Вечерний плейлист','Дорога','Спокойствие'],counts=['128 треков','64 трека','87 треков','52 трека','41 трек'],images=['assets/chill_morning.jpg','assets/mountain_cover.jpg','assets/deep_vibes.jpg','assets/electronic.jpg','assets/chill_morning.jpg'];
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Glyph('back',size:18)),title:const Text('Мои плейлисты',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700)),actions:const [Padding(padding:EdgeInsets.only(right:17),child:Glyph('plus',color:teal,size:18)),Padding(padding:EdgeInsets.only(right:17),child:Glyph('search',size:17))]),
 body:ListView(children:[...List.generate(5,(i)=>ListTile(contentPadding:const EdgeInsets.symmetric(horizontal:18,vertical:4),leading:Cover(images[i],size:44,radius:8),title:Text(names[i],style:const TextStyle(color:ink,fontSize:11,fontWeight:FontWeight.w700)),subtitle:Text(counts[i],style:const TextStyle(color:muted,fontSize:9)),trailing:const Glyph('chevron',color:muted,size:14))),
 const Section('Музыка с телефона'),if(tracks.isEmpty)const Padding(padding:EdgeInsets.all(18),child:Text('Добавьте аудиофайлы через раздел «Музыка».',style:TextStyle(color:muted,fontSize:10))) else ...tracks.asMap().entries.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:const TextStyle(color:ink,fontSize:10)),trailing:GestureDetector(onTap:()=>onPlay(e.key),child:const Glyph('play',color:teal,size:15)))),
 ]),bottomNavigationBar:BottomBar(index:4,onChange:onTabChanged));
}
class SearchPage extends StatefulWidget{final List<Track> tracks;final ValueChanged<int> onPlay;final ValueChanged<int> onTabChanged;const SearchPage({super.key,required this.tracks,required this.onPlay,required this.onTabChanged});@override State<SearchPage> createState()=>_SearchPageState();}
class _SearchPageState extends State<SearchPage>{
 final input=TextEditingController();static const tags=['Тайны Вселенной','Релакс','Поп-музыка','Подкасты','Хип-хоп','Классика'],recent=['Imagine Dragons','Психология','Для тренировок'];
 @override void dispose(){input.dispose();super.dispose();}
 @override Widget build(BuildContext c){final q=input.text.toLowerCase();final found=widget.tracks.asMap().entries.where((e)=>e.value.title.toLowerCase().contains(q)).toList();
 return Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Glyph('back',size:18)),title:const Text('Поиск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.all(18),children:[
  TextField(controller:input,onChanged:(_)=>setState((){}),style:const TextStyle(color:ink,fontSize:11),decoration:InputDecoration(prefixIcon:const Padding(padding:EdgeInsets.all(12),child:Glyph('search',color:muted,size:15)),hintText:'Исполнитель, трек, подкаст...',hintStyle:const TextStyle(color:muted,fontSize:10),filled:true,fillColor:tile,contentPadding:EdgeInsets.zero,border:OutlineInputBorder(borderRadius:BorderRadius.circular(22),borderSide:BorderSide.none))),
  if(q.isEmpty)...[const Section('Популярные запросы'),Wrap(spacing:6,runSpacing:6,children:tags.map((s)=>Container(padding:const EdgeInsets.symmetric(horizontal:11,vertical:7),decoration:BoxDecoration(color:tile,borderRadius:BorderRadius.circular(18)),child:Text(s,style:const TextStyle(color:ink,fontSize:9)))).toList()),const Section('Недавние'),...recent.map((s)=>ListTile(dense:true,contentPadding:EdgeInsets.zero,leading:const Glyph('clock',color:muted,size:15),title:Text(s,style:const TextStyle(color:ink,fontSize:10)),trailing:const Glyph('chevron',color:muted,size:12)))]
  else ...found.map((e)=>ListTile(dense:true,title:Text(e.value.title,style:const TextStyle(color:ink,fontSize:11)),trailing:GestureDetector(onTap:()=>widget.onPlay(e.key),child:const Glyph('play',color:teal,size:15)))),
 ]),bottomNavigationBar:BottomBar(index:0,onChange:widget.onTabChanged));}
}
class EpisodePage extends StatelessWidget{
 final ValueChanged<int> onTabChanged;
 const EpisodePage({super.key,required this.onTabChanged});
 @override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,elevation:0,leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Glyph('back',size:18)),title:const Text('Выпуск',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),
 body:ListView(padding:const EdgeInsets.fromLTRB(20,6,20,20),children:[
  Center(child:Cover('assets/electronic.jpg',size:205,radius:12)),const SizedBox(height:13),
  const Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontSize:15,fontWeight:FontWeight.w700))),const Center(child:Text('Выпуск 15',style:TextStyle(color:muted,fontSize:10))),const SizedBox(height:15),
  const Row(children:[Text('12:34',style:TextStyle(color:ink,fontSize:9)),Expanded(child:Padding(padding:EdgeInsets.symmetric(horizontal:9),child:LinearProgressIndicator(value:.36,minHeight:2,backgroundColor:line,color:teal))),Text('34:21',style:TextStyle(color:ink,fontSize:9))]),
  const SizedBox(height:15),const Center(child:Glyph('pause',color:teal,size:34)),const SizedBox(height:16),
  const Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[Glyph('heart',color:muted,size:17),Glyph('download',color:muted,size:17),Glyph('settings',color:muted,size:17),Glyph('share',color:muted,size:17),Glyph('list',color:muted,size:17)]),
  const Section('Описание'),const Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:10,height:1.55)),
 ]),bottomNavigationBar:BottomBar(index:1,onChange:onTabChanged));
}
