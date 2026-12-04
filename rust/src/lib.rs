pub mod crop;
pub mod model;
pub mod render;

#[cfg(target_os = "android")]
mod android;
#[cfg(target_os = "android")]
use android as platform;

/// En escritorio no hay selector de Android ni WhatsApp: sirve para probar la interfaz.
#[cfg(not(target_os = "android"))]
mod platform {
    /// Fotos de prueba: rutas separadas por `:` en STICKERFREE_PICK.
    pub fn pick_photos() {
        let paths: Vec<String> = std::env::var("STICKERFREE_PICK")
            .map(|v| v.split(':').filter(|s| !s.is_empty()).map(String::from).collect())
            .unwrap_or_default();
        let _ = slint::invoke_from_event_loop(move || crate::on_photos(paths));
    }
    pub fn add_to_whatsapp(_id: &str, _name: &str) {
        let _ = slint::invoke_from_event_loop(|| crate::on_whatsapp("none".into(), String::new()));
    }
}

slint::include_modules!();

use image::RgbaImage;
use model::{Library, Pack, Sticker};
use slint::{ComponentHandle, Image, ModelRc, Rgba8Pixel, SharedPixelBuffer, VecModel};
use std::cell::RefCell;
use std::path::{Path, PathBuf};

const COLORS: [u32; 6] = [0xffffffff, 0xff000000, 0xffffd400, 0xffe53935, 0xff1e88e5, 0xff43a047];
const UNDO_LIMIT: usize = 20;

struct Editor {
    idx: usize,
    photo: RgbaImage,
    /// Foto encajada sobre cuadros, para no recalcularla en cada fotograma.
    base: RgbaImage,
    st: Sticker,
    undo: Vec<Sticker>,
    dirty: bool,
    /// Varios cambios seguidos de controles cuentan como un solo paso de deshacer.
    burst: bool,
    /// Arrastre en curso: qué se arrastra, dónde empezó (píxeles de la foto) y el recorte inicial.
    drag: Option<(crop::Handle, (f32, f32), crop::Crop)>,
}

struct App {
    ui: AppWindow,
    lib: Library,
    cur: usize,
    sel: Option<usize>,
    bad: Option<usize>,
    ed: Option<Editor>,
    parts: Vec<(String, String, String)>, // id, nombre, estado
    adding: Option<usize>,
    delete: Option<usize>,
    redraw_queued: bool,
}

thread_local! {
    static APP: RefCell<Option<App>> = const { RefCell::new(None) };
}

fn with(f: impl FnOnce(&mut App)) {
    APP.with(|a| {
        if let Some(app) = a.borrow_mut().as_mut() {
            f(app)
        }
    })
}

fn to_image(img: &RgbaImage) -> Image {
    Image::from_rgba8(SharedPixelBuffer::<Rgba8Pixel>::clone_from_slice(img.as_raw(), img.width(), img.height()))
}

fn color_index(c: u32) -> i32 {
    COLORS.iter().position(|x| *x == c).unwrap_or(0) as i32
}

pub(crate) fn on_photos(paths: Vec<String>) {
    with(|a| a.photos_picked(paths));
}

/// Botón «Atrás» de Android: cierra el diálogo abierto o vuelve a la pantalla anterior.
#[cfg(target_os = "android")]
pub(crate) fn on_back() {
    with(|a| {
        let ui = &a.ui;
        if ui.get_confirm_text() != "" {
            a.delete = None;
            ui.set_confirm_text("".into());
        } else if ui.get_show_exit() {
            ui.set_show_exit(false);
        } else if ui.get_show_support() {
            ui.set_show_support(false);
        } else {
            match ui.get_screen() {
                2 => a.exit_editor(false),
                1 | 3 => a.back(),
                _ => platform::to_background(),
            }
        }
    });
}

pub(crate) fn on_whatsapp(status: String, message: String) {
    with(|a| a.whatsapp_result(&status, &message));
}

impl App {
    fn pack(&mut self) -> &mut Pack {
        &mut self.lib.packs[self.cur]
    }

    fn save(&mut self) {
        if let Err(e) = self.lib.save() {
            self.ui.set_status(format!("No se pudieron guardar los cambios: {e}").into());
        }
    }

    fn thumb(&self, st: &Sticker) -> Image {
        image::open(self.lib.thumb(&st.id)).map(|i| to_image(&i.to_rgba8())).unwrap_or_default()
    }

    fn icon_of(&self, p: &Pack) -> Image {
        p.stickers.get(p.icon).map(|s| self.thumb(s)).unwrap_or_default()
    }

