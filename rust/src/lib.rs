//! Núcleo de StickerFree: biblioteca local, recorte, renderizado WebP y puente C-FFI para Flutter.
pub mod crop;
pub mod model;
pub mod render;

use model::{Library, Pack, Sticker};
use serde::{Deserialize, Serialize};
use std::ffi::CString;
use std::os::raw::c_char;
use std::path::{Path, PathBuf};
use std::sync::Mutex;

static LIB: Mutex<Option<Library>> = Mutex::new(None);

#[derive(Deserialize)]
#[serde(tag = "op", rename_all = "snake_case")]
enum Request {
    Init {
        root: String,
    },
    ListPacks,
    CreatePack,
    DeletePack {
        pack_id: String,
    },
    UpdateMeta {
        pack_id: String,
        name: String,
        author: String,
    },
    ImportPhotos {
        pack_id: String,
        paths: Vec<String>,
    },
    MoveSticker {
        pack_id: String,
        index: usize,
        delta: i32,
    },
    SetIcon {
        pack_id: String,
        index: usize,
    },
    DeleteSticker {
        pack_id: String,
        index: usize,
    },
    SaveSticker {
        pack_id: String,
        index: usize,
        sticker: Sticker,
    },
    ExportPack {
        pack_id: String,
    },
    WhatsappResult {
        pack_id: String,
        status: String,
    },
}

#[derive(Serialize)]
struct ExportPart {
    id: String,
    name: String,
}

#[derive(Serialize)]
#[serde(untagged)]
enum Response {
    Ok {
        ok: bool,
        #[serde(skip_serializing_if = "Option::is_none")]
        packs: Option<Vec<Pack>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        pack: Option<Pack>,
        #[serde(skip_serializing_if = "Option::is_none")]
        parts: Option<Vec<ExportPart>>,
        #[serde(skip_serializing_if = "Option::is_none")]
        warning: Option<String>,
        #[serde(skip_serializing_if = "Option::is_none")]
        failed: Option<usize>,
        #[serde(skip_serializing_if = "Option::is_none")]
        icon_changed: Option<bool>,
    },
    Err {
        ok: bool,
        error: String,
        #[serde(skip_serializing_if = "Option::is_none")]
        bad_index: Option<usize>,
    },
}

fn ok_packs(packs: Vec<Pack>, warning: Option<String>) -> Response {
    Response::Ok {
        ok: true,
        packs: Some(packs),
        pack: None,
        parts: None,
        warning,
        failed: None,
        icon_changed: None,
    }
}

fn ok_pack(pack: Pack) -> Response {
    Response::Ok {
        ok: true,
        packs: None,
        pack: Some(pack),
        parts: None,
        warning: None,
        failed: None,
        icon_changed: None,
    }
}

fn err(msg: impl Into<String>) -> Response {
    Response::Err {
        ok: false,
        error: msg.into(),
        bad_index: None,
    }
}

