// lib/app/core/printing/receipt58.dart
//
// Recibo para papel de 58 mm, armado como texto de ancho fijo.
//
// Por qué no se usan las columnas de esc_pos_utils (`row`, `hr`, alineación
// a la derecha): esas columnas se ubican con posiciones absolutas en puntos
// (ESC $) y con alineación a mitad de renglón (ESC a). En las impresoras de
// 58 mm eso sale corrido o pegado ("$ 3.500$ 3.500"), y los separadores
// salen del ancho de otra fuente o de otro papel y se parten en dos.
// Aquí cada renglón se arma con espacios y nunca pasa de
// [receipt58Columns] caracteres, así que sale igual en cualquier impresora.
//
// El papel de 80 mm NO usa nada de este archivo.

import 'receipt_escpos.dart' show printableAscii;
import 'receipt_line.dart';

/// Caracteres por renglón en 58 mm con la fuente normal (fuente A de
/// 12 puntos): 384 puntos de ancho de impresión / 12 = 32. Es el mismo
/// número que usa esc_pos_utils_plus para `PaperSize.mm58` con la fuente A.
const int receipt58Columns = 32;

/// Un renglón del recibo de 58 mm, ya cortado a la medida.
class Receipt58Row {
  /// Texto del renglón (ya relleno con espacios; nunca pasa del ancho).
  final String text;
  final bool bold;

  /// Doble alto (el ancho no cambia: siguen cabiendo 32 caracteres).
  final bool tall;

  /// Doble ancho y doble alto (títulos): caben 16 caracteres.
  final bool wide;

  const Receipt58Row(
    this.text, {
    this.bold = false,
    this.tall = false,
    this.wide = false,
  });

  const Receipt58Row.blank()
      : text = '',
        bold = false,
        tall = false,
        wide = false;

  /// Caracteres que caben en este renglón.
  int get columns => wide ? receipt58Columns ~/ 2 : receipt58Columns;
}

// ---------------------------------------------------------------------------
// Texto
// ---------------------------------------------------------------------------

/// Página de caracteres PC850 (Multilingüe latino): tiene todas las tildes,
/// la ñ, la ü y los signos de apertura del español. Se elige en la
/// impresora con ESC t 2.
const Map<String, int> _cp850 = {
  'á': 0xA0, 'é': 0x82, 'í': 0xA1, 'ó': 0xA2, 'ú': 0xA3,
  'Á': 0xB5, 'É': 0x90, 'Í': 0xD6, 'Ó': 0xE0, 'Ú': 0xE9,
  'à': 0x85, 'è': 0x8A, 'ì': 0x8D, 'ò': 0x95, 'ù': 0x97,
  'ñ': 0xA4, 'Ñ': 0xA5, 'ü': 0x81, 'Ü': 0x9A, 'ç': 0x87, 'Ç': 0x80,
  '¿': 0xA8, '¡': 0xAD, '°': 0xF8, 'º': 0xA7, 'ª': 0xA6, '·': 0xFA,
};

/// Comando para usar PC850 en la impresora (ESC t 2).
const List<int> receipt58CodePage = [0x1B, 0x74, 0x02];

/// Deja el texto solo con caracteres que el recibo de 58 mm sabe imprimir
/// (uno por columna): ASCII y las letras del español. Lo demás se cambia
/// por su equivalente sin tilde o por '?'.
String normalize58(String text) {
  final out = StringBuffer();
  for (final rune in text.runes) {
    final ch = String.fromCharCode(rune);
    if (_cp850.containsKey(ch) || (rune >= 0x20 && rune < 0x7F)) {
      out.write(ch);
    } else if (rune == 0x0A || rune == 0x0D || rune == 0x09) {
      out.write(' ');
    } else if (ch == '€') {
      out.write('EUR');
    } else {
      out.write(printableAscii(ch));
    }
  }
  return out.toString();
}

/// Bytes del texto en PC850 (un byte por carácter).
List<int> encode58(String text) {
  final normalized = normalize58(text);
  final bytes = <int>[];
  for (final rune in normalized.runes) {
    final ch = String.fromCharCode(rune);
    bytes.add(_cp850[ch] ?? rune);
  }
  return bytes;
}

/// Parte [text] por palabras para que ningún renglón pase de [width].
/// Una palabra más larga que el renglón se corta. Los espacios del comienzo
/// de [text] se conservan en el primer renglón; los renglones que siguen
/// empiezan con [indent] espacios.
List<String> wrap58(String text, {int width = receipt58Columns, int indent = 0}) {
  final normalized = normalize58(text).trimRight();
  final clean = normalized.trimLeft();
  if (clean.isEmpty) return const [];
  final lead = (normalized.length - clean.length).clamp(0, width ~/ 2);
  final words = clean.split(RegExp(r' +'));
  final lines = <String>[];
  var current = '';
  String prefix() => ' ' * (lines.isEmpty ? lead : indent);

  for (var word in words) {
    while (true) {
      final room = width - prefix().length;
      final candidate = current.isEmpty ? word : '$current $word';
      if (candidate.length <= room) {
        current = candidate;
        break;
      }
      if (current.isNotEmpty && word.length > room) {
        // Palabra más larga que un renglón: empieza aquí mismo y se corta.
        final take = room - current.length - 1;
        if (take > 0) {
          lines.add('${prefix()}$current ${word.substring(0, take)}');
          word = word.substring(take);
          current = '';
          continue;
        }
      }
      if (current.isNotEmpty) {
        lines.add('${prefix()}$current');
        current = '';
        continue;
      }
      // La palabra sola no cabe: se corta.
      lines.add('${prefix()}${word.substring(0, room)}');
      word = word.substring(room);
      if (word.isEmpty) break;
    }
  }
  if (current.isNotEmpty) lines.add('${prefix()}$current');
  return lines;
}