    fn refresh_list(&self) {
        let rows: Vec<PackRow> = self
            .lib
            .packs
            .iter()
            .map(|p| PackRow {
                name: if p.name.trim().is_empty() { "Borrador sin nombre".into() } else { p.name.clone().into() },
                detail: format!("{} stickers · {}", p.stickers.len(), p.status()).into(),
                icon: self.icon_of(p),
            })
            .collect();
        self.ui.set_packs(ModelRc::new(VecModel::from(rows)));
    }

    fn refresh_pack(&self) {
        let p = &self.lib.packs[self.cur];
        let thumbs: Vec<Thumb> = p
            .stickers
            .iter()
            .enumerate()
            .map(|(i, s)| Thumb { img: self.thumb(s), is_icon: i == p.icon, bad: Some(i) == self.bad })
            .collect();
        self.ui.set_stickers(ModelRc::new(VecModel::from(thumbs)));
        self.ui.set_pack_icon(self.icon_of(p));
        self.ui.set_selected(self.sel.map_or(-1, |s| s as i32));
        self.ui.set_pending(p.pending().unwrap_or_default().into());
        let parts: Vec<Part> = if self.parts.len() > 1 {
            self.parts.iter().map(|(_, n, s)| Part { name: n.into(), status: s.into() }).collect()
        } else {
            Vec::new()
        };
        self.ui.set_parts(ModelRc::new(VecModel::from(parts)));
    }

    /// Cualquier cambio local invalida la exportación anterior.
    fn touched(&mut self) {
        self.pack().dirty = true;
        self.parts.clear();
        self.bad = None;
        self.save();
    }

    fn show_pack(&mut self, i: usize) {
        self.cur = i;
        self.sel = None;
        self.bad = None;
        self.parts.clear();
        self.ui.set_status("".into());
        self.ui.set_pack_name(self.lib.packs[i].name.clone().into());
        self.ui.set_pack_author(self.lib.packs[i].author.clone().into());
        self.refresh_pack();
        self.ui.set_screen(1);
    }

    fn create_pack(&mut self) {
        // Se propone el autor del último paquete para no tener que escribirlo cada vez.
        let author = self.lib.packs.last().map(|p| p.author.clone()).unwrap_or_default();
        self.lib.packs.push(Pack { id: model::new_id(), author, ..Pack::default() });
        self.save();
        self.show_pack(self.lib.packs.len() - 1);
    }

    fn ask_delete(&mut self, i: usize) {
        let p = &self.lib.packs[i];
        let name = if p.name.trim().is_empty() { "Borrador sin nombre" } else { &p.name };
        // shortcut: el texto sobre la copia de WhatsApp se basa en la documentación, no en una prueba en un teléfono.
        let msg = format!(
            "Se borrará «{name}» y sus {} stickers de este teléfono. Si lo añadiste a WhatsApp, quítalo también desde la bandeja de stickers de WhatsApp.",
            p.stickers.len()
        );
        self.delete = Some(i);
        self.ui.set_confirm_text(msg.into());
    }

    fn confirm_delete(&mut self) {
        if let Some(i) = self.delete.take() {
            let p = self.lib.packs.remove(i);
            for s in &p.stickers {
                self.lib.remove_sticker_files(&s.id);
            }
            render::remove_exports(&self.lib, &p.id);
            self.save();
            self.refresh_list();
        }
        self.ui.set_confirm_text("".into());
    }

    fn set_author(&mut self, author: String) {
        self.pack().author = author;
        self.after_text_edit();
    }

    fn rename(&mut self, name: String) {
        self.pack().name = name;
        self.after_text_edit();
    }

    /// Tras escribir en un campo no se refresca todo: reasignar el texto movería el cursor.
    fn after_text_edit(&mut self) {
        self.touched();
        let pending = self.lib.packs[self.cur].pending().unwrap_or_default();
        self.ui.set_pending(pending.into());
        self.ui.set_parts(ModelRc::default());
    }

    fn photos_picked(&mut self, paths: Vec<String>) {
        if paths.is_empty() || self.lib.packs.get(self.cur).is_none() {
            return;
        }
        let import_dir = self.lib.root.join("import");
        let mut failed = 0;
        for path in paths.iter().map(Path::new) {
            match render::import_photo(&self.lib, path) {
                Ok(st) => self.pack().stickers.push(st),
                Err(_) => failed += 1,
            }
            // Solo se borran las copias temporales que hizo la app, nunca la foto original.
            if path.starts_with(&import_dir) {
                let _ = std::fs::remove_file(path);
            }
        }
        self.touched();
        if failed > 0 {
            self.ui.set_status(format!("No se pudieron abrir {failed} imágenes.").into());
        }
        self.refresh_pack();
    }

