//! Composición del sticker a partir de sus capas y exportación para WhatsApp.
use crate::model::{part_name, split_sizes, Library, Pack, Sticker, MAX_EXPORTED};
use ab_glyph::{FontRef, PxScale};
use image::imageops::{self, FilterType};
use image::{GrayImage, Luma, Rgba, RgbaImage};
use imageproc::distance_transform::Norm;
use imageproc::{drawing, morphology};
use std::fs;
use std::path::{Path, PathBuf};

pub const SIZE: u32 = 512;
const MAX_PHOTO: u32 = 1024;
const STICKER_MAX_BYTES: usize = 100 * 1024;
const TRAY_SIZE: u32 = 96;
const TRAY_MAX_BYTES: usize = 50 * 1024;
const MAX_BORDER: u8 = 24;
const FONT: &[u8] = include_bytes!("../assets/NotoSans-ExtraBold.ttf");

fn font() -> FontRef<'static> {
    FontRef::try_from_slice(FONT).expect("fuente incluida válida")
}

fn rgba(c: u32) -> Rgba<u8> {
    Rgba([(c >> 16) as u8, (c >> 8) as u8, c as u8, (c >> 24) as u8])
}

/// Escala y posición de una imagen `w` × `h` encajada y centrada en un cuadrado de lado `target`.
pub fn fit_in(w: f32, h: f32, target: f32) -> (f32, f32, f32) {
    let s = target / w.max(h).max(1.0);
    (s, (SIZE as f32 - w * s) / 2.0, (SIZE as f32 - h * s) / 2.0)
}

/// La imagen encajada en 512 × 512 con margen `pad`; lo que sobra queda transparente.
fn fit_image(img: &RgbaImage, pad: u32) -> RgbaImage {
    let target = (SIZE.saturating_sub(pad * 2)).max(64) as f32;
    let (s, ox, oy) = fit_in(img.width() as f32, img.height() as f32, target);
    let w = (img.width() as f32 * s).round().max(1.0) as u32;
    let h = (img.height() as f32 * s).round().max(1.0) as u32;
    let mut out = RgbaImage::new(SIZE, SIZE);
    imageops::overlay(
        &mut out,
        &imageops::resize(img, w, h, FilterType::Triangle),
        ox.round() as i64,
        oy.round() as i64,
    );
    out
}

/// Añade un borde exterior alrededor de los píxeles visibles (alfa > 127). Solo si `width > 0`.
fn apply_border(img: &RgbaImage, width: u8, color: u32) -> RgbaImage {
    let k = width.min(MAX_BORDER);
    if k == 0 {
        return img.clone();
    }
    let mask = GrayImage::from_fn(SIZE, SIZE, |x, y| {
        Luma([if img.get_pixel(x, y)[3] > 127 { 255 } else { 0 }])
    });
    let dilated = morphology::dilate(&mask, Norm::L2, k);
    let c = rgba(color);
    let mut out = RgbaImage::new(SIZE, SIZE);
    for (p, m) in out.pixels_mut().zip(dilated.pixels()) {
        if m[0] > 0 {
            *p = c;
        }
    }
    imageops::overlay(&mut out, img, 0, 0);
    out
}

/// Sticker final de 512 × 512: la zona recortada, borde opcional (0 = sin borde) y texto multilínea.
pub fn compose(photo: &RgbaImage, st: &Sticker) -> RgbaImage {
    let (pw, ph) = photo.dimensions();
    let c = st.crop.or_full(pw as f32, ph as f32);
    let x = (c.x.round().max(0.0) as u32).min(pw.saturating_sub(1));
    let y = (c.y.round().max(0.0) as u32).min(ph.saturating_sub(1));
    let w = (c.w.round() as u32).clamp(1, pw.saturating_sub(x).max(1));
    let h = (c.h.round() as u32).clamp(1, ph.saturating_sub(y).max(1));
    let cropped = imageops::crop_imm(photo, x, y, w, h).to_image();
    let pad = st.border_width.min(MAX_BORDER) as u32;
    let fitted = fit_image(&cropped, pad);
    let mut out = if pad > 0 {
        apply_border(&fitted, st.border_width, st.border_color)
    } else {
        fitted
    };
    if !st.text.trim().is_empty() {
        draw_text(&mut out, st);
    }
    out
}

/// Divide el texto en líneas respetando `\n` y ajustando el ancho máximo en píxeles.
fn wrap_lines(text: &str, scale: PxScale, font: &FontRef<'_>, max_w: u32) -> Vec<String> {
    let mut lines = Vec::new();
    for raw in text.lines() {
        let mut cur = String::new();
        for word in raw.split_whitespace() {
            let cand = if cur.is_empty() {
                word.to_string()
            } else {
                format!("{cur} {word}")
            };
            if !cur.is_empty() && drawing::text_size(scale, font, &cand).0 > max_w {
                lines.push(cur);
                cur = word.to_string();
            } else {
                cur = cand;
            }
        }
        if !cur.is_empty() {
            lines.push(cur);
        }
    }
    lines
}

