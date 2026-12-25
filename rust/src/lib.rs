//! The bridge: the Swift shell's one door into `quire-core`.
//!
//! The iOS app links this crate as `libquire_bridge.a` and calls the five C
//! symbols declared in `src/QuireIOS-Bridging-Header.h`. The shape is the same
//! one the Android shell's JNI bridge uses, minus the JVM:
//!
//! * **One request, one reply, both JSON.** The whole contract lives in
//!   `session::Request`, where the host tests drive it without a device, and the
//!   Swift side only builds strings and decodes replies.
//! * **A handle is a pointer to a boxed, mutex-guarded session** — no global
//!   registry, and `close` genuinely frees.
//! * **A panic is a reply, not an abort.** A panic crossing an FFI boundary is
//!   undefined behaviour, so every export catches it and answers
//!   `{"ok":false,"error":…}`; the shell shows a line instead of disappearing.
//!
//! Strings cross as NUL-terminated UTF-8. `quire_open` and `quire_dispatch`
//! return a heap string the caller must hand back to `quire_free_string`.

mod org;
mod session;
mod sync;
mod view;
mod workspace;

/// `Session` is the whole bridge; the tests drive it directly.
pub use session::Session;

use std::ffi::{c_char, CStr, CString};
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::sync::Mutex;

use session::error_reply;

/// One open workspace. The mutex serialises the UI's calls against the one-second
/// ticker, which is the second place the shell hands work to another thread so a
/// backgrounded app does not lose its last edit.
pub struct Handle(Mutex<Option<Session>>);

/// # Safety
/// `handle` must be a pointer this module produced and has not yet freed, or 0.
unsafe fn handle_ref<'a>(handle: *mut Handle) -> Option<&'a Handle> {
    if handle.is_null() {
        None
    } else {
        Some(&*handle)
    }
}

fn to_c_string(body: String) -> *mut c_char {
    match CString::new(body) {
        Ok(s) => s.into_raw(),
        // A reply carrying an interior NUL cannot be handed across C. Tell the
        // shell instead of treating it as a shorter string.
        Err(_) => CString::new(error_reply("the reply contained a NUL byte"))
            .expect("static JSON has no NUL")
            .into_raw(),
    }
}

/// # Safety
/// `value` must be a valid NUL-terminated UTF-8 string, or null.
unsafe fn from_c_string(value: *const c_char) -> Result<String, String> {
    if value.is_null() {
        return Err("null string".to_string());
    }
    CStr::from_ptr(value)
        .to_str()
        .map(|s| s.to_string())
        .map_err(|e| format!("invalid UTF-8: {e}"))
}

/// A fresh, empty handle. Free it with [`quire_close`].
#[no_mangle]
pub extern "C" fn quire_create() -> *mut Handle {
    Box::into_raw(Box::new(Handle(Mutex::new(None))))
}

/// Open (or create) the library under `data_dir`; the reply carries the first
/// view. Called before the shell has anything to draw, so a failure here is a
/// string it can put in an error screen.
///
/// # Safety
/// `handle` must come from [`quire_create`] and not have been closed;
/// `data_dir` must be a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn quire_open(
    handle: *mut Handle,
    data_dir: *const c_char,
) -> *mut c_char {
    let dir = match from_c_string(data_dir) {
        Ok(dir) => dir,
        Err(e) => return to_c_string(error_reply(&format!("bad data dir: {e}"))),
    };
    let body = catch_unwind(AssertUnwindSafe(|| {
        let Some(h) = handle_ref(handle) else {
            return error_reply("null handle");
        };
        let mut guard = h.0.lock().unwrap_or_else(|e| e.into_inner());
        match Session::open(&dir) {
            Ok(session) => {
                let body = session.view_reply();
                *guard = Some(session);
                body
            }
            Err(e) => error_reply(&e),
        }
    }))
    .unwrap_or_else(|_| error_reply("the bridge panicked while opening the library"));
    to_c_string(body)
}

/// One request in, one reply out.
///
/// # Safety
/// `handle` must come from [`quire_create`] and not have been closed; `request`
/// must be a valid NUL-terminated UTF-8 string.
#[no_mangle]
pub unsafe extern "C" fn quire_dispatch(
    handle: *mut Handle,
    request: *const c_char,
) -> *mut c_char {
    let body = match from_c_string(request) {
        Ok(body) => body,
        Err(e) => return to_c_string(error_reply(&format!("bad request: {e}"))),
    };
    let out = catch_unwind(AssertUnwindSafe(|| {
        let Some(h) = handle_ref(handle) else {
            return error_reply("null handle");
        };
        let mut guard = h.0.lock().unwrap_or_else(|e| e.into_inner());
        match guard.as_mut() {
            Some(session) => session.dispatch(&body),
            None => error_reply("the library is not open"),
        }
    }))
    .unwrap_or_else(|_| error_reply("the bridge panicked handling that request"));
    to_c_string(out)
}

/// Flush and free. The box is reclaimed whoever got here first: a panic inside
/// the session must not turn into a leaked handle plus a lying `close`.
///
/// # Safety
/// `handle` must come from [`quire_create`] and must not be used afterwards.
#[no_mangle]
pub unsafe extern "C" fn quire_close(handle: *mut Handle) {
    if handle.is_null() {
        return;
    }
    let _ = catch_unwind(AssertUnwindSafe(|| {
        let boxed = Box::from_raw(handle);
        let mut guard = boxed.0.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(session) = guard.take() {
            let _ = session.flush();
        }
    }));
}

/// Release a string returned by [`quire_open`] or [`quire_dispatch`].
///
/// # Safety
/// `s` must be a pointer this module returned and not yet freed, or null.
#[no_mangle]
pub unsafe extern "C" fn quire_free_string(s: *mut c_char) {
    if !s.is_null() {
        drop(CString::from_raw(s));
    }
}
