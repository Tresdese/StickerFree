//! Composición del sticker a partir de sus capas y exportación para WhatsApp.
use crate::model::{part_name, split_sizes, Library, Pack, Sticker, MAX_EXPORTED};
use ab_glyph::{FontRef, PxScale};
use image::imageops::{self, FilterType};
use image::{GrayImage, Luma, Rgba, RgbaImage};
use imageproc::distance_transform::Norm;
use imageproc::{drawing, morphology};
use std::fs;
use std::path::Path;

pub const SIZE: u32 = 512;
pub const MAX_PHOTO: u32 = 1024;
const STICKER_MAX_BYTES: usize = 100 * 1024;
const TRAY_SIZE: u32 = 96;
const TRAY_MAX_BYTES: usize = 50 * 1024;
const FONT: &[u8] = include_bytes!("../assets/NotoSans-ExtraBold.ttf");

fn font() -> FontRef<'static> {
    FontRef::try_from_slice(FONT).expect("fuente incluida válida")
}

fn rgba(c: u32) -> Rgba<u8> {
    Rgba([(c >> 16) as u8, (c >> 8) as u8, c as u8, (c >> 24) as u8])
}

/// Escala y posición de la foto dentro del lienzo de 512 px.
pub fn placement(w: u32, h: u32, st: &Sticker) -> (f32, f32, f32) {
    let s = SIZE as f32 / w.max(h) as f32 * st.scale;
    let ox = (SIZE as f32 - w as f32 * s) / 2.0 + st.dx;
    let oy = (SIZE as f32 - h as f32 * s) / 2.0 + st.dy;
    (s, ox, oy)
}

/// Pinta `color` donde `mask` es distinta de cero.
fn paint(out: &mut RgbaImage, mask: &GrayImage, color: Rgba<u8>) {
    for (p, m) in out.pixels_mut().zip(mask.pixels()) {
        if m[0] > 0 {
            *p = color;
        }
    }
}

fn binary_alpha(img: &RgbaImage) -> GrayImage {
    GrayImage::from_fn(img.width(), img.height(), |x, y| {
        Luma([if img.get_pixel(x, y)[3] >= 128 { 255 } else { 0 }])
    })
}

/// Sticker final de 512 × 512 con fondo transparente.
pub fn compose(photo: &RgbaImage, mask: &GrayImage, st: &Sticker) -> RgbaImage {
    let (s, ox, oy) = placement(photo.width(), photo.height(), st);
    let mut cut = photo.clone();
    for (p, m) in cut.pixels_mut().zip(mask.pixels()) {
        p[3] = (p[3] as u16 * m[0] as u16 / 255) as u8;
    }
    let nw = (photo.width() as f32 * s).round().max(1.0) as u32;
    let nh = (photo.height() as f32 * s).round().max(1.0) as u32;
    let scaled = imageops::resize(&cut, nw, nh, FilterType::Triangle);
    let mut layer = RgbaImage::new(SIZE, SIZE);
    imageops::overlay(&mut layer, &scaled, ox.round() as i64, oy.round() as i64);

    let mut out = RgbaImage::new(SIZE, SIZE);
    if st.outline >= 1.0 {
        let border = morphology::dilate(&binary_alpha(&layer), Norm::L2, st.outline.min(255.0) as u8);
        paint(&mut out, &border, rgba(st.outline_color));
    }
    imageops::overlay(&mut out, &layer, 0, 0);
    if !st.text.trim().is_empty() {
        draw_text(&mut out, st);
    }
    out
}

// shortcut: una sola línea y una sola tipografía; añadir saltos de línea y más fuentes tras la prueba con usuarios.
fn draw_text(out: &mut RgbaImage, st: &Sticker) {
    let font = font();
    let scale = PxScale::from(st.text_size);
    let (tw, th) = drawing::text_size(scale, &font, &st.text);
    let x = (SIZE as i32 - tw as i32) / 2;
    let y = ((st.text_y * SIZE as f32) as i32 - th as i32 / 2).clamp(0, (SIZE - th.min(SIZE)) as i32);
    let mut m = GrayImage::new(SIZE, SIZE);
    drawing::draw_text_mut(&mut m, Luma([255]), x, y, scale, &font, &st.text);

    // Contorno del texto en el color opuesto para que se lea sobre cualquier fondo.
    let c = rgba(st.text_color);
    let light = c[0] as u32 + c[1] as u32 + c[2] as u32 > 382;
    let stroke = (st.text_size / 10.0).clamp(2.0, 255.0) as u8;
    let ring = morphology::dilate(&m, Norm::L2, stroke);
    paint(out, &ring, if light { Rgba([0, 0, 0, 255]) } else { Rgba([255, 255, 255, 255]) });
    for (p, a) in out.pixels_mut().zip(m.pixels()) {
        let a = a[0] as u16;
        for i in 0..3 {
            p[i] = ((c[i] as u16 * a + p[i] as u16 * (255 - a)) / 255) as u8;
        }
        p[3] = p[3].max(a as u8);
    }
}