/// Dibuja texto multilínea centrado con contorno en el color opuesto, dilatando solo el rectángulo del texto.
fn draw_text(out: &mut RgbaImage, st: &Sticker) {
    let font = font();
    let scale = PxScale::from(st.text_size.clamp(16.0, 140.0));
    let stroke = (st.text_size / 10.0).clamp(2.0, 16.0) as u8;
    let pad = stroke as u32 + 2;
    let max_w = SIZE.saturating_sub(pad * 2 + 16);
    let lines = wrap_lines(&st.text, scale, &font, max_w);
    if lines.is_empty() {
        return;
    }

    let line_metrics: Vec<(String, u32, u32)> = lines
        .into_iter()
        .map(|l| {
            let (tw, th) = drawing::text_size(scale, &font, &l);
            (l, tw, th.max(1))
        })
        .collect();
    let line_gap = (st.text_size * 0.18).round() as u32;
    let block_w = line_metrics
        .iter()
        .map(|(_, w, _)| *w)
        .max()
        .unwrap_or(1)
        .min(SIZE);
    let block_h: u32 = line_metrics.iter().map(|(_, _, h)| *h).sum::<u32>()
        + line_gap * (line_metrics.len().saturating_sub(1) as u32);

    let box_w = (block_w + pad * 2).min(SIZE);
    let box_h = (block_h + pad * 2).min(SIZE);
    let mut m = GrayImage::new(box_w, box_h);

    let mut cy = pad as i32;
    for (line, tw, th) in &line_metrics {
        let lx = (box_w as i32 - *tw as i32) / 2;
        drawing::draw_text_mut(&mut m, Luma([255]), lx, cy, scale, &font, line);
        cy += (*th + line_gap) as i32;
    }

    let c = rgba(st.text_color);
    let light = c[0] as u32 + c[1] as u32 + c[2] as u32 > 382;
    let outline = if light {
        Rgba([0, 0, 0, 255])
    } else {
        Rgba([255, 255, 255, 255])
    };
    let ring = morphology::dilate(&m, Norm::L2, stroke);

    let ox = (SIZE as i32 - box_w as i32) / 2;
    let oy = ((st.text_y * SIZE as f32) as i32 - box_h as i32 / 2)
        .clamp(0, (SIZE.saturating_sub(box_h)) as i32);

    for by in 0..box_h {
        let dy = oy + by as i32;
        if dy < 0 || dy >= SIZE as i32 {
            continue;
        }
        for bx in 0..box_w {
            let dx = ox + bx as i32;
            if dx < 0 || dx >= SIZE as i32 {
                continue;
            }
            let p = out.get_pixel_mut(dx as u32, dy as u32);
            if ring.get_pixel(bx, by)[0] > 0 {
                *p = outline;
            }
            let a = m.get_pixel(bx, by)[0] as u16;
            if a > 0 {
                for i in 0..3 {
                    p[i] = ((c[i] as u16 * a + p[i] as u16 * (255 - a)) / 255) as u8;
                }
                p[3] = p[3].max(a as u8);
            }
        }
    }
}

pub fn load_photo(lib: &Library, st: &Sticker) -> image::ImageResult<RgbaImage> {
    Ok(image::open(lib.photo(&st.id))?.to_rgba8())
}

pub fn render(lib: &Library, st: &Sticker) -> image::ImageResult<RgbaImage> {
    Ok(compose(&load_photo(lib, st)?, st))
}

pub fn save_thumb(lib: &Library, st: &Sticker, img: &RgbaImage) -> image::ImageResult<()> {
    imageops::resize(img, 192, 192, FilterType::Triangle).save(lib.thumb(&st.id))
}

