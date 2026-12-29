//! Biblioteca local: paquetes, stickers y su guardado en disco.
use crate::crop::Crop;
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU32, Ordering};
use std::{fs, io};

pub const MIN_STICKERS: usize = 3;
pub const MAX_STICKERS: usize = 30;
pub const NAME_MAX: usize = 128;
/// Límite documentado por WhatsApp para Android: 10 paquetes por app.
pub const MAX_EXPORTED: usize = 10;
/// Duración mínima y máxima exportable de un sticker animado (ms).
pub const MIN_ANIM_MS: u32 = 500;
pub const MAX_ANIM_MS: u32 = 6000;

/// Capas editables de un sticker. La foto original vive en un archivo aparte y no se modifica.
#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(default)]
pub struct Sticker {
    pub id: String,
    pub crop: Crop,
    pub text: String,
    pub text_size: f32,
    pub text_y: f32,
    pub text_color: u32,
    /// Grosor del borde exterior en píxeles (0 = desactivado por defecto).
    pub border_width: u8,
    pub border_color: u32,
    /// Sticker en movimiento (guardado como WebP animado en `photos/<id>.webp`).
    pub animated: bool,
    /// Duración total del clip importado en milisegundos.
    pub duration_ms: u32,
    /// Inicio y fin del recorte temporal elegido por el usuario (ms).
    pub trim_start_ms: u32,
    pub trim_end_ms: u32,
}

impl Default for Sticker {
    fn default() -> Self {
        Sticker {
            id: String::new(),
            crop: Crop::default(),
            text: String::new(),
            text_size: 64.0,
            text_y: 0.85,
            text_color: 0xffff_ffff,
            border_width: 0,
            border_color: 0xffff_ffff,
            animated: false,
            duration_ms: 0,
            trim_start_ms: 0,
            trim_end_ms: 0,
        }
    }
}

impl Sticker {
    /// Ventana temporal válida `[start, end]` respetando `[MIN_ANIM_MS, MAX_ANIM_MS]`.
    pub fn trim_range(&self) -> (u32, u32) {
        if !self.animated || self.duration_ms == 0 {
            return (0, 0);
        }
        let dur = self.duration_ms;
        let max_len = MAX_ANIM_MS.min(dur);
        let min_len = MIN_ANIM_MS.min(dur);
        let start = self.trim_start_ms.min(dur.saturating_sub(min_len));
        let raw_end = if self.trim_end_ms > start {
            self.trim_end_ms
        } else {
            start + max_len
        };
        let end = raw_end.clamp(start + min_len, (start + max_len).min(dur));
        (start, end)
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(default)]
pub struct Pack {
    pub id: String,
    pub name: String,
    /// Autor que WhatsApp muestra en el paquete («publisher»).
    pub author: String,
    pub icon: usize,
    pub stickers: Vec<Sticker>,
    /// Se incrementa en cada exportación para que WhatsApp recargue las imágenes.
    pub data_version: u32,
    /// Añadido y comprobado en WhatsApp.
    pub added: bool,
    /// Cambios locales posteriores a la última importación comprobada.
    pub dirty: bool,
}

impl Pack {
    pub fn is_animated(&self) -> bool {
        self.stickers.iter().any(|s| s.animated)
    }

    pub fn status(&self) -> &'static str {
        match (self.added, self.dirty) {
            (true, false) => "Añadido a WhatsApp",
            (true, true) => "Cambios sin añadir a WhatsApp",
            _ => "Borrador",
        }
    }

    /// Requisito pendiente para poder exportar, o `None` si el paquete es válido.
    pub fn pending(&self) -> Option<String> {
        let n = self.stickers.len();
        if self.name.trim().is_empty() {
            Some("Escribe un nombre para tu paquete".into())
        } else if self.name.chars().count() > NAME_MAX {
            Some(format!("El nombre supera los {NAME_MAX} caracteres"))
        } else if self.author.trim().is_empty() {
            Some("Escribe el autor del paquete".into())
        } else if self.author.chars().count() > NAME_MAX {
            Some(format!("El autor supera los {NAME_MAX} caracteres"))
        } else if n < MIN_STICKERS {
            let f = MIN_STICKERS - n;
            Some(format!(
                "Agrega {f} sticker{} más para añadir este paquete a WhatsApp",
                if f == 1 { "" } else { "s" }
            ))
        } else {
            None
        }
    }
}

