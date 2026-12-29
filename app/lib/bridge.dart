import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';

import 'package:flutter/services.dart';

import 'models.dart';

typedef _AllocNative = Pointer<Uint8> Function(IntPtr len);
typedef _AllocDart = Pointer<Uint8> Function(int len);
typedef _FreeBufNative = Void Function(Pointer<Uint8> ptr, IntPtr len);
typedef _FreeBufDart = void Function(Pointer<Uint8> ptr, int len);
typedef _CallNative = Pointer<Uint8> Function(Pointer<Uint8> ptr, IntPtr len);
typedef _CallDart = Pointer<Uint8> Function(Pointer<Uint8> ptr, int len);
typedef _FreeNative = Void Function(Pointer<Uint8> ptr);
typedef _FreeDart = void Function(Pointer<Uint8> ptr);

class RustError implements Exception {
  final String message;
  final int? badIndex;

  const RustError(this.message, {this.badIndex});

  @override
  String toString() => message;
}

DynamicLibrary _openLib() {
  if (Platform.isAndroid) {
    return DynamicLibrary.open('libstickerfree.so');
  }
  if (Platform.isIOS || Platform.isMacOS) {
    return DynamicLibrary.process();
  }
  if (Platform.isLinux) {
    for (final candidate in [
      'libstickerfree.so',
      '../rust/target/release/libstickerfree.so',
      '../rust/target/debug/libstickerfree.so',
    ]) {
      if (File(candidate).existsSync()) {
        return DynamicLibrary.open(candidate);
      }
    }
    return DynamicLibrary.open('libstickerfree.so');
  }
  throw UnsupportedError('Plataforma no soportada');
}

Map<String, dynamic> _callSync(Map<String, dynamic> req) {
  final lib = _openLib();
  final alloc = lib.lookupFunction<_AllocNative, _AllocDart>('sf_alloc');
  final freeBuf = lib.lookupFunction<_FreeBufNative, _FreeBufDart>('sf_free_buf');
  final call = lib.lookupFunction<_CallNative, _CallDart>('sf_call');
  final freeStr = lib.lookupFunction<_FreeNative, _FreeDart>('sf_free');

  final bytes = utf8.encode(jsonEncode(req));
  final inPtr = alloc(bytes.length);
  inPtr.asTypedList(bytes.length).setAll(0, bytes);
  Pointer<Uint8> outPtr = nullptr;
  try {
    outPtr = call(inPtr, bytes.length);
  } finally {
    freeBuf(inPtr, bytes.length);
  }
  if (outPtr == nullptr) {
    throw const RustError('Respuesta vacía del motor');
  }
  try {
    int len = 0;
    while (outPtr[len] != 0) {
      len++;
    }
    final decoded =
        jsonDecode(utf8.decode(outPtr.asTypedList(len))) as Map<String, dynamic>;
    if (decoded['ok'] != true) {
      throw RustError(
        decoded['error'] as String? ?? 'Error desconocido',
        badIndex: (decoded['bad_index'] as num?)?.toInt(),
      );
    }
    return decoded;
  } finally {
    freeStr(outPtr);
  }
}

class RustBridge {
  static String rootDir = '';

  static String photoPath(String id) => '$rootDir/photos/$id.png';
  static String animPath(String id) => '$rootDir/photos/$id.webp';
  static String mediaPath(StickerData st) =>
      st.animated ? animPath(st.id) : photoPath(st.id);
  static String thumbPath(String id) => '$rootDir/thumbs/$id.png';

  static Future<(List<PackData>, String?)> init(String root) async {
    rootDir = root;
    final res = await Isolate.run(() => _callSync({'op': 'init', 'root': root}));
    final packs = (res['packs'] as List<dynamic>? ?? const [])
        .map((e) => PackData.fromJson(e as Map<String, dynamic>))
        .toList();
    return (packs, res['warning'] as String?);
  }