    fn move_sticker(&mut self, delta: i32) {
        let Some(i) = self.sel else { return };
        let j = i as i32 + delta;
        let p = self.pack();
        if j < 0 || j as usize >= p.stickers.len() {
            return;
        }
        let j = j as usize;
        p.stickers.swap(i, j);
        if p.icon == i {
            p.icon = j;
        } else if p.icon == j {
            p.icon = i;
        }
        self.sel = Some(j);
        self.touched();
        self.refresh_pack();
    }

    fn set_icon(&mut self) {
        if let Some(i) = self.sel {
            self.pack().icon = i;
            self.touched();
            self.refresh_pack();
        }
    }

    fn delete_sticker(&mut self) {
        let Some(i) = self.sel.take() else { return };
        let p = self.pack();
        let st = p.stickers.remove(i);
        let icon_changed = p.icon == i;
        if icon_changed {
            p.icon = 0;
        } else if p.icon > i {
            p.icon -= 1;
        }
        self.lib.remove_sticker_files(&st.id);
        self.touched();
        let msg = if icon_changed && !self.lib.packs[self.cur].stickers.is_empty() {
            "Eliminaste el icono. Ahora el icono es el primer sticker."
        } else {
            ""
        };
        self.ui.set_status(msg.into());
        self.refresh_pack();
    }

    // ---------- Editor ----------

    fn open_editor(&mut self) {
        let Some(idx) = self.sel else { return };
        let mut st = self.lib.packs[self.cur].stickers[idx].clone();
        match render::load_photo(&self.lib, &st) {
            Ok(photo) => {
                st.crop = st.crop.or_full(photo.width() as f32, photo.height() as f32);
                let base = render::crop_base(&photo);
                self.ed = Some(Editor { idx, photo, base, st, undo: Vec::new(), dirty: false, burst: false, drag: None });
                self.push_props();
                self.ui.set_tab(0);
                self.ui.set_ratio(0);
                self.ui.set_screen(2);
                self.redraw();
            }
            Err(e) => self.ui.set_status(format!("No se pudo abrir el sticker: {e}").into()),
        }
    }

    fn push_props(&self) {
        let Some(e) = &self.ed else { return };
        let (ui, st) = (&self.ui, &e.st);
        ui.set_text(st.text.clone().into());
        ui.set_text_size(st.text_size);
        ui.set_text_y(st.text_y);
        ui.set_text_color(color_index(st.text_color));
    }

    fn snapshot(e: &mut Editor) {
        e.undo.push(e.st.clone());
        if e.undo.len() > UNDO_LIMIT {
            e.undo.remove(0);
        }
        e.dirty = true;
    }

    fn param_changed(&mut self) {
        let ui = &self.ui;
        let Some(e) = &mut self.ed else { return };
        if !e.burst {
            Self::snapshot(e);
            e.burst = true;
        }
        e.st.text = ui.get_text().into();
        e.st.text_size = ui.get_text_size();
        e.st.text_y = ui.get_text_y();
        e.st.text_color = COLORS[ui.get_text_color().clamp(0, COLORS.len() as i32 - 1) as usize];
        self.request_redraw();
    }

    fn ratio(&self) -> Option<f32> {
        crop::RATIOS[self.ui.get_ratio().clamp(0, crop::RATIOS.len() as i32 - 1) as usize]
    }

    /// Botón de proporción: ajusta el recorte a la proporción elegida.
    fn ratio_picked(&mut self) {
        let r = self.ratio();
        let Some(e) = &mut self.ed else { return };
        Self::snapshot(e);
        e.burst = false;
        let (w, h) = (e.photo.width() as f32, e.photo.height() as f32);
        e.st.crop = e.st.crop.with_ratio(r, w, h);
        self.redraw();
    }

    fn reset_crop(&mut self) {
        let Some(e) = &mut self.ed else { return };
        Self::snapshot(e);
        e.burst = false;
        e.st.crop = crop::Crop::full(e.photo.width() as f32, e.photo.height() as f32);
        self.ui.set_ratio(0);
        self.redraw();
    }

