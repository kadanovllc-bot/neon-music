import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Reads embedded ID3 genre tags without loading the complete audio file.
Future<String?> readAudioGenreMetadata(String path) async {
  final file = File(path);
  if (!await file.exists()) return null;
  final handle = await file.open();
  try {
    final length = await handle.length();
    final headLength = length < 1024 * 1024 ? length : 1024 * 1024;
    final head = await handle.read(headLength);
    final id3 = _readId3Genre(head);
    if (id3 != null) return id3;
    final flac = _readFlacGenre(head);
    if (flac != null) return flac;
    final mp4 = _readMp4Genre(head);
    if (mp4 != null) return mp4;
    final vorbis = _readVorbisGenre(head);
    if (vorbis != null) return vorbis;
    if(length>headLength){
      await handle.setPosition(length-headLength);
      final tail=await handle.read(headLength);
      final tailMp4=_readMp4Genre(tail);if(tailMp4!=null)return tailMp4;
      final tailVorbis=_readVorbisGenre(tail);if(tailVorbis!=null)return tailVorbis;
    }
    if (length >= 128) {
      await handle.setPosition(length - 128);
      final tail = await handle.read(128);
      if (tail.length == 128 &&
          tail[0] == 0x54 && tail[1] == 0x41 && tail[2] == 0x47) {
        final index = tail[127];
        if (index < _id3v1Genres.length && _id3v1Genres[index].isNotEmpty) {
          return _id3v1Genres[index];
        }
      }
    }
    return null;
  } finally {
    await handle.close();
  }
}




Uint8List? _readId3Artwork(Uint8List bytes){
  if(bytes.length<10||ascii.decode(bytes.sublist(0,3),allowInvalid:true)!='ID3')return null;
  final version=bytes[3];if(version<3||version>4)return null;
  final end=(10+_synchsafe(bytes,6)).clamp(10,bytes.length);var p=10;
  while(p+10<=end){
    final id=ascii.decode(bytes.sublist(p,p+4),allowInvalid:true);
    if(id.trim().isEmpty)break;
    final size=version==4?_synchsafe(bytes,p+4):(bytes[p+4]<<24)|(bytes[p+5]<<16)|(bytes[p+6]<<8)|bytes[p+7];
    final start=p+10;if(size<=0||start+size>end)break;
    if(id=='APIC'&&size>16){
      final frame=bytes.sublist(start,start+size);var q=1;
      while(q<frame.length&&frame[q]!=0)q++;q++;
      if(q>=frame.length) return null;
      q++; // picture type
      final encoding=frame[0];var descEnd=q;
      if(encoding==1||encoding==2){while(descEnd+1<frame.length&&(frame[descEnd]!=0||frame[descEnd+1]!=0))descEnd+=2;descEnd+=2;}
      else{while(descEnd<frame.length&&frame[descEnd]!=0)descEnd++;}
      final imageStart=descEnd.clamp(0,frame.length);
      if(imageStart<frame.length){
        final image=Uint8List.fromList(frame.sublist(imageStart));
        if(image.length>=8&&image.length<=8*1024*1024)return image;
      }
    }
    p=start+size;
  }
  return null;
}
Uint8List? _readMp4Artwork(Uint8List bytes){
  final marker=ascii.encode('covr');
  for(var i=4;i+12<=bytes.length;i++){
    if(bytes[i]!=marker[0]||bytes[i+1]!=marker[1]||bytes[i+2]!=marker[2]||bytes[i+3]!=marker[3])continue;
    final start=i-4,size=_uint32be(bytes,start);if(size<16||start+size>bytes.length)continue;
    var p=i+4;final end=start+size;
    while(p+8<=end){
      final childSize=_uint32be(bytes,p);if(childSize<8||p+childSize>end)break;
      if(ascii.decode(bytes.sublist(p+4,p+8),allowInvalid:true)=='data'&&childSize>16){
        final image=Uint8List.fromList(bytes.sublist(p+16,p+childSize));
        if(image.length<=8*1024*1024)return image;
      }
      p+=childSize;
    }
  }
  return null;
}

/// Embedded descriptive tags used to enrich the local music library.
class AudioFileMetadata {
  final String? title;
  final String? artist;
  final String? album;
  final String? year;
  final String? genre;
  final Uint8List? artwork;
  const AudioFileMetadata({this.title,this.artist,this.album,this.year,this.genre,this.artwork});
  bool get hasDisplayMetadata => title!=null||artist!=null||album!=null||year!=null||genre!=null;
}

