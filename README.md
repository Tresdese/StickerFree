# StickerFree

Crea stickers para WhatsApp a partir de tus fotos, sin anuncios, sin cuenta y sin subir nada a un servidor.

> **Estado: prototipo técnico (v0.1).** Sirve para comprobar si una app Android hecha en Rust puede
> editar stickers y añadirlos a WhatsApp. Todavía no se ha probado en un teléfono real.

## Qué hace

- **Mis paquetes:** crear, abrir y eliminar paquetes. Los borradores se guardan en el teléfono.
- **Detalle del paquete:** nombre y autor libres (hasta 128 caracteres cada uno; un paquete nuevo propone el autor del anterior), añadir fotos con el selector de Android,
  elegir el icono y reordenar con «Mover arriba / abajo». También muestra el requisito pendiente
  («Agrega 2 stickers más…»).
- **Editor:**
  - recorte rectangular, libre o con proporción fija (1:1, 4:3, 3:4, 3:2, 16:9, 9:16): se arrastra el marco
    o una de sus esquinas, y la foto original no se modifica;
  - una línea de texto opcional con tamaño, posición vertical y color;
  - deshacer;
  - vista previa sobre fondo claro u oscuro.
  - No añade bordes. Como WhatsApp exige stickers cuadrados, un recorte que no sea 1:1 se centra y lo que sobra queda transparente.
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

- Probado en un Galaxy S21+ (Android 15): crea un paquete, importa 3 fotos y WhatsApp confirma que lo añadió. Falta comprobar que se envía un sticker en un chat.
- Probar el pincel, el teclado en pantalla y la vista con texto grande en el teléfono.
- Comprobar qué ocurre en WhatsApp al renombrar o cambiar un paquete ya añadido.
- Fuera de esta versión:
  - recorte automático del fondo;
  - girar y voltear;
  - varias tipografías y texto de varias líneas;
  - elegir los emojis de cada sticker;
  - zoom con dos dedos;
  - iPhone;
  - stickers animados.

## Licencias

El código es MIT. La tipografía Noto Sans está bajo la SIL Open Font License 1.1 (`rust/assets/NotoSans-OFL.txt`).
Slint se usa bajo su licencia Royalty-free 2.0.
