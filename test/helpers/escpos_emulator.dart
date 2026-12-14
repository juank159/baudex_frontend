// test/helpers/escpos_emulator.dart
//
// Impresora térmica de mentira: lee los bytes ESC/POS y dice qué saldría en
// el papel, renglón por renglón, con la posición de cada letra en puntos.
// Sirve para ver (sin impresora) cómo queda un recibo en 58 o 80 mm y para
// comprobar que nada se pasa del ancho.
//
// Reglas que imita (las de una impresora ESC/POS común):
// - Fuente A: 12 puntos por letra; fuente B: 9. GS ! multiplica ancho/alto.
// - ESC $ (posición absoluta) se ignora si cae fuera del papel.
// - ESC a (alinear) solo cuenta si llega al comienzo del renglón.
// - Si una letra no cabe, el renglón sale y la letra pasa al siguiente.
// - Página de caracteres: ESC t 2 = PC850; con otra página, las letras
//   fuera de ASCII salen en blanco (como en la foto del cliente).

class EmuGlyph {
  final double x; // en puntos
  final String ch;
  final bool bold;
  final int widthMul;
  final int heightMul;
  final bool fontB;
  const EmuGlyph(this.x, this.ch, this.bold, this.widthMul, this.heightMul,
      this.fontB);

  double get advance => (fontB ? 9 : 12) * widthMul.toDouble();
}

class EmuLine {
  final List<EmuGlyph> glyphs;
  final bool image; // un renglón de imagen (logo)
  final int imageHeight;
  EmuLine(this.glyphs, {this.image = false, this.imageHeight = 0});

  int get height => image
      ? imageHeight
      : 24 *
          (glyphs.isEmpty
              ? 1
              : glyphs.map((g) => g.heightMul).reduce((a, b) => a > b ? a : b));

  /// Punto donde termina la última letra.
  double get rightEdge => glyphs.isEmpty
      ? 0
      : glyphs.map((g) => g.x + g.advance).reduce((a, b) => a > b ? a : b);
}

const Map<int, String> _cp850Back = {
  0xA0: 'á', 0x82: 'é', 0xA1: 'í', 0xA2: 'ó', 0xA3: 'ú',
  0xB5: 'Á', 0x90: 'É', 0xD6: 'Í', 0xE0: 'Ó', 0xE9: 'Ú',
  0x85: 'à', 0x8A: 'è', 0x8D: 'ì', 0x95: 'ò', 0x97: 'ù',
  0xA4: 'ñ', 0xA5: 'Ñ', 0x81: 'ü', 0x9A: 'Ü', 0x87: 'ç', 0x80: 'Ç',
  0xA8: '¿', 0xAD: '¡', 0xF8: '°', 0xA7: 'º', 0xA6: 'ª', 0xFA: '·',
};

class EscPosEmulator {
  EscPosEmulator(this.paperDots);

  /// Ancho de impresión: 384 puntos en 58 mm, 576 en 80 mm.
  final int paperDots;

  final lines = <EmuLine>[];
  var _current = <EmuGlyph>[];
  double _x = 0;
  bool _bold = false;
  bool _fontB = false;
  int _w = 1, _h = 1;
  int _align = 0; // 0 izq, 1 centro, 2 der
  int _lineAlign = 0;
  bool _usedAbsolute = false;
  int _codePage = 0;
  bool cut = false;

  /// Veces que una letra no cupo y pasó al renglón siguiente.
  int overflows = 0;

  void _flush() {
    var glyphs = _current;
    if (!_usedAbsolute && _lineAlign != 0 && glyphs.isNotEmpty) {
      final used = glyphs.last.x + glyphs.last.advance;
      final shift = _lineAlign == 1 ? (paperDots - used) / 2 : paperDots - used;
      glyphs = [
        for (final g in glyphs)
          EmuGlyph(g.x + shift, g.ch, g.bold, g.widthMul, g.heightMul, g.fontB)
      ];
    }
    lines.add(EmuLine(glyphs));
    _current = [];
    _x = 0;
    _usedAbsolute = false;
    _lineAlign = _align;
  }

  void _put(String ch) {
    final adv = (_fontB ? 9 : 12) * _w.toDouble();
    if (_x + adv > paperDots + 0.01) {
      overflows++;
      _flush();
    }
    if (_current.isEmpty) _lineAlign = _align;
    _current.add(EmuGlyph(_x, ch, _bold, _w, _h, _fontB));
    _x += adv;
  }