  static Future<List<PackData>> listPacks() async {
    final res = _callSync({'op': 'list_packs'});
    return (res['packs'] as List<dynamic>? ?? const [])
        .map((e) => PackData.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static Future<PackData> createPack() async {
    final res = _callSync({'op': 'create_pack'});
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<List<PackData>> deletePack(String packId) async {
    final res = _callSync({'op': 'delete_pack', 'pack_id': packId});
    return (res['packs'] as List<dynamic>? ?? const [])
        .map((e) => PackData.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  static Future<PackData> updateMeta(
      String packId, String name, String author) async {
    final res = _callSync({
      'op': 'update_meta',
      'pack_id': packId,
      'name': name,
      'author': author,
    });
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<(PackData, int)> importPhotos(
      String packId, List<String> paths) async {
    final res = await Isolate.run(() => _callSync({
          'op': 'import_photos',
          'pack_id': packId,
          'paths': paths,
        }));
    return (
      PackData.fromJson(res['pack'] as Map<String, dynamic>),
      (res['failed'] as num?)?.toInt() ?? 0,
    );
  }

  static Future<PackData> moveSticker(
      String packId, int index, int delta) async {
    final res = _callSync({
      'op': 'move_sticker',
      'pack_id': packId,
      'index': index,
      'delta': delta,
    });
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<PackData> setIcon(String packId, int index) async {
    final res = _callSync({
      'op': 'set_icon',
      'pack_id': packId,
      'index': index,
    });
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<(PackData, bool)> deleteSticker(String packId, int index) async {
    final res = _callSync({
      'op': 'delete_sticker',
      'pack_id': packId,
      'index': index,
    });
    return (
      PackData.fromJson(res['pack'] as Map<String, dynamic>),
      res['icon_changed'] as bool? ?? false,
    );
  }

  static Future<PackData> saveSticker(
      String packId, int index, StickerData sticker) async {
    final stJson = sticker.toJson();
    final res = await Isolate.run(() => _callSync({
          'op': 'save_sticker',
          'pack_id': packId,
          'index': index,
          'sticker': stJson,
        }));
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<(PackData, List<ExportPart>)> exportPack(String packId) async {
    final res = await Isolate.run(
        () => _callSync({'op': 'export_pack', 'pack_id': packId}));
    final pack = PackData.fromJson(res['pack'] as Map<String, dynamic>);
    final parts = (res['parts'] as List<dynamic>? ?? const [])
        .map((e) => ExportPart(
              id: (e as Map<String, dynamic>)['id'] as String,
              name: e['name'] as String,
            ))
        .toList();
    return (pack, parts);
  }

  static Future<PackData> whatsappResult(String packId, String status) async {
    final res = _callSync({
      'op': 'whatsapp_result',
      'pack_id': packId,
      'status': status,
    });
    return PackData.fromJson(res['pack'] as Map<String, dynamic>);
  }

  static Future<(List<PackData>, int)> importBackup(String dir) async {
    final res = await Isolate.run(
      () => _callSync({'op': 'import_backup', 'dir': dir}),
    );
    final packs = (res['packs'] as List<dynamic>? ?? const [])
        .map((e) => PackData.fromJson(e as Map<String, dynamic>))
        .toList();
    return (packs, (res['imported'] as num?)?.toInt() ?? 0);
  }
}

class PendingVideo {
  final String path;
  final int durationMs;

  const PendingVideo({required this.path, required this.durationMs});
}

class PlatformBridge {
  static const _channel = MethodChannel('com.tresdese.stickerfree/platform');

  static Future<String> getDataDir() async {
    if (Platform.isAndroid) {
      final path = await _channel.invokeMethod<String>('getDataDir');
      if (path != null && path.isNotEmpty) return path;
    }
    final dir = Directory('data');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir.absolute.path;
  }

  /// Devuelve `(rutas_listas, fallos, videos_largos_por_recortar)`.
  static Future<(List<String>, int, List<PendingVideo>)> pickPhotos() async {
    if (Platform.isAndroid) {
      final res =
          await _channel.invokeMapMethod<String, dynamic>('pickPhotos') ?? {};
      final paths = (res['paths'] as List<dynamic>? ?? const [])
          .map((e) => e.toString())
          .toList();
      final failed = (res['failed'] as num?)?.toInt() ?? 0;
      final videos = (res['videos'] as List<dynamic>? ?? const [])
          .whereType<Map<dynamic, dynamic>>()
          .map((m) => PendingVideo(
                path: m['path']?.toString() ?? '',
                durationMs: (m['durationMs'] as num?)?.toInt() ?? 0,
              ))
          .where((v) => v.path.isNotEmpty && v.durationMs > 0)
          .toList();
      return (paths, failed, videos);
    }
    final env = Platform.environment['STICKERFREE_PICK'] ?? '';
    final paths = env.split(':').where((s) => s.isNotEmpty).toList();
    return (paths, 0, const <PendingVideo>[]);
  }

  static Future<Uint8List?> videoFrame(String path, int timeMs) async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<Uint8List>('videoFrame', {
      'path': path,
      'timeMs': timeMs,
    });
  }

  static Future<String?> extractVideo(
      String path, int startMs, int endMs) async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<String>('extractVideo', {
      'path': path,
      'startMs': startMs,
      'endMs': endMs,
    });
  }

  static Future<void> deleteTempFile(String path) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('deleteTempFile', {'path': path});
  }

  static Future<void> cancelVideoExtract() async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('cancelVideoExtract');
  }

  /// Devuelve `true` si se guardó el respaldo, `false` si se canceló.
  static Future<bool> exportBackup() async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('exportBackup') ?? false;
  }

  /// Devuelve la carpeta temporal descomprimida del respaldo, o `null` si se canceló.
  static Future<String?> pickBackup() async {
    if (!Platform.isAndroid) return null;
    return _channel.invokeMethod<String>('pickBackup');
  }

  /// Devuelve `(status, message)` donde status es ok | unverified | none | error | cancel.
  static Future<(String, String)> addToWhatsApp(String id, String name) async {
    if (Platform.isAndroid) {
      final res = await _channel.invokeMapMethod<String, dynamic>(
            'addToWhatsApp',
            {'id': id, 'name': name},
          ) ??
          {};
      return (
        res['status'] as String? ?? 'cancel',
        res['message'] as String? ?? '',
      );
    }
    return ('none', '');
  }
}