/// Reads common tags from a bounded sample at the beginning and end of a file.
/// Large audio payloads are never loaded into memory.
Future<AudioFileMetadata> readAudioFileMetadata(String path) async {
  final file=File(path);
  if(!await file.exists())return const AudioFileMetadata();
  final handle=await file.open();
  try{
    final length=await handle.length();
    final sampleLength=length<1024*1024?length:1024*1024;
    final head=await handle.read(sampleLength);
    final values=<String,String>{};
    Uint8List? artwork=_readId3Artwork(head)??_readMp4Artwork(head);
    _readId3Fields(head,values);
    _readVorbisFields(head,values);
    _readMp4Fields(head,values);
    if(length>sampleLength){
      await handle.setPosition(length-sampleLength);
      final tail=await handle.read(sampleLength);
      _readMp4Fields(tail,values);
      _readVorbisFields(tail,values);
      artwork??=_readMp4Artwork(tail);
    }
    String? value(String key)=>values[key]?.trim().isNotEmpty==true?values[key]!.trim():null;
    return AudioFileMetadata(title:value('TITLE'),artist:value('ARTIST'),album:value('ALBUM'),year:value('DATE')??value('YEAR'),genre:value('GENRE')==null?null:_normaliseGenre(value('GENRE')!),artwork:artwork);
  }finally{await handle.close();}
}

void _readId3Fields(Uint8List bytes,Map<String,String> values){
  if(bytes.length<10||ascii.decode(bytes.sublist(0,3),allowInvalid:true)!='ID3')return;
  final version=bytes[3];if(version<2||version>4)return;
  final end=(10+_synchsafe(bytes,6)).clamp(10,bytes.length);var p=10;
  while(p+(version==2?6:10)<=end){
    final idLength=version==2?3:4;
    final id=ascii.decode(bytes.sublist(p,p+idLength),allowInvalid:true);
    if(id.trim().isEmpty)break;
    final size=version==2?(bytes[p+3]<<16)|(bytes[p+4]<<8)|bytes[p+5]:version==4?_synchsafe(bytes,p+4):(bytes[p+4]<<24)|(bytes[p+5]<<16)|(bytes[p+6]<<8)|bytes[p+7];
    final start=p+(version==2?6:10);if(size<=0||start+size>end)break;
    final key=const {'TIT2':'TITLE','TT2':'TITLE','TPE1':'ARTIST','TP1':'ARTIST','TALB':'ALBUM','TAL':'ALBUM','TDRC':'DATE','TYER':'YEAR','TYE':'YEAR','TCON':'GENRE','TCO':'GENRE'}[id];
    if(key!=null){final text=_decodeId3Text(bytes.sublist(start,start+size)).replaceAll('\u0000','').trim();if(text.isNotEmpty)values.putIfAbsent(key,()=>text);}
    p=start+size;
  }
}

void _readVorbisFields(Uint8List bytes,Map<String,String> values){
  final markers=[ascii.encode('OpusTags'),ascii.encode('\x03vorbis')];
  for(final marker in markers){
    for(var i=0;i+marker.length+8<=bytes.length;i++){
      var ok=true;for(var j=0;j<marker.length;j++){if(bytes[i+j]!=marker[j]){ok=false;break;}}
      if(!ok)continue;
      var p=i+marker.length;final vendor=_uint32le(bytes,p);p+=4;
      if(vendor<0||p+vendor+4>bytes.length)continue;p+=vendor;
      final count=_uint32le(bytes,p);p+=4;if(count>10000)continue;
      for(var n=0;n<count&&p+4<=bytes.length;n++){
        final size=_uint32le(bytes,p);p+=4;if(size<0||p+size>bytes.length)break;
        final item=utf8.decode(bytes.sublist(p,p+size),allowMalformed:true);p+=size;
        final split=item.indexOf('=');if(split<=0)continue;
        final key=item.substring(0,split).toUpperCase();
        if(const ['TITLE','ARTIST','ALBUM','DATE','YEAR','GENRE'].contains(key)){
          final value=item.substring(split+1).trim();if(value.isNotEmpty)values.putIfAbsent(key,()=>value);
        }
      }
    }
  }
}

void _readMp4Fields(Uint8List bytes,Map<String,String> values){
  const atoms=<String,String>{'©nam':'TITLE','©ART':'ARTIST','©alb':'ALBUM','©day':'DATE','©gen':'GENRE'};
  for(final entry in atoms.entries){
    final marker=latin1.encode(entry.key);
    for(var i=4;i+12<=bytes.length;i++){
      var match=true;for(var j=0;j<4;j++){if(bytes[i+j]!=marker[j]){match=false;break;}}
      if(!match)continue;
      final start=i-4,size=_uint32be(bytes,start);if(size<16||start+size>bytes.length)continue;
      var p=i+4;final end=start+size;
      while(p+8<=end){
        final childSize=_uint32be(bytes,p);if(childSize<8||p+childSize>end)break;
        if(ascii.decode(bytes.sublist(p+4,p+8),allowInvalid:true)=='data'&&childSize>=16){
          final text=utf8.decode(bytes.sublist(p+16,p+childSize),allowMalformed:true).replaceAll('\u0000','').trim();
          if(text.isNotEmpty)values.putIfAbsent(entry.value,()=>text);
        }
        p+=childSize;
      }
    }
  }
}

