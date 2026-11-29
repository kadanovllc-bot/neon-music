import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:just_audio_background/just_audio_background.dart';

Future<void> main() async {
 WidgetsFlutterBinding.ensureInitialized();
 try { await JustAudioBackground.init(androidNotificationChannelId:'ru.efir.music.playback',androidNotificationChannelName:'Эфир',androidNotificationChannelDescription:'Музыка и подкасты',androidNotificationOngoing:true,androidStopForegroundOnPause:true).timeout(const Duration(seconds:12)); } catch(e){debugPrint('Audio init: $e');}
 runApp(const EfirApp());
}
const bg=Color(0xFFE4E6E7), panel=Color(0xFFF2F3F4), ink=Color(0xFF20313A), muted=Color(0xFF75858B), teal=Color(0xFF64858A), edge=Color(0xFFD4D9DB);
class Song { final String title,path; const Song(this.title,this.path); }
class EfirApp extends StatelessWidget { const EfirApp({super.key}); @override Widget build(BuildContext c)=>MaterialApp(title:'Эфир',debugShowCheckedModeBanner:false,theme:ThemeData(useMaterial3:true,scaffoldBackgroundColor:bg,colorScheme:ColorScheme.fromSeed(seedColor:teal)),home:const Home()); }
class Home extends StatefulWidget { const Home({super.key}); @override State<Home> createState()=>_HomeState(); }
class _HomeState extends State<Home>{
 final audio=AudioPlayer(handleInterruptions:true); final songs=<Song>[]; int tab=0,now=0;
 Song? get active=>songs.isEmpty?null:songs[now.clamp(0,songs.length-1)];
 @override void dispose(){audio.dispose();super.dispose();}
 Future<void> add() async {final r=await FilePicker.platform.pickFiles(type:FileType.audio,allowMultiple:true);if(r==null)return;final known=songs.map((e)=>e.path).toSet();final a=r.files.where((f)=>f.path!=null&&!known.contains(f.path)).toList();setState(()=>songs.addAll(a.map((f)=>Song(f.name,f.path!))));if(songs.isNotEmpty&&audio.sequence==null)await play(0);}
 Future<void> play(int i) async {if(songs.isEmpty)return;now=i%songs.length;setState((){});try{await audio.setAudioSource(ConcatenatingAudioSource(children:songs.map((s)=>AudioSource.uri(Uri.file(s.path),tag:MediaItem(id:s.path,title:s.title,artist:'Локальный файл'))).toList()),initialIndex:now);await audio.play();}catch(e){debugPrint('play: $e');}}
 Future<void> toggle() async {if(active==null){await add();return;}if(audio.playing){await audio.pause();}else{await audio.play();}setState((){});}
 Future<void> skip(int d)=>songs.isEmpty?Future.value():play((now+d+songs.length)%songs.length);
 void push(Widget w)=>Navigator.push(context,MaterialPageRoute(builder:(_)=>w));
 void player()=>push(Player(song:active,audio:audio,toggle:toggle,skip:skip,onAdd:add));
 @override Widget build(BuildContext c){
 final pages=<Widget>[
 Catalog(songs:songs,onAdd:add,onPlay:play,onPlayer:player,onSearch:()=>push(const Search())),
 Podcast(onEpisode:()=>push(const Episode())),
 Shorts(onTap:()=>push(const Episode())),
 Chats(onChat:(s)=>push(Chat(title:s))),
 Profile(onSettings:()=>push(const Settings()),onLists:()=>push(Playlists(songs:songs,onPlay:play))),
 ];
 return Scaffold(body:SafeArea(child:Column(children:[Expanded(child:IndexedStack(index:tab,children:pages)),if(active!=null)Mini(song:active!,playing:audio.playing,onTap:player,onToggle:toggle,onNext:()=>skip(1)),Nav(index:tab,onChange:(v)=>setState(()=>tab=v))])));
 }
}
class Nav extends StatelessWidget{final int index;final ValueChanged<int> onChange;const Nav({super.key,required this.index,required this.onChange});@override Widget build(BuildContext c){const names=['Музыка','Подкаст','Shorts','Чаты','Профиль'];const icons=[Icons.music_note,Icons.mic_none,Icons.smart_display_outlined,Icons.chat_bubble_outline,Icons.person_outline];return Container(height:58,decoration:const BoxDecoration(color:panel,border:Border(top:BorderSide(color:edge))),child:Row(children:List.generate(5,(i)=>Expanded(child:InkWell(onTap:()=>onChange(i),child:Column(mainAxisAlignment:MainAxisAlignment.center,children:[Icon(icons[i],size:17,color:index==i?teal:muted),Text(names[i],style:TextStyle(fontSize:9,color:index==i?teal:muted))]))))));}}
class Head extends StatelessWidget{final String title;final VoidCallback? search;const Head(this.title,{super.key,this.search});@override Widget build(BuildContext c)=>Padding(padding:const EdgeInsets.fromLTRB(20,15,16,12),child:Row(children:[Expanded(child:Text(title,style:const TextStyle(fontSize:21,fontWeight:FontWeight.w700,color:ink))),if(search!=null)IconButton(onPressed:search,icon:const Icon(Icons.search,color:ink,size:21))]));}
class Art extends StatelessWidget{final String file;final double size;const Art(this.file,{super.key,this.size=52});@override Widget build(BuildContext c)=>ClipRRect(borderRadius:BorderRadius.circular(10),child:Image.asset(file,width:size,height:size,fit:BoxFit.cover,errorBuilder:(_,__,___)=>Container(width:size,height:size,color:edge,child:const Icon(Icons.music_note,color:teal))));}
class CardBox extends StatelessWidget{final Widget child;const CardBox({super.key,required this.child});@override Widget build(BuildContext c)=>Container(padding:const EdgeInsets.all(11),decoration:BoxDecoration(color:panel,borderRadius:BorderRadius.circular(13),boxShadow:[BoxShadow(color:ink.withOpacity(.05),blurRadius:10,offset:const Offset(0,3))]),child:child);}
class Catalog extends StatelessWidget {
  final List<Song> songs;
  final VoidCallback onAdd, onPlayer, onSearch;
  final ValueChanged<int> onPlay;
  const Catalog({super.key, required this.songs, required this.onAdd, required this.onPlayer, required this.onPlay, required this.onSearch});