fn handle(req: Request) -> Response {
    match req {
        Request::Init { root } => {
            let (lib, warning) = Library::open(Path::new(&root));
            let packs = lib.packs.clone();
            *LIB.lock().unwrap() = Some(lib);
            ok_packs(packs, warning)
        }
        Request::ListPacks => {
            let guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_ref() else {
                return err("Biblioteca no inicializada");
            };
            ok_packs(lib.packs.clone(), None)
        }
        Request::CreatePack => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let author = lib
                .packs
                .last()
                .map(|p| p.author.clone())
                .unwrap_or_default();
            let pack = Pack {
                id: model::new_id(),
                author,
                ..Pack::default()
            };
            lib.packs.push(pack.clone());
            if let Err(e) = lib.save() {
                return err(format!("No se pudo guardar: {e}"));
            }
            ok_pack(pack)
        }
        Request::DeletePack { pack_id } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            if let Some(pos) = lib.packs.iter().position(|p| p.id == pack_id) {
                let p = lib.packs.remove(pos);
                for s in &p.stickers {
                    lib.remove_sticker_files(&s.id);
                }
                render::remove_exports(lib, &p.id);
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
            }
            ok_packs(lib.packs.clone(), None)
        }
        Request::UpdateMeta {
            pack_id,
            name,
            author,
        } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            p.name = name;
            p.author = author;
            p.dirty = true;
            let out = p.clone();
            if let Err(e) = lib.save() {
                return err(format!("No se pudo guardar: {e}"));
            }
            ok_pack(out)
        }
        Request::ImportPhotos { pack_id, paths } => {
            let root = {
                let guard = LIB.lock().unwrap();
                let Some(lib) = guard.as_ref() else {
                    return err("Biblioteca no inicializada");
                };
                lib.root.clone()
            };
            // Procesamiento de imágenes fuera del lock para no bloquear la UI.
            let tmp_lib = Library::paths_only(root.clone());
            let import_dir = root.join("import");
            let mut imported = Vec::new();
            let mut failed = 0usize;
            for path_str in &paths {
                let path = Path::new(path_str);
                match render::import_photo(&tmp_lib, path) {
                    Ok(st) => imported.push(st),
                    Err(_) => failed += 1,
                }
                if path.starts_with(&import_dir) {
                    if path.is_dir() {
                        let _ = std::fs::remove_dir_all(path);
                    } else {
                        let _ = std::fs::remove_file(path);
                    }
                }
            }

            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                // El paquete fue borrado mientras se importaba: limpiar archivos recién creados.
                for st in &imported {
                    lib.remove_sticker_files(&st.id);
                }
                return err("El paquete ya no existe");
            };
            let changed = !imported.is_empty();
            if changed {
                p.stickers.extend(imported);
                p.dirty = true;
            }
            let out = p.clone();
            if changed {
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
            }
            Response::Ok {
                ok: true,
                packs: None,
                pack: Some(out),
                parts: None,
                warning: None,
                failed: Some(failed),
                icon_changed: None,
            }
        }
        Request::MoveSticker {
            pack_id,
            index,
            delta,
        } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            let target = index as i32 + delta;
            if index < p.stickers.len() && target >= 0 && (target as usize) < p.stickers.len() {
                let j = target as usize;
                p.stickers.swap(index, j);
                if p.icon == index {
                    p.icon = j;
                } else if p.icon == j {
                    p.icon = index;
                }
                p.dirty = true;
                let out = p.clone();
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
                return ok_pack(out);
            }
            ok_pack(p.clone())
        }
        Request::SetIcon { pack_id, index } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            if index < p.stickers.len() {
                p.icon = index;
                p.dirty = true;
                let out = p.clone();
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
                return ok_pack(out);
            }
            ok_pack(p.clone())
        }
        Request::DeleteSticker { pack_id, index } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(pos) = lib.packs.iter().position(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            if index >= lib.packs[pos].stickers.len() {
                return ok_pack(lib.packs[pos].clone());
            }
            let st = lib.packs[pos].stickers.remove(index);
            let icon_changed = lib.packs[pos].icon == index;
            if icon_changed {
                lib.packs[pos].icon = 0;
            } else if lib.packs[pos].icon > index {
                lib.packs[pos].icon -= 1;
            }
            lib.packs[pos].dirty = true;
            lib.remove_sticker_files(&st.id);
            let out = lib.packs[pos].clone();
            if let Err(e) = lib.save() {
                return err(format!("No se pudo guardar: {e}"));
            }
            Response::Ok {
                ok: true,
                packs: None,
                pack: Some(out),
                parts: None,
                warning: None,
                failed: None,
                icon_changed: Some(icon_changed && !lib.packs[pos].stickers.is_empty()),
            }
        }
        Request::SaveSticker {
            pack_id,
            index,
            sticker,
        } => {
            let root = {
                let guard = LIB.lock().unwrap();
                let Some(lib) = guard.as_ref() else {
                    return err("Biblioteca no inicializada");
                };
                lib.root.clone()
            };
            let tmp_lib = Library::paths_only(root);
            let composed = match render::render(&tmp_lib, &sticker) {
                Ok(img) => img,
                Err(e) => return err(format!("No se pudo renderizar el sticker: {e}")),
            };
            if let Err(e) = render::save_thumb(&tmp_lib, &sticker, &composed) {
                return err(format!("No se pudo guardar la miniatura: {e}"));
            }
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            if index >= p.stickers.len() {
                return err("Sticker no encontrado");
            }
            p.stickers[index] = sticker;
            p.dirty = true;
            let out = p.clone();
            if let Err(e) = lib.save() {
                return err(format!("No se pudo guardar: {e}"));
            }
            ok_pack(out)
        }
        Request::ExportPack { pack_id } => {
            let (root, pack) = {
                let mut guard = LIB.lock().unwrap();
                let Some(lib) = guard.as_mut() else {
                    return err("Biblioteca no inicializada");
                };
                let Some(p) = lib.packs.iter_mut().find(|p| p.id == pack_id) else {
                    return err("Paquete no encontrado");
                };
                if let Some(reason) = p.pending() {
                    return err(reason);
                }
                p.data_version += 1;
                let pack = p.clone();
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
                (lib.root.clone(), pack)
            };
            let tmp_lib = Library::paths_only(root);
            match render::export(&tmp_lib, &pack) {
                Ok(parts) => Response::Ok {
                    ok: true,
                    packs: None,
                    pack: Some(pack),
                    parts: Some(
                        parts
                            .into_iter()
                            .map(|(id, name)| ExportPart { id, name })
                            .collect(),
                    ),
                    warning: None,
                    failed: None,
                    icon_changed: None,
                },
                Err((msg, bad_index)) => Response::Err {
                    ok: false,
                    error: msg,
                    bad_index,
                },
            }
        }
        Request::WhatsappResult { pack_id, status } => {
            let mut guard = LIB.lock().unwrap();
            let Some(lib) = guard.as_mut() else {
                return err("Biblioteca no inicializada");
            };
            let Some(pos) = lib.packs.iter().position(|p| p.id == pack_id) else {
                return err("Paquete no encontrado");
            };
            if status == "ok" {
                lib.packs[pos].added = true;
                lib.packs[pos].dirty = false;
                if let Err(e) = lib.save() {
                    return err(format!("No se pudo guardar: {e}"));
                }
            } else if !lib.packs[pos].added {
                // Evita quemar el límite de 10 paquetes si se canceló o falló un paquete nuevo.
                let id = lib.packs[pos].id.clone();
                render::remove_exports(lib, &id);
            }
            ok_pack(lib.packs[pos].clone())
        }
    }
}