  void feed(List<int> b) {
    var i = 0;
    int at(int k) => k < b.length ? b[k] : 0;
    while (i < b.length) {
      final c = b[i];
      if (c == 0x1B) {
        final cmd = at(i + 1);
        switch (cmd) {
          case 0x40: // ESC @
            _bold = false;
            _fontB = false;
            _w = _h = 1;
            _align = 0;
            _codePage = 0;
            i += 2;
          case 0x74: // ESC t n
            _codePage = at(i + 2);
            i += 3;
          case 0x24: // ESC $ nL nH
            final pos = at(i + 2) + at(i + 3) * 256;
            if (pos < paperDots) {
              _x = pos.toDouble();
              _usedAbsolute = true;
            }
            i += 4;
          case 0x61: // ESC a n
            var n = at(i + 2);
            if (n >= 0x30) n -= 0x30;
            _align = n;
            if (_current.isEmpty) _lineAlign = n;
            i += 3;
          case 0x45: // ESC E n
            _bold = at(i + 2) & 1 == 1;
            i += 3;
          case 0x4D: // ESC M n
            _fontB = at(i + 2) & 1 == 1;
            i += 3;
          case 0x64: // ESC d n
            final n = at(i + 2);
            if (_current.isNotEmpty) {
              _flush();
              for (var k = 1; k < n; k++) {
                lines.add(EmuLine([]));
              }
            } else {
              for (var k = 0; k < n; k++) {
                lines.add(EmuLine([]));
              }
            }
            i += 3;
          case 0x70: // ESC p (cajón)
            i += 5;
          case 0x2D: // ESC - n
          case 0x47: // ESC G n
          case 0x56: // ESC V n
          case 0x7B: // ESC { n
          case 0x52: // ESC R n
          case 0x21: // ESC ! n
          case 0x33: // ESC 3 n
          case 0x20: // ESC SP n
            if (cmd == 0x21) {
              final n = at(i + 2);
              _fontB = n & 1 == 1;
              _bold = n & 8 == 8;
              _h = n & 16 == 16 ? 2 : 1;
              _w = n & 32 == 32 ? 2 : 1;
            }
            i += 3;
          case 0x32: // ESC 2
            i += 2;
          default:
            i += 2;
        }
      } else if (c == 0x1D) {
        final cmd = at(i + 1);
        if (cmd == 0x21) {
          final n = at(i + 2);
          _w = (n >> 4) + 1;
          _h = (n & 0x0F) + 1;
          i += 3;
        } else if (cmd == 0x56) {
          // GS V m [n]
          cut = true;
          i += (at(i + 2) >= 0x41) ? 4 : 3;
        } else if (cmd == 0x76 && at(i + 2) == 0x30) {
          // GS v 0 m xL xH yL yH datos
          final wBytes = at(i + 4) + at(i + 5) * 256;
          final hDots = at(i + 6) + at(i + 7) * 256;
          if (_current.isNotEmpty) _flush();
          lines.add(EmuLine([], image: true, imageHeight: hDots));
          lines.last.glyphs.add(
              EmuGlyph((paperDots - wBytes * 8) / 2, '[LOGO ${wBytes * 8}px]', false, 1, 1, false));
          i += 8 + wBytes * hDots;
        } else if (cmd == 0x42) {
          i += 3;
        } else {
          i += 3;
        }
      } else if (c == 0x1C) {
        // FS . / FS &
        i += 2;
      } else if (c == 0x0A) {
        _flush();
        i += 1;
      } else if (c == 0x0D) {
        i += 1;
      } else if (c < 0x20) {
        i += 1;
      } else {
        String ch;
        if (c < 0x80) {
          ch = String.fromCharCode(c);
        } else if (_codePage == 2) {
          ch = _cp850Back[c] ?? '?';
        } else {
          ch = ' '; // la impresora no tiene esa letra en su página
        }
        _put(ch);
        i += 1;
      }
    }
    if (_current.isNotEmpty) _flush();
  }

  /// Vista de texto: una columna por cada 12 puntos (fuente A).
  String toText({bool frame = true}) {
    final cols = paperDots ~/ 12;
    final out = StringBuffer();
    if (frame) out.writeln('+${'-' * cols}+');
    for (final line in lines) {
      final row = List.filled(cols, ' ');
      for (final g in line.glyphs) {
        if (line.image) {
          final label = g.ch;
          final start = ((cols - label.length) / 2).floor().clamp(0, cols);
          for (var k = 0; k < label.length && start + k < cols; k++) {
            row[start + k] = label[k];
          }
          continue;
        }
        var col = (g.x / 12).round();
        if (col >= cols) col = cols - 1;
        while (col < cols && row[col] != ' ' && g.ch != ' ') {
          col++;
        }
        if (col < cols) row[col] = g.ch;
        if (g.widthMul == 2 && col + 1 < cols) row[col + 1] = ' ';
      }
      final text = row.join();
      out.writeln(frame ? '|$text|' : text.trimRight());
    }
    if (frame) out.writeln('+${'-' * cols}+');
    return out.toString();
  }
}