    fn redraw(&self) {
        let Some(e) = &self.ed else { return };
        let (w, h) = (e.photo.width() as f32, e.photo.height() as f32);
        let img = match (self.ui.get_tab(), self.ui.get_dark_bg()) {
            (0, _) => render::crop_view(&e.base, w, h, e.st.crop),
            (2, dark) => render::with_background(
                &render::compose(&e.photo, &e.st),
                if dark { render::Bg::Dark } else { render::Bg::Light },
            ),
            _ => render::with_background(&render::compose(&e.photo, &e.st), render::Bg::Checker),
        };
        self.ui.set_canvas(to_image(&img));
        self.ui.set_can_undo(!e.undo.is_empty());
    }

    /// Dedo sobre el lienzo (coordenadas de 0 a 512). Solo actúa en la pestaña «Recorte».
    fn stroke(&mut self, x: f32, y: f32, start: bool) {
        if self.ui.get_tab() != 0 {
            return;
        }
        let r = self.ratio();
        let Some(e) = &mut self.ed else { return };
        let (w, h) = (e.photo.width() as f32, e.photo.height() as f32);
        let (s, ox, oy) = render::fit(w, h);
        let p = ((x - ox) / s, (y - oy) / s);
        if start {
            // Margen de toque de las esquinas: 48 px del lienzo, sea cual sea el tamaño de la foto.
            e.drag = e.st.crop.hit(p, 48.0 / s).map(|hnd| (hnd, p, e.st.crop));
            if e.drag.is_some() {
                Self::snapshot(e);
                e.burst = false;
            }
            return;
        }
        let Some((hnd, p0, c0)) = e.drag else { return };
        e.st.crop = c0.drag(hnd, (p.0 - p0.0, p.1 - p0.1), r, w, h);
        self.request_redraw();
    }

    /// Los dedos y los controles generan más eventos de los que se pueden dibujar:
    /// se aplican todos, pero se redibuja como mucho una vez por fotograma.
    fn request_redraw(&mut self) {
        if !self.redraw_queued {
            self.redraw_queued = true;
            slint::Timer::single_shot(std::time::Duration::from_millis(16), || {
                with(|a| {
                    a.redraw_queued = false;
                    a.redraw();
                })
            });
        }
    }

    fn undo(&mut self) {
        let Some(e) = &mut self.ed else { return };
        if let Some(st) = e.undo.pop() {
            e.st = st;
            e.burst = false;
        }
        self.push_props();
        self.redraw();
    }

    fn save_sticker(&mut self) {
        self.ui.set_show_exit(false);
        let Some(e) = self.ed.take() else { return };
        if let Err(err) = render::save_thumb(&self.lib, &e.st, &render::compose(&e.photo, &e.st)) {
            // Se conserva el editor abierto para no perder el trabajo.
            self.ui.set_status(format!("No se pudo guardar el sticker: {err}").into());
            self.ed = Some(e);
            return;
        }
        self.pack().stickers[e.idx] = e.st;
        self.touched();
        self.refresh_pack();
        self.ui.set_screen(1);
    }

    fn exit_editor(&mut self, discard: bool) {
        if self.ed.as_ref().is_some_and(|e| e.dirty) && !discard {
            self.ui.set_show_exit(true);
            return;
        }
        self.ed = None;
        self.ui.set_show_exit(false);
        self.ui.set_screen(1);
    }

    // ---------- Exportación ----------

    fn add_whatsapp(&mut self) {
        if self.lib.packs[self.cur].pending().is_some() || self.ui.get_busy() {
            return;
        }
        self.pack().data_version += 1;
        self.save();
        self.bad = None;
        self.ui.set_busy(true);
        self.ui.set_status("Preparando paquete…".into());
        let pack = self.lib.packs[self.cur].clone();
        let lib = Library { root: self.lib.root.clone(), packs: Vec::new() };
        let cur = self.cur;
        std::thread::spawn(move || {
            let res = render::export(&lib, &pack);
            let _ = slint::invoke_from_event_loop(move || with(|a| a.export_done(cur, res)));
        });
    }

    fn export_done(&mut self, cur: usize, res: Result<Vec<(String, String)>, render::ExportError>) {
        self.ui.set_busy(false);
        if cur != self.cur {
            return;
        }
        match res {
            Ok(parts) => {
                let n = parts.len();
                self.parts = parts.into_iter().map(|(id, name)| (id, name, "Pendiente".into())).collect();
                if n == 1 {
                    self.ui.set_status("".into());
                    self.add_part(0);
                } else {
                    self.ui.set_status(
                        format!("La colección se dividió en {n} paquetes. Añádelos a WhatsApp uno por uno.").into(),
                    );
                }
            }
            Err((msg, idx)) => {
                self.bad = idx;
                self.sel = idx;
                let hint = if idx.is_some() { " Toca «Editar sticker» para corregirlo." } else { "" };
                self.ui.set_status(format!("{msg}{hint}").into());
            }
        }
        self.refresh_pack();
    }