int _uint32be(List<int> b,int i)=>(b[i]<<24)|(b[i+1]<<16)|(b[i+2]<<8)|b[i+3];
int _uint32le(List<int> b,int i)=>b[i]|(b[i+1]<<8)|(b[i+2]<<16)|(b[i+3]<<24);
String? _readFlacGenre(Uint8List b) {
  if(b.length<8||ascii.decode(b.sublist(0,4),allowInvalid:true)!='fLaC')return null;
  var p=4;
  while(p+4<=b.length){
    final type=b[p]&0x7f, size=(b[p+1]<<16)|(b[p+2]<<8)|b[p+3];p+=4;
    if(size<0||p+size>b.length)break;
    if(type==4&&size>=8){
      var q=p;final vendor=_uint32le(b,q);q+=4;
      if(vendor<0||q+vendor+4>p+size){p+=size;continue;}q+=vendor;
      final count=_uint32le(b,q);q+=4;
      for(var i=0;i<count&&q+4<=p+size;i++){
        final n=_uint32le(b,q);q+=4;if(n<0||q+n>p+size)break;
        final item=utf8.decode(b.sublist(q,q+n),allowMalformed:true);q+=n;
        final split=item.indexOf('=');
        if(split>0&&item.substring(0,split).toUpperCase()=='GENRE'){
          final value=_normaliseGenre(item.substring(split+1));if(value!=null)return value;
        }
      }
    }
    p+=size;if((b[p-size-4]&0x80)!=0)break;
  }
  return null;
}
String? _readVorbisGenre(Uint8List b) {
  for(final marker in [ascii.encode('\x03vorbis'),ascii.encode('OpusTags')]){
    for(var i=0;i+marker.length+8<=b.length;i++){
      var match=true;for(var j=0;j<marker.length;j++){if(b[i+j]!=marker[j]){match=false;break;}}
      if(!match)continue;
      var p=i+marker.length;
      if(p+4>b.length)continue;
      final vendor=_uint32le(b,p);p+=4;if(vendor<0||p+vendor+4>b.length)continue;p+=vendor;
      final count=_uint32le(b,p);p+=4;
      if(count>10000)continue;
      for(var k=0;k<count&&p+4<=b.length;k++){
        final n=_uint32le(b,p);p+=4;if(n<0||p+n>b.length)break;
        final item=utf8.decode(b.sublist(p,p+n),allowMalformed:true);p+=n;
        final split=item.indexOf('=');
        if(split>0&&item.substring(0,split).toUpperCase()=='GENRE'){
          final value=_normaliseGenre(item.substring(split+1));if(value!=null)return value;
        }
      }
    }
  }
  return null;
}
String? _readMp4Genre(Uint8List b) {
  // Locate the iTunes/MP4 ©gen item and decode its nested data atom.
  for(var i=4;i+12<=b.length;i++){
    if(b[i]!=0xa9||b[i+1]!=0x67||b[i+2]!=0x65||b[i+3]!=0x6e)continue;
    final start=i-4,size=_uint32be(b,start);
    if(size<16||start+size>b.length)continue;
    var p=i+4,end=start+size;
    while(p+8<=end){
      final childSize=_uint32be(b,p);
      if(childSize<8||p+childSize>end)break;
      final type=ascii.decode(b.sublist(p+4,p+8),allowInvalid:true);
      if(type=='data'&&childSize>=16){
        final raw=utf8.decode(b.sublist(p+16,p+childSize),allowMalformed:true).replaceAll('\\u0000','').trim();
        final value=_normaliseGenre(raw);if(value!=null)return value;
      }
      p+=childSize;
    }
  }
  return null;
}
String? _readId3Genre(Uint8List bytes) {
  if (bytes.length < 10 ||
      bytes[0] != 0x49 || bytes[1] != 0x44 || bytes[2] != 0x33) {
    return null;
  }
  final version = bytes[3];
  if (version < 2 || version > 4) return null;
  final tagSize = _synchsafe(bytes, 6);
  final end = (10 + tagSize).clamp(10, bytes.length);
  var offset = 10;
  while (offset + (version == 2 ? 6 : 10) <= end) {
    final idLength = version == 2 ? 3 : 4;
    final id = ascii.decode(bytes.sublist(offset, offset + idLength),
        allowInvalid: true);
    if (id.trim().isEmpty || id.codeUnits.every((c) => c == 0)) break;
    final size = version == 2
        ? (bytes[offset + 3] << 16) |
            (bytes[offset + 4] << 8) |
            bytes[offset + 5]
        : version == 4
            ? _synchsafe(bytes, offset + 4)
            : (bytes[offset + 4] << 24) |
                (bytes[offset + 5] << 16) |
                (bytes[offset + 6] << 8) |
                bytes[offset + 7];
    final headerLength = version == 2 ? 6 : 10;
    final dataStart = offset + headerLength;
    if (size <= 0 || dataStart + size > end) break;
    if (id == 'TCON' || id == 'TCO') {
      final value = _decodeId3Text(bytes.sublist(dataStart, dataStart + size));
      final genre = _normaliseGenre(value);
      if (genre != null) return genre;
    }
    offset = dataStart + size;
  }
  return null;
}

