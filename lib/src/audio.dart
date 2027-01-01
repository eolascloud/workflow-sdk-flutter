import 'dart:typed_data';

// Compact call audio: 16 kHz G.711 mu-law. A third of the data of 24 kHz PCM16.

int _encodeSample(int sample) {
  final sign = sample < 0 ? 0x80 : 0;
  final size = sample.abs();
  final value = (size > 32635 ? 32635 : size) + 0x84;
  var exponent = 7;
  for (var mask = 0x4000; exponent > 0 && value & mask == 0; mask >>= 1) {
    exponent--;
  }
  return ~(sign | (exponent << 4) | ((value >> (exponent + 3)) & 0x0f)) & 0xff;
}

int _decodeByte(int byte) {
  final b = ~byte & 0xff;
  final sample = ((((b & 0x0f) << 3) + 0x84) << ((b >> 4) & 0x07)) - 0x84;
  return b & 0x80 != 0 ? -sample : sample;
}

final _encoded =
    Uint8List.fromList([for (var i = -32768; i < 32768; i++) _encodeSample(i)]);
final _decoded =
    Int16List.fromList([for (var i = 0; i < 256; i++) _decodeByte(i)]);

/// 24 kHz mono PCM16 (little-endian) to 16 kHz mu-law. Three samples become two;
/// one or two left over at the end are dropped.
Uint8List encodeMulaw16k(Uint8List pcm16) {
  final view = ByteData.sublistView(pcm16);
  final groups = pcm16.length ~/ 6;
  final out = Uint8List(groups * 2);
  for (var i = 0; i < groups; i++) {
    final at = i * 6;
    out[i * 2] = _encoded[view.getInt16(at, Endian.little) + 32768];
    out[i * 2 + 1] = _encoded[((view.getInt16(at + 2, Endian.little) +
                view.getInt16(at + 4, Endian.little)) >>
            1) +
        32768];
  }
  return out;
}

/// 16 kHz mu-law to 24 kHz mono PCM16 (little-endian).
Uint8List decodeMulaw16k(Uint8List mulaw) {
  final pairs = mulaw.length ~/ 2;
  final out = ByteData(pairs * 6);
  for (var i = 0; i < pairs; i++) {
    final a = _decoded[mulaw[i * 2]], b = _decoded[mulaw[i * 2 + 1]];
    out.setInt16(i * 6, a, Endian.little);
    out.setInt16(i * 6 + 2, ((a + 2 * b) / 3).floor(), Endian.little);
    out.setInt16(i * 6 + 4, b, Endian.little);
  }
  return out.buffer.asUint8List();
}