/// Reserva un buffer temporal para que Dart escriba la petición UTF-8 sin depender de `package:ffi`.
#[no_mangle]
pub extern "C" fn sf_alloc(len: usize) -> *mut u8 {
    let mut v = Vec::<u8>::with_capacity(len.max(1));
    let ptr = v.as_mut_ptr();
    std::mem::forget(v);
    ptr
}

/// Libera un buffer reservado con `sf_alloc`.
#[no_mangle]
pub extern "C" fn sf_free_buf(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        unsafe {
            let _ = Vec::from_raw_parts(ptr, 0, len.max(1));
        }
    }
}

/// Punto de entrada C-FFI para Flutter (`dart:ffi`). Recibe UTF-8 `(ptr, len)` y devuelve JSON NUL-terminated.
#[no_mangle]
pub extern "C" fn sf_call(ptr: *const u8, len: usize) -> *mut c_char {
    let resp = if ptr.is_null() || len == 0 {
        err("Petición vacía")
    } else {
        let slice = unsafe { std::slice::from_raw_parts(ptr, len) };
        match std::str::from_utf8(slice) {
            Ok(s) => match serde_json::from_str::<Request>(s) {
                Ok(parsed) => handle(parsed),
                Err(e) => err(format!("Petición inválida: {e}")),
            },
            Err(_) => err("UTF-8 inválido"),
        }
    };
    let json = serde_json::to_string(&resp)
        .unwrap_or_else(|_| r#"{"ok":false,"error":"error de serialización"}"#.into());
    CString::new(json).unwrap_or_default().into_raw()
}

/// Libera una cadena devuelta por `sf_call`.
#[no_mangle]
pub extern "C" fn sf_free(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

/// Helper interno para pruebas del flujo JSON sin punteros C.
pub fn call_json(req: &str) -> String {
    let resp = match serde_json::from_str::<Request>(req) {
        Ok(parsed) => handle(parsed),
        Err(e) => err(format!("Petición inválida: {e}")),
    };
    serde_json::to_string(&resp).unwrap()
}

/// Helper para rutas de prueba.
pub fn root_path(root: &str) -> PathBuf {
    PathBuf::from(root)
}