/// Borra o restaura la máscara a lo largo de un trazo dado en coordenadas del lienzo.
pub fn brush(mask: &mut GrayImage, st: &Sticker, from: (f32, f32), to: (f32, f32), radius: f32, restore: bool) {
    let (s, ox, oy) = placement(mask.width(), mask.height(), st);
    let map = |(x, y): (f32, f32)| ((x - ox) / s, (y - oy) / s);
    let (a, b) = (map(from), map(to));
    let r = (radius / s).max(1.0);
    let steps = (((b.0 - a.0).powi(2) + (b.1 - a.1).powi(2)).sqrt() / (r / 2.0)).ceil().max(1.0) as i32;
    let v = Luma([if restore { 255 } else { 0 }]);
    for i in 0..=steps {
        let t = i as f32 / steps as f32;
        let p = ((a.0 + (b.0 - a.0) * t) as i32, (a.1 + (b.1 - a.1) * t) as i32);
        drawing::draw_filled_circle_mut(mask, p, r as i32, v);
    }
}

pub enum Bg {
    Checker,
    Light,
    Dark,
}

/// Fondo solo para mostrar en pantalla; nunca se exporta.
pub fn with_background(img: &RgbaImage, bg: Bg) -> RgbaImage {
    let mut out = RgbaImage::from_fn(img.width(), img.height(), |x, y| match bg {
        Bg::Light => Rgba([245, 245, 245, 255]),
        Bg::Dark => Rgba([30, 30, 30, 255]),
        Bg::Checker if (x / 32 + y / 32) % 2 == 0 => Rgba([255, 255, 255, 255]),
        Bg::Checker => Rgba([220, 220, 220, 255]),
    });
    imageops::overlay(&mut out, img, 0, 0);
    out
}

pub fn load_layers(lib: &Library, st: &Sticker) -> image::ImageResult<(RgbaImage, GrayImage)> {
    Ok((image::open(lib.photo(&st.id))?.to_rgba8(), image::open(lib.mask(&st.id))?.to_luma8()))
}

pub fn render(lib: &Library, st: &Sticker) -> image::ImageResult<RgbaImage> {
    let (photo, mask) = load_layers(lib, st)?;
    Ok(compose(&photo, &mask, st))
}

pub fn save_thumb(lib: &Library, st: &Sticker, img: &RgbaImage) -> image::ImageResult<()> {
    imageops::resize(img, 192, 192, FilterType::Triangle).save(lib.thumb(&st.id))
}

/// Copia una foto elegida a la biblioteca con una máscara completa. La foto original no se modifica.
pub fn import_photo(lib: &Library, path: &Path) -> image::ImageResult<Sticker> {
    let mut img = image::open(path)?.to_rgba8();
    if img.width().max(img.height()) > MAX_PHOTO {
        let k = MAX_PHOTO as f32 / img.width().max(img.height()) as f32;
        let (w, h) = ((img.width() as f32 * k) as u32, (img.height() as f32 * k) as u32);
        img = imageops::resize(&img, w.max(1), h.max(1), FilterType::Triangle);
    }
    let st = Sticker { id: crate::model::new_id(), ..Sticker::default() };
    let mask = GrayImage::from_pixel(img.width(), img.height(), Luma([255]));
    img.save(lib.photo(&st.id))?;
    mask.save(lib.mask(&st.id))?;
    save_thumb(lib, &st, &compose(&img, &mask, &st))?;
    Ok(st)
}

