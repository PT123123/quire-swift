//! M4 · search, driven through the C ABI the Swift shell uses.
//!
//! Two requests, two different core services: `search` is the palette (FTS5 over
//! the library, ranked, one hit per page with a snippet) and `find` is the
//! in-page bar (every occurrence of the term inside the open page, by block and
//! byte range). Both answer with `hits` instead of the view — a query changes
//! nothing, and a shell that repainted the editor per keystroke would be paying
//! for a view it already has.

use std::ffi::{CStr, CString};
use std::path::PathBuf;
use std::time::{SystemTime, UNIX_EPOCH};

use quire_bridge::*;
use serde_json::Value;

fn scratch(label: &str) -> PathBuf {
    let nonce = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .unwrap()
        .as_nanos();
    let dir = std::env::temp_dir().join(format!(
        "quire-ios-search-{label}-{}-{nonce}",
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

unsafe fn call(handle: *mut Handle, body: &str) -> Value {
    let request = CString::new(body).unwrap();
    let raw = take(quire_dispatch(handle, request.as_ptr()));
    let value: Value = serde_json::from_str(&raw).unwrap_or_else(|e| panic!("bad JSON {e}: {raw}"));
    assert_eq!(value["ok"], Value::Bool(true), "reply was an error: {raw}");
    value
}

#[test]
fn the_palette_finds_a_page_and_the_find_bar_finds_the_block() {
    unsafe {
        let handle = quire_create();
        assert!(!handle.is_null());
        let dir = scratch("palette");
        let path = CString::new(dir.to_str().unwrap()).unwrap();
        let opened = take(quire_open(handle, path.as_ptr()));
        assert!(opened.contains("\"ok\":true"), "open reply: {opened}");

        // A page with one paragraph, written the way the editor writes it.
        let page = call(handle, r#"{"op":"createPage","title":"索引测试页"}"#);
        let page_id = page["view"]["activePage"].as_i64().expect("an active page");

        call(
            handle,
            r#"{"op":"appendBlock","text":"Quire 的全库搜索走 FTS5 索引，页内查找不碰 IO。"}"#,
        );

        // ── palette ────────────────────────────────────────────────────────
        let found = call(handle, r#"{"op":"search","query":"FTS5"}"#);
        let hits = found["hits"]["hits"].as_array().expect("hits array");
        assert!(!hits.is_empty(), "palette should find the block: {found}");
        let first = &hits[0];
        assert_eq!(first["page"].as_i64(), Some(page_id), "hit names the page");
        assert_eq!(first["title"].as_str(), Some("索引测试页"));
        assert!(
            first["snippet"].as_str().unwrap_or("").contains("FTS5"),
            "snippet should carry the match: {found}"
        );
        assert!(
            first["block"].as_i64().is_some(),
            "a block hit names the block so the editor can jump: {found}"
        );

        // `limit` is honoured and clamped, never trusted as is.
        let one = call(handle, r#"{"op":"search","query":"FTS5","limit":1}"#);
        assert_eq!(one["hits"]["hits"].as_array().unwrap().len(), 1);
        let absurd = call(handle, r#"{"op":"search","query":"FTS5","limit":100000}"#);
        assert!(absurd["hits"]["hits"].as_array().unwrap().len() <= 200);
        let zero = call(handle, r#"{"op":"search","query":"FTS5","limit":0}"#);
        assert_eq!(zero["hits"]["hits"].as_array().unwrap().len(), 1, "0 clamps to 1");

        // A blank query is an empty list, not an error, and not everything.
        let blank = call(handle, r#"{"op":"search","query":"   "}"#);
        assert!(blank["hits"]["hits"].as_array().unwrap().is_empty());

        // Nothing matching is also an empty list.
        let none = call(handle, r#"{"op":"search","query":"zzz-不存在-zzz"}"#);
        assert!(none["hits"]["hits"].as_array().unwrap().is_empty());

        // ── in-page find ───────────────────────────────────────────────────
        let find = call(handle, r#"{"op":"find","term":"搜索"}"#);
        assert_eq!(find["hits"]["page"].as_i64(), Some(page_id));
        let occurrences = find["hits"]["hits"].as_array().expect("find hits");
        assert_eq!(occurrences.len(), 1, "one occurrence in this page: {find}");
        assert_eq!(find["hits"]["total"].as_u64(), Some(1));
        let hit = &occurrences[0];
        let start = hit["start"].as_u64().unwrap();
        let end = hit["end"].as_u64().unwrap();
        assert!(end > start, "byte range must be non-empty: {find}");
        assert!(hit["block"].as_i64().is_some(), "find names its block");

        // Byte offsets, not characters: the text before the term is 4 ASCII
        // characters ("Quire") — so 6 would be the character offset — but the
        // term is preceded by "Quire 的全库" and the offsets are UTF-8 bytes.
        let text = "Quire 的全库搜索走 FTS5 索引，页内查找不碰 IO。";
        let expected = text.find("搜索").unwrap();
        assert_eq!(start as usize, expected, "start is a UTF-8 byte offset");

        // A blank term matches nothing instead of every boundary.
        let blank_find = call(handle, r#"{"op":"find","term":"  "}"#);
        assert!(blank_find["hits"]["hits"].as_array().unwrap().is_empty());

        quire_close(handle);
        let _ = std::fs::remove_dir_all(&dir);
    }
}

#[test]
fn find_refuses_when_no_page_is_open() {
    // A fresh library opens on its first page, so the refusal is exercised by
    // the only state that has none: a session that has not been opened at all.
    unsafe {
        let handle = quire_create();
        let request = CString::new(r#"{"op":"find","term":"x"}"#).unwrap();
        let raw = take(quire_dispatch(handle, request.as_ptr()));
        assert!(
            raw.contains("\"ok\":false"),
            "an unopened session refuses find: {raw}"
        );
        quire_close(handle);
    }
}
