import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../theme.dart';

enum _UndoControl { crop, ratio, trim, text, textSize, textY, textColor, borderW, borderC }

class EditorScreen extends StatefulWidget {
  final String packId;
  final int stickerIndex;
  final StickerData sticker;

  const EditorScreen({
    super.key,
    required this.packId,
    required this.stickerIndex,
    required this.sticker,
  });

  @override
  State<EditorScreen> createState() => _EditorScreenState();
}

class _EditorScreenState extends State<EditorScreen> {
  static const int _undoLimit = 20;

  final List<(ui.Image, int)> _frames = [];
  final List<int> _frameStarts = [];
  late final ValueNotifier<int> _frameIdx;
  Timer? _playTimer;

  late final ValueNotifier<StickerData> _stNotifier;
  late final ValueNotifier<double> _borderSlider;
  late final Listenable _canvasRepaint;
  late TextEditingController _textCtrl;
  final List<StickerData> _undo = [];
  _UndoControl? _lastControl;
  bool _dirty = false;
  bool _saving = false;
  int _tab = 0; // 0 Recorte, 1 Texto, 2 Previa
  int _ratioIndex = 0;
  bool? _darkBg;

  CropHandle? _dragHandle;
  Offset? _dragStartPhoto;
  CropData? _dragStartCrop;

  StickerData get _st => _stNotifier.value;
  ui.Image? get _currentPhoto =>
      _frames.isEmpty ? null : _frames[_frameIdx.value.clamp(0, _frames.length - 1)].$1;

  @override
  void initState() {
    super.initState();
    _stNotifier = ValueNotifier(widget.sticker);
    _borderSlider = ValueNotifier(widget.sticker.borderWidth.toDouble());
    _frameIdx = ValueNotifier(0);
    _canvasRepaint = Listenable.merge([_stNotifier, _frameIdx]);
    _textCtrl = TextEditingController(text: widget.sticker.text);
    _loadMedia();
  }

  @override
  void dispose() {
    _playTimer?.cancel();
    _stNotifier.dispose();
    _borderSlider.dispose();
    _frameIdx.dispose();
    _textCtrl.dispose();
    for (final (img, _) in _frames) {
      img.dispose();
    }
    super.dispose();
  }