pub fn encode_webp(img: &RgbaImage) -> Option<Vec<u8>> {
    let enc = webp::Encoder::from_rgba(img.as_raw(), img.width(), img.height());
    [90.0, 80.0, 70.0, 60.0, 50.0, 40.0, 30.0, 20.0]
        .into_iter()
        .map(|q| enc.encode(q).to_vec())
        .find(|d| d.len() <= STICKER_MAX_BYTES)
}

fn encode_tray(img: &RgbaImage) -> Option<Vec<u8>> {
    let small = imageops::resize(img, TRAY_SIZE, TRAY_SIZE, FilterType::Triangle);
    let mut buf = std::io::Cursor::new(Vec::new());
    small.write_to(&mut buf, image::ImageFormat::Png).ok()?;
    Some(buf.into_inner()).filter(|b| b.len() <= TRAY_MAX_BYTES)
}

/// Error de exportación con el índice del sticker que lo causó, si se conoce.
pub type ExportError = (String, Option<usize>);

/// Genera los archivos de cada parte en `export/<id>_<n>/`. Cada parte se escribe en
/// un directorio temporal y solo se publica completa. Devuelve (identificador, nombre).
pub fn export(lib: &Library, pack: &Pack) -> Result<Vec<(String, String)>, ExportError> {
    let io = |e: std::io::Error| (format!("No se pudo escribir el paquete ({e}). Revisa el espacio libre."), None);
    let dir = lib.root.join("export");
    fs::create_dir_all(&dir).map_err(io)?;
    let prefix = format!("{}_", pack.id);
    let names: Vec<String> = fs::read_dir(&dir)
        .map_err(io)?
        .filter_map(|e| e.ok()?.file_name().into_string().ok())
        .filter(|n| !n.starts_with('.'))
        .collect();
    let sizes = split_sizes(pack.stickers.len());
    let others = names.iter().filter(|n| !n.starts_with(&prefix)).count();
    if others + sizes.len() > MAX_EXPORTED {
        return Err((
            format!("WhatsApp admite hasta {MAX_EXPORTED} paquetes por app. Elimina otro paquete para añadir este."),
            None,
        ));
    }

    let mut parts = Vec::new();
    let mut start = 0;
    for (k, &n) in sizes.iter().enumerate() {
        let id = format!("{prefix}{}", k + 1);
        let name = part_name(&pack.name, k, sizes.len());
        let tmp = dir.join(format!(".tmp-{id}"));
        let _ = fs::remove_dir_all(&tmp);
        fs::create_dir_all(&tmp).map_err(io)?;

        let icon = if (start..start + n).contains(&pack.icon) { pack.icon } else { start };
        let mut list = Vec::new();
        for i in start..start + n {
            let bad = |m: String| (format!("Sticker {}: {m}", i + 1), Some(i));
            let img = render(lib, &pack.stickers[i]).map_err(|e| bad(format!("no se pudo leer ({e})")))?;
            let data = encode_webp(&img).ok_or_else(|| bad("pesa más de 100 KB incluso comprimido. Simplifícalo.".into()))?;
            let file = format!("{:02}.webp", i - start + 1);
            fs::write(tmp.join(&file), data).map_err(io)?;
            // shortcut: un emoji fijo por sticker; dejar elegirlo cuando se pruebe la búsqueda en WhatsApp.
            list.push(serde_json::json!({ "file": file, "emojis": ["🙂"] }));
            if i == icon {
                let tray = encode_tray(&img).ok_or_else(|| bad("no se pudo generar el icono".into()))?;
                fs::write(tmp.join("tray.png"), tray).map_err(io)?;
            }
        }
        let meta = serde_json::json!({
            "identifier": id,
            "name": name,
            "publisher": "StickerFree",
            "tray": "tray.png",
            "version": pack.data_version.to_string(),
            "stickers": list,
        });
        fs::write(tmp.join("meta.json"), meta.to_string()).map_err(io)?;
        let dst = dir.join(&id);
        let _ = fs::remove_dir_all(&dst);
        fs::rename(&tmp, &dst).map_err(io)?;
        parts.push((id, name));
        start += n;
    }
    // Partes de una exportación anterior que ya no existen.
    for n in names.iter().filter(|n| n.starts_with(&prefix) && !parts.iter().any(|(id, _)| id == *n)) {
        let _ = fs::remove_dir_all(dir.join(n));
    }
    Ok(parts)
}

