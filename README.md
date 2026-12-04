# StickerFree

Crea stickers para WhatsApp a partir de tus fotos, sin anuncios, sin cuenta y sin subir nada a un servidor.

> **Estado: prototipo técnico (v0.1).** Sirve para comprobar si una app Android hecha en Rust puede
> editar stickers y añadirlos a WhatsApp. Todavía no se ha probado en un teléfono real.

## Qué hace

- **Mis paquetes:** crear, abrir y eliminar paquetes. Los borradores se guardan en el teléfono.
- **Detalle del paquete:** nombre libre (hasta 128 caracteres), añadir fotos con el selector de Android,
  elegir el icono y reordenar con «Mover arriba / abajo». También muestra el requisito pendiente
  («Agrega 2 stickers más…»).
- **Editor:**
  - pincel para borrar y restaurar sin alterar la foto original;
  - mover y escalar la foto;
  - borde exterior (grosor y color, o sin borde);
  - una línea de texto con tamaño, posición, color y contorno automático;
  - deshacer;
  - vista previa sobre fondo claro u oscuro.
- **Añadir a WhatsApp:**
  - valida y genera WebP de 512 × 512 px (≤ 100 KB) y un icono PNG de 96 × 96 px (≤ 50 KB);
  - más de 30 stickers se dividen en paquetes válidos (31 → 28 + 3);
  - solo dice «Añadido» si WhatsApp lo confirma.
- **Ajustes:** «Apoyar el proyecto». Es voluntario y no cambia nada. El medio de donación está por definir.

## Estructura

| Carpeta | Contenido |
|---|---|
| `rust/` | Toda la app: interfaz (Slint), editor, guardado local y exportación |
| `rust/src/model.rs` | Biblioteca, validación y división en paquetes |
| `rust/src/render.rs` | Máscara, borde, texto, WebP y exportación |
| `rust/src/android.rs` | Enlace JNI con la actividad |
| `android/` | Proyecto Gradle con el mínimo en Kotlin que Android exige: el `ContentProvider` que lee WhatsApp y el selector de fotos |

## Compilar

Requisitos: Rust con el target `aarch64-linux-android`, [cargo-ndk](https://github.com/bbqsrc/cargo-ndk),
Android SDK (plataforma 35 y build-tools 35), **NDK 30** (la Skia precompilada de Slint necesita su libc++) y JDK 17–21.

```sh
export ANDROID_HOME=$HOME/Android/Sdk
export ANDROID_NDK_HOME=$ANDROID_HOME/ndk/30.0.16248370
export JAVA_HOME=/ruta/al/jdk-21
echo "sdk.dir=$ANDROID_HOME" > android/local.properties
./build.sh
adb install android/app/build/outputs/apk/debug/app-debug.apk
```

Pruebas y versión de escritorio (sin WhatsApp):

```sh
cd rust
cargo test --lib
STICKERFREE_PICK=/ruta/foto1.jpg:/ruta/foto2.png cargo run
```

## Pendiente

- Probado en un Galaxy S21+ (Android 15): abre, crea paquetes, guarda el nombre y muestra el teclado. Falta: añadir un paquete de 3 stickers y enviar uno en un chat.
- Probar el pincel, el teclado en pantalla y la vista con texto grande en el teléfono.
- Comprobar qué ocurre en WhatsApp al renombrar o cambiar un paquete ya añadido.
- Fuera de esta versión:
  - recorte automático;
  - varias tipografías y texto de varias líneas;
  - elegir los emojis de cada sticker;
  - zoom con dos dedos;
  - iPhone;
  - stickers animados.

## Licencias

El código es MIT. La tipografía Noto Sans está bajo la SIL Open Font License 1.1 (`rust/assets/NotoSans-OFL.txt`).
Slint se usa bajo su licencia Royalty-free 2.0.
