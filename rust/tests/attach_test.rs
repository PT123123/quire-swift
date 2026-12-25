//! M5 · attachments, driven through the C ABI the Swift shell uses.
//!
//! The shell cannot hand Rust a `file://` URL it may not read: iOS hands the
//! picker's answer back as a security-scoped URL, and copying into the app's own
//! container is the shell's job. What crosses the bridge is a path Rust can open.
//! From there the bytes belong to `AttachmentStore` — beside `quire.db`, like the
//! desktop's — and the block that names them is written in the same breath.
//!
//! Three things are worth pinning here, because none of them fails loudly on a
//! device: a decoded picture becomes an `image` block (not a `file` block), an
//! undecodable file falls back to `file` instead of erroring, and the path the
//! shell is told to draw is one that actually exists on disk.

use std::ffi::{CStr, CString};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use quire_bridge::*;
use serde_json::Value;

/// A 1×1 transparent PNG — the smallest thing `image` will decode.
const ONE_PIXEL_PNG: &[u8] = &[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44,
    0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1F,
    0x15, 0xC4, 0x89, 0x00, 0x00, 0x00, 0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00,
    0x01, 0x00, 0x00, 0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
    0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
];

fn scratch(label: &str) -> PathBuf {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!(
        "quire-ios-attach-{label}-{}-{nonce}",
        std::process::id()
    ));
    std::fs::create_dir_all(&dir).expect("scratch dir");
    dir
}

unsafe fn take(ptr: *mut std::ffi::c_char) -> String {
    assert!(!ptr.is_null(), "bridge returned null");
    let text = CStr::from_ptr(ptr)
        .to_str()
        .expect("utf-8 reply")
        .to_string();
    quire_free_string(ptr);
    text
}

unsafe fn dispatch(handle: *mut Handle, body: &str) -> Value {
    let request = CString::new(body).unwrap();
    let raw = take(quire_dispatch(handle, request.as_ptr()));
    serde_json::from_str(&raw).unwrap_or_else(|e| panic!("bad JSON {e}: {raw}"))
}

unsafe fn call(handle: *mut Handle, body: &str) -> Value {
    let value = dispatch(handle, body);
    assert_eq!(value["ok"], Value::Bool(true), "reply was an error: {value}");
    value
}

#[test]
fn a_picked_picture_becomes_an_image_block_with_bytes_on_disk() {
    unsafe {
        let handle = quire_create();
        let dir = scratch("image");
        let path = CString::new(dir.to_str().unwrap()).unwrap();
        let opened = take(quire_open(handle, path.as_ptr()));
        assert!(opened.contains("\"ok\":true"), "open reply: {opened}");

        call(handle, r#"{"op":"createPage","title":"附件页"}"#);
        // An anchor block, the one whose menu the user would have used.
        let appended = call(handle, r#"{"op":"appendBlock","text":"附件锚点"}"#);
        let anchor = appended["view"]["blocks"][0]["id"]
            .as_i64()
            .expect("anchor block id");

        let picked = dir.join("one.png");
        std::fs::write(&picked, ONE_PIXEL_PNG).expect("write png");

        let imported = call(
            handle,
            &format!(
                r#"{{"op":"importAttachment","block":{anchor},"path":{},"image":true}}"#,
                serde_json::to_string(&picked.to_string_lossy()).unwrap()
            ),
        );

        let blocks = imported["view"]["blocks"].as_array().expect("blocks");
        let picture = blocks
            .iter()
            .find(|b| b["kind"] == Value::String("image".into()))
            .unwrap_or_else(|| panic!("no image block in {imported}"));
        let attachment = picture["attachment"]
            .as_i64()
            .expect("the image block names its attachment");
        assert!(attachment > 0, "attachment ids start at 1: {imported}");
        assert_eq!(picture["imgPercent"].as_u64(), Some(100), "a new picture is full width");
        // Inserted after the anchor, which keeps its own row.
        assert_eq!(blocks[0]["id"].as_i64(), Some(anchor));

        // The shell is told a path it can hand to `UIImage`, and that path is
        // really there.
        let paths = call(
            handle,
            &format!(r#"{{"op":"attachmentPaths","ids":[{attachment}]}}"#),
        );
        let row = &paths["data"]["attachments"][attachment.to_string()];
        let drawn = row["path"].as_str().unwrap_or_else(|| panic!("no path in {paths}"));
        assert!(
            std::path::Path::new(drawn).is_file(),
            "the path the shell draws must exist: {drawn}"
        );
        assert_eq!(row["width"].as_u64(), Some(1), "the PNG is 1 px wide");
        assert_eq!(row["height"].as_u64(), Some(1));

        // Width is a display fact, clamped rather than trusted.
        let block_id = picture["id"].as_i64().unwrap();
        let narrow = call(
            handle,
            &format!(r#"{{"op":"setImageWidth","block":{block_id},"percent":60}}"#),
        );
        let row = narrow["view"]["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["id"].as_i64() == Some(block_id))
            .unwrap();
        assert_eq!(row["imgPercent"].as_u64(), Some(60));

        let absurd = call(
            handle,
            &format!(r#"{{"op":"setImageWidth","block":{block_id},"percent":5}}"#),
        );
        let row = absurd["view"]["blocks"]
            .as_array()
            .unwrap()
            .iter()
            .find(|b| b["id"].as_i64() == Some(block_id))
            .unwrap();
        assert_eq!(row["imgPercent"].as_u64(), Some(10), "5 clamps to 10");

        quire_close(handle);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

#[test]
fn an_undecodable_file_falls_back_to_a_file_block() {
    unsafe {
        let handle = quire_create();
        let dir = scratch("file");
        let path = CString::new(dir.to_str().unwrap()).unwrap();
        take(quire_open(handle, path.as_ptr()));

        call(handle, r#"{"op":"createPage","title":"文件页"}"#);
        let appended = call(handle, r#"{"op":"appendBlock","text":"文件锚点"}"#);
        let anchor = appended["view"]["blocks"][0]["id"].as_i64().unwrap();

        let picked = dir.join("notes.txt");
        std::fs::write(&picked, b"not a picture at all").expect("write txt");

        // `image: true` says "the user picked something they think is a picture";
        // a file this build cannot decode must still land, as a file block.
        let imported = call(
            handle,
            &format!(
                r#"{{"op":"importAttachment","block":{anchor},"path":{},"image":true}}"#,
                serde_json::to_string(&picked.to_string_lossy()).unwrap()
            ),
        );
        let blocks = imported["view"]["blocks"].as_array().unwrap();
        let file = blocks
            .iter()
            .find(|b| b["kind"] == Value::String("file".into()))
            .unwrap_or_else(|| panic!("no file block in {imported}"));
        assert!(file["attachment"].as_i64().unwrap_or(0) > 0);

        // A path that is not there is a refusal with a reason, not a panic and
        // not an empty block.
        let missing = dispatch(
            handle,
            &format!(
                r#"{{"op":"importAttachment","block":{anchor},"path":{},"image":true}}"#,
                serde_json::to_string(&dir.join("nope.png").to_string_lossy()).unwrap()
            ),
        );
        assert_eq!(missing["ok"], Value::Bool(false), "missing file: {missing}");
        assert!(
            missing["error"].as_str().unwrap_or("").contains("找不到"),
            "the refusal says what happened: {missing}"
        );

        quire_close(handle);
        let _ = std::fs::remove_dir_all(&dir);
    }
}