int _synchsafe(List<int> bytes, int offset) =>
    (bytes[offset] & 0x7f) << 21 |
    (bytes[offset + 1] & 0x7f) << 14 |
    (bytes[offset + 2] & 0x7f) << 7 |
    (bytes[offset + 3] & 0x7f);

String _decodeId3Text(Uint8List data) {
  if (data.length < 2) return '';
  final encoding = data[0];
  final payload = data.sublist(1);
  if (encoding == 3) return utf8.decode(payload, allowMalformed: true).trim();
  if (encoding == 0) return latin1.decode(payload, allowInvalid: true).trim();
  final littleEndian = encoding == 1 &&
      payload.length >= 2 &&
      payload[0] == 0xff && payload[1] == 0xfe;
  final start = encoding == 1 && payload.length >= 2 &&
          ((payload[0] == 0xff && payload[1] == 0xfe) ||
           (payload[0] == 0xfe && payload[1] == 0xff))
      ? 2 : 0;
  final units = <int>[];
  for (var i = start; i + 1 < payload.length; i += 2) {
    units.add(littleEndian
        ? payload[i] | (payload[i + 1] << 8)
        : (payload[i] << 8) | payload[i + 1]);
  }
  return String.fromCharCodes(units).trim();
}

String? _normaliseGenre(String raw) {
  var value = raw.trim().replaceAll('\u0000', '');
  if (value.isEmpty) return null;
  final numeric = RegExp(r'^\(?([0-9]{1,3})\)?$').firstMatch(value);
  if (numeric != null) {
    final index = int.parse(numeric.group(1)!);
    if (index < _id3v1Genres.length && _id3v1Genres[index].isNotEmpty) {
      return _id3v1Genres[index];
    }
    return null;
  }
  value = value.replaceAll(RegExp(r'^\([0-9]+\)'), '').trim();
  if (value.isEmpty) return null;
  final key=value.toLowerCase();
  const aliases=<String,String>{
    'pop':'Поп','top 40':'Поп','pop/funk':'Поп','rock':'Рок','classic rock':'Рок','hard rock':'Рок','alternrock':'Рок',
    'hip-hop':'Хип-хоп','hip hop':'Хип-хоп','rap':'Хип-хоп','gangsta':'Хип-хоп',
    'electronic':'Электроника','techno':'Электроника','trance':'Электроника','house':'Электроника','ambient':'Электроника','dance':'Электроника','disco':'Электроника','industrial':'Электроника','jungle':'Электроника','rave':'Электроника','euro-techno':'Электроника',
    'jazz':'Джаз','acid jazz':'Джаз','fusion':'Джаз','classical':'Классика','new age':'Relax','meditative':'Relax','downtempo':'Relax','chillout':'Relax'
  };
  return aliases[key]??(value.length > 40 ? value.substring(0, 40).trim() : value);
}

const _id3v1Genres = <String>[
  'Blues','Classic Rock','Country','Dance','Disco','Funk','Grunge','Hip-Hop',
  'Jazz','Metal','New Age','Oldies','Other','Pop','R&B','Rap','Reggae',
  'Rock','Techno','Industrial','Alternative','Ska','Death Metal','Pranks',
  'Soundtrack','Euro-Techno','Ambient','Trip-Hop','Vocal','Jazz+Funk',
  'Fusion','Trance','Classical','Instrumental','Acid','House','Game',
  'Sound Clip','Gospel','Noise','AlternRock','Bass','Soul','Punk','Space',
  'Meditative','Instrumental Pop','Instrumental Rock','Ethnic','Gothic',
  'Darkwave','Techno-Industrial','Electronic','Pop-Folk','Eurodance',
  'Dream','Southern Rock','Comedy','Cult','Gangsta','Top 40','Christian Rap',
  'Pop/Funk','Jungle','Native American','Cabaret','New Wave','Psychedelic',
  'Rave','Showtunes','Trailer','Lo-Fi','Tribal','Acid Punk','Acid Jazz',
  'Polka','Retro','Musical','Rock & Roll','Hard Rock'
];
