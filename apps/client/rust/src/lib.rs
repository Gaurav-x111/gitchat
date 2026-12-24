// apps/client/rust/src/lib.rs
//! GitChat Rust Core: iroh P2P transport, E2E crypto, blobs and backups.
//!
//! All FFI functions return `anyhow::Result<T>`; no panics cross the boundary.

#![allow(unexpected_cfgs)]

pub mod api;
pub mod core;
mod frb_generated;

pub use core::identity::IdentityInfo;

#[cfg(target_os = "android")]
#[no_mangle]
pub extern "system" fn Java_com_example_gitchat_MainActivity_nativeInitAndroidContext(
    env: jni::JNIEnv<'_>,
    _thiz: jni::objects::JObject<'_>,
    context: jni::objects::JObject<'_>,
) {
    use std::sync::Once;

    if context.is_null() {
        return;
    }
    static INIT: Once = Once::new();
    INIT.call_once(|| {
        let Ok(vm) = env.get_java_vm() else {
            return;
        };
        let Ok(global_context) = env.new_global_ref(context) else {
            return;
        };
        let vm_ptr = vm.get_java_vm_pointer().cast::<std::ffi::c_void>();
        let ctx_ptr = global_context.as_raw().cast::<std::ffi::c_void>();
        // Leak intentionally: ndk-context retains the raw jobject pointer
        // for the entire lifetime of the Android process.
        std::mem::forget(global_context);
        // Safety: vm_ptr and ctx_ptr stay valid for the process lifetime and
        // Once guarantees initialize_android_context runs at most once.
        unsafe {
            ndk_context::initialize_android_context(vm_ptr, ctx_ptr);
        }
    });
}
