import 'package:flutter/material.dart';

import '../theme.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        flexibleSpace: gradientAppBarBg(),
        title: const Text('Ajustes'),
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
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
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () => _showSupport(context),
              icon: const Icon(Icons.favorite_outline),
              label: const Text('Apoyar el proyecto'),
            ),
          ],
        ),
      ),
    );
  }
}