/// [text] centrado (partido por palabras si no cabe).
List<String> center58(String text, {int width = receipt58Columns}) => [
      for (final line in wrap58(text, width: width))
        '${' ' * ((width - line.length) ~/ 2)}$line',
    ];

/// [left] a la izquierda y [right] pegado al borde derecho. Si no caben
/// juntos, [left] se parte y [right] queda en el último renglón (o solo en
/// un renglón propio si no hay espacio).
List<String> leftRight58(
  String left,
  String right, {
  int width = receipt58Columns,
  int indent = 0,
}) {
  final r = normalize58(right).trim();
  final l = normalize58(left).trimRight();
  if (r.length >= width) {
    return [...wrap58(l, width: width, indent: indent), ...wrap58(r, width: width)];
  }
  final room = width - r.length - 1;
  if (l.length <= room) {
    return ['$l${' ' * (width - l.length - r.length)}$r'];
  }
  if (room >= 10) {
    final lines = wrap58(l, width: room, indent: indent);
    final last = lines.removeLast();
    return [...lines, '$last${' ' * (width - last.length - r.length)}$r'];
  }
  return [
    ...wrap58(l, width: width, indent: indent),
    '${' ' * (width - r.length)}$r',
  ];
}

String divider58([String ch = '-']) => ch * receipt58Columns;

// ---------------------------------------------------------------------------
// Comandos de impresora
// ---------------------------------------------------------------------------

/// Convierte los renglones a comandos ESC/POS: fuente A, PC850, sin
/// posiciones absolutas ni alineación de la impresora (todo va con espacios).
List<int> receipt58ToEscPos(List<Receipt58Row> rows) {
  final bytes = <int>[
    ...receipt58CodePage,
    0x1B, 0x4D, 0x00, // ESC M 0: fuente A
    0x1B, 0x61, 0x00, // ESC a 0: a la izquierda
    0x1B, 0x45, 0x00, // ESC E 0: sin negrita
    0x1D, 0x21, 0x00, // GS ! 0: tamaño normal
  ];
  var bold = false;
  var size = 0;
  for (final row in rows) {
    final rowSize = row.wide ? 0x11 : (row.tall ? 0x01 : 0x00);
    if (row.bold != bold) {
      bytes.addAll([0x1B, 0x45, row.bold ? 1 : 0]);
      bold = row.bold;
    }
    if (rowSize != size) {
      bytes.addAll([0x1D, 0x21, rowSize]);
      size = rowSize;
    }
    // Nunca más de lo que cabe, aunque alguien arme mal un renglón.
    final encoded = encode58(row.text.trimRight());
    bytes.addAll(encoded.length > row.columns
        ? encoded.sublist(0, row.columns)
        : encoded);
    bytes.add(0x0A);
  }
  if (bold) bytes.addAll([0x1B, 0x45, 0x00]);
  if (size != 0) bytes.addAll([0x1D, 0x21, 0x00]);
  return bytes;
}

/// El recibo en texto plano, tal como queda en el papel (vista previa).
/// Los renglones de doble ancho se muestran con un espacio entre letras.
String receipt58ToPlainText(List<Receipt58Row> rows) {
  final out = StringBuffer();
  for (final row in rows) {
    final text = row.text.trimRight();
    out.writeln(row.wide ? text.split('').join(' ') : text);
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// Recibos genéricos (cierre de caja, arqueo...)
// ---------------------------------------------------------------------------

/// Las mismas líneas de [ReceiptLine] que se imprimen en 80 mm, acomodadas
/// a 58 mm.
List<Receipt58Row> receiptLinesTo58(List<ReceiptLine> lines) {
  final rows = <Receipt58Row>[];
  for (final line in lines) {
    if (line.divider) {
      rows.add(Receipt58Row(divider58()));
    } else if (line.large) {
      for (final t in center58(line.text, width: receipt58Columns ~/ 2)) {
        rows.add(Receipt58Row(t, bold: true, wide: true));
      }
    } else if (line.right != null) {
      for (final t in leftRight58(line.text, line.right!, indent: 2)) {
        rows.add(Receipt58Row(t, bold: line.bold));
      }
    } else if (line.center) {
      for (final t in center58(line.text)) {
        rows.add(Receipt58Row(t, bold: line.bold));
      }
    } else {
      for (final t in wrap58(line.text)) {
        rows.add(Receipt58Row(t, bold: line.bold));
      }
      if (line.text.trim().isEmpty) rows.add(const Receipt58Row.blank());
    }
    for (var i = 0; i < line.feedAfter; i++) {
      rows.add(const Receipt58Row.blank());
    }
  }
  return rows;
}
