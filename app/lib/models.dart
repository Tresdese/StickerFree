import 'dart:math' as math;

const int minStickers = 3;
const int maxStickers = 30;
const int nameMax = 128;
const int minAnimMs = 500;
const int maxAnimMs = 6000;

const List<int> stickerColors = [
  0xFFFFFFFF,
  0xFF000000,
  0xFFFFD400,
  0xFFE53935,
  0xFF1E88E5,
  0xFF43A047,
];

const List<String> stickerColorNames = [
  'Blanco',
  'Negro',
  'Amarillo',
  'Rojo',
  'Azul',
  'Verde',
];

const List<(String, double?)> cropRatios = [
  ('Libre', null),
  ('1:1', 1.0),
  ('4:3', 4.0 / 3.0),
  ('3:4', 3.0 / 4.0),
  ('3:2', 3.0 / 2.0),
  ('16:9', 16.0 / 9.0),
  ('9:16', 9.0 / 16.0),
];

enum CropHandleKind { move, corner }

class CropHandle {
  final CropHandleKind kind;
  final bool right;
  final bool bottom;

  const CropHandle.move()
      : kind = CropHandleKind.move,
        right = false,
        bottom = false;

  const CropHandle.corner(this.right, this.bottom)
      : kind = CropHandleKind.corner;
}

class CropData {
  final double x;
  final double y;
  final double w;
  final double h;

  const CropData({this.x = 0, this.y = 0, this.w = 0, this.h = 0});

  static const double _minSide = 32.0;

  factory CropData.full(double w, double h) => CropData(x: 0, y: 0, w: w, h: h);

  factory CropData.fromJson(Map<String, dynamic> j) => CropData(
        x: (j['x'] as num?)?.toDouble() ?? 0,
        y: (j['y'] as num?)?.toDouble() ?? 0,
        w: (j['w'] as num?)?.toDouble() ?? 0,
        h: (j['h'] as num?)?.toDouble() ?? 0,
      );

  Map<String, dynamic> toJson() => {'x': x, 'y': y, 'w': w, 'h': h};

  CropData orFull(double pw, double ph) =>
      (w > 0 && h > 0) ? this : CropData.full(pw, ph);

  CropData withRatio(double? r, double pw, double ph) {
    if (r == null) return this;
    if (pw <= 0 || ph <= 0 || r <= 0) return CropData.full(pw, ph);
    double cw, ch;
    if (pw / ph > r) {
      cw = ph * r;
      ch = ph;
    } else {
      cw = pw;
      ch = pw / r;
    }
    cw = math.min(cw, pw);
    ch = math.min(ch, ph);
    final halfW = cw / 2;
    final halfH = ch / 2;
    final cx = (x + w / 2).clamp(halfW, math.max(halfW, pw - halfW));
    final cy = (y + h / 2).clamp(halfH, math.max(halfH, ph - halfH));
    return CropData(
      x: (cx - halfW).clamp(0.0, math.max(0.0, pw - cw)),
      y: (cy - halfH).clamp(0.0, math.max(0.0, ph - ch)),
      w: cw,
      h: ch,
    );
  }

  CropHandle? hit(double px, double py, double tol) {
    for (final right in [false, true]) {
      for (final bottom in [false, true]) {
        final cx = right ? x + w : x;
        final cy = bottom ? y + h : y;
        if ((px - cx).abs() <= tol && (py - cy).abs() <= tol) {
          return CropHandle.corner(right, bottom);
        }
      }
    }
    if (px >= x && px <= x + w && py >= y && py <= y + h) {
      return const CropHandle.move();
    }
    return null;
  }

  CropData drag(
    CropHandle handle,
    double dx,
    double dy,
    double? r,
    double pw,
    double ph,
  ) {
    if (pw <= 0 || ph <= 0) return const CropData();
    if (handle.kind == CropHandleKind.move) {
      final cw = math.min(w, pw);
      final ch = math.min(h, ph);
      return CropData(
        x: (x + dx).clamp(0.0, math.max(0.0, pw - cw)),
        y: (y + dy).clamp(0.0, math.max(0.0, ph - ch)),
        w: cw,
        h: ch,
      );
    }
    final ax = (handle.right ? x : x + w).clamp(0.0, pw);
    final ay = (handle.bottom ? y : y + h).clamp(0.0, ph);
    final px = (handle.right ? x + w : x) + dx;
    final py = (handle.bottom ? y + h : y) + dy;
    final maxW = math.max(1.0, handle.right ? pw - ax : ax);
    final maxH = math.max(1.0, handle.bottom ? ph - ay : ay);
    double nw = (handle.right ? px - ax : ax - px)
        .clamp(math.min(_minSide, maxW), maxW);
    double nh = (handle.bottom ? py - ay : ay - py)
        .clamp(math.min(_minSide, maxH), maxH);
    if (r != null) {
      if (nw / nh > r) {
        nw = math.min(nh * r, maxW);
      } else {
        nh = math.min(nw / r, maxH);
      }
    }
    return CropData(
      x: handle.right ? ax : math.max(0.0, ax - nw),
      y: handle.bottom ? ay : math.max(0.0, ay - nh),
      w: nw,
      h: nh,
    );
  }
}

class StickerData {
  final String id;
  final CropData crop;
  final String text;
  final double textSize;
  final double textY;
  final int textColor;
  final int borderWidth;
  final int borderColor;
  final bool animated;
  final int durationMs;
  final int trimStartMs;
  final int trimEndMs;

