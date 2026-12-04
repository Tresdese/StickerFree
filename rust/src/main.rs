//! Versión de escritorio para probar la interfaz. Guarda los datos en ./data.
//! Fotos de prueba: STICKERFREE_PICK=/ruta/a.jpg:/ruta/b.png cargo run
fn main() -> Result<(), slint::PlatformError> {
    stickerfree::run(std::path::PathBuf::from("data"))
}