pub struct Library {
    pub root: PathBuf,
    pub packs: Vec<Pack>,
    /// Evita sobrescribir `library.json` si al abrir hubo un error de lectura distinto a `NotFound`.
    locked: bool,
}

impl Library {
    /// Solo rutas (sin leer ni modificar disco); útil para trabajo en segundo plano.
    pub fn paths_only(root: PathBuf) -> Library {
        Library {
            root,
            packs: Vec::new(),
            locked: true,
        }
    }

    /// Abre la biblioteca. Si el JSON está dañado se aparta (no se sobrescribe) y se avisa.
    /// Si hay un error de lectura distinto a `NotFound`, bloquea el guardado para no borrar datos.
    pub fn open(root: &Path) -> (Library, Option<String>) {
        for d in ["photos", "thumbs", "export", "import"] {
            let _ = fs::create_dir_all(root.join(d));
        }
        // Limpia archivos y carpetas temporales huérfanos de importaciones interrumpidas.
        if let Ok(rd) = fs::read_dir(root.join("import")) {
            for e in rd.flatten() {
                let p = e.path();
                if p.is_dir() {
                    let _ = fs::remove_dir_all(p);
                } else {
                    let _ = fs::remove_file(p);
                }
            }
        }
        let file = root.join("library.json");
        let mut warning = None;
        let mut locked = false;
        let packs = match fs::read(&file) {
            Ok(bytes) => serde_json::from_slice(&bytes).unwrap_or_else(|_| {
                let bad = root.join(format!("library.json.bad-{}", new_id()));
                let _ = fs::rename(&file, &bad);
                warning = Some(format!(
                    "No se pudo leer la biblioteca. Se guardó una copia en {}",
                    bad.display()
                ));
                Vec::new()
            }),
            Err(e) if e.kind() == io::ErrorKind::NotFound => Vec::new(),
            Err(e) => {
                locked = true;
                warning = Some(format!(
                    "No se pudo abrir la biblioteca ({e}). Guardado bloqueado para evitar pérdida de datos."
                ));
                Vec::new()
            }
        };
        (
            Library {
                root: root.to_path_buf(),
                packs,
                locked,
            },
            warning,
        )
    }

    /// Guardado atómico: se escribe un temporal y se renombra.
    pub fn save(&self) -> io::Result<()> {
        if self.locked {
            return Err(io::Error::other(
                "La biblioteca no pudo leerse al iniciar; no se sobrescribirá.",
            ));
        }
        let tmp = self.root.join("library.json.tmp");
        fs::write(&tmp, serde_json::to_vec_pretty(&self.packs)?)?;
        fs::rename(tmp, self.root.join("library.json"))
    }

    pub fn photo(&self, id: &str) -> PathBuf {
        self.root.join("photos").join(format!("{id}.png"))
    }

    pub fn anim(&self, id: &str) -> PathBuf {
        self.root.join("photos").join(format!("{id}.webp"))
    }

    pub fn thumb(&self, id: &str) -> PathBuf {
        self.root.join("thumbs").join(format!("{id}.png"))
    }

    pub fn remove_sticker_files(&self, id: &str) {
        let _ = fs::remove_file(self.photo(id));
        let _ = fs::remove_file(self.anim(id));
        let _ = fs::remove_file(self.thumb(id));
    }
}

pub fn new_id() -> String {
    static N: AtomicU32 = AtomicU32::new(0);
    let t = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!("{t:x}{:x}", N.fetch_add(1, Ordering::Relaxed))
}

/// Tamaños de los paquetes exportados: grupos de 30 y el último con al menos 3.
/// 31 → [28, 3]; 61 → [30, 28, 3].
pub fn split_sizes(n: usize) -> Vec<usize> {
    let mut v = vec![MAX_STICKERS; n / MAX_STICKERS];
    if n % MAX_STICKERS > 0 {
        v.push(n % MAX_STICKERS);
    }
    if let [.., prev, last] = v.as_mut_slice() {
        if *last < MIN_STICKERS {
            *prev -= MIN_STICKERS - *last;
            *last = MIN_STICKERS;
        }
    }
    v
}

