import 'dart:io';

import 'package:flutter/material.dart';

import '../bridge.dart';
import '../models.dart';
import '../theme.dart';
import 'pack_detail_screen.dart';
import 'settings_screen.dart';

class PacksScreen extends StatefulWidget {
  final List<PackData> initialPacks;
  final String? initialWarning;

  const PacksScreen({
    super.key,
    required this.initialPacks,
    this.initialWarning,
  });

  @override
  State<PacksScreen> createState() => _PacksScreenState();
}

class _PacksScreenState extends State<PacksScreen> {
  late List<PackData> _packs;
  String? _warning;
  int _epoch = 0;

  @override
  void initState() {
    super.initState();
    _packs = List.of(widget.initialPacks);
    _warning = widget.initialWarning;
  }

  Future<void> _reload() async {
    try {
      final packs = await RustBridge.listPacks();
      if (mounted) {
        setState(() {
          _packs = packs;
          _epoch++;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _warning = e.toString());
    }
  }

  Future<void> _createPack() async {
    try {
      final pack = await RustBridge.createPack();
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(builder: (_) => PackDetailScreen(pack: pack)),
      );
      await _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Future<void> _openPack(PackData pack) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => PackDetailScreen(pack: pack)),
    );
    await _reload();
  }

  Future<void> _deletePack(PackData pack) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Eliminar paquete'),
        content: Text(
          'Se borrará «${pack.displayName}» y sus ${pack.stickers.length} stickers de este teléfono. '
          'Si lo añadiste a WhatsApp, quítalo también desde la bandeja de stickers de WhatsApp.',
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
    if (ok != true) return;
    try {
      final packs = await RustBridge.deletePack(pack.id);
      if (mounted) {
        setState(() {
          _packs = packs;
          _epoch++;
        });
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString())),
        );
      }
    }
  }

  Widget _buildIcon(PackData pack) {
    final st = pack.iconSticker;
    return ClipRRect(
      borderRadius: BorderRadius.circular(8),
      child: Container(
        width: 56,
        height: 56,
        color: Theme.of(context).colorScheme.surfaceContainerHighest,
        child: st != null
            ? Image.file(
                File(RustBridge.thumbPath(st.id)),
                key: ValueKey('${st.id}-$_epoch'),
                fit: BoxFit.contain,
                excludeFromSemantics: true,
                errorBuilder: (_, __, ___) =>
                    const Icon(Icons.collections_outlined),
              )
            : const Icon(Icons.collections_outlined),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: gradientAppBarBg(),
        title: const Row(
          children: [
            AppLogo(size: 28),
            SizedBox(width: 10),
            Text('Mis paquetes'),
          ],
        ),
        actions: [
          IconButton(
            tooltip: 'Ajustes',
            icon: const Icon(Icons.settings_outlined),
            onPressed: () async {
              await Navigator.of(context).push(
                MaterialPageRoute<void>(builder: (_) => const SettingsScreen()),
              );
              await _reload();
            },
          ),
        ],
      ),
      body: Column(
        children: [
          if (_warning != null && _warning!.isNotEmpty)
            MaterialBanner(
              content: Text(_warning!),
              actions: [
                TextButton(
                  onPressed: () => setState(() => _warning = null),
                  child: const Text('Cerrar'),
                ),
              ],
            ),
          Expanded(
            child: _packs.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const AppLogo(size: 88, withBadge: true),
                          const SizedBox(height: 16),
                          const Text(
                            'Todavía no tienes paquetes.',
                            style: TextStyle(fontSize: 16),
                            textAlign: TextAlign.center,
                          ),
                          const SizedBox(height: 16),
                          GradientButton(
                            onPressed: _createPack,
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.add),
                                SizedBox(width: 8),
                                Text('Crear paquete'),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView.separated(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 96),
                    itemCount: _packs.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, i) {
                      final p = _packs[i];
                      return Card(
                        margin: EdgeInsets.zero,
                        child: ListTile(
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 6,
                          ),
                          leading: _buildIcon(p),
                          title: Text(
                            p.displayName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${p.stickers.length} stickers · ${p.statusLabel}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          trailing: PopupMenuButton<String>(
                            tooltip: 'Opciones del paquete',
                            onSelected: (value) {
                              if (value == 'delete') _deletePack(p);
                            },
                            itemBuilder: (_) => const [
                              PopupMenuItem(
                                value: 'delete',
                                child: Text('Eliminar paquete'),
                              ),
                            ],
                          ),
                          onTap: () => _openPack(p),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
      floatingActionButton: _packs.isEmpty
          ? null
          : DecoratedBox(
              decoration: BoxDecoration(
                gradient: brandGradient,
                borderRadius: BorderRadius.circular(16),
                boxShadow: const [
                  BoxShadow(
                    color: Color(0x66000000),
                    blurRadius: 12,
                    offset: Offset(0, 4),
                  ),
                ],
              ),
              child: FloatingActionButton.extended(
                backgroundColor: Colors.transparent,
                foregroundColor: Colors.white,
                elevation: 0,
                onPressed: _createPack,
                icon: const Icon(Icons.add),
                label: const Text('Crear paquete'),
              ),
            ),
    );
  }
}
