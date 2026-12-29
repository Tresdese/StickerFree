import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../theme.dart';

/// Paso previo para videos largos (>6 s): permite elegir qué ventana de 0.5–6.0 s extraer.
class VideoTrimDialog extends StatefulWidget {
  final PendingVideo video;

  const VideoTrimDialog({super.key, required this.video});

  @override
  State<VideoTrimDialog> createState() => _VideoTrimDialogState();
}

class _VideoTrimDialogState extends State<VideoTrimDialog> {
  late int _startMs;
  late int _endMs;
  Uint8List? _previewBytes;
  Timer? _debounce;
  bool _extracting = false;
  bool _cancelled = false;

  @override
  void initState() {
    super.initState();
    _startMs = 0;
    _endMs = math.min(maxAnimMs, widget.video.durationMs);
    _loadFrame(0);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    super.dispose();
  }

  Future<void> _loadFrame(int timeMs) async {
    final bytes = await PlatformBridge.videoFrame(widget.video.path, timeMs);
    if (mounted && bytes != null) {
      setState(() => _previewBytes = bytes);
    }
  }

  void _onChanged(RangeValues values) {
    final dur = widget.video.durationMs;
    final minLen = math.min(minAnimMs, dur);
    final maxLen = math.min(maxAnimMs, dur);

    int start = values.start.round().clamp(0, dur);
    int end = values.end.round().clamp(0, dur);

    final startMoved = (start - _startMs).abs() >= (end - _endMs).abs();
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

    setState(() {
      _startMs = start;
      _endMs = end;
    });

    final focusMs = startMoved ? start : end;
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 90), () {
      _loadFrame(focusMs);
    });
  }

  Future<void> _confirm() async {
    if (_extracting) return;
    setState(() => _extracting = true);
    final outPath =
        await PlatformBridge.extractVideo(widget.video.path, _startMs, _endMs);
    if (mounted && !_cancelled) Navigator.of(context).pop(outPath);
  }

  Future<void> _cancel() async {
    if (_cancelled) return;
    _cancelled = true;
    if (_extracting) {
      await PlatformBridge.cancelVideoExtract();
    } else {
      await PlatformBridge.deleteTempFile(widget.video.path);
    }
    if (mounted) Navigator.of(context).pop(null);
  }

  String _fmt(int ms) {
    final totalSec = ms / 1000.0;
    if (totalSec < 60) return '${totalSec.toStringAsFixed(1)}s';
    final min = totalSec ~/ 60;
    final sec = (totalSec % 60).toStringAsFixed(1).padLeft(4, '0');
    return '$min:$sec';
  }

  @override
  Widget build(BuildContext context) {
    final durSec = ((_endMs - _startMs) / 1000).toStringAsFixed(1);
    final totalStr = _fmt(widget.video.durationMs);

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (!didPop) await _cancel();
      },
      child: AlertDialog(
        title: const Text('Recortar video'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'El video dura $totalStr. Elige hasta 6.0 s para convertir a sticker animado.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  height: 180,
                  color: Theme.of(context).colorScheme.surfaceContainerHighest,
                  alignment: Alignment.center,
                  child: _previewBytes != null
                      ? Image.memory(
                          _previewBytes!,
                          gaplessPlayback: true,
                          fit: BoxFit.contain,
                        )
                      : const CircularProgressIndicator(),
                ),
              ),
              const SizedBox(height: 12),
              Text(
                '${_fmt(_startMs)} – ${_fmt(_endMs)} ($durSec s)',
                textAlign: TextAlign.center,
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
              RangeSlider(
                min: 0,
                max: widget.video.durationMs.toDouble(),
                values: RangeValues(_startMs.toDouble(), _endMs.toDouble()),
                onChanged: _extracting ? null : _onChanged,
              ),
              if (_extracting) ...[
                const SizedBox(height: 8),
                const LinearProgressIndicator(),
                const SizedBox(height: 6),
                const Text(
                  'Extrayendo fotogramas…',
                  textAlign: TextAlign.center,
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _cancel,
            child: const Text('Cancelar'),
          ),
          GradientButton(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            onPressed: _extracting ? null : _confirm,
            child: Text(_extracting ? 'Procesando…' : 'Usar fragmento'),
          ),
        ],
      ),
    );
  }
}
