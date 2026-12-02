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
    final headLength = length < 256 * 1024 ? length : 256 * 1024;
    final head = await handle.read(headLength);
    final id3 = _readId3Genre(head);
    if (id3 != null) return id3;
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
