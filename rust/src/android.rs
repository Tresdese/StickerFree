//! Enlace con MainActivity.kt: selector de fotos e importación en WhatsApp.
use jni::objects::{JObject, JObjectArray, JString, JValue};
use jni::{JNIEnv, JavaVM};
use slint::android::AndroidApp;
use std::sync::OnceLock;

static APP: OnceLock<AndroidApp> = OnceLock::new();

#[no_mangle]
fn android_main(app: AndroidApp) {
    let root = app.internal_data_path().expect("carpeta privada de la app");
    let _ = APP.set(app.clone());
    slint::android::init(app).expect("backend de Android");
    crate::run(root).expect("bucle de la interfaz");
}

/// Llama a un método de MainActivity desde el hilo de la interfaz.
fn call(method: &str, sig: &str, strings: &[&str]) {
    let app = APP.get().expect("android_main inicializado");
    let result = (|| -> jni::errors::Result<()> {
        let vm = unsafe { JavaVM::from_raw(app.vm_as_ptr() as *mut jni::sys::JavaVM)? };
        let mut env = vm.attach_current_thread_permanently()?;
        let activity = unsafe { JObject::from_raw(app.activity_as_ptr() as jni::sys::jobject) };
        let args = strings.iter().map(|s| env.new_string(s)).collect::<Result<Vec<_>, _>>()?;
        let args: Vec<JValue> = args.iter().map(JValue::from).collect();
        env.call_method(&activity, method, sig, &args)?;
        Ok(())
    })();
    if let Err(e) = result {
        eprintln!("StickerFree: fallo al llamar a {method}: {e}");
    }
}

pub fn pick_photos() {
    call("pickPhotos", "()V", &[]);
}

pub fn to_background() {
    call("toBackground", "()V", &[]);
}

pub fn add_to_whatsapp(id: &str, name: &str) {
    call("addToWhatsApp", "(Ljava/lang/String;Ljava/lang/String;)V", &[id, name]);
}

#[no_mangle]
extern "system" fn Java_com_tresdese_stickerfree_MainActivity_nativeOnPhotos(
    mut env: JNIEnv,
    _this: JObject,
    paths: JObjectArray,
) {
    let n = env.get_array_length(&paths).unwrap_or(0);
    let mut out = Vec::new();
    for i in 0..n {
        if let Ok(o) = env.get_object_array_element(&paths, i) {
            if let Ok(s) = env.get_string(&JString::from(o)) {
                out.push(String::from(s));
            }
        }
    }
    let _ = slint::invoke_from_event_loop(move || crate::on_photos(out));
}

#[no_mangle]
extern "system" fn Java_com_tresdese_stickerfree_MainActivity_nativeOnWhatsApp(
    mut env: JNIEnv,
    _this: JObject,
    status: JString,
    message: JString,
) {
    let status: String = env.get_string(&status).map(Into::into).unwrap_or_default();
    let message: String = env.get_string(&message).map(Into::into).unwrap_or_default();
    let _ = slint::invoke_from_event_loop(move || crate::on_whatsapp(status, message));
}

#[no_mangle]
extern "system" fn Java_com_tresdese_stickerfree_MainActivity_nativeOnBack(_env: JNIEnv, _this: JObject) {
    let _ = slint::invoke_from_event_loop(crate::on_back);
}
