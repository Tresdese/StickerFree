fn main() {
    slint_build::compile("ui/app.slint").expect("ui/app.slint");
    // Skia (motor gráfico de Slint) usa la libc++ del NDK; build.sh empaqueta libc++_shared.so.
    if std::env::var("CARGO_CFG_TARGET_OS").as_deref() == Ok("android") {
        println!("cargo:rustc-link-lib=c++_shared");
    }
}
