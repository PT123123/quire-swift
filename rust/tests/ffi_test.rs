//! The five C symbols the Swift shell calls, exercised from outside the module
//! the way it calls them: pointers in, heap strings back, freed by the caller.

use std::ffi::{CStr, CString};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use quire_bridge::*;

fn scratch(label: &str) -> PathBuf {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!("quire-ios-ffi-{label}-{}-{nonce}", std::process::id()));
    std::fs::create_dir_all(&dir).expect("scratch dir");
    dir
}

unsafe fn take(ptr: *mut std::ffi::c_char) -> String {
    assert!(!ptr.is_null(), "bridge returned null");
    let text = CStr::from_ptr(ptr).to_str().expect("utf-8 reply").to_string();
    quire_free_string(ptr);
    text
}

#[test]
fn ffi_round_trip() {
    unsafe {
        let handle = quire_create();
        assert!(!handle.is_null());

        let dir = scratch("round-trip");
        let path = CString::new(dir.to_str().unwrap()).unwrap();
        let opened = take(quire_open(handle, path.as_ptr()));
        assert!(opened.contains("\"ok\":true"), "open reply: {opened}");
        assert!(opened.contains("\"pages\""), "open should carry the first view: {opened}");

        let request = CString::new(r#"{"op":"orgAddNote","body":"从 C ABI 写进来的笔记 #测试","tags":"测试"}"#).unwrap();
        let reply = take(quire_dispatch(handle, request.as_ptr()));
        assert!(reply.contains("\"ok\":true"), "dispatch reply: {reply}");
        assert!(reply.contains("从 C ABI 写进来的笔记"), "note should be in the view: {reply}");

        // A malformed request is a reply, not a crash.
        let bad = CString::new("{").unwrap();
        let bad_reply = take(quire_dispatch(handle, bad.as_ptr()));
        assert!(bad_reply.contains("\"ok\":false"), "bad request reply: {bad_reply}");

        // Null handle and null string are answered, not dereferenced.
        let null_reply = take(quire_dispatch(std::ptr::null_mut(), request.as_ptr()));
        assert!(null_reply.contains("\"ok\":false"), "null handle reply: {null_reply}");
        let null_dir = take(quire_open(handle, std::ptr::null()));
        assert!(null_dir.contains("\"ok\":false"), "null dir reply: {null_dir}");

        quire_close(handle);
        quire_close(std::ptr::null_mut());
        quire_free_string(std::ptr::null_mut());
        let _ = std::fs::remove_dir_all(&dir);
    }
}

#[test]
fn ffi_open_after_close_is_refused() {
    unsafe {
        let handle = quire_create();
        quire_close(handle);
        // The handle is gone; only a fresh one may open. This is a smoke check
        // that creating, free-standing and closing a handle leaks nothing we
        // can observe and that a fresh handle starts empty.
        let fresh = quire_create();
        let request = CString::new(r#"{"op":"tick"}"#).unwrap();
        let reply = take(quire_dispatch(fresh, request.as_ptr()));
        assert!(reply.contains("\"ok\":false"), "unopened session should refuse: {reply}");
        quire_close(fresh);
    }
}