    fn add_part(&mut self, i: usize) {
        if let Some((id, name, _)) = self.parts.get(i) {
            self.adding = Some(i);
            platform::add_to_whatsapp(id, name);
        }
    }

    fn whatsapp_result(&mut self, status: &str, message: &str) {
        let Some(i) = self.adding.take() else { return };
        let msg = match status {
            "ok" => "Añadido a WhatsApp".to_string(),
            "unverified" => "Revisa tu bandeja de stickers en WhatsApp. Si no aparece, vuelve a intentarlo.".into(),
            "none" => "No encontramos una versión compatible de WhatsApp. Tu paquete sigue guardado.".into(),
            "error" => format!("WhatsApp no aceptó el paquete: {message}"),
            _ => String::new(), // Cancelado: el paquete sigue igual.
        };
        if let Some(part) = self.parts.get_mut(i) {
            part.2 = if msg.is_empty() { "Pendiente".into() } else { msg.clone() };
        }
        if status == "ok" && self.parts.iter().all(|p| p.2 == "Añadido a WhatsApp") {
            let p = self.pack();
            p.added = true;
            p.dirty = false;
            self.save();
        }
        self.ui.set_status(msg.into());
        self.refresh_pack();
    }

    fn back(&mut self) {
        self.ui.set_status("".into());
        self.ui.set_show_support(false);
        self.refresh_list();
        self.ui.set_screen(0);
    }
}

/// Punto de entrada común a Android y escritorio. `root` es la carpeta privada de la app.
pub fn run(root: PathBuf) -> Result<(), slint::PlatformError> {
    let ui = AppWindow::new()?;
    let (lib, warning) = Library::open(&root);
    let app = App {
        ui: ui.clone_strong(),
        lib,
        cur: 0,
        sel: None,
        bad: None,
        ed: None,
        parts: Vec::new(),
        adding: None,
        delete: None,
        redraw_queued: false,
    };
    app.refresh_list();
    ui.set_status(warning.unwrap_or_default().into());
    APP.with(|a| *a.borrow_mut() = Some(app));

    ui.on_create_pack(|| with(App::create_pack));
    ui.on_open_pack(|i| with(|a| a.show_pack(i as usize)));
    ui.on_delete_pack(|i| with(|a| a.ask_delete(i as usize)));
    ui.on_confirm_yes(|| with(App::confirm_delete));
    ui.on_confirm_no(|| {
        with(|a| {
            a.delete = None;
            a.ui.set_confirm_text("".into());
        })
    });
    ui.on_open_settings(|| with(|a| a.ui.set_screen(3)));
    ui.on_back(|| with(App::back));
    ui.on_rename(|t| with(|a| a.rename(t.into())));
    ui.on_set_author(|t| with(|a| a.set_author(t.into())));
    ui.on_add_photos(platform::pick_photos);
    ui.on_select(|i| {
        with(|a| {
            a.sel = Some(i as usize);
            a.ui.set_selected(i);
        })
    });
    ui.on_edit_sticker(|| with(App::open_editor));
    ui.on_move_sticker(|d| with(|a| a.move_sticker(d)));
    ui.on_set_icon(|| with(App::set_icon));
    ui.on_delete_sticker(|| with(App::delete_sticker));
    ui.on_add_whatsapp(|| with(App::add_whatsapp));
    ui.on_add_part(|i| with(|a| a.add_part(i as usize)));
    ui.on_stroke_start(|x, y| with(|a| a.stroke(x, y, true)));
    ui.on_stroke_move(|x, y| with(|a| a.stroke(x, y, false)));
    ui.on_stroke_end(|| with(|a| a.ed.iter_mut().for_each(|e| e.drag = None)));
    ui.on_ratio_picked(|| with(App::ratio_picked));
    ui.on_reset_crop(|| with(App::reset_crop));
    ui.on_param_changed(|| with(App::param_changed));
    ui.on_redraw(|| with(|a| a.redraw()));
    ui.on_undo(|| with(App::undo));
    ui.on_save_sticker(|| with(App::save_sticker));
    ui.on_exit_editor(|| with(|a| a.exit_editor(false)));
    ui.on_exit_discard(|| with(|a| a.exit_editor(true)));
    ui.on_exit_continue(|| with(|a| a.ui.set_show_exit(false)));

    ui.run()
}