  @override
  Widget build(BuildContext c) => ListView(
    padding: EdgeInsets.zero,
    children: [
      Head('Эфир', search: onSearch),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: GestureDetector(
          onTap: onPlayer,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Stack(
              alignment: Alignment.bottomLeft,
              children: [
                Image.asset('assets/deep_vibes.jpg', height: 150, width: double.infinity, fit: BoxFit.cover),
                Container(height: 150, decoration: BoxDecoration(gradient: LinearGradient(begin: Alignment.topCenter, end: Alignment.bottomCenter, colors: [Colors.transparent, Colors.black.withOpacity(.55)]))),
                const Padding(padding: EdgeInsets.all(14), child: Text('Лучшая музыка\\nдля тебя', style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.w700))),
                const Positioned(right: 12, bottom: 12, child: CircleAvatar(radius: 15, backgroundColor: panel, child: Icon(Icons.play_arrow, color: teal, size: 20))),
              ],
            ),
          ),
        ),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(20, 15, 20, 8), child: Text('Жанры                         Все ›', style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14))),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: ['Поп', 'Рок', 'Электроника', 'Хип-хоп', 'Джаз', 'Relax'].map((genre) => Container(
            width: (MediaQuery.of(c).size.width - 60) / 3,
            padding: const EdgeInsets.symmetric(vertical: 13),
            decoration: BoxDecoration(color: const Color(0xFFE9EBED), borderRadius: BorderRadius.circular(12)),
            child: Column(children: [const Icon(Icons.graphic_eq, color: teal, size: 17), const SizedBox(height: 4), Text(genre, style: const TextStyle(fontSize: 10, color: ink))]),
          )).toList(),
        ),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(20, 16, 20, 8), child: Text('Плейлисты                         Все ›', style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14))),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 18),
        child: Row(children: [
          Expanded(child: _playlist('Top-100', 'Эфир', 'assets/mountain_cover.jpg', onPlayer)),
          const SizedBox(width: 8),
          Expanded(child: _playlist('Dreamer', 'NEON MUSIC', 'assets/chill_morning.jpg', onPlayer)),
        ]),
      ),
      const Padding(padding: EdgeInsets.fromLTRB(20, 18, 20, 4), child: Text('Моя музыка', style: TextStyle(color: ink, fontWeight: FontWeight.w700, fontSize: 14))),
      if (songs.isEmpty)
        ListTile(leading: const Icon(Icons.library_music, color: teal), title: const Text('Добавить музыку с телефона', style: TextStyle(fontSize: 12, color: ink)), trailing: TextButton(onPressed: onAdd, child: const Text('Выбрать')))
      else
        ...songs.asMap().entries.map((e) => ListTile(dense: true, leading: const Art('assets/electronic.jpg', size: 42), title: Text(e.value.title, style: const TextStyle(fontSize: 12, color: ink)), trailing: IconButton(onPressed: () => onPlay(e.key), icon: const Icon(Icons.play_circle_outline, color: teal)))),
      const SizedBox(height: 18),
    ],
  );
}
Widget _playlist(String a,String b,String f,VoidCallback tap)=>GestureDetector(onTap:tap,child:CardBox(child:Row(children:[Art(f,size:40),const SizedBox(width:7),Expanded(child:Column(crossAxisAlignment:CrossAxisAlignment.start,children:[Text(a,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700,color:ink)),Text(b,style:const TextStyle(fontSize:9,color:muted))])),const Icon(Icons.play_circle_fill,size:17,color:teal)])));
class Mini extends StatelessWidget{final Song song;final bool playing;final VoidCallback onTap,onToggle,onNext;const Mini({super.key,required this.song,required this.playing,required this.onTap,required this.onToggle,required this.onNext});@override Widget build(BuildContext c)=>InkWell(onTap:onTap,child:Container(height:52,color:panel,padding:const EdgeInsets.symmetric(horizontal:13),child:Row(children:[const Art('assets/deep_vibes.jpg',size:36),const SizedBox(width:9),Expanded(child:Text(song.title,style:const TextStyle(fontSize:11,fontWeight:FontWeight.w700,color:ink),maxLines:1)),IconButton(onPressed:onToggle,icon:Icon(playing?Icons.pause:Icons.play_arrow,color:teal)),IconButton(onPressed:onNext,icon:const Icon(Icons.skip_next,color:teal))])));}
class Player extends StatelessWidget{final Song? song;final AudioPlayer audio;final VoidCallback toggle,onAdd;final ValueChanged<int> skip;const Player({super.key,required this.song,required this.audio,required this.toggle,required this.skip,required this.onAdd});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,body:SafeArea(child:Column(children:[Row(children:[IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink)),const Spacer(),const Text('Э Ф И Р',style:TextStyle(color:ink,letterSpacing:2)),const Spacer(),const Icon(Icons.more_vert,color:ink),const SizedBox(width:12)]),Expanded(child:LayoutBuilder(builder:(c,b)=>ListView(padding:const EdgeInsets.symmetric(horizontal:25),children:[const SizedBox(height:10),Art('assets/mountain_cover.jpg',size:b.maxWidth),const SizedBox(height:16),Center(child:Text(song?.title??'Bequem_-_Sit_Back...',style:const TextStyle(fontSize:18,fontWeight:FontWeight.w700,color:ink))),const Center(child:Text('Локальный файл',style:TextStyle(fontSize:11,color:muted))),const SizedBox(height:20),StreamBuilder<Duration>(stream:audio.positionStream,builder:(c,s){final p=s.data??Duration.zero;final d=audio.duration??Duration.zero;return Column(children:[Slider(value:d.inMilliseconds==0?0:p.inMilliseconds.clamp(0,d.inMilliseconds).toDouble(),max:d.inMilliseconds==0?1:d.inMilliseconds.toDouble(),onChanged:(v)=>audio.seek(Duration(milliseconds:v.round())),activeColor:teal,inactiveColor:edge),const Row(mainAxisAlignment:MainAxisAlignment.spaceBetween,children:[Text('0:00',style:TextStyle(fontSize:9,color:muted)),Text('0:00',style:TextStyle(fontSize:9,color:muted))])]);}),const SizedBox(height:8),Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[IconButton(onPressed:()=>audio.setShuffleModeEnabled(!audio.shuffleModeEnabled),icon:const Icon(Icons.shuffle,color:teal)),IconButton(onPressed:()=>skip(-1),icon:const Icon(Icons.skip_previous,color:ink,size:27)),CircleAvatar(radius:23,backgroundColor:teal,child:IconButton(onPressed:toggle,icon:Icon(audio.playing?Icons.pause:Icons.play_arrow,color:Colors.white))),IconButton(onPressed:()=>skip(1),icon:const Icon(Icons.skip_next,color:ink,size:27)),IconButton(onPressed:()=>audio.setLoopMode(LoopMode.one),icon:const Icon(Icons.repeat,color:teal))]),Row(mainAxisAlignment:MainAxisAlignment.spaceAround,children:[const Icon(Icons.favorite_border,color:teal,size:18),const Icon(Icons.equalizer,color:teal,size:18),IconButton(onPressed:onAdd,icon:const Icon(Icons.download_outlined,color:teal,size:18)),const Icon(Icons.share_outlined,color:teal,size:18),const Icon(Icons.queue_music,color:teal,size:18)]),const Row(children:[Icon(Icons.volume_down,color:teal,size:16),Expanded(child:Slider(value:.6,onChanged:null,activeColor:teal)),Icon(Icons.volume_up,color:teal,size:16)])])))])));}
class Podcast extends StatelessWidget{final VoidCallback onEpisode;const Podcast({super.key,required this.onEpisode});@override Widget build(BuildContext c)=>ListView(children:[const Head('Подкаст',search:null),const Padding(padding:EdgeInsets.symmetric(horizontal:20),child:Text('Популярные      Новинки      Категории',style:TextStyle(fontSize:11,color:ink))),...['Здоровье и баланс','Технологии будущего','Психология сегодня','Путешествия и мир','Бизнес идеи'].asMap().entries.map((e)=>ListTile(onTap:onEpisode,leading:Art(['assets/chill_morning.jpg','assets/electronic.jpg','assets/deep_vibes.jpg','assets/mountain_cover.jpg','assets/chill_morning.jpg'][e.key],size:48),title:Text(e.value,style:const TextStyle(fontSize:12,fontWeight:FontWeight.w700,color:ink)),subtitle:Text((12+e.key*2).toString()+' выпусков',style:const TextStyle(fontSize:10,color:muted)),trailing:const Icon(Icons.play_circle,color:teal))),Padding(padding:const EdgeInsets.all(15),child:CardBox(child:ListTile(onTap:onEpisode,leading:const Art('assets/chill_morning.jpg',size:38),title:const Text('Здоровье и баланс',style:TextStyle(fontSize:11,color:ink)),subtitle:const Text('Выпуск 12',style:TextStyle(fontSize:9,color:muted)),trailing:const Icon(Icons.pause,color:teal))))]);}
class Shorts extends StatelessWidget{final VoidCallback onTap;const Shorts({super.key,required this.onTap});@override Widget build(BuildContext c)=>Stack(children:[Positioned.fill(child:Image.asset('assets/mountain_cover.jpg',fit:BoxFit.cover)),const Positioned(top:18,left:20,child:Text('Shorts',style:TextStyle(color:Colors.white,fontSize:20,fontWeight:FontWeight.w700))),Positioned(right:12,bottom:100,child:Column(children:[_action(Icons.favorite,'125K'),_action(Icons.mode_comment_outlined,'342'),_action(Icons.share,'12K'),_action(Icons.download,'12K')])),const Positioned(left:18,bottom:28,child:Text('@neon_music ✓\nВ каждом мгновении своя музыка ♫\n♫ Imagine Dragons – Believer',style:TextStyle(color:Colors.white,fontSize:11,height:1.6))),Positioned.fill(child:GestureDetector(onDoubleTap:onTap,onLongPress:onTap,child:const SizedBox()))]);}
Widget _action(IconData i,String s)=>Padding(padding:const EdgeInsets.only(bottom:13),child:Column(children:[Icon(i,color:Colors.white,size:21),Text(s,style:const TextStyle(color:Colors.white,fontSize:9))]));
class Chats extends StatelessWidget{final ValueChanged<String> onChat;const Chats({super.key,required this.onChat});@override Widget build(BuildContext c)=>ListView(children:[const Head('Чаты'),const Padding(padding:EdgeInsets.symmetric(horizontal:18),child:Text('Все       Личные       Группы',style:TextStyle(fontSize:11,color:muted))),...['Анна Смирнова','Музыкальный чат','Друзья','Иван Петров','Relax Music'].map((s)=>ListTile(onTap:()=>onChat(s),leading:const CircleAvatar(backgroundColor:edge,child:Icon(Icons.person,color:teal)),title:Text(s,style:const TextStyle(fontSize:12,color:ink,fontWeight:FontWeight.w700)),subtitle:const Text('Отличная песня! ♫',style:TextStyle(fontSize:10,color:muted)),trailing:const Text('19:32',style:TextStyle(fontSize:9,color:muted))))]);}
class Profile extends StatelessWidget{final VoidCallback onSettings,onLists;const Profile({super.key,required this.onSettings,required this.onLists});@override Widget build(BuildContext c)=>ListView(padding:const EdgeInsets.all(18),children:[Align(alignment:Alignment.centerRight,child:IconButton(onPressed:onSettings,icon:const Icon(Icons.settings_outlined,color:teal))),const CircleAvatar(radius:38,backgroundColor:edge,child:Icon(Icons.person,color:teal,size:35)),const SizedBox(height:9),const Center(child:Text('Eugeni Che',style:TextStyle(fontWeight:FontWeight.w700,color:ink,fontSize:16))),const Center(child:Text('● В сети',style:TextStyle(color:teal,fontSize:10))),const SizedBox(height:22),Row(mainAxisAlignment:MainAxisAlignment.spaceEvenly,children:[_stat('247','Треков'),_stat('128','Избранное'),_stat('12','Друзей')]),const SizedBox(height:18),_row(Icons.queue_music,'Мои плейлисты',onLists),_row(Icons.emoji_events_outlined,'Достижения',onSettings),_row(Icons.settings_outlined,'Настройки',onSettings),_row(Icons.notifications_none,'Уведомления',onSettings),_row(Icons.info_outline,'О приложении',onSettings)]);}
Widget _stat(String n,String t)=>Column(children:[Text(n,style:const TextStyle(color:ink,fontSize:17,fontWeight:FontWeight.w700)),Text(t,style:const TextStyle(color:muted,fontSize:10))]);
Widget _row(IconData i,String s,VoidCallback f)=>ListTile(dense:true,onTap:f,leading:Icon(i,color:teal,size:18),title:Text(s,style:const TextStyle(color:ink,fontSize:12)),trailing:const Icon(Icons.chevron_right,size:17,color:muted));
class Settings extends StatelessWidget{const Settings({super.key});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,title:const Text('Настройки',style:TextStyle(color:ink)),leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink))),body:ListView(padding:const EdgeInsets.all(18),children:[const Text('Аккаунт',style:TextStyle(color:ink,fontWeight:FontWeight.w700)),_row(Icons.person_outline,'Редактировать профиль',()=>{}),_row(Icons.lock_outline,'Конфиденциальность',()=>{}),_row(Icons.notifications_none,'Уведомления',()=>{}),const SizedBox(height:18),const Text('Приложение',style:TextStyle(color:ink,fontWeight:FontWeight.w700)),_row(Icons.palette_outlined,'Тема оформления   Soft Graphite',()=>{}),_row(Icons.language,'Язык   Русский',()=>{}),_row(Icons.info_outline,'О приложении',()=>{})]));}
class Playlists extends StatelessWidget{final List<Song> songs;final ValueChanged<int> onPlay;const Playlists({super.key,required this.songs,required this.onPlay});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,title:const Text('Мои плейлисты',style:TextStyle(color:ink)),leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink))),body:ListView(children:['Любимая музыка','Для тренировок','Вечерний плейлист','Дорога','Спокойствие'].asMap().entries.map((e)=>ListTile(leading:Art(['assets/deep_vibes.jpg','assets/mountain_cover.jpg','assets/chill_morning.jpg','assets/electronic.jpg','assets/deep_vibes.jpg'][e.key],size:48),title:Text(e.value,style:const TextStyle(color:ink,fontSize:12)),subtitle:Text((128-e.key*11).toString()+' треков',style:const TextStyle(color:muted,fontSize:10)),trailing:const Icon(Icons.chevron_right,color:muted))).toList()));}
class Search extends StatelessWidget{const Search({super.key});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,title:const Text('Поиск',style:TextStyle(color:ink)),leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink))),body:ListView(padding:const EdgeInsets.all(18),children:[const TextField(decoration:InputDecoration(hintText:'Исполнитель, трек, подкаст...',filled:true,fillColor:panel,prefixIcon:Icon(Icons.search),border:OutlineInputBorder(borderSide:BorderSide.none,borderRadius:BorderRadius.all(Radius.circular(20))))),const SizedBox(height:20),const Text('Популярные запросы',style:TextStyle(color:ink,fontWeight:FontWeight.w700)),Wrap(spacing:7,children:['Тайны Вселенной','Релакс','Поп-музыка','Подкасты','Хип-хоп','Классика'].map((s)=>Chip(label:Text(s,style:const TextStyle(fontSize:10)),backgroundColor:panel,side:BorderSide.none)).toList()),const SizedBox(height:18),const Text('Недавние',style:TextStyle(color:ink,fontWeight:FontWeight.w700)),...['Imagine Dragons','Психология','Для тренировок'].map((s)=>ListTile(title:Text(s,style:const TextStyle(color:ink,fontSize:12)),leading:const Icon(Icons.history,color:muted,size:17)))]));}
class Episode extends StatelessWidget{const Episode({super.key});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,title:const Text('Подкаст',style:TextStyle(color:ink)),leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink))),body:ListView(padding:const EdgeInsets.all(22),children:[const Center(child:Art('assets/electronic.jpg',size:220)),const SizedBox(height:14),const Center(child:Text('Технологии будущего',style:TextStyle(color:ink,fontWeight:FontWeight.w700,fontSize:18))),const Center(child:Text('Эфир • Выпуск 15',style:TextStyle(color:muted,fontSize:11)),),const SizedBox(height:18),const Center(child:Icon(Icons.play_circle_fill,color:teal,size:52)),const SizedBox(height:20),const Text('Описание',style:TextStyle(color:ink,fontWeight:FontWeight.w700)),const Text('Как технологии меняют нашу жизнь? Разбираемся в главных трендах будущего вместе с экспертами.',style:TextStyle(color:muted,fontSize:12,height:1.6))]));}
class Chat extends StatelessWidget{final String title;const Chat({super.key,required this.title});@override Widget build(BuildContext c)=>Scaffold(backgroundColor:bg,appBar:AppBar(backgroundColor:bg,title:Text(title,style:const TextStyle(color:ink)),leading:IconButton(onPressed:()=>Navigator.pop(c),icon:const Icon(Icons.arrow_back,color:ink))),body:Column(children:[const Expanded(child:Center(child:Text('Начните общение',style:TextStyle(color:muted)))),Padding(padding:const EdgeInsets.all(12),child:TextField(decoration:InputDecoration(hintText:'Сообщение...',filled:true,fillColor:panel,suffixIcon:const Icon(Icons.send,color:teal),border:OutlineInputBorder(borderRadius:BorderRadius.circular(20),borderSide:BorderSide.none))))]));}
