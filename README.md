# StickerFree

Crea stickers para WhatsApp a partir de tus fotos, sin anuncios, sin cuenta y sin subir nada a un servidor.

> **Estado: v0.2 (interfaz en Flutter + núcleo en Rust).** Pensada para uso real en Android y preparada para escalar a iOS, stickers animados y recorte automático local.

## Qué hace

- **Mis paquetes:** crear, abrir y eliminar paquetes. Los borradores se guardan localmente con escritura atómica y respaldo automático si el archivo se daña.
- **Detalle del paquete:** nombre y autor libres (hasta 128 caracteres cada uno; un paquete nuevo propone el autor del anterior), añadir fotos con el selector del sistema (conservando transparencia de PNG), elegir icono y reordenar con «Mover arriba / abajo».
- **Editor:**
  - recorte rectangular libre o con proporción fija (1:1, 4:3, 3:4, 3:2, 16:9, 9:16), interactivo en vivo;
  - texto multilínea con ajuste automático, tamaño, posición vertical y color;
  - borde exterior opcional alrededor de la silueta alfa (desactivado por defecto en 0 px);
  - deshacer separado por control;
  - vista previa sobre fondo claro u oscuro.
- **Añadir a WhatsApp:**
  - valida y genera WebP de 512 × 512 px (≤ 100 KB) y un icono PNG de 96 × 96 px (≤ 50 KB) de forma atómica;
  - más de 30 stickers se dividen en paquetes válidos (31 → 28 + 3);
  - solo marca «Añadido» si WhatsApp lo confirma y libera el cupo de exportación si cancelas un paquete nuevo.
- **Ajustes:** «Apoyar el proyecto» (voluntario, sin afectar funciones).

## Estructura

| Carpeta | Contenido |
|---|---|
| `rust/` | Núcleo puro en Rust (`model.rs`, `crop.rs`, `render.rs`, C-FFI): biblioteca, validación, división, composición, borde alfa y exportación WebP |
| `app/` | Interfaz en Flutter (Material 3, `CustomPainter` en GPU y puente `dart:ffi` en `Isolate`) |
| `app/android/` | Pegamento mínimo en Kotlin: `StickerProvider` (`ContentProvider` para WhatsApp) y `MainActivity` (`MethodChannel` para selector de fotos e intento de WhatsApp) |

## Compilar y probar

Requisitos: Rust con target `aarch64-linux-android`, [cargo-ndk](https://github.com/bbqsrc/cargo-ndk), Android SDK + NDK y Flutter.

```sh
./build.sh
adb install app/build/app/outputs/flutter-apk/app-debug.apk
```

Pruebas:

```sh
cd rust && cargo test --lib
cd ../app && flutter analyze && flutter test
```

## Licencias

El código es MIT. La tipografía Noto Sans está bajo la SIL Open Font License 1.1 (`rust/assets/NotoSans-OFL.txt`).
