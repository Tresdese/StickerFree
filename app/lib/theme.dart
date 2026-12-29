import 'package:flutter/material.dart';

/// Gradiente principal (contraste ≥ 4.5:1 con texto blanco en ambos extremos).
const LinearGradient brandGradient = LinearGradient(
  colors: [Color(0xFF6D28D9), Color(0xFF0284C7)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

/// Fondo sutil para AppBar en modo oscuro.
const LinearGradient appBarGradient = LinearGradient(
  colors: [Color(0xFF1A1530), Color(0xFF0F1B2D)],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);

ThemeData buildDarkTheme() {
  const scheme = ColorScheme.dark(
    primary: Color(0xFF8B5CF6),
    onPrimary: Colors.white,
    secondary: Color(0xFF38BDF8),
    onSecondary: Color(0xFF082032),
    surface: Color(0xFF0F121A),
    surfaceContainerHighest: Color(0xFF1C2230),
    outline: Color(0xFF475569),
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFF0B0E14),
    cardTheme: CardThemeData(
      color: const Color(0xFF151924),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0xFF262D3F)),
      ),
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      foregroundColor: Colors.white,
      elevation: 0,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: const Color(0xFF151924),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
      ),
    ),
  );
}

/// Botón principal con gradiente y estado deshabilitado accesible.
class GradientButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;

  const GradientButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: enabled ? brandGradient : null,
        color: enabled ? null : const Color(0xFF272D3D),
        borderRadius: BorderRadius.circular(24),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(24),
          onTap: onPressed,
          child: Padding(
            padding: padding,
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: enabled ? Colors.white : const Color(0xFF94A3B8),
                fontWeight: FontWeight.w600,
              ),
              child: IconTheme.merge(
                data: IconThemeData(
                  color: enabled ? Colors.white : const Color(0xFF94A3B8),
                ),
                child: Center(child: child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Fondo de AppBar con gradiente sutil.
Widget gradientAppBarBg() => const DecoratedBox(
      decoration: BoxDecoration(gradient: appBarGradient),
    );

/// Logo de StickerFree, solo o dentro de una insignia con gradiente.
class AppLogo extends StatelessWidget {
  final double size;
  final bool withBadge;

  const AppLogo({super.key, this.size = 32, this.withBadge = false});

  @override
  Widget build(BuildContext context) {
    final img = Image.asset(
      'assets/logo.png',
      width: withBadge ? size * 0.68 : size,
      height: withBadge ? size * 0.68 : size,
      fit: BoxFit.contain,
      excludeFromSemantics: true,
    );
    if (!withBadge) return img;
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        gradient: brandGradient,
        borderRadius: BorderRadius.circular(size * 0.24),
      ),
      child: img,
    );
  }
}