  Future<void> _loadMedia() async {
    try {
      final bytes = await File(RustBridge.mediaPath(_st)).readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final count = math.max(1, codec.frameCount);
      final loaded = <(ui.Image, int)>[];
      int acc = 0;
      final starts = <int>[];
      for (int i = 0; i < count; i++) {
        final f = await codec.getNextFrame();
        final dur = f.duration.inMilliseconds.clamp(20, 2000);
        starts.add(acc);
        acc += dur;
        loaded.add((f.image, dur));
      }
      codec.dispose();
      if (!mounted) {
        for (final (img, _) in loaded) {
          img.dispose();
        }
        return;
      }
      _frames.addAll(loaded);
      _frameStarts.addAll(starts);
      final first = loaded.first.$1;
      var updated = _st.copyWith(
        crop: _st.crop.orFull(first.width.toDouble(), first.height.toDouble()),
      );
      if (updated.animated && updated.durationMs <= 0 && acc > 0) {
        updated = updated.copyWith(
          durationMs: acc,
          trimStartMs: 0,
          trimEndMs: math.min(acc, maxAnimMs),
        );
      }
      _stNotifier.value = updated;
      setState(() {});
      if (_frames.length > 1) _startPlayback();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo abrir el sticker: $e')),
        );
        Navigator.of(context).pop();
      }
    }
  }

  int _firstFrameInTrim() {
    final (startMs, _) = _st.trimRange();
    for (int i = 0; i < _frameStarts.length; i++) {
      if (_frameStarts[i] + _frames[i].$2 > startMs) return i;
    }
    return 0;
  }

  void _startPlayback() {
    _playTimer?.cancel();
    if (_frames.length <= 1) return;
    _frameIdx.value = _firstFrameInTrim();
    _scheduleNextFrame();
  }

  void _scheduleNextFrame() {
    if (!mounted || _frames.length <= 1) return;
    final idx = _frameIdx.value.clamp(0, _frames.length - 1);
    final delay = _frames[idx].$2;
    _playTimer = Timer(Duration(milliseconds: delay), () {
      if (!mounted || _frames.length <= 1) return;
      final (_, endMs) = _st.trimRange();
      int next = idx + 1;
      if (next >= _frames.length ||
          (endMs > 0 && _frameStarts[next] >= endMs)) {
        next = _firstFrameInTrim();
      }
      _frameIdx.value = next;
      _scheduleNextFrame();
    });
  }

  void _pushUndo(_UndoControl control, {bool alwaysNew = false}) {
    final wasEmpty = _undo.isEmpty;
    if (alwaysNew || _lastControl != control) {
      _undo.add(_st);
      if (_undo.length > _undoLimit) _undo.removeAt(0);
      _lastControl = control;
    }
    _dirty = true;
    if (wasEmpty && mounted) setState(() {});
  }

  void _doUndo() {
    if (_undo.isEmpty) return;
    final prev = _undo.removeLast();
    _lastControl = null;
    _stNotifier.value = prev;
    _borderSlider.value = prev.borderWidth.toDouble();
    _textCtrl.value = TextEditingValue(
      text: prev.text,
      selection: TextSelection.collapsed(offset: prev.text.length),
    );
    if (_undo.isEmpty) _dirty = false;
    setState(() {});
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final updatedPack =
          await RustBridge.saveSticker(widget.packId, widget.stickerIndex, _st);
      if (mounted) Navigator.of(context).pop(updatedPack);
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo guardar el sticker: $e')),
        );
      }
    }
  }

  Future<bool> _confirmExit() async {
    if (!_dirty) return true;
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Cambios sin guardar'),
        content: const Text('Tienes cambios sin guardar en este sticker.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('continue'),
            child: const Text('Seguir editando'),
          ),
          TextButton(
            onPressed: () => Navigator.of(ctx).pop('discard'),
            child: const Text('Descartar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop('save'),
            child: const Text('Guardar'),
          ),
        ],
      ),
    );
    if (choice == 'save') {
      await _save();
      return false;
    }
    return choice == 'discard';
  }

  (double, double, double) _fitPhoto(double canvasSide) {
    final img = _currentPhoto!;
    final pw = img.width.toDouble();
    final ph = img.height.toDouble();
    final s = canvasSide / math.max(pw, ph);
    return (s, (canvasSide - pw * s) / 2, (canvasSide - ph * s) / 2);
  }

  void _onPanStart(DragStartDetails d, double canvasSide) {
    if (_tab != 0 || _currentPhoto == null) return;
    final (s, ox, oy) = _fitPhoto(canvasSide);
    final px = (d.localPosition.dx - ox) / s;
    final py = (d.localPosition.dy - oy) / s;
    final handle = _st.crop.hit(px, py, (canvasSide * 0.1) / s);
    if (handle != null) {
      _pushUndo(_UndoControl.crop, alwaysNew: true);
      _dragHandle = handle;
      _dragStartPhoto = Offset(px, py);
      _dragStartCrop = _st.crop;
    }
  }

  void _onPanUpdate(DragUpdateDetails d, double canvasSide) {
    if (_dragHandle == null || _currentPhoto == null) return;
    final (s, ox, oy) = _fitPhoto(canvasSide);
    final px = (d.localPosition.dx - ox) / s;
    final py = (d.localPosition.dy - oy) / s;
    final delta = Offset(px - _dragStartPhoto!.dx, py - _dragStartPhoto!.dy);
    _stNotifier.value = _st.copyWith(
      crop: _dragStartCrop!.drag(
        _dragHandle!,
        delta.dx,
        delta.dy,
        cropRatios[_ratioIndex].$2,
        _currentPhoto!.width.toDouble(),
        _currentPhoto!.height.toDouble(),
      ),
    );
  }

  void _onPanEnd(DragEndDetails _) {
    _dragHandle = null;
    _dragStartPhoto = null;
    _dragStartCrop = null;
  }

  Widget _colorRow(int current, ValueChanged<int> onPick) {
    final scheme = Theme.of(context).colorScheme;
    return Wrap(
      spacing: 10,
      runSpacing: 8,
      children: [
        for (int i = 0; i < stickerColors.length; i++)
          Builder(
            builder: (context) {
              final hex = stickerColors[i];
              final selected = hex == current;
              final c = Color(hex);
              final isLight = (c.r + c.g + c.b) > 1.5;
              return Semantics(
                button: true,
                selected: selected,
                label: '${stickerColorNames[i]}${selected ? ', elegido' : ''}',
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => onPick(hex),
                  child: Container(
                    width: 48,
                    height: 48,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: c,
                      border: Border.all(
                        color: selected ? scheme.primary : scheme.outline,
                        width: selected ? 3.5 : 1.5,
                      ),
                    ),
                    child: selected
                        ? Icon(
                            Icons.check,
                            size: 22,
                            color: isLight ? Colors.black : Colors.white,
                          )
                        : null,
                  ),
                ),
              );
            },
          ),
      ],
    );
  }

  bool _isDarkPreview(BuildContext context) =>
      _darkBg ?? (MediaQuery.platformBrightnessOf(context) == Brightness.dark);

  Widget _buildCanvas(double canvasSide) {
    final dark = _isDarkPreview(context);
    return Center(
      child: RepaintBoundary(
        child: Semantics(
          label: 'Lienzo del sticker',
          image: true,
          child: GestureDetector(
            onPanStart: (d) => _onPanStart(d, canvasSide),
            onPanUpdate: (d) => _onPanUpdate(d, canvasSide),
            onPanEnd: _onPanEnd,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: canvasSide,
                height: canvasSide,
                child: CustomPaint(
                  painter: _tab == 0
                      ? _CropPainter(
                          () => _currentPhoto!,
                          _stNotifier,
                          _canvasRepaint,
                        )
                      : _StickerPreviewPainter(
                          photoGetter: () => _currentPhoto!,
                          stNotifier: _stNotifier,
                          repaint: _canvasRepaint,
                          bg: _tab == 2
                              ? (dark ? _PreviewBg.dark : _PreviewBg.light)
                              : _PreviewBg.checker,
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTabs() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12),
      child: SegmentedButton<int>(
        segments: const [
          ButtonSegment(value: 0, label: Text('Recorte')),
          ButtonSegment(value: 1, label: Text('Texto')),
          ButtonSegment(value: 2, label: Text('Previa')),
        ],
        selected: {_tab},
        onSelectionChanged: (s) => setState(() => _tab = s.first),
      ),
    );
  }

  void _onTrimChanged(RangeValues values) {
    final dur = _st.durationMs;
    if (dur <= minAnimMs) return;
    final (oldStart, oldEnd) = _st.trimRange();
    final minLen = math.min(minAnimMs, dur);
    final maxLen = math.min(maxAnimMs, dur);

    int start = values.start.round().clamp(0, dur);
    int end = values.end.round().clamp(0, dur);

    final startMoved = (start - oldStart).abs() >= (end - oldEnd).abs();
    if (end - start > maxLen) {
      if (startMoved) {
        end = (start + maxLen).clamp(0, dur);
      } else {
        start = (end - maxLen).clamp(0, dur);
      }
    }
    if (end - start < minLen) {
      if (startMoved) {
        start = (end - minLen).clamp(0, dur);
      } else {
        end = (start + minLen).clamp(0, dur);
      }
    }

    _pushUndo(_UndoControl.trim);
    _stNotifier.value = _st.copyWith(trimStartMs: start, trimEndMs: end);
    _frameIdx.value = _firstFrameInTrim();
  }

  @override
  Widget build(BuildContext context) {
    final keyboardOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (await _confirmExit() && mounted) {
          Navigator.of(context).pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          flexibleSpace: gradientAppBarBg(),
          leading: IconButton(
            tooltip: 'Cerrar',
            icon: const Icon(Icons.close),
            onPressed: () async {
              if (await _confirmExit() && mounted) {
                Navigator.of(context).pop();
              }
            },
          ),
          title: const Text('Editor'),
          actions: [
            IconButton(
              tooltip: 'Deshacer',
              icon: const Icon(Icons.undo),
              onPressed: _undo.isEmpty || _saving ? null : _doUndo,
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: GradientButton(
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                onPressed: _currentPhoto == null || _saving ? null : _save,
                child: Text(_saving ? 'Guardando…' : 'Guardar'),
              ),
            ),
          ],
        ),
        body: _currentPhoto == null
            ? const Center(child: CircularProgressIndicator())
            : LayoutBuilder(
                builder: (context, constraints) {
                  final compact = constraints.maxHeight < 360 || keyboardOpen;
                  final targetH =
                      constraints.maxHeight * (compact ? 0.34 : 0.42);
                  final canvasSide = math.min(
                    constraints.maxWidth - 24,
                    targetH.clamp(120.0, 360.0),
                  );

                  if (constraints.maxHeight < 360) {
                    return SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(0, 8, 0, 24),
                      child: Column(
                        children: [
                          _buildCanvas(canvasSide),
                          const SizedBox(height: 8),
                          _buildTabs(),
                          const SizedBox(height: 8),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: _buildTabControls(),
                          ),
                        ],
                      ),
                    );
                  }

                  return Column(
                    children: [
                      const SizedBox(height: 8),
                      _buildCanvas(canvasSide),
                      const SizedBox(height: 8),
                      _buildTabs(),
                      const SizedBox(height: 8),
                      Expanded(
                        child: SingleChildScrollView(
                          padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                          child: _buildTabControls(),
                        ),
                      ),
                    ],
                  );
                },
              ),
      ),
    );
  }

  Widget _buildTabControls() {
    if (_tab == 0) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_st.animated && _st.durationMs > minAnimMs)
            ValueListenableBuilder<StickerData>(
              valueListenable: _stNotifier,
              builder: (context, st, _) {
                final (s, e) = st.trimRange();
                final durSec = ((e - s) / 1000).toStringAsFixed(1);
                final startSec = (s / 1000).toStringAsFixed(1);
                final endSec = (e / 1000).toStringAsFixed(1);
                final maxSec =
                    (math.min(maxAnimMs, st.durationMs) / 1000).toStringAsFixed(1);
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Duración: ${startSec}s – ${endSec}s (${durSec}s · máx ${maxSec}s)',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                    RangeSlider(
                      min: 0,
                      max: st.durationMs.toDouble(),
                      values: RangeValues(s.toDouble(), e.toDouble()),
                      onChanged: _onTrimChanged,
                    ),
                    const Divider(height: 20),
                  ],
                );
              },
            ),
          const Text(
            'Arrastra el marco para moverlo o una esquina para cambiar su tamaño.',
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (int i = 0; i < cropRatios.length; i++)
                ChoiceChip(
                  label: Text(cropRatios[i].$1),
                  selected: _ratioIndex == i,
                  onSelected: (_) {
                    _pushUndo(_UndoControl.ratio, alwaysNew: true);
                    _stNotifier.value = _st.copyWith(
                      crop: _st.crop.withRatio(
                        cropRatios[i].$2,
                        _currentPhoto!.width.toDouble(),
                        _currentPhoto!.height.toDouble(),
                      ),
                    );
                    setState(() => _ratioIndex = i);
                  },
                ),
              ActionChip(
                label: const Text('Restablecer'),
                onPressed: () {
                  _pushUndo(_UndoControl.ratio, alwaysNew: true);
                  _stNotifier.value = _st.copyWith(
                    crop: CropData.full(
                      _currentPhoto!.width.toDouble(),
                      _currentPhoto!.height.toDouble(),
                    ),
                  );
                  setState(() => _ratioIndex = 0);
                },
              ),
            ],
          ),
        ],
      );
    }

    if (_tab == 1) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          TextField(
            controller: _textCtrl,
            maxLines: 3,
            minLines: 1,
            decoration: const InputDecoration(
              labelText: 'Texto del sticker',
              hintText: 'Escribe un texto (admite varias líneas)',
              border: OutlineInputBorder(),
            ),
            onChanged: (v) {
              _pushUndo(_UndoControl.text);
              _stNotifier.value = _st.copyWith(text: v);
            },
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<StickerData>(
            valueListenable: _stNotifier,
            builder: (context, st, _) {
              final posPct = (st.textY * 100).round();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Tamaño del texto (${st.textSize.round()})'),
                  Slider(
                    min: 20,
                    max: 140,
                    semanticFormatterCallback: (v) => 'Tamaño ${v.round()}',
                    value: st.textSize.clamp(20, 140),
                    onChanged: (v) {
                      _pushUndo(_UndoControl.textSize);
                      _stNotifier.value = st.copyWith(textSize: v);
                    },
                  ),
                  Text('Posición vertical ($posPct%)'),
                  Slider(
                    min: 0.05,
                    max: 0.95,
                    semanticFormatterCallback: (v) =>
                        'Posición ${(v * 100).round()}%',
                    value: st.textY.clamp(0.05, 0.95),
                    onChanged: (v) {
                      _pushUndo(_UndoControl.textY);
                      _stNotifier.value = st.copyWith(textY: v);
                    },
                  ),
                  const Text('Color del texto'),
                  const SizedBox(height: 6),
                  _colorRow(st.textColor, (c) {
                    _pushUndo(_UndoControl.textColor, alwaysNew: true);
                    _stNotifier.value = st.copyWith(textColor: c);
                  }),
                  const Divider(height: 28),
                  ValueListenableBuilder<double>(
                    valueListenable: _borderSlider,
                    builder: (context, bVal, _) {
                      final bw = bVal.round();
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            bw == 0
                                ? 'Borde exterior: desactivado'
                                : 'Borde exterior: $bw px',
                          ),
                          Slider(
                            min: 0,
                            max: 24,
                            semanticFormatterCallback: (v) => v.round() == 0
                                ? 'Sin borde'
                                : 'Borde ${v.round()} píxeles',
                            value: bVal.clamp(0, 24),
                            onChanged: (v) {
                              _pushUndo(_UndoControl.borderW);
                              _borderSlider.value = v;
                              final nextW = v.round();
                              if (nextW != st.borderWidth) {
                                _stNotifier.value =
                                    st.copyWith(borderWidth: nextW);
                              }
                            },
                          ),
                        ],
                      );
                    },
                  ),
                  if (st.borderWidth > 0) ...[
                    const Text('Color del borde'),
                    const SizedBox(height: 6),
                    _colorRow(st.borderColor, (c) {
                      _pushUndo(_UndoControl.borderC, alwaysNew: true);
                      _stNotifier.value = st.copyWith(borderColor: c);
                    }),
                  ],
                ],
              );
            },
          ),
        ],
      );
    }

    final dark = _isDarkPreview(context);
    final stickerSide =
        (MediaQuery.sizeOf(context).width * 0.35).clamp(125.0, 156.0);
    final chatBg = dark ? const Color(0xFF0B141A) : const Color(0xFFECE5DD);
    final bubbleBg =
        dark ? const Color(0xFF202C33) : const Color(0xFFFFFFFF);
    final bubbleText =
        dark ? const Color(0xFFE9EDEF) : const Color(0xFF111B21);
    final metaText =
        dark ? const Color(0xFF8696A0) : const Color(0xFF667781);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment(value: false, label: Text('Fondo claro')),
            ButtonSegment(value: true, label: Text('Fondo oscuro')),
          ],
          selected: {dark},
          onSelectionChanged: (s) => setState(() => _darkBg = s.first),
        ),
        const SizedBox(height: 12),
        const Text('Así se verá en un chat:'),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: chatBg,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Theme.of(context).colorScheme.outline),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: bubbleBg,
                    borderRadius: const BorderRadius.only(
                      topLeft: Radius.circular(4),
                      topRight: Radius.circular(12),
                      bottomLeft: Radius.circular(12),
                      bottomRight: Radius.circular(12),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(
                        'Jajaja no puede ser',
                        style: TextStyle(color: bubbleText, fontSize: 15),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        '12:34',
                        style: TextStyle(color: metaText, fontSize: 11),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerRight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    RepaintBoundary(
                      child: SizedBox(
                        width: stickerSide,
                        height: stickerSide,
                        child: CustomPaint(
                          painter: _StickerPreviewPainter(
                            photoGetter: () => _currentPhoto!,
                            stNotifier: _stNotifier,
                            repaint: _canvasRepaint,
                            bg: _PreviewBg.transparent,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 6,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: dark
                            ? const Color(0xAA202C33)
                            : const Color(0xBBFFFFFF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            '12:34',
                            style: TextStyle(color: metaText, fontSize: 11),
                          ),
                          const SizedBox(width: 3),
                          const Icon(
                            Icons.done_all,
                            size: 14,
                            color: Color(0xFF53BDEB),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        const Text(
          'El fondo solo sirve para la vista previa; el sticker se exporta transparente.',
        ),
      ],
    );
  }
}

enum _PreviewBg { checker, light, dark, transparent }

void _paintBackground(Canvas canvas, Size size, _PreviewBg bg) {
  if (bg == _PreviewBg.transparent) return;
  if (bg == _PreviewBg.light) {
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFFECE5DD));
    return;
  }
  if (bg == _PreviewBg.dark) {
    canvas.drawRect(
        Offset.zero & size, Paint()..color = const Color(0xFF0B141A));
    return;
  }
  final cell = size.width / 16;
  final light = Paint()..color = Colors.white;
  final grey = Paint()..color = const Color(0xFFDCDCDC);
  for (int y = 0; y < 16; y++) {
    for (int x = 0; x < 16; x++) {
      canvas.drawRect(
        Rect.fromLTWH(x * cell, y * cell, cell, cell),
        (x + y) % 2 == 0 ? light : grey,
      );
    }
  }
}

class _CropPainter extends CustomPainter {
  final ui.Image Function() photoGetter;
  final ValueNotifier<StickerData> stNotifier;

  _CropPainter(this.photoGetter, this.stNotifier, Listenable repaint)
      : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final photo = photoGetter();
    final crop = stNotifier.value.crop;
    _paintBackground(canvas, size, _PreviewBg.checker);
    final pw = photo.width.toDouble();
    final ph = photo.height.toDouble();
    final s = size.width / math.max(pw, ph);
    final ox = (size.width - pw * s) / 2;
    final oy = (size.height - ph * s) / 2;

    canvas.drawImageRect(
      photo,
      Rect.fromLTWH(0, 0, pw, ph),
      Rect.fromLTWH(ox, oy, pw * s, ph * s),
      Paint()..filterQuality = FilterQuality.low,
    );

    final rect = Rect.fromLTWH(
      ox + crop.x * s,
      oy + crop.y * s,
      crop.w * s,
      crop.h * s,
    );
    final dim = Paint()..color = const Color(0x99000000);
    final path = Path()
      ..addRect(Offset.zero & size)
      ..addRect(rect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(path, dim);

    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2;
    canvas.drawRect(rect, border);

    final corner = Paint()
      ..color = Colors.white
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.square;
    const len = 18.0;
    for (final (cx, cy, dx, dy) in [
      (rect.left, rect.top, 1.0, 1.0),
      (rect.right, rect.top, -1.0, 1.0),
      (rect.left, rect.bottom, 1.0, -1.0),
      (rect.right, rect.bottom, -1.0, -1.0),
    ]) {
      canvas.drawLine(Offset(cx, cy), Offset(cx + dx * len, cy), corner);
      canvas.drawLine(Offset(cx, cy), Offset(cx, cy + dy * len), corner);
    }
  }

  @override
  bool shouldRepaint(_CropPainter old) => old.stNotifier != stNotifier;
}

class _StickerPreviewPainter extends CustomPainter {
  final ui.Image Function() photoGetter;
  final ValueNotifier<StickerData> stNotifier;
  final _PreviewBg bg;

  _StickerPreviewPainter({
    required this.photoGetter,
    required this.stNotifier,
    required Listenable repaint,
    required this.bg,
  }) : super(repaint: repaint);

  @override
  void paint(Canvas canvas, Size size) {
    final photo = photoGetter();
    final st = stNotifier.value;
    _paintBackground(canvas, size, bg);
    final pw = photo.width.toDouble();
    final ph = photo.height.toDouble();
    final c = st.crop.orFull(pw, ph);
    final src = Rect.fromLTWH(c.x, c.y, c.w, c.h);

    final scale512 = size.width / 512.0;
    final padPx = st.borderWidth.clamp(0, 24) * scale512;
    final target = math.max(16.0, size.width - padPx * 2);
    final fit = target / math.max(c.w, c.h);
    final dw = c.w * fit;
    final dh = c.h * fit;
    final dst = Rect.fromLTWH(
      (size.width - dw) / 2,
      (size.height - dh) / 2,
      dw,
      dh,
    );

    if (st.borderWidth > 0) {
      final bPaint = Paint()
        ..colorFilter = ColorFilter.mode(Color(st.borderColor), BlendMode.srcIn)
        ..filterQuality = FilterQuality.none;
      for (int a = 0; a < 8; a++) {
        final rad = a * math.pi / 4;
        final off = Offset(math.cos(rad) * padPx, math.sin(rad) * padPx);
        canvas.drawImageRect(photo, src, dst.shift(off), bPaint);
      }
    }

    canvas.drawImageRect(
      photo,
      src,
      dst,
      Paint()..filterQuality = FilterQuality.low,
    );

    if (st.text.trim().isNotEmpty) {
      final fontSize = st.textSize.clamp(16.0, 140.0) * scale512;
      final stroke = (st.textSize / 10.0).clamp(2.0, 16.0) * scale512 * 1.4;
      final color = Color(st.textColor);
      final light = (color.r + color.g + color.b) > 1.5;
      final outlineColor = light ? Colors.black : Colors.white;
      final maxW = math.max(16.0, size.width - 32 * scale512);

      final outlinePainter = TextPainter(
        text: TextSpan(
          text: st.text,
          style: TextStyle(
            fontFamily: 'StickerFont',
            fontWeight: FontWeight.w800,
            fontSize: fontSize,
            height: 1.15,
            foreground: Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = stroke
              ..strokeJoin = StrokeJoin.round
              ..color = outlineColor,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: maxW);

      final fillPainter = TextPainter(
        text: TextSpan(
          text: st.text,
          style: TextStyle(
            fontFamily: 'StickerFont',
            fontWeight: FontWeight.w800,
            fontSize: fontSize,
            height: 1.15,
            color: color,
          ),
        ),
        textDirection: TextDirection.ltr,
        textAlign: TextAlign.center,
      )..layout(maxWidth: maxW);

      final x = (size.width - fillPainter.width) / 2;
      final y = (st.textY * size.height - fillPainter.height / 2)
          .clamp(0.0, math.max(0.0, size.height - fillPainter.height))
          .toDouble();
      outlinePainter.paint(canvas, Offset(x, y));
      fillPainter.paint(canvas, Offset(x, y));
    }
  }

  @override
  bool shouldRepaint(_StickerPreviewPainter old) =>
      old.stNotifier != stNotifier || old.bg != bg;
}