/// Copia una foto elegida a la biblioteca. La foto original no se modifica.
pub fn import_photo(lib: &Library, path: &Path) -> image::ImageResult<Sticker> {
    let mut img = image::open(path)?.to_rgba8();
    if img.width().max(img.height()) > MAX_PHOTO {
        let k = MAX_PHOTO as f32 / img.width().max(img.height()) as f32;
        let (w, h) = (
            (img.width() as f32 * k) as u32,
            (img.height() as f32 * k) as u32,
        );
        img = imageops::resize(&img, w.max(1), h.max(1), FilterType::Triangle);
    }
    let st = Sticker {
        id: crate::model::new_id(),
        ..Sticker::default()
    };
    img.save(lib.photo(&st.id))?;
    save_thumb(lib, &st, &compose(&img, &st))?;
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

/// Genera todas las partes en `.tmp-*` y solo las publica si todas son válidas.
/// Si ocurre un error en cualquier parte, limpia las carpetas temporales y no toca lo ya publicado.
pub fn export(lib: &Library, pack: &Pack) -> Result<Vec<(String, String)>, ExportError> {
    let io = |e: std::io::Error| {
        (
            format!("No se pudo escribir el paquete ({e}). Revisa el espacio libre."),
            None,
        )
    };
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

    let mut staged: Vec<(PathBuf, PathBuf, String, String)> = Vec::new();
    let cleanup = |staged: &[(PathBuf, PathBuf, String, String)]| {
        for (tmp, _, _, _) in staged {
            let _ = fs::remove_dir_all(tmp);
        }
    };

    let mut start = 0;
    for (k, &n) in sizes.iter().enumerate() {
        let id = format!("{prefix}{}", k + 1);
        let name = part_name(&pack.name, k, sizes.len());
        let tmp = dir.join(format!(".tmp-{id}"));
        let _ = fs::remove_dir_all(&tmp);
        if let Err(e) = fs::create_dir_all(&tmp) {
            cleanup(&staged);
            return Err(io(e));
        }
        staged.push((tmp.clone(), dir.join(&id), id.clone(), name.clone()));

        let icon = if (start..start + n).contains(&pack.icon) {
            pack.icon
        } else {
            start
        };
        let mut list = Vec::new();
        for i in start..start + n {
            let bad = |m: String| (format!("Sticker {}: {m}", i + 1), Some(i));
            let img = match render(lib, &pack.stickers[i]) {
                Ok(img) => img,
                Err(e) => {
                    cleanup(&staged);
                    return Err(bad(format!("no se pudo leer ({e})")));
                }
            };
            let Some(data) = encode_webp(&img) else {
                cleanup(&staged);
                return Err(bad(
                    "pesa más de 100 KB incluso comprimido. Simplifícalo.".into()
                ));
            };
            let file = format!("{:02}.webp", i - start + 1);
            if let Err(e) = fs::write(tmp.join(&file), data) {
                cleanup(&staged);
                return Err(io(e));
            }
            // shortcut: un emoji fijo por sticker; dejar elegirlo cuando se pruebe la búsqueda en WhatsApp.
            list.push(serde_json::json!({ "file": file, "emojis": ["🙂"] }));
            if i == icon {
                let Some(tray) = encode_tray(&img) else {
                    cleanup(&staged);
                    return Err(bad("no se pudo generar el icono".into()));
                };
                if let Err(e) = fs::write(tmp.join("tray.png"), tray) {
                    cleanup(&staged);
                    return Err(io(e));
                }
            }
        }
        let meta = serde_json::json!({
            "identifier": id,
            "name": name,
            "publisher": pack.author,
            "tray": "tray.png",
            "version": pack.data_version.to_string(),
            "stickers": list,
        });
        if let Err(e) = fs::write(tmp.join("meta.json"), meta.to_string()) {
            cleanup(&staged);
            return Err(io(e));
        }
        start += n;
    }

    // Todas las partes son válidas: publicar de forma segura.
    let mut parts = Vec::with_capacity(staged.len());
    for (tmp, dst, id, name) in staged {
        let old = dir.join(format!(".old-{id}"));
        let _ = fs::remove_dir_all(&old);
        let had_old = dst.exists() && fs::rename(&dst, &old).is_ok();
        if let Err(e) = fs::rename(&tmp, &dst) {
            if had_old {
                let _ = fs::rename(&old, &dst);
            }
            let _ = fs::remove_dir_all(&tmp);
            return Err(io(e));
        }
        if had_old {
            let _ = fs::remove_dir_all(&old);
        }
        parts.push((id, name));
    }

    // Partes de una exportación anterior que ya no existen.
    for n in names
        .iter()
        .filter(|n| n.starts_with(&prefix) && !parts.iter().any(|(id, _)| id == *n))
    {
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
    use crate::crop::Crop;

    fn temp_lib() -> Library {
        let root =
            std::env::temp_dir().join(format!("stickerfree-test-{}", crate::model::new_id()));
        Library::open(&root).0
    }

    #[test]
    fn compose_crop_border_and_multiline_text() {
        let photo = RgbaImage::from_fn(400, 200, |x, _| {
            if x < 200 {
                Rgba([255, 0, 0, 255])
            } else {
                Rgba([0, 0, 255, 255])
            }
        });
        let st = Sticker {
            crop: Crop {
                x: 200.0,
                y: 0.0,
                w: 200.0,
                h: 200.0,
            },
            ..Sticker::default()
        };
        let out = compose(&photo, &st);
        assert_eq!(out.dimensions(), (SIZE, SIZE));
        assert_eq!(out.get_pixel(256, 256).0, [0, 0, 255, 255]);
        assert_eq!(out.get_pixel(5, 5).0, [0, 0, 255, 255]);

        // Borde opcional: 0 no cambia nada; >0 añade borde blanco en el contorno.
        let with_border = compose(
            &photo,
            &Sticker {
                border_width: 10,
                ..st.clone()
            },
        );
        assert_eq!(with_border.get_pixel(4, 256).0, [255, 255, 255, 255]);

        // Texto largo multilínea sin panic.
        let with_text = compose(
            &photo,
            &Sticker {
                text: "Este es un texto largo que se ajusta en varias líneas".into(),
                ..Sticker::default()
            },
        );
        assert_ne!(with_text, compose(&photo, &Sticker::default()));
    }

    /// RF-05: 31 stickers → dos paquetes válidos, cada sticker una sola vez y en orden.
    #[test]
    fn export_31_in_two_valid_parts_and_atomic_on_error() {
        let mut lib = temp_lib();
        let src = lib.root.join("src.png");
        let mut pack = Pack {
            id: "p".into(),
            name: "Prueba".into(),
            author: "Autora".into(),
            icon: 30,
            ..Pack::default()
        };
        for i in 0..31u8 {
            RgbaImage::from_pixel(64, 64, Rgba([i * 8, 100, 50, 255]))
                .save(&src)
                .unwrap();
            pack.stickers.push(import_photo(&lib, &src).unwrap());
        }
        lib.packs.push(pack.clone());
        let parts = export(&lib, &pack).unwrap();
        assert_eq!(
            parts.iter().map(|p| p.1.as_str()).collect::<Vec<_>>(),
            ["Prueba (1/2)", "Prueba (2/2)"]
        );
        let mut seen = Vec::new();
        for (id, _) in &parts {
            let d = lib.root.join("export").join(id);
            let meta: serde_json::Value =
                serde_json::from_slice(&fs::read(d.join("meta.json")).unwrap()).unwrap();
            for s in meta["stickers"].as_array().unwrap() {
                let bytes = fs::read(d.join(s["file"].as_str().unwrap())).unwrap();
                assert!(bytes.len() <= STICKER_MAX_BYTES && &bytes[8..12] == b"WEBP");
                seen.push(bytes);
            }
            assert!(fs::read(d.join("tray.png")).unwrap().len() <= TRAY_MAX_BYTES);
            assert_eq!(meta["publisher"], "Autora");
        }
        assert_eq!(seen.len(), 31);

        // Si falla el sticker 31 (archivo borrado), no debe sobrescribir p_1 ni dejar .tmp-p_2.
        pack.name = "NombreNuevo".into();
        let _ = fs::remove_file(lib.photo(&pack.stickers[30].id));
        let err = export(&lib, &pack).unwrap_err();
        assert_eq!(err.1, Some(30));
        let meta1: serde_json::Value =
            serde_json::from_slice(&fs::read(lib.root.join("export/p_1/meta.json")).unwrap())
                .unwrap();
        assert_eq!(meta1["name"], "Prueba (1/2)");
        assert!(!lib.root.join("export/.tmp-p_2").exists());

        // Reexportar con menos stickers borra la parte sobrante.
        pack.stickers.truncate(5);
        pack.icon = 0;
        assert_eq!(export(&lib, &pack).unwrap().len(), 1);
        assert!(!lib.root.join("export/p_2").exists());
        let _ = fs::remove_dir_all(&lib.root);
    }

    #[test]
    fn export_respects_max_10_packs_and_remove_frees_slot() {
        let lib = temp_lib();
        let src = lib.root.join("src.png");
        RgbaImage::from_pixel(64, 64, Rgba([20, 140, 200, 255]))
            .save(&src)
            .unwrap();
        let mut stickers = Vec::new();
        for _ in 0..3 {
            stickers.push(import_photo(&lib, &src).unwrap());
        }
        for k in 0..MAX_EXPORTED {
            let p = Pack {
                id: format!("p{k}"),
                name: format!("Pack {k}"),
                author: "Yo".into(),
                stickers: stickers.clone(),
                ..Pack::default()
            };
            assert!(export(&lib, &p).is_ok());
        }
        let extra = Pack {
            id: "extra".into(),
            name: "Extra".into(),
            author: "Yo".into(),
            stickers,
            ..Pack::default()
        };
        assert!(export(&lib, &extra).is_err());
        remove_exports(&lib, "p0");
        assert!(export(&lib, &extra).is_ok());
        let _ = fs::remove_dir_all(&lib.root);
    }
}