pub fn remove_exports(lib: &Library, pack_id: &str) {
    let prefix = format!("{pack_id}_");
    if let Ok(rd) = fs::read_dir(lib.root.join("export")) {
        for e in rd.flatten() {
            if e.file_name().to_string_lossy().starts_with(&prefix) {
                let _ = fs::remove_dir_all(e.path());
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_lib() -> Library {
        let root = std::env::temp_dir().join(format!("stickerfree-test-{}", crate::model::new_id()));
        Library::open(&root).0
    }

    #[test]
    fn brush_erase_and_restore() {
        let st = Sticker::default();
        let mut mask = GrayImage::from_pixel(512, 512, Luma([255]));
        brush(&mut mask, &st, (256.0, 256.0), (256.0, 256.0), 20.0, false);
        assert_eq!(mask.get_pixel(256, 256)[0], 0);
        assert_eq!(mask.get_pixel(10, 10)[0], 255);
        brush(&mut mask, &st, (256.0, 256.0), (256.0, 256.0), 20.0, true);
        assert_eq!(mask.get_pixel(256, 256)[0], 255);
    }

    #[test]
    fn compose_respects_mask_and_text() {
        let photo = RgbaImage::from_pixel(400, 400, Rgba([200, 0, 0, 255]));
        let mut mask = GrayImage::from_pixel(400, 400, Luma([255]));
        let st = Sticker { outline: 0.0, ..Sticker::default() };
        brush(&mut mask, &st, (256.0, 256.0), (256.0, 256.0), 30.0, false);
        let out = compose(&photo, &mask, &st);
        assert_eq!(out.dimensions(), (SIZE, SIZE));
        assert_eq!(out.get_pixel(256, 256)[3], 0, "zona borrada transparente");
        assert_eq!(out.get_pixel(100, 100)[3], 255);
        let with_text = compose(&photo, &mask, &Sticker { text: "Hola ñ".into(), ..st });
        assert_ne!(with_text, out);
    }

    /// RF-05: 31 stickers → dos paquetes válidos, cada sticker una sola vez y en orden.
    #[test]
    fn export_31_in_two_valid_parts() {
        let mut lib = temp_lib();
        let src = lib.root.join("src.png");
        let mut pack = Pack { id: "p".into(), name: "Prueba".into(), icon: 30, ..Pack::default() };
        for i in 0..31u8 {
            RgbaImage::from_pixel(64, 64, Rgba([i * 8, 100, 50, 255])).save(&src).unwrap();
            pack.stickers.push(import_photo(&lib, &src).unwrap());
        }
        lib.packs.push(pack.clone());
        let parts = export(&lib, &pack).unwrap();
        assert_eq!(parts.iter().map(|p| p.1.as_str()).collect::<Vec<_>>(), ["Prueba (1/2)", "Prueba (2/2)"]);
        let mut seen = Vec::new();
        for (id, _) in &parts {
            let d = lib.root.join("export").join(id);
            let meta: serde_json::Value = serde_json::from_slice(&fs::read(d.join("meta.json")).unwrap()).unwrap();
            for s in meta["stickers"].as_array().unwrap() {
                let bytes = fs::read(d.join(s["file"].as_str().unwrap())).unwrap();
                assert!(bytes.len() <= STICKER_MAX_BYTES && &bytes[8..12] == b"WEBP");
                seen.push(bytes);
            }
            assert!(fs::read(d.join("tray.png")).unwrap().len() <= TRAY_MAX_BYTES);
        }
        assert_eq!(seen.len(), 31);
        // Cada sticker tiene un color distinto: el orden exportado debe coincidir con el original.
        for (i, w) in seen.iter().enumerate() {
            let img = image::load_from_memory(w).unwrap().to_rgba8();
            let r = img.get_pixel(256, 256)[0] as i32;
            assert!((r - i as i32 * 8).abs() <= 4, "sticker {i} fuera de orden (rojo {r})");
        }
        // Reexportar con menos stickers borra la parte sobrante.
        pack.stickers.truncate(5);
        pack.icon = 0;
        assert_eq!(export(&lib, &pack).unwrap().len(), 1);
        assert!(!lib.root.join("export/p_2").exists());
        let _ = fs::remove_dir_all(&lib.root);
    }
}