  const StickerData({
    required this.id,
    this.crop = const CropData(),
    this.text = '',
    this.textSize = 64.0,
    this.textY = 0.85,
    this.textColor = 0xFFFFFFFF,
    this.borderWidth = 0,
    this.borderColor = 0xFFFFFFFF,
    this.animated = false,
    this.durationMs = 0,
    this.trimStartMs = 0,
    this.trimEndMs = 0,
  });

  factory StickerData.fromJson(Map<String, dynamic> j) => StickerData(
        id: j['id'] as String? ?? '',
        crop: j['crop'] is Map<String, dynamic>
            ? CropData.fromJson(j['crop'] as Map<String, dynamic>)
            : const CropData(),
        text: j['text'] as String? ?? '',
        textSize: (j['text_size'] as num?)?.toDouble() ?? 64.0,
        textY: (j['text_y'] as num?)?.toDouble() ?? 0.85,
        textColor: (j['text_color'] as num?)?.toInt() ?? 0xFFFFFFFF,
        borderWidth: (j['border_width'] as num?)?.toInt() ?? 0,
        borderColor: (j['border_color'] as num?)?.toInt() ?? 0xFFFFFFFF,
        animated: j['animated'] as bool? ?? false,
        durationMs: (j['duration_ms'] as num?)?.toInt() ?? 0,
        trimStartMs: (j['trim_start_ms'] as num?)?.toInt() ?? 0,
        trimEndMs: (j['trim_end_ms'] as num?)?.toInt() ?? 0,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'crop': crop.toJson(),
        'text': text,
        'text_size': textSize,
        'text_y': textY,
        'text_color': textColor,
        'border_width': borderWidth,
        'border_color': borderColor,
        'animated': animated,
        'duration_ms': durationMs,
        'trim_start_ms': trimStartMs,
        'trim_end_ms': trimEndMs,
      };

  (int, int) trimRange() {
    if (!animated || durationMs <= 0) return (0, 0);
    final maxLen = math.min(maxAnimMs, durationMs);
    final minLen = math.min(minAnimMs, durationMs);
    final start =
        trimStartMs.clamp(0, math.max(0, durationMs - minLen)).toInt();
    final rawEnd = trimEndMs > start ? trimEndMs : start + maxLen;
    final end = rawEnd
        .clamp(start + minLen, math.min(durationMs, start + maxLen))
        .toInt();
    return (start, end);
  }

  StickerData copyWith({
    CropData? crop,
    String? text,
    double? textSize,
    double? textY,
    int? textColor,
    int? borderWidth,
    int? borderColor,
    bool? animated,
    int? durationMs,
    int? trimStartMs,
    int? trimEndMs,
  }) =>
      StickerData(
        id: id,
        crop: crop ?? this.crop,
        text: text ?? this.text,
        textSize: textSize ?? this.textSize,
        textY: textY ?? this.textY,
        textColor: textColor ?? this.textColor,
        borderWidth: borderWidth ?? this.borderWidth,
        borderColor: borderColor ?? this.borderColor,
        animated: animated ?? this.animated,
        durationMs: durationMs ?? this.durationMs,
        trimStartMs: trimStartMs ?? this.trimStartMs,
        trimEndMs: trimEndMs ?? this.trimEndMs,
      );
}

class PackData {
  final String id;
  final String name;
  final String author;
  final int icon;
  final List<StickerData> stickers;
  final int dataVersion;
  final bool added;
  final bool dirty;

  const PackData({
    required this.id,
    this.name = '',
    this.author = '',
    this.icon = 0,
    this.stickers = const [],
    this.dataVersion = 0,
    this.added = false,
    this.dirty = false,
  });

  factory PackData.fromJson(Map<String, dynamic> j) => PackData(
        id: j['id'] as String? ?? '',
        name: j['name'] as String? ?? '',
        author: j['author'] as String? ?? '',
        icon: (j['icon'] as num?)?.toInt() ?? 0,
        stickers: (j['stickers'] as List<dynamic>? ?? const [])
            .map((e) => StickerData.fromJson(e as Map<String, dynamic>))
            .toList(),
        dataVersion: (j['data_version'] as num?)?.toInt() ?? 0,
        added: j['added'] as bool? ?? false,
        dirty: j['dirty'] as bool? ?? false,
      );

  bool get isAnimated => stickers.any((s) => s.animated);

  String get displayName =>
      name.trim().isEmpty ? 'Borrador sin nombre' : name.trim();

  String get statusLabel {
    if (added && !dirty) return 'Añadido a WhatsApp';
    if (added && dirty) return 'Cambios sin añadir a WhatsApp';
    return 'Borrador';
  }

  String? get pendingMessage {
    if (name.trim().isEmpty) return 'Escribe un nombre para tu paquete';
    if (name.runes.length > nameMax) {
      return 'El nombre supera los $nameMax caracteres';
    }
    if (author.trim().isEmpty) return 'Escribe el autor del paquete';
    if (author.runes.length > nameMax) {
      return 'El autor supera los $nameMax caracteres';
    }
    if (stickers.length < minStickers) {
      final f = minStickers - stickers.length;
      return 'Agrega $f sticker${f == 1 ? '' : 's'} más para añadir este paquete a WhatsApp';
    }
    return null;
  }

  StickerData? get iconSticker =>
      (icon >= 0 && icon < stickers.length) ? stickers[icon] : null;
}

class ExportPart {
  final String id;
  final String name;
  String status;

  ExportPart({
    required this.id,
    required this.name,
    this.status = 'Pendiente',
  });
}
