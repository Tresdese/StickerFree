import 'dart:io';

import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../theme.dart';
import 'editor_screen.dart';
import 'video_trim_dialog.dart';

class PackDetailScreen extends StatefulWidget {
  final PackData pack;

  const PackDetailScreen({super.key, required this.pack});

  @override
  State<PackDetailScreen> createState() => _PackDetailScreenState();
}

class _PackDetailScreenState extends State<PackDetailScreen> {
  late PackData _pack;
  late TextEditingController _nameCtrl;
  late TextEditingController _authorCtrl;

  int? _selected;
  int? _badIndex;
  bool _busy = false;
  String _status = '';
  List<ExportPart> _parts = [];
  int _thumbEpoch = 0;

  @override
  void initState() {
    super.initState();
    _pack = widget.pack;
    _nameCtrl = TextEditingController(text: _pack.name);
    _authorCtrl = TextEditingController(text: _pack.author);
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _authorCtrl.dispose();
    super.dispose();
  }

  void _invalidateExportState() {
    _parts = [];
    _badIndex = null;
  }

  Future<void> _onMetaChanged() async {
    try {
      final updated = await RustBridge.updateMeta(
        _pack.id,
        _nameCtrl.text,
        _authorCtrl.text,
      );
      if (mounted) {
        setState(() {
          _pack = updated;
          _invalidateExportState();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = e.toString());
    }
  }

  Future<void> _addPhotos() async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _status = 'Importando fotos…';
    });
    try {
      final (pickedPaths, decodeFailed, longVideos) =
          await PlatformBridge.pickPhotos();
      final paths = List<String>.from(pickedPaths);
      int extraFailed = 0;

      if (longVideos.isNotEmpty && mounted) {
        for (final video in longVideos) {
          if (!mounted) break;
          final extracted = await showDialog<String?>(
            context: context,
            barrierDismissible: false,
            builder: (_) => VideoTrimDialog(video: video),
          );
          if (extracted != null && extracted.isNotEmpty) {
            paths.add(extracted);
          }
        }
      }

      if (paths.isEmpty && decodeFailed == 0 && extraFailed == 0) {
        if (mounted) {
          setState(() {
            _busy = false;
            _status = '';
          });
        }
        return;
      }
      int rustFailed = 0;
      if (paths.isNotEmpty) {
        final (updated, failed) =
            await RustBridge.importPhotos(_pack.id, paths);
        rustFailed = failed;
        _pack = updated;
        _invalidateExportState();
        _thumbEpoch++;
      }
      final totalFailed = decodeFailed + rustFailed + extraFailed;
      if (mounted) {
        setState(() {
          _busy = false;
          _status = totalFailed > 0
              ? 'No se pudieron abrir $totalFailed imagen${totalFailed == 1 ? '' : 'es'}.'
              : '';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = e.toString();
        });
      }
    }
  }

  Future<void> _moveSticker(int delta) async {
    final i = _selected;
    if (_busy || i == null) return;
    final target = i + delta;
    if (target < 0 || target >= _pack.stickers.length) return;
    try {
      final updated = await RustBridge.moveSticker(_pack.id, i, delta);
      if (mounted) {
        setState(() {
          _pack = updated;
          _selected = target;
          _invalidateExportState();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = e.toString());
    }
  }

  Future<void> _setIcon() async {
    final i = _selected;
    if (_busy || i == null) return;
    try {
      final updated = await RustBridge.setIcon(_pack.id, i);
      if (mounted) {
        setState(() {
          _pack = updated;
          _invalidateExportState();
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = e.toString());
    }
  }

  Future<void> _confirmAndDeleteSticker() async {
    final i = _selected;
    if (_busy || i == null || i >= _pack.stickers.length) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar sticker'),
        content: Text(
          'Se borrará el sticker ${i + 1} y sus ediciones de este paquete. Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      final (updated, iconChanged) = await RustBridge.deleteSticker(_pack.id, i);
      if (mounted) {
        setState(() {
          _pack = updated;
          _selected = null;
          _invalidateExportState();
          _status = iconChanged
              ? 'Eliminaste el icono. Ahora el icono es el primer sticker.'
              : '';
        });
      }
    } catch (e) {
      if (mounted) setState(() => _status = e.toString());
    }
  }

  Future<void> _editSticker(int index) async {
    if (_busy || index < 0 || index >= _pack.stickers.length) return;
    final updated = await Navigator.of(context).push<PackData>(
      MaterialPageRoute<PackData>(
        builder: (_) => EditorScreen(
          packId: _pack.id,
          stickerIndex: index,
          sticker: _pack.stickers[index],
        ),
      ),
    );
    if (updated != null && mounted) {
      final thumbFile = File(RustBridge.thumbPath(updated.stickers[index].id));
      await FileImage(thumbFile).evict();
      setState(() {
        _pack = updated;
        _selected = null;
        _invalidateExportState();
        _thumbEpoch++;
      });
    }
  }

  Future<void> _exportAndAdd() async {
    if (_busy || _pack.pendingMessage != null) return;
    final targetPackId = _pack.id;
    setState(() {
      _busy = true;
      _badIndex = null;
      _selected = null;
      _status = 'Preparando paquete…';
    });
    try {
      final (updated, parts) = await RustBridge.exportPack(targetPackId);
      if (!mounted) return;
      setState(() {
        _pack = updated;
        _parts = parts;
        _busy = false;
      });
      if (parts.length == 1) {
        setState(() => _status = '');
        await _addPart(0);
      } else {
        setState(() {
          _status =
              'La colección se dividió en ${parts.length} paquetes. Desplázate abajo para añadirlos uno por uno.';
        });
      }
    } on RustError catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _badIndex = e.badIndex;
        if (e.badIndex != null) _selected = e.badIndex;
        final hint = e.badIndex != null ? ' Toca el sticker marcado para corregirlo.' : '';
        _status = '${e.message}$hint';
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = e.toString();
        });
      }
    }
  }

  Future<void> _addPart(int index) async {
    if (_busy || index < 0 || index >= _parts.length) return;
    final part = _parts[index];
    setState(() => _busy = true);
    try {
      final (status, message) =
          await PlatformBridge.addToWhatsApp(part.id, part.name);
      final msg = switch (status) {
        'ok' => 'Añadido a WhatsApp',
        'unverified' =>
          'Revisa tu bandeja de stickers en WhatsApp. Si no aparece, vuelve a intentarlo.',
        'none' =>
          'No encontramos una versión compatible de WhatsApp. Tu paquete sigue guardado.',
        'error' => 'WhatsApp no aceptó el paquete: $message',
        _ => '',
      };
      part.status = msg.isEmpty ? 'Pendiente' : msg;

      final allAdded =
          _parts.isNotEmpty && _parts.every((p) => p.status == 'Añadido a WhatsApp');
      if (allAdded) {
        _pack = await RustBridge.whatsappResult(_pack.id, 'ok');
      } else if (status == 'cancel' || status == 'none' || status == 'error') {
        _pack = await RustBridge.whatsappResult(_pack.id, status);
      }
      if (mounted) {
        setState(() {
          _busy = false;
          _status = msg;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = e.toString();
        });
      }
    }
  }

  Widget _thumbImage(StickerData st) {
    final file = File(RustBridge.thumbPath(st.id));
    return Image.file(
      file,
      key: ValueKey('${st.id}-$_thumbEpoch'),
      fit: BoxFit.contain,
      excludeFromSemantics: true,
      errorBuilder: (_, __, ___) => const Icon(Icons.image_outlined),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pending = _pack.pendingMessage;
    final iconSt = _pack.iconSticker;
    final scheme = Theme.of(context).colorScheme;
    final nameLen = _nameCtrl.text.runes.length;
    final authorLen = _authorCtrl.text.runes.length;

    return PopScope(
      canPop: !_busy,
      child: Scaffold(
        appBar: AppBar(
          flexibleSpace: gradientAppBarBg(),
          title: Text(_selected != null ? 'Sticker ${_selected! + 1}' : 'Paquete'),
          actions: [
            if (_selected != null)
              TextButton(
                onPressed: _busy ? null : () => setState(() => _selected = null),
                child: const Text('Listo'),
              ),
          ],
        ),
        body: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Semantics(
                                label: 'Icono del paquete',
                                image: true,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    width: 60,
                                    height: 60,
                                    color: scheme.surfaceContainerHighest,
                                    child: iconSt != null
                                        ? _thumbImage(iconSt)
                                        : const Icon(Icons.image_outlined),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  children: [
                                    TextField(
                                      controller: _nameCtrl,
                                      enabled: !_busy,
                                      textInputAction: TextInputAction.next,
                                      decoration: InputDecoration(
                                        labelText: 'Nombre del paquete',
                                        isDense: true,
                                        errorText: nameLen > nameMax
                                            ? 'Máximo $nameMax caracteres ($nameLen/$nameMax)'
                                            : null,
                                        counterText:
                                            nameLen > 100 && nameLen <= nameMax
                                                ? '$nameLen/$nameMax'
                                                : '',
                                      ),
                                      onChanged: (_) => _onMetaChanged(),
                                    ),
                                    const SizedBox(height: 8),
                                    TextField(
                                      controller: _authorCtrl,
                                      enabled: !_busy,
                                      textInputAction: TextInputAction.done,
                                      decoration: InputDecoration(
                                        labelText: 'Autor',
                                        isDense: true,
                                        errorText: authorLen > nameMax
                                            ? 'Máximo $nameMax caracteres ($authorLen/$nameMax)'
                                            : null,
                                        counterText: authorLen > 100 &&
                                                authorLen <= nameMax
                                            ? '$authorLen/$nameMax'
                                            : '',
                                      ),
                                      onChanged: (_) => _onMetaChanged(),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            onPressed: _busy ? null : _addPhotos,
                            icon: const Icon(Icons.add_photo_alternate_outlined),
                            label: const Text('Añadir fotos, GIFs o videos'),
                          ),
                          if (_pack.stickers.isNotEmpty) ...[
                            const SizedBox(height: 6),
                            Text(
                              _selected == null
                                  ? 'Toca un sticker para editarlo; mantén pulsado para moverlo o borrarlo.'
                                  : 'Modo selección: usa los botones de abajo o toca otro sticker.',
                              style: Theme.of(context)
                                  .textTheme
                                  .bodySmall
                                  ?.copyWith(color: scheme.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  if (_pack.stickers.isEmpty)
                    const SliverFillRemaining(
                      hasScrollBody: false,
                      child: Center(
                        child: Padding(
                          padding: EdgeInsets.all(24),
                          child: Text(
                            'Añade al menos 3 fotos para armar tu paquete.',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
                      sliver: SliverGrid(
                        gridDelegate:
                            const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 8,
                          crossAxisSpacing: 8,
                        ),
                        delegate: SliverChildBuilderDelegate(
                          (context, i) {
                            final st = _pack.stickers[i];
                            final isSelected = i == _selected;
                            final isIcon = i == _pack.icon;
                            final isBad = i == _badIndex;
                            return Semantics(
                              button: true,
                              label: 'Sticker ${i + 1}'
                                  '${isIcon ? ', icono del paquete' : ''}'
                                  '${isBad ? ', con error' : ''}'
                                  '${isSelected ? ', seleccionado' : ''}',
                              hint: _selected == null
                                  ? 'Toca para editar, mantén pulsado para seleccionar'
                                  : 'Toca para seleccionar',
                              child: InkWell(
                                borderRadius: BorderRadius.circular(8),
                                onTap: _busy
                                    ? null
                                    : () {
                                        if (_selected != null) {
                                          setState(() => _selected =
                                              _selected == i ? null : i);
                                        } else {
                                          _editSticker(i);
                                        }
                                      },
                                onLongPress: _busy
                                    ? null
                                    : () => setState(() => _selected = i),
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: scheme.surfaceContainerHighest,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: isBad
                                          ? scheme.error
                                          : isSelected
                                              ? scheme.primary
                                              : Colors.transparent,
                                      width: (isBad || isSelected) ? 3 : 0,
                                    ),
                                  ),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: _thumbImage(st),
                                      ),
                                      if (isIcon)
                                        Positioned(
                                          left: 4,
                                          top: 4,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 6,
                                              vertical: 2,
                                            ),
                                            decoration: BoxDecoration(
                                              color: scheme.primary,
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              'Icono',
                                              style: TextStyle(
                                                color: scheme.onPrimary,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      if (st.animated)
                                        Positioned(
                                          right: 4,
                                          bottom: 4,
                                          child: Container(
                                            padding: const EdgeInsets.all(2),
                                            decoration: BoxDecoration(
                                              color: const Color(0xAA000000),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Icon(
                                              Icons.play_arrow_rounded,
                                              size: 16,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                          childCount: _pack.stickers.length,
                        ),
                      ),
                    ),
                  if (_parts.length > 1)
                    SliverPadding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                      sliver: SliverList(
                        delegate: SliverChildBuilderDelegate(
                          (context, i) => Card(
                            margin: const EdgeInsets.only(bottom: 6),
                            child: ListTile(
                              dense: true,
                              title: Text(
                                _parts[i].name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(_parts[i].status),
                              trailing: FilledButton.tonal(
                                onPressed: _busy ? null : () => _addPart(i),
                                child: const Text('Añadir'),
                              ),
                            ),
                          ),
                          childCount: _parts.length,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Material(
              elevation: 3,
              color: scheme.surface,
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (_busy) ...[
                        const LinearProgressIndicator(),
                        const SizedBox(height: 8),
                      ],
                      if (_selected != null &&
                          _selected! < _pack.stickers.length) ...[
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            FilledButton.tonalIcon(
                              onPressed:
                                  _busy ? null : () => _editSticker(_selected!),
                              icon: const Icon(Icons.edit_outlined, size: 18),
                              label: const Text('Editar'),
                            ),
                            OutlinedButton(
                              onPressed: _busy ? null : _setIcon,
                              child: const Text('Usar como icono'),
                            ),
                            OutlinedButton(
                              onPressed: (_busy || _selected! <= 0)
                                  ? null
                                  : () => _moveSticker(-1),
                              child: const Text('Mover arriba'),
                            ),
                            OutlinedButton(
                              onPressed: (_busy ||
                                      _selected! >= _pack.stickers.length - 1)
                                  ? null
                                  : () => _moveSticker(1),
                              child: const Text('Mover abajo'),
                            ),
                            OutlinedButton.icon(
                              style: OutlinedButton.styleFrom(
                                foregroundColor: scheme.error,
                              ),
                              onPressed:
                                  _busy ? null : _confirmAndDeleteSticker,
                              icon: const Icon(Icons.delete_outline, size: 18),
                              label: const Text('Eliminar'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                      ],
                      if (pending != null) ...[
                        Text(
                          pending,
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 4),
                      ],
                      if (_status.isNotEmpty) ...[
                        Text(
                          _status,
                          style: TextStyle(
                            color: _badIndex != null
                                ? scheme.error
                                : scheme.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      GradientButton(
                        onPressed:
                            (pending == null && !_busy) ? _exportAndAdd : null,
                        child: Text(
                          _busy ? 'Preparando paquete…' : 'Añadir a WhatsApp',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
