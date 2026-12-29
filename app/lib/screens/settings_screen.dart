import 'package:flutter/material.dart';

import '../bridge.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});

  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _busy = false;

  void _showSupport(BuildContext context) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Apoyar el proyecto'),
        content: const Text(
          'Gracias por querer apoyar StickerFree. Donar es voluntario y no cambia ninguna función. '
          'El medio de donación todavía no está definido.',
        ),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cerrar'),
          ),
        ],
      ),
    );
  }

  Future<void> _exportBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final saved = await PlatformBridge.exportBackup();
      if (mounted && saved) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Respaldo guardado correctamente.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo exportar: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _importBackup() async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      final dir = await PlatformBridge.pickBackup();
      if (dir == null || dir.isEmpty) {
        if (mounted) setState(() => _busy = false);
        return;
      }
      final (_, count) = await RustBridge.importBackup(dir);
      if (mounted) {
        final msg = count == 0
            ? 'Todos los paquetes del respaldo ya estaban en tu biblioteca.'
            : 'Se importaron $count paquete${count == 1 ? '' : 's'}.';
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo importar: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: gradientAppBarBg(),
        title: const Text('Ajustes'),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Center(child: AppLogo(size: 72, withBadge: true)),
          const SizedBox(height: 12),
          Text(
            'StickerFree',
            textAlign: TextAlign.center,
            style: Theme.of(context)
                .textTheme
                .titleLarge
                ?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 16),
          const Text(
            'Todas las herramientas de StickerFree son gratuitas: sin anuncios, sin cuenta y sin subir tus fotos.',
            style: TextStyle(fontSize: 15),
          ),
          const Divider(height: 32),
          Text(
            'Respaldo local',
            style: Theme.of(context)
                .textTheme
                .titleMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 6),
          Text(
            'Guarda tus paquetes y stickers en un archivo .zip para recuperarlos si cambias de teléfono o reinstalas la app.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          if (_busy) ...[
            const LinearProgressIndicator(),
            const SizedBox(height: 12),
          ],
          OutlinedButton.icon(
            onPressed: _busy ? null : _exportBackup,
            icon: const Icon(Icons.upload_file_outlined),
            label: const Text('Exportar respaldo (.zip)'),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _importBackup,
            icon: const Icon(Icons.download_outlined),
            label: const Text('Importar respaldo (.zip)'),
          ),
          const Divider(height: 32),
          OutlinedButton.icon(
            onPressed: _busy ? null : () => _showSupport(context),
            icon: const Icon(Icons.favorite_outline),
            label: const Text('Apoyar el proyecto'),
          ),
        ],
      ),
    );
  }
}