/// Nombre de cada parte. Solo lleva sufijo cuando la colección se divide.
pub fn part_name(name: &str, k: usize, total: usize) -> String {
    if total == 1 {
        return name.to_string();
    }
    let suffix = format!(" ({}/{})", k + 1, total);
    let keep = NAME_MAX - suffix.chars().count();
    name.chars().take(keep).collect::<String>() + &suffix
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_dir() -> PathBuf {
        std::env::temp_dir().join(format!("stickerfree-model-{}", new_id()))
    }

    #[test]
    fn split() {
        assert_eq!(split_sizes(3), vec![3]);
        assert_eq!(split_sizes(30), vec![30]);
        assert_eq!(split_sizes(31), vec![28, 3]);
        assert_eq!(split_sizes(32), vec![29, 3]);
        assert_eq!(split_sizes(60), vec![30, 30]);
        assert_eq!(split_sizes(61), vec![30, 28, 3]);
        for n in 3..200 {
            let v = split_sizes(n);
            assert_eq!(v.iter().sum::<usize>(), n);
            assert!(
                v.iter().all(|s| (MIN_STICKERS..=MAX_STICKERS).contains(s)),
                "{n}: {v:?}"
            );
        }
    }

    #[test]
    fn pending() {
        let mut p = Pack::default();
        assert_eq!(p.pending().unwrap(), "Escribe un nombre para tu paquete");
        p.name = "Gatos ñandú 😺".into();
        assert_eq!(p.pending().unwrap(), "Escribe el autor del paquete");
        p.author = "Tresdese".into();
        p.stickers = vec![Sticker::default()];
        assert_eq!(
            p.pending().unwrap(),
            "Agrega 2 stickers más para añadir este paquete a WhatsApp"
        );
        p.stickers.push(Sticker::default());
        p.stickers.push(Sticker::default());
        assert!(p.pending().is_none());
        p.name = "x".repeat(129);
        assert!(p.pending().is_some());
        p.name = "Gatos".into();
        p.author = "x".repeat(129);
        assert!(p.pending().is_some());
    }

    #[test]
    fn part_names() {
        assert_eq!(part_name("Gatos", 0, 1), "Gatos");
        assert_eq!(part_name("Gatos", 1, 2), "Gatos (2/2)");
        assert_eq!(part_name(&"á".repeat(128), 0, 2).chars().count(), NAME_MAX);
    }

    #[test]
    fn library_persistence_and_corrupt_backup() {
        let root = temp_dir();
        let (mut lib, warn) = Library::open(&root);
        assert!(warn.is_none());
        lib.packs.push(Pack {
            id: "p1".into(),
            name: "Mis gatos".into(),
            author: "Yo".into(),
            stickers: vec![Sticker {
                id: "s1".into(),
                text: "Hola".into(),
                border_width: 8,
                ..Sticker::default()
            }],
            ..Pack::default()
        });
        lib.save().unwrap();
        // Archivo huérfano en import/ debe limpiarse al abrir.
        fs::write(root.join("import/stale.png"), b"x").unwrap();

        let (reopened, warn) = Library::open(&root);
        assert!(warn.is_none());
        assert_eq!(reopened.packs.len(), 1);
        assert_eq!(reopened.packs[0].stickers[0].border_width, 8);
        assert!(!root.join("import/stale.png").exists());

        // JSON corrupto se aparta en library.json.bad-* y devuelve aviso.
        fs::write(root.join("library.json"), b"{corrupt").unwrap();
        let (recovered, warn) = Library::open(&root);
        assert!(warn.is_some());
        assert!(recovered.packs.is_empty());
        let has_backup = fs::read_dir(&root).unwrap().flatten().any(|e| {
            e.file_name()
                .to_string_lossy()
                .starts_with("library.json.bad-")
        });
        assert!(has_backup);

        let _ = fs::remove_dir_all(&root);
    }
}
