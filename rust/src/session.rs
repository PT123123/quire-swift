//! One open workspace, and the requests the Kotlin shell can make of it.
//!
//! The session is the shell's `AppState` in miniature: the loaded `Document`,
//! its `History`, the page tree, the persisted settings, and the debounced
//! `PersistenceService` that the two existing shells also drive. What it is
//! *not* is a second model — every edit goes through `quire_core::core::command`
//! so undo, storage and the merge all keep describing the same event
//! (ADR-0012), and the only writes that bypass a `Command` are the page-tree
//! changes, because the core has no page commands at all (a page is the shell's
//! model; see `workspace.rs`).
//!
//! Two disciplines are worth knowing before reading the match:
//!
//! * **A reply is the whole view, or nothing.** Structural requests answer with
//!   the full projection, so the UI never patches state in two places. A text
//!   edit answers with `{"ok":true}` alone — it fires on every keystroke, and
//!   echoing a page's worth of rows back per character is work nobody reads.
//! * **`History` is per page.** A Ctrl+Z in one document must not reach
//!   another's edits, so every command and every undo names its page.

use std::cell::Cell;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::Arc;

use serde::{Deserialize, Serialize};

use quire_core::core::command::{self, Command};
use quire_core::services::find_service::FindSession;
use quire_core::services::search_service::SearchService;
use quire_core::storage::search_index::SearchRequest;
use quire_core::core::{
    Attachment, AttachmentId, Block, BlockId, BlockKind, Change, Document, History, Page,
    PageFont, PageId, Repository,
};
use quire_core::services::attachment_store::AttachmentStore;
use quire_core::services::persistence::PersistenceService;
use quire_core::services::settings_store::Settings;
use quire_core::storage::SqliteRepository;

use crate::org::Organizer;
use crate::view::{self, View};
use crate::workspace::{PageRec, Workspace, MAX_RECENTS};

/// The theme ids the shell can paint: AW's catalog (`aw-qtui/src/theme.h`'s
/// `kThemes[]`, ported to `ui/Theme.kt` here and `ui/Colors.slint` on the
/// desktop) plus `system`, which resolves against the device's colour scheme.
/// The two shells read the same `theme` row out of `quire.db`, so this list and
/// the desktop's must agree. `dark`, the pre-catalog spelling of `midnight`, is
/// the one id handled outside this list — see `set_theme`.
const THEME_IDS: [&str; 13] = [
    "midnight",
    "graphite",
    "violet",
    "emerald",
    "amber",
    "ocean",
    "rose",
    "light",
    "jade",
    "deepblue",
    "twilight",
    "crimson",
    "system",
];

/// What a library with no `theme` row opens in. `midnight` is AW's own default
/// and the entry `resolveTheme` falls back to, so the two cannot disagree.
const DEFAULT_THEME: &str = "midnight";

/// `meta`'s key for the recently-opened list. The desktop shell writes the same
/// key with the same comma-separated shape, so a library carried between shells
/// offers the same recents.
const META_RECENTS: &str = "recents";

/// The settings row behind 收件箱's 启动时自动弹出输入框: whether *arriving* at the
/// notes destination opens the capture overlay by itself.
///
/// The desktop shell writes and reads the same `notes.auto_input` row, so the
/// preference travels with the library rather than with the device — which is the
/// only reason the row is a settings key at all instead of a flat in the shell.
/// **Absent means on**: the shipped default, and the reason the row is only ever
/// written to turn the behaviour *off*.
const KEY_AUTO_INPUT: &str = "notes.auto_input";

/// The default page title, in the UI's language. Both existing shells land on
/// the same string, so a page created on a phone reads the same on a desktop.
const UNTITLED: &str = "无标题";

/// One request from Kotlin. `op` is the operation name; the rest are its
/// arguments, all optional where a sensible default exists.
#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase")]
pub enum Request {
    /// Redraw everything (the first request after `open`, and after a resume).
    Boot,
    /// The debounced writer's tick. Cheap by design; the shell calls it about
    /// once a second while the app is in front.
    Tick,
    /// Write everything queued now — the app is going to the background, or
    /// closing. Without it a session that is killed loses its last edit.
    Flush,
    OpenPage {
        page: u64,
    },
    CreatePage {
        #[serde(default)]
        parent: Option<u64>,
        #[serde(default)]
        title: String,
    },
    RenamePage {
        page: u64,
        title: String,
    },
    DeletePage {
        page: u64,
    },
    ToggleFavorite {
        page: u64,
    },
    ToggleExpanded {
        page: u64,
    },
    SetPageLocked {
        page: u64,
        locked: bool,
    },
    SetTheme {
        theme: String,
    },
    /// 收件箱's 启动时自动弹出输入框 (see [`KEY_AUTO_INPUT`]).
    SetAutoInput {
        on: bool,
    },
    SetBlockText {
        block: u64,
        text: String,
    },
    InsertBlockAfter {
        block: u64,
        #[serde(default)]
        kind: String,
        #[serde(default)]
        text: String,
    },
    AppendBlock {
        #[serde(default)]
        kind: String,
        #[serde(default)]
        text: String,
    },
    DeleteBlock {
        block: u64,
    },
    SetBlockKind {
        block: u64,
        kind: String,
    },
    ToggleChecked {
        block: u64,
    },
    ToggleFold {
        block: u64,
    },
    MoveBlock {
        block: u64,
        delta: i32,
    },
    MoveBlockTo {
        block: u64,
        index: i32,
    },
    IndentList {
        block: u64,
    },
    OutdentList {
        block: u64,
    },
    Undo,
    Redo,

    // ─── SPEC §二十 / M4: search ─────────────────────────────────────────────
    //
    // Two different questions, answered by two different core services.
    //
    // `Search` is the page palette: FTS5 over the whole library, ranked down to
    // one hit per page with a snippet (`search_service`). It answers with a
    // `hits` list rather than the view — the palette draws its own list and
    // changes nothing in the document, so echoing a library back per keystroke
    // would be work nobody reads.
    Search {
        #[serde(default)]
        query: String,
        /// How many hits to keep; the palette shows a screenful. Clamped to
        /// `1..=200` because the value arrives from the shell.
        #[serde(default)]
        limit: Option<usize>,
    },
    /// `Find` is the in-page bar: every occurrence of `term` inside the page
    /// that is already open, addressed by block and byte range so the editor
    /// can scroll to it (`find_service`). Linear over one page's blocks and no
    /// IO, which is why a keystroke can rebuild it.
    ///
    /// The cursor ("3 / 12") lives in the shell: it is view state, and a
    /// session that remembered it would have to invalidate it on every edit.
    Find {
        #[serde(default)]
        term: String,
    },

    // ─── M5 · attachments ────────────────────────────────────────────────────
    //
    // The shell cannot hand Rust a `file://` URL it may not read: iOS gives the
    // picker's answer as a security-scoped URL, and the copy into the app's own
    // container is the shell's job. What crosses the bridge is a path Rust can
    // open, and from there the bytes belong to `AttachmentStore` — beside
    // `quire.db`, like the desktop's.
    /// A picked file becomes a picture block (or a file block, when the bytes
    /// are not an image this build can decode). The block is inserted *after*
    /// `block`, which is the block whose menu was used.
    ImportAttachment {
        block: u64,
        path: String,
        /// Try to decode as an image first. `false` forces a file block, which
        /// is what an explicit "import file" means.
        #[serde(default)]
        image: Option<bool>,
    },
    /// Where each attachment's bytes are, for the shell's own drawing. Bytes in,
    /// JSON out — the shell has no idea what `FileManager` path a row means.
    AttachmentPaths {
        #[serde(default)]
        ids: Vec<u64>,
    },
    /// An image block's display width, in percent of the editor column.
    SetImageWidth {
        block: u64,
        #[serde(default)]
        percent: u16,
    },

    // ─── SPEC §四十一: notes and tasks ───────────────────────────────────────
    //
    // The area's writes, one arm per thing the UI can do. They are *not* the
    // core's `Command` enum spelled in JSON: a request names a row and the value
    // it now has, and `org.rs` reads the row's previous state out of the catalog
    // it holds — the plan has no store to read from. The high-level shape is what
    // keeps the Kotlin side from having to mirror nine change variants and an
    // ordering rule; it sends intent, and the session decides what that means.
    /// A new note from the quick-capture sheet: its text and the tags its
    /// `#tokens` name, in one command — so one 撤销 puts the whole note away.
    OrgAddNote {
        #[serde(default)]
        body: String,
        #[serde(default)]
        tags: String,
        /// The note this one answers, when it is a comment. Absent for an ordinary
        /// note — `rename = "ref"` because that is the key the Kotlin bridge sends.
        #[serde(default, rename = "ref")]
        ref_note: Option<i64>,
    },
    /// A note's whole text and its tags together — what the editor sheet commits,
    /// for the reason above: one sheet, one step.
    OrgNoteContent {
        note: i64,
        #[serde(default)]
        body: String,
        #[serde(default)]
        tags: String,
    },
    OrgNoteTitle {
        note: i64,
        title: String,
    },
    OrgNoteBody {
        note: i64,
        body: String,
    },
    OrgNotePinned {
        note: i64,
        pinned: bool,
    },
    /// Comma-separated, parsed on this side so one place decides what the input
    /// means.
    OrgNoteTags {
        note: i64,
        tags: String,
    },
    OrgDeleteNote {
        note: i64,
    },

    /// The quick-capture sheet: create, title and tag in one step, and set the
    /// deadline when `due` is given (the 今天 view types a task that is due today).
    OrgQuickAdd {
        list: i64,
        #[serde(default)]
        title: String,
        #[serde(default)]
        tags: String,
        #[serde(default)]
        due: Option<String>,
    },
    OrgTaskTitle {
        task: i64,
        title: String,
    },
    OrgTaskNotes {
        task: i64,
        notes: String,
    },
    OrgTaskDone {
        task: i64,
        done: bool,
    },
    /// The priority menu's slot — the position in `Priority::ALL`.
    OrgTaskPriority {
        task: i64,
        slot: i32,
    },
    /// `YYYY-MM-DD`, or `""` for none.
    OrgTaskDue {
        task: i64,
        due: String,
    },
    /// The repeat menu's slot — the position in `Repeat::ALL`.
    OrgTaskRepeat {
        task: i64,
        slot: i32,
    },
    OrgTaskTags {
        task: i64,
        tags: String,
    },
    /// Move a task to another list (`-1` = the inbox). The board's cross-column
    /// drop and the row menu's 移到 both land here.
    OrgTaskList {
        task: i64,
        list: i64,
    },
    /// 回收站 (SPEC §四十一, core ADR-0003): take a row back out of the bin.
    OrgRestoreNote {
        note: i64,
    },
    OrgRestoreTask {
        task: i64,
    },
    /// 彻底删除: the one write that removes a row, and the only one whose undo is
    /// the only way back — there is no bin behind the bin.
    OrgPurgeNote {
        note: i64,
    },
    OrgPurgeTask {
        task: i64,
    },
    /// 清空回收站 for one half, as **one** batch: the whole emptying is one 撤销.
    OrgEmptyBin {
        task: bool,
    },
    OrgDeleteTask {
        task: i64,
    },

    OrgSubtaskAdd {
        task: i64,
    },
    OrgSubtaskTitle {
        task: i64,
        subtask: i64,
        title: String,
    },
    OrgSubtaskDone {
        task: i64,
        subtask: i64,
        done: bool,
    },
    OrgSubtaskDelete {
        task: i64,
        subtask: i64,
    },

    /// A new list. A blank name becomes 新建清单, as it does on the desktop.
    OrgCreateList {
        #[serde(default)]
        name: String,
    },
    OrgListName {
        list: i64,
        name: String,
    },
    /// The chip's colour dot, by palette slot.
    OrgListColor {
        list: i64,
        slot: i32,
    },
    /// Delete a list and file its tasks in the inbox, in one undoable step.
    OrgDeleteList {
        list: i64,
    },
    /// 指令 (SPEC §四十一): one batch of AI instructions, applied **in order** on
    /// the area's own stack — so one 撤销 takes the whole batch back — with the
    /// count and the first refusal reported through the notice bar.
    ///
    /// `task` is which half of the area the paste names, decided by the dialog
    /// before the JSON arrives: the two halves take different actions, and a batch
    /// of task actions pasted on the notes half is refused action by action rather
    /// than silently half-applied.
    OrgCommands { task: bool, json: String },
    /// Walk the area's own stack — never the open page's.
    OrgUndo,
    OrgRedo,

    // ─── LAN sync (`crate::sync`) ───────────────────────────────────────────
    //
    // The page's own verbs, and no more than the page draws. Every one answers
    // with the whole view, because a peer table, a log line or a status word is
    // what the screen is made of — there is no keystroke path here to keep off
    // the bridge.
    /// The 同步 page's state, and the request that starts the engine: opening the
    /// page is what puts this device on the LAN, so nothing listens before it.
    SyncState,
    /// Whether the device is on Wi-Fi — the shell's answer, not a question for
    /// the bridge (ADR-0032).
    ///
    /// The cadence depends on it and the engine's announcement does not care,
    /// so this is a fact to be told rather than a verb. `Kick` rides along: the
    /// first `true` that arrives after a round has already run at the relaxed
    /// cadence should not wait out the remainder of a 60-second window before
    /// the first aggressive one.
    SyncTransport {
        wifi: bool,
        kick: bool,
    },
    /// Start the engine. Sent at launch, so this device is on the LAN from the
    /// moment the app opens rather than after a visit to the 同步 page
    /// (ADR-0032). Idempotent, and cheap — the work is in the engine's threads,
    /// not in this call.
    SyncOpen,
    SyncSetAuto {
        on: bool,
    },
    SyncSetInterval {
        seconds: u64,
    },
    SyncSetName {
        #[serde(default)]
        name: String,
    },
    /// Pair with a device already heard on the wire.
    SyncPair {
        #[serde(default)]
        id: String,
    },
    SyncNow {
        #[serde(default)]
        id: String,
    },
    /// A round with every paired device, not one. The 刷新 button in 笔记 and
    /// 任务 sends this; there is no per-peer argument because there is no one
    /// peer the user is asking about — the point of pressing it is that a note
    /// is missing and any of the devices could have it.
    ///
    /// `sync_ensure` runs first, unlike `SyncNow`: the button lives in the
    /// organizer, not on the 同步 page, so a session that has never opened that
    /// page has never started the engine, and without this the button's round
    /// would go to a channel nobody is reading.
    SyncNowAll,
    SyncForget {
        #[serde(default)]
        id: String,
    },
    /// A round with the device a scanned 二维码 named — the by-hand door for a
    /// network that filters UDP broadcast, and the reason the phone has a camera.
    ///
    /// Not a new kind of round: the fields are a [PeerRecord], written into the
    /// peer book exactly as an announcement would have written it, and the engine
    /// then runs its ordinary pull-merge-push. A scan is a sighting the user made
    /// by hand, so it goes down the same road as one the network delivered.
    ///
    /// `address` is `ip` or `ip:port`; an absent port is [`SYNC_PORT`], which is
    /// what every other shell's QR carries.
    SyncQrPull {
        #[serde(default)]
        id: String,
        #[serde(default)]
        name: String,
        #[serde(default)]
        address: String,
    },
    /// Connect to a device by its typed LAN address (`ip` or `ip:port`).
    /// Fetches its card from `/sync/info` and then runs the same round a QR
    /// scan does — the fallback when discovery and the camera are unavailable.
    SyncConnect {
        #[serde(default)]
        address: String,
    },
}

/// Whether a reply carries the full view.
enum Outcome {
    Full,
    Quiet,
    /// A list instead of a view: search and find answer with rows of their own.
    Hits(serde_json::Value),
    /// A payload instead of a view: attachment paths are read, never written.
    Data(serde_json::Value),
}

#[derive(Serialize)]
struct Reply {
    ok: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    view: Option<View>,
    #[serde(skip_serializing_if = "Option::is_none")]
    error: Option<String>,
    /// The line the notice bar shows, when the request has one to say — 指令's own
    /// count of what landed and what was refused. Taken, not read: a notice is for
    /// the reply that produced it, and a second reply repeating it is the bar
    /// telling the user about something they already read.
    #[serde(skip_serializing_if = "Option::is_none")]
    notice: Option<String>,
    /// The `hits` list of a search or a find — present only on those replies.
    /// Carried under its own key rather than inside `view`, because neither
    /// answer changed anything, and a shell that got a full view back for a
    /// keystroke would repaint the whole editor.
    #[serde(skip_serializing_if = "Option::is_none")]
    hits: Option<serde_json::Value>,
    /// A payload of another kind — today only `attachmentPaths`, whose answer is
    /// a map of ids to files. Under its own key for the same reason `hits` is.
    #[serde(skip_serializing_if = "Option::is_none")]
    data: Option<serde_json::Value>,
}

pub struct Session {
    pub(crate) repo: Arc<SqliteRepository>,
    pub(crate) persistence: PersistenceService,
    pub(crate) doc: Document,
    pub(crate) hist: History,
    pub(crate) ws: Workspace,
    /// SPEC §四十一's area: the catalog, its id watermarks, and the area's own
    /// undo bookkeeping. Held here rather than in Kotlin because the writes need
    /// it — `Command::Update*` is handed the row *before* and the row *after*, and
    /// only the owner of the catalog has the first of those.
    pub(crate) org: Organizer,
    pub(crate) settings: Settings,
    pub(crate) active: Option<PageId>,
    pub(crate) theme: String,
    pub(crate) recents: Vec<PageId>,
    pub(crate) can_undo: bool,
    pub(crate) can_redo: bool,
    pub(crate) notice: Option<String>,
    /// LAN sync, started the first time the 同步 page is opened. `None` until
    /// then, so a session that never opens that page spawns no threads and
    /// listens on no port (`crate::sync`).
    pub(crate) sync: Option<crate::sync::Sync>,
    /// Whether the device is on Wi-Fi, told by the shell (ADR-0032).
    ///
    /// A fact only the platform can answer: `ConnectivityManager` lives on the
    /// Kotlin side, and there is no Rust-side way to ask which transport the
    /// default route uses. `Session` holds it rather than deciding from it, so
    /// the policy — what the timer does when the answer is true — stays in
    /// `crate::sync` next to the interval it changes. `false` until told: a
    /// library that has not been told its transport yet is not going to be
    /// dialled every ten seconds on the strength of an absence of evidence.
    pub(crate) on_wifi: bool,
    /// The instant a *content* write last landed — a block, an organizer row, an
    /// undo step — as unix seconds, `0` when nothing is pending.
    ///
    /// The auto-sync timer reads it: a fresh write is worth pushing inside a
    /// couple of seconds rather than letting it sit out the rest of the window.
    /// Navigation side effects (`mark_opened`, `persist_expanded`) deliberately
    /// do not touch it — a recents entry is not a change a peer merges. `Cell`
    /// because `record` takes `&self`.
    pub(crate) dirty_at: Cell<u64>,
    /// M5 · where imported bytes live: `<data_dir>/attachments`, the same folder
    /// the desktop uses, so a library copied between the two keeps its pictures.
    pub(crate) attachments: AttachmentStore,
    /// The rows behind those bytes, read once at open and kept current by
    /// `importAttachment`. A lookup that hits the store per request would make
    /// drawing a page's pictures a query per picture.
    pub(crate) attachment_cache: HashMap<AttachmentId, Attachment>,
}

impl Session {
    /// Open (or create) the library in `data_dir` and load it.
    ///
    /// `data_dir` is handed in rather than discovered: `quire-core`'s placement
    /// rules read `%APPDATA%` on Windows and have no answer on Android, where
    /// the app's private files directory is a fact only the Activity knows. The
    /// directory is the same `Quire` folder a desktop install makes, so the
    /// store sees a per-user directory on both platforms and never has to ask
    /// which one it is on.
    pub fn open(data_dir: &str) -> Result<Session, String> {
        let dir = PathBuf::from(data_dir);
        std::fs::create_dir_all(&dir)
            .map_err(|e| format!("cannot create {}: {e}", dir.display()))?;

        let db_path = dir.join("quire.db");
        let (repo, report) = SqliteRepository::open_at(&db_path, None).map_err(|e| e.to_string())?;
        let state = repo.load().map_err(|e| e.to_string())?;

        // Blocks are stored as one flat `Vec<Block>`; the document wants them
        // grouped per page. `set_page_blocks` also walks the id generator past
        // the highest id it sees, so a freshly allocated block can never collide
        // with a loaded one.
        let mut doc = Document::new(0);
        let mut by_page: HashMap<PageId, Vec<Block>> = HashMap::new();
        for block in &state.blocks {
            by_page.entry(block.page).or_default().push(block.clone());
        }
        for (page, blocks) in by_page {
            doc.set_page_blocks(page, blocks);
        }

        let ws = Workspace::from_persisted(&state.pages);
        let (settings, meta) = Settings::from_state(&state);
        let theme = settings.theme().unwrap_or(DEFAULT_THEME).to_string();
        let recents = parse_recents(meta.get(META_RECENTS), &ws);
        // Open where the user left off, falling back to the first page in tree
        // order: a client that opens on nothing looks broken.
        let active = recents.iter().copied().find(|p| ws.contains(*p)).or_else(|| ws.first_root());

        let mut notice = None;
        if let Some(from) = &report.recovered_from {
            notice = Some(format!("数据库已损坏 — 已从备份恢复（{}）", from.display()));
        } else if report.migrated_from.is_some() {
            notice = Some("资料库已移至用户配置目录".to_string());
        }

        // SPEC §四十一's catalog, read whole beside the pages. A failure here is
        // not a failure to open: the pages half still works, and the honest answer
        // is an area that draws nothing plus the reason in the notice bar.
        let (org, org_notice) = Organizer::load(&repo);
        if notice.is_none() {
            notice = org_notice;
        }

        let repo = Arc::new(repo);
        let persistence =
            PersistenceService::with_default_clock(repo.clone()).with_database_snapshots(&repo);

        // The attachment rows beside the pages. A library whose attachment table
        // cannot be read still opens: the pictures are what is missing, not the
        // document.
        let attachment_cache: HashMap<AttachmentId, Attachment> = repo
            .load_attachments()
            .unwrap_or_default()
            .into_iter()
            .map(|att| (att.id, att))
            .collect();

        let mut session = Session {
            repo,
            persistence,
            doc,
            hist: History::default(),
            ws,
            org,
            settings,
            active,
            theme,
            recents,
            can_undo: false,
            can_redo: false,
            notice,
            // Not started here: the engine spawns four threads and binds a port,
            // and an app that never opens the 同步 page should do neither.
            sync: None,
            // Answered by the first `syncTransport` request; see the field.
            on_wifi: false,
            dirty_at: Cell::new(0),
            attachments: AttachmentStore::for_db(Some(&db_path)),
            attachment_cache,
        };
        // The organizer stamps every write with this device's id (the row's
        // revision), so it has to know it — read once here and kept for the
        // session, because a device whose id changed between two writes would
        // order neither against the peer's.
        let device = session.sync_self_info().id;
        session.org.set_device(&device);
        Ok(session)
    }

    /// The reply to `open`: the view, plus a startup notice if there is one.
    pub fn view_reply(&self) -> String {
        self.reply(Outcome::Full)
    }

    /// Write everything queued now. The `close` path, so a process that is
    /// going away does not take the last edit with it.
    pub fn flush(&self) -> Result<(), String> {
        self.persistence.force_flush().map_err(|e| e.to_string())
    }

    /// Rebuild everything this session holds in memory from the file.
    ///
    /// Used by LAN sync after a merged snapshot has been written: the rows are in
    /// the database but the document, the page tree, the organizer and the
    /// watermarks are all stale. The undo stacks are dropped on purpose — their
    /// entries name rows the merge may have replaced, and a step that "reverts" a
    /// row nobody asked about is worse than losing the stack.
    pub(crate) fn reload_in_memory(&mut self) -> Result<(), String> {
        let state = self.repo.load().map_err(|e| e.to_string())?;

        let mut doc = Document::new(0);
        let mut by_page: HashMap<PageId, Vec<quire_core::core::Block>> = HashMap::new();
        for block in &state.blocks {
            by_page.entry(block.page).or_default().push(block.clone());
        }
        for (page, blocks) in by_page {
            doc.set_page_blocks(page, blocks);
        }
        self.doc = doc;

        self.ws = Workspace::from_persisted(&state.pages);
        let (settings, meta) = Settings::from_state(&state);
        self.settings = settings;
        self.theme = self.settings.theme().unwrap_or(DEFAULT_THEME).to_string();
        self.recents = parse_recents(meta.get(META_RECENTS), &self.ws);
        self.active = self
            .active
            .filter(|p| self.ws.contains(*p))
            .or_else(|| self.ws.first_root());

        // The device id the organizer stamps into every write's revision is kept
        // across the reload: the catalog is rebuilt, this device's identity is not.
        let device = self.org.device().to_string();
        let (mut org, _org_notice) = Organizer::load(&self.repo);
        org.set_device(&device);
        self.org = org;

        self.hist = History::default();
        self.can_undo = false;
        self.can_redo = false;
        Ok(())
    }

    /// Handle one request body and answer with one JSON object.
    pub fn dispatch(&mut self, body: &str) -> String {
        let request: Request = match serde_json::from_str(body) {
            Ok(r) => r,
            Err(e) => return error_reply(&format!("bad request: {e}")),
        };
        match self.run(request) {
            Ok(outcome) => self.reply(outcome),
            Err(e) => error_reply(&e),
        }
    }

    fn reply(&self, outcome: Outcome) -> String {
        let mut hits = None;
        let mut data = None;
        let reply = Reply {
            ok: true,
            view: match outcome {
                Outcome::Full => Some(self.view()),
                Outcome::Quiet => None,
                Outcome::Hits(rows) => {
                    hits = Some(rows);
                    None
                }
                Outcome::Data(rows) => {
                    data = Some(rows);
                    None
                }
            },
            error: None,
            notice: self.notice.clone(),
            hits,
            data,
        };
        serde_json::to_string(&reply).unwrap_or_else(|e| error_reply(&format!("encode failed: {e}")))
    }

    fn view(&self) -> View {
        let active = self.active;
        View {
            pages: view::pages(&self.ws),
            blocks: active.map(|p| view::blocks(&self.doc, p)).unwrap_or_default(),
            active_page: active.map(|p| p.0),
            title: active.map(|p| view::title(&self.ws, p)).unwrap_or_default(),
            icon: active.and_then(|p| self.ws.get(p)).map(|r| r.icon.clone()).unwrap_or_default(),
            locked: active.map(|p| self.ws.is_locked(p)).unwrap_or(false),
            theme: self.theme.clone(),
            auto_input: self.auto_input(),
            recents: self.recents.iter().map(|p| p.0).collect(),
            favorites: self.ws.favorites().into_iter().map(|p| p.0).collect(),
            can_undo: self.can_undo,
            can_redo: self.can_redo,
            org_can_undo: self.org.can_undo(),
            org_can_redo: self.org.can_redo(),
            notice: self.notice.clone(),
            page_count: self.ws.len(),
            org: view::org_catalog(self.org.catalog()),
            sync: self.sync_view(),
        }
    }

    fn run(&mut self, request: Request) -> Result<Outcome, String> {
        match request {
            Request::Boot => Ok(Outcome::Full),
            Request::Tick => {
                self.persistence.flush_if_due().map_err(|e| e.to_string())?;
                // LAN sync's progress rides this tick. The engine's threads block
                // until the session answers them, and this is the session's one
                // heartbeat — so a cycle advances without a timer of its own, and
                // an idle app's second still answers with nothing to draw.
                Ok(if self.sync_pump() {
                    Outcome::Full
                } else {
                    Outcome::Quiet
                })
            }
            Request::Flush => {
                self.persistence.force_flush().map_err(|e| e.to_string())?;
                Ok(Outcome::Quiet)
            }
            Request::OpenPage { page } => self.open_page(PageId(page)),
            Request::CreatePage { parent, title } => {
                self.create_page(parent.map(PageId), title)
            }
            Request::RenamePage { page, title } => self.rename_page(PageId(page), title),
            Request::DeletePage { page } => self.delete_page(PageId(page)),
            Request::ToggleFavorite { page } => self.toggle_favorite(PageId(page)),
            Request::ToggleExpanded { page } => self.toggle_expanded(PageId(page)),
            Request::SetPageLocked { page, locked } => self.set_locked(PageId(page), locked),
            Request::SetTheme { theme } => self.set_theme(&theme),
            Request::SetAutoInput { on } => self.set_auto_input(on),
            Request::SetBlockText { block, text } => {
                self.block_command(block, |id| Command::ReplaceText { id, text: text.clone() }, true)
            }
            Request::InsertBlockAfter { block, kind, text } => {
                let kind = parse_kind(&kind)?;
                self.block_command(
                    block,
                    move |id| Command::InsertBlockAfter { id, kind, text: text.clone() },
                    false,
                )
            }
            Request::AppendBlock { kind, text } => {
                let kind = parse_kind(&kind)?;
                let page = self.active.ok_or("no page is open")?;
                self.exec(page, Command::AppendBlock { kind, text }, false)
            }
            Request::DeleteBlock { block } => {
                self.block_command(block, |id| Command::DeleteBlock { id }, false)
            }
            Request::SetBlockKind { block, kind } => {
                let kind = parse_kind(&kind)?;
                self.block_command(block, move |id| Command::SetBlockType { id, kind }, false)
            }
            Request::ToggleChecked { block } => {
                self.block_command(block, |id| Command::ToggleTodoChecked { id }, false)
            }
            Request::ToggleFold { block } => {
                self.block_command(block, |id| Command::ToggleFold { id }, false)
            }
            Request::MoveBlock { block, delta } => {
                self.block_command(block, move |id| Command::MoveBlock { id, delta }, false)
            }
            Request::MoveBlockTo { block, index } => {
                self.block_command(block, move |id| Command::MoveBlockTo { id, index }, false)
            }
            Request::IndentList { block } => {
                self.block_command(block, |id| Command::IndentList { id }, false)
            }
            Request::OutdentList { block } => {
                self.block_command(block, |id| Command::OutdentList { id }, false)
            }
            Request::Undo => self.walk_history(true),
            Request::Redo => self.walk_history(false),

            // ─── M4 · search ────────────────────────────────────────────────
            //
            // Neither arm touches the document, so neither answers with the
            // view: the reply carries `hits` and the shell redraws one panel.
            Request::Search { query, limit } => {
                let text = query.trim().to_string();
                if text.is_empty() {
                    return Ok(Outcome::Hits(serde_json::json!({
                        "query": "",
                        "hits": [],
                    })));
                }
                let mut req = SearchRequest::new(&text);
                if let Some(n) = limit {
                    req.limit = n.clamp(1, 200);
                }
                // The query reads the SQLite index, and a keystroke's worth of
                // edits may still be sitting in the debounced writer. Flushing
                // here is what makes the note typed a moment ago findable; on a
                // palette keystroke the pending set is a handful of rows, and a
                // failed flush is not the search's error to report.
                let _ = self.persistence.force_flush();
                let service = SearchService::new(self.repo.clone());
                let found = service.search(&req).map_err(|e| e.to_string())?;
                let rows: Vec<serde_json::Value> = found
                    .iter()
                    .map(|hit| {
                        serde_json::json!({
                            "page": hit.page.0,
                            "title": hit.title,
                            "snippet": hit.snippet,
                            "block": hit.block.map(|b| b.0),
                            "score": hit.score,
                        })
                    })
                    .collect();
                Ok(Outcome::Hits(serde_json::json!({
                    "query": text,
                    "hits": rows,
                })))
            }
            Request::Find { term } => {
                let page = self.active.ok_or("no page is open")?;
                let found = FindSession::new(&term, self.doc.page_blocks(page));
                let rows: Vec<serde_json::Value> = found
                    .hits()
                    .iter()
                    .map(|hit| {
                        serde_json::json!({
                            "block": hit.block.0,
                            "start": hit.start,
                            "end": hit.end,
                        })
                    })
                    .collect();
                Ok(Outcome::Hits(serde_json::json!({
                    "term": term,
                    "page": page.0,
                    "total": rows.len(),
                    "hits": rows,
                })))
            }

            // ─── M5 · attachments ────────────────────────────────────────────
            //
            // Import is two steps that must not be split: the bytes land in the
            // store, and the command that names them lands in the same breath —
            // a row pointing at a file nobody wrote is invisible to every later
            // sweep, and bytes nobody points at are an orphan the moment the
            // import returns.
            Request::ImportAttachment { block, path, image } => {
                let page = self.active.ok_or("no page is open")?;
                let from = PathBuf::from(&path);
                if !from.is_file() {
                    return Err(format!("找不到要导入的文件：{path}"));
                }
                let id = self.next_attachment_id();
                // A picture first when the shell says "image"; anything this
                // build cannot decode becomes a file block rather than a
                // failure, because the user asked for *their* file, not for a
                // decoder.
                let imported = match image.unwrap_or(true) {
                    true => self
                        .attachments
                        .import_file(id, &from)
                        .or_else(|_| self.attachments.import_any_file(id, &from)),
                    false => self.attachments.import_any_file(id, &from),
                };
                let att = imported.map_err(|e| e.to_string())?;
                let is_image = att.mime.starts_with("image/");
                let cmd = if is_image {
                    Command::InsertImage { id: BlockId(block), attachment: att.clone() }
                } else {
                    Command::InsertFile { id: BlockId(block), attachment: att.clone() }
                };
                let outcome = self.exec(page, cmd, false)?;
                self.attachment_cache.insert(att.id, att);
                Ok(outcome)
            }
            Request::AttachmentPaths { ids } => {
                let mut rows = serde_json::Map::new();
                for raw in ids {
                    let Some(att) = self.attachment_cache.get(&AttachmentId(raw)) else {
                        continue;
                    };
                    rows.insert(
                        raw.to_string(),
                        serde_json::json!({
                            "id": raw,
                            "path": self.attachments.display_path(att).to_string_lossy(),
                            "source": self.attachments.stored_path(att).to_string_lossy(),
                            "name": att.name,
                            "mime": att.mime,
                            "bytes": att.bytes,
                            "width": att.width,
                            "height": att.height,
                        }),
                    );
                }
                Ok(Outcome::Data(serde_json::json!({ "attachments": rows })))
            }
            Request::SetImageWidth { block, percent } => {
                let page = self.active.ok_or("no page is open")?;
                self.exec(
                    page,
                    Command::SetImageWidth { id: BlockId(block), percent: percent.clamp(10, 100) },
                    false,
                )
            }

            // ─── SPEC §四十一 ────────────────────────────────────────────────
            //
            // Every one of these answers with the whole view. That is not the
            // cheap answer — an organizer edit echoes the catalog back, and a
            // catalog is a few hundred rows — but it is the *correct* one: the row
            // the user just typed into has a new `edited` instant this side
            // stamped, a smart view may have gained or lost the task, and the
            // counts in the chips moved. The Kotlin side debounces the two fields
            // a person types into, which is what keeps that cost off the keystroke
            // path.
            Request::OrgAddNote { body, tags, ref_note } => {
                self.org_op(|org, doc, hist| org.add_note(doc, hist, body, tags, ref_note))
            }
            Request::OrgNoteContent { note, body, tags } => self.org_op(|org, doc, hist| {
                org.set_note_content(doc, hist, note, body, tags)
            }),
            Request::OrgNoteTitle { note, title } => {
                self.org_op(|org, doc, hist| org.note_title(doc, hist, note, title))
            }
            Request::OrgNoteBody { note, body } => {
                self.org_op(|org, doc, hist| org.note_body(doc, hist, note, body))
            }
            Request::OrgNotePinned { note, pinned } => {
                self.org_op(|org, doc, hist| org.note_pinned(doc, hist, note, pinned))
            }
            Request::OrgNoteTags { note, tags } => {
                self.org_op(|org, doc, hist| org.note_tags(doc, hist, note, tags))
            }
            Request::OrgDeleteNote { note } => {
                // 回收站 (core ADR-0003): the UI's 🗑 *bins* the note — an
                // `UpdateNote` that stamps `deleted_at` — and only `OrgPurgeNote`
                // removes it. The verb kept its name because the button did.
                self.org_op(|org, doc, hist| org.trash_note(doc, hist, note))
            }
            Request::OrgQuickAdd { list, title, tags, due } => self.org_op(|org, doc, hist| {
                org.quick_add(doc, hist, list, title, tags, due)
            }),
            Request::OrgTaskTitle { task, title } => {
                self.org_op(|org, doc, hist| org.task_title(doc, hist, task, title))
            }
            Request::OrgTaskNotes { task, notes } => {
                self.org_op(|org, doc, hist| org.task_notes(doc, hist, task, notes))
            }
            Request::OrgTaskDone { task, done } => {
                self.org_op(|org, doc, hist| org.task_done(doc, hist, task, done))
            }
            Request::OrgTaskPriority { task, slot } => {
                self.org_op(|org, doc, hist| org.task_priority(doc, hist, task, slot))
            }
            Request::OrgTaskDue { task, due } => {
                self.org_op(|org, doc, hist| org.task_due(doc, hist, task, due))
            }
            Request::OrgTaskRepeat { task, slot } => {
                self.org_op(|org, doc, hist| org.task_repeat(doc, hist, task, slot))
            }
            Request::OrgTaskTags { task, tags } => {
                self.org_op(|org, doc, hist| org.task_tags(doc, hist, task, tags))
            }
            Request::OrgTaskList { task, list } => {
                self.org_op(|org, doc, hist| org.task_list(doc, hist, task, list))
            }
            Request::OrgDeleteTask { task } => {
                // The tasks' half of the same rule: 🗑 bins, 彻底删除 removes.
                self.org_op(|org, doc, hist| org.trash_task(doc, hist, task))
            }
            Request::OrgRestoreNote { note } => {
                self.org_op(|org, doc, hist| org.restore_note(doc, hist, note))
            }
            Request::OrgRestoreTask { task } => {
                self.org_op(|org, doc, hist| org.restore_task(doc, hist, task))
            }
            Request::OrgPurgeNote { note } => {
                self.org_op(|org, doc, hist| org.purge_note(doc, hist, note))
            }
            Request::OrgPurgeTask { task } => {
                self.org_op(|org, doc, hist| org.purge_task(doc, hist, task))
            }
            Request::OrgEmptyBin { task } => {
                if task {
                    let count = self.org.empty_task_bin(&mut self.doc, &mut self.hist)?;
                    self.notice = Some(format!("已清空回收站，{count} 项"));
                } else {
                    let count = self.org.empty_note_bin(&mut self.doc, &mut self.hist)?;
                    self.notice = Some(format!("已清空回收站，{count} 项"));
                }
                Ok(Outcome::Full)
            }
            Request::OrgSubtaskAdd { task } => {
                self.org_op(|org, doc, hist| org.subtask_add(doc, hist, task))
            }
            Request::OrgSubtaskTitle { task, subtask, title } => self.org_op(|org, doc, hist| {
                org.subtask_title(doc, hist, task, subtask, title)
            }),
            Request::OrgSubtaskDone { task, subtask, done } => self.org_op(|org, doc, hist| {
                org.subtask_done(doc, hist, task, subtask, done)
            }),
            Request::OrgSubtaskDelete { task, subtask } => self.org_op(|org, doc, hist| {
                org.subtask_delete(doc, hist, task, subtask)
            }),
            Request::OrgCreateList { name } => {
                self.org_op(|org, doc, hist| org.create_list(doc, hist, name))
            }
            Request::OrgListName { list, name } => {
                self.org_op(|org, doc, hist| org.list_name(doc, hist, list, name))
            }
            Request::OrgListColor { list, slot } => {
                self.org_op(|org, doc, hist| org.list_color(doc, hist, list, slot))
            }
            Request::OrgDeleteList { list } => {
                self.org_op(|org, doc, hist| org.delete_list(doc, hist, list))
            }
            Request::OrgCommands { task, json } => {
                let (changes, line) = self
                    .org
                    .apply_commands(&mut self.doc, &mut self.hist, task, &json)?;
                self.record(changes);
                self.notice = Some(line);
                Ok(Outcome::Full)
            }
            Request::OrgUndo => self.walk_org_history(true),
            Request::OrgRedo => self.walk_org_history(false),

            // ─── LAN sync ───────────────────────────────────────────────────
            //
            // `SyncState` is the page being opened, and it is what starts the
            // engine. So does `SyncNow`/`SyncNowAll`, and — since ADR-0032 — so
            // does `SyncOpen`, which the shell sends at launch: sync is on when
            // the app opens, not after a visit to a page.
            Request::SyncState => {
                self.sync_ensure()?;
                self.sync_pump();
                Ok(Outcome::Full)
            }
            Request::SyncOpen => {
                // Idempotent, and deliberately answered `Quiet`: it changes no
                // row and no peer, only which threads exist. The engine's first
                // `Discovered` jobs will produce real updates a tick later.
                self.sync_ensure()?;
                Ok(Outcome::Quiet)
            }
            Request::SyncTransport { wifi, kick } => {
                self.on_wifi = wifi;
                if let Some(s) = self.sync.as_mut() {
                    s.set_wifi(wifi);
                }
                // `kick` is the caller's "round now" — both the transport *change*
                // (Network.observe guards its own duplicates) and the shell's
                // return-to-foreground catch-up, where the answer may already be
                // `true` and still deserve a round. The timer's own window decides
                // nothing here: the caller asked for this one.
                if kick && wifi {
                    if let Some(s) = self.sync.as_mut() {
                        s.round_now();
                    }
                }
                Ok(Outcome::Quiet)
            }
            Request::SyncSetAuto { on } => {
                self.sync_set_auto(on)?;
                Ok(Outcome::Full)
            }
            Request::SyncSetInterval { seconds } => {
                self.sync_set_interval(seconds)?;
                Ok(Outcome::Full)
            }
            Request::SyncSetName { name } => {
                self.sync_set_name(&name)?;
                Ok(Outcome::Full)
            }
            Request::SyncPair { id } => {
                self.sync_pair(&id)?;
                Ok(Outcome::Full)
            }
            Request::SyncNow { id } => {
                self.sync_now(&id)?;
                Ok(Outcome::Full)
            }
            Request::SyncNowAll => {
                self.sync_now_all()?;
                Ok(Outcome::Full)
            }
            Request::SyncForget { id } => {
                self.sync_forget_peer(&id)?;
                Ok(Outcome::Full)
            }
            Request::SyncQrPull { id, name, address } => {
                self.sync_qr_pull(&id, &name, &address)?;
                Ok(Outcome::Full)
            }
            Request::SyncConnect { address } => {
                self.sync_connect(&address)?;
                Ok(Outcome::Full)
            }
        }
    }

    /// One organizer write: run it, hand the changes it planned to the writer, and
    /// answer with the whole view.
    ///
    /// The three borrows are disjoint fields, which is why this can be one closure
    /// rather than three accessor methods on `Session`.
    fn org_op(
        &mut self,
        op: impl FnOnce(&mut Organizer, &mut Document, &mut History) -> Result<Vec<Change>, String>,
    ) -> Result<Outcome, String> {
        let changes = op(&mut self.org, &mut self.doc, &mut self.hist)?;
        self.record(changes);
        self.touch_dirty();
        Ok(Outcome::Full)
    }

    /// Stamp [Session::dirty_at]: a content write just landed, and the auto-sync
    /// timer is entitled to push it ahead of its window.
    fn touch_dirty(&self) {
        self.dirty_at
            .set(quire_core::services::sync::engine::now_unix());
    }

    /// Undo or redo inside the area — always [`ORGANIZER_STACK`], never the open
    /// page's, so a step here cannot reach a document edit and vice versa.
    fn walk_org_history(&mut self, undo: bool) -> Result<Outcome, String> {
        let changes = if undo {
            self.org.undo(&mut self.doc, &mut self.hist)
        } else {
            self.org.redo(&mut self.doc, &mut self.hist)
        };
        match changes {
            Some(changes) => {
                self.record(changes);
                self.touch_dirty();
            }
            // Nothing left in that direction: the step must not be remembered as
            // having happened, or the button stays lit over an empty stack.
            None => self.org.set_exhausted(undo),
        }
        Ok(Outcome::Full)
    }

    /// Run one command against the page that owns `block`.
    ///
    /// The page is derived from the block rather than passed in: a client that
    /// had to name both would be a client that could name them inconsistently,
    /// and the core already knows which page a block belongs to.
    fn block_command(
        &mut self,
        block: u64,
        make: impl FnOnce(BlockId) -> Command,
        quiet: bool,
    ) -> Result<Outcome, String> {
        let id = BlockId(block);
        let page = self
            .doc
            .block(id)
            .map(|b| b.page)
            .ok_or_else(|| format!("no such block: {block}"))?;
        self.exec(page, make(id), quiet)
    }

    fn exec(&mut self, page: PageId, cmd: Command, quiet: bool) -> Result<Outcome, String> {
        if self.ws.is_locked(page) {
            return Err("this page is read-only".into());
        }
        if let Some(changes) = command::exec(&mut self.doc, &mut self.hist, page, cmd) {
            self.persistence.record(changes);
            self.touch_dirty();
            self.can_undo = true;
            self.can_redo = false;
        }
        Ok(if quiet { Outcome::Quiet } else { Outcome::Full })
    }

    /// One past the highest attachment id this library has — the same rule the
    /// page tree applies to pages, and the reason the whole attachment table is
    /// read at open.
    fn next_attachment_id(&self) -> AttachmentId {
        let max = self.attachment_cache.keys().map(|id| id.0).max().unwrap_or(0);
        AttachmentId(max + 1)
    }

    fn walk_history(&mut self, undo: bool) -> Result<Outcome, String> {
        let page = self.active.ok_or("no page is open")?;
        if self.ws.is_locked(page) {
            return Err("this page is read-only".into());
        }
        let changes = if undo {
            command::undo(&mut self.doc, &mut self.hist, page)
        } else {
            command::redo(&mut self.doc, &mut self.hist, page)
        };
        match changes {
            Some(changes) => {
                self.persistence.record(changes);
                self.touch_dirty();
                self.can_undo = true;
                self.can_redo = true;
            }
            // Nothing left in that direction: the step must not be remembered as
            // having happened, or the button stays lit over an empty stack.
            None => {
                if undo {
                    self.can_undo = false;
                } else {
                    self.can_redo = false;
                }
            }
        }
        Ok(Outcome::Full)
    }

    // ─── the page tree ──────────────────────────────────────────────────────
    //
    // These are the writes with no `Command` behind them. Each pairs its
    // in-memory edit with the `Change` that persists it and flushes at once:
    // page structure is small, rare and the thing a lost write is most visible
    // in — a page that vanished, a rename that did not stick.

    fn open_page(&mut self, page: PageId) -> Result<Outcome, String> {
        if !self.ws.contains(page) {
            return Err(format!("no such page: {}", page.0));
        }
        self.active = Some(page);
        // Walking into a deep page has to open every branch above it, or the
        // row the user is looking at is not on screen.
        self.ws.expand_ancestors(page);
        self.mark_opened(page);
        self.persist_expanded();
        Ok(Outcome::Full)
    }

    fn create_page(&mut self, parent: Option<PageId>, title: String) -> Result<Outcome, String> {
        if let Some(parent) = parent {
            if !self.ws.contains(parent) {
                return Err(format!("no such page: {}", parent.0));
            }
        }
        let id = self.ws.next_id();
        let title = if title.trim().is_empty() { UNTITLED.to_string() } else { title };
        let order = self.ws.append_order(parent);
        let page = Page {
            id,
            title: title.clone(),
            parent,
            order,
            favorite: false,
            // A new page opens its own branch: a parent whose child is hidden
            // looks like the create failed.
            expanded: true,
            font: PageFont::Default,
            full_width: false,
            small_text: false,
            icon: String::new(),
            cover: None,
            locked: false,
            template: false,
        };

        let mut changes = vec![Change::PageCreated(page)];
        let mut expand_parent = false;
        if let Some(parent) = parent {
            if let Some(rec) = self.ws.get(parent) {
                if !rec.expanded {
                    expand_parent = true;
                }
            }
        }
        if expand_parent {
            if let Some(parent) = parent {
                self.ws.set_expanded(parent, true);
                changes.push(Change::PageExpandedSet { id: parent, expanded: true });
            }
        }
        self.apply_now(changes)?;
        self.ws.insert(PageRec {
            id,
            title,
            parent,
            order,
            favorite: false,
            expanded: true,
            icon: String::new(),
            locked: false,
        });
        self.active = Some(id);
        self.mark_opened(id);
        self.touch_dirty();
        Ok(Outcome::Full)
    }

    fn rename_page(&mut self, page: PageId, title: String) -> Result<Outcome, String> {
        if !self.ws.contains(page) {
            return Err(format!("no such page: {}", page.0));
        }
        // The stored title is what the row shows, so an empty one is stored as
        // the untitled placeholder rather than as a blank row nobody can click.
        let title = if title.trim().is_empty() { UNTITLED.to_string() } else { title };
        self.ws.set_title(page, &title);
        self.apply_now(vec![Change::PageTitleSet { id: page, title }])?;
        self.touch_dirty();
        Ok(Outcome::Full)
    }

    fn delete_page(&mut self, page: PageId) -> Result<Outcome, String> {
        if !self.ws.contains(page) {
            return Err(format!("no such page: {}", page.0));
        }
        let gone = self.ws.remove_subtree(page);
        // Storage cascades sub-pages off one `PageDeleted`; the document holds
        // their blocks and has to be told page by page.
        self.apply_now(vec![Change::PageDeleted { id: page }])?;
        for id in &gone {
            self.doc.drop_page(*id);
        }
        self.recents.retain(|p| !gone.contains(p));
        if self.active.map(|a| gone.contains(&a)).unwrap_or(false) {
            self.active = self.ws.first_root();
        }
        self.save_recents();
        self.touch_dirty();
        Ok(Outcome::Full)
    }

    fn toggle_favorite(&mut self, page: PageId) -> Result<Outcome, String> {
        let value = !self.ws.get(page).ok_or_else(|| format!("no such page: {}", page.0))?.favorite;
        self.ws.set_favorite(page, value);
        // Persisted view state, not content: queued, not flushed (the desktop
        // reads it the same way, and a star is not worth a disk sync).
        self.record(vec![Change::PageFavoriteSet { id: page, favorite: value }]);
        // A star *is* content a peer merges (it rides on the page row), even
        // though it is not worth a disk sync.
        self.touch_dirty();
        Ok(Outcome::Full)
    }

    fn toggle_expanded(&mut self, page: PageId) -> Result<Outcome, String> {
        let value = !self.ws.get(page).ok_or_else(|| format!("no such page: {}", page.0))?.expanded;
        self.ws.set_expanded(page, value);
        self.record(vec![Change::PageExpandedSet { id: page, expanded: value }]);
        self.persist_expanded();
        Ok(Outcome::Full)
    }

    /// The read-only switch (SPEC §三十八 "lock"). A page property rather than
    /// an edit of the document, which is why it is stored the same way the
    /// favorites star is — and why undoing it is not on any stack (ADR-0044).
    fn set_locked(&mut self, page: PageId, locked: bool) -> Result<Outcome, String> {
        if !self.ws.contains(page) {
            return Err(format!("no such page: {}", page.0));
        }
        self.ws.set_locked(page, locked);
        self.apply_now(vec![Change::PageLockedSet { id: page, locked }])?;
        Ok(Outcome::Full)
    }

    /// Accept a theme id and persist it.
    ///
    /// The ids are AW's catalog (`aw-qtui/src/theme.h`'s `kThemes[]`), which
    /// both shells port: `ui/Theme.kt` here and `ui/Colors.slint` on the
    /// desktop. `system` is not a palette — it resolves against the device's
    /// colour scheme at paint time — but it is a value the settings row can
    /// hold, so it is accepted like the rest.
    ///
    /// `dark` is the pre-catalog spelling of `midnight`. An older shell wrote
    /// it into the shared `quire.db`, and both shells read that same row, so it
    /// is rewritten rather than rejected: a library that was left dark must not
    /// snap to the default just because the catalog arrived.
    fn set_theme(&mut self, theme: &str) -> Result<Outcome, String> {
        let theme = match theme {
            "dark" => "midnight",
            other if THEME_IDS.contains(&other) => other,
            other => return Err(format!("unknown theme: {other}")),
        };
        self.settings.set_theme(theme);
        self.theme = theme.to_string();
        self.record(vec![Change::SettingSet {
            key: Settings::KEY_THEME.to_string(),
            value: theme.to_string(),
        }]);
        Ok(Outcome::Full)
    }

    /// Whether 收件箱 opens its input box on arrival — the desktop's
    /// `setting_flag_or("notes.auto_input", true)` read off the same row.
    fn auto_input(&self) -> bool {
        self.settings
            .get(KEY_AUTO_INPUT)
            .map(|value| value == "1")
            .unwrap_or(true)
    }

    /// Persist 收件箱's 启动时自动弹出输入框, so the choice is the library's and
    /// the other shell sees it. Written as "1"/"0" like every other flag row, and
    /// only written at all once someone has touched the switch.
    fn set_auto_input(&mut self, on: bool) -> Result<Outcome, String> {
        let value = if on { "1" } else { "0" };
        self.settings.set(KEY_AUTO_INPUT, value);
        self.record(vec![Change::SettingSet {
            key: KEY_AUTO_INPUT.to_string(),
            value: value.to_string(),
        }]);
        Ok(Outcome::Full)
    }

    // ─── persistence plumbing ───────────────────────────────────────────────

    /// Apply changes now, in one transaction, instead of queueing them.
    pub(crate) fn apply_now(&self, changes: Vec<Change>) -> Result<(), String> {
        self.repo.apply(&changes).map_err(|e| e.to_string())
    }

    fn record(&self, changes: Vec<Change>) {
        self.persistence.record(changes);
    }

    /// Remember a page as opened: newest first, capped, and written to `meta`.
    fn mark_opened(&mut self, page: PageId) {
        self.recents.retain(|p| *p != page);
        self.recents.insert(0, page);
        self.recents.truncate(MAX_RECENTS);
        self.record(vec![Change::MetaSet {
            key: META_RECENTS.to_string(),
            value: join_ids(&self.recents),
        }]);
    }

    /// The open branches, in the core's own `sidebar.expanded` shape — the key
    /// `Settings::expanded_pages` reads, so a fold made here is folded in the
    /// other shells too.
    fn persist_expanded(&self) {
        let mut settings = Settings::new();
        settings.set_expanded_pages(&self.ws.expanded_ids());
        if let Some(value) = settings.get(Settings::KEY_EXPANDED) {
            self.record(vec![Change::SettingSet {
                key: Settings::KEY_EXPANDED.to_string(),
                value: value.to_string(),
            }]);
        }
    }

    /// Write the recents list immediately (deleting a page rewrites it, and a
    /// stale id there would be a row pointing at nothing next launch).
    fn save_recents(&self) {
        self.record(vec![Change::MetaSet {
            key: META_RECENTS.to_string(),
            value: join_ids(&self.recents),
        }]);
        let _ = self.persistence.force_flush();
    }
}

fn parse_kind(kind: &str) -> Result<BlockKind, String> {
    if kind.is_empty() {
        return Ok(BlockKind::Paragraph);
    }
    BlockKind::try_from_str(kind).ok_or_else(|| format!("unknown block kind: {kind}"))
}

fn join_ids(ids: &[PageId]) -> String {
    ids.iter().map(|p| p.0.to_string()).collect::<Vec<_>>().join(",")
}

/// Parse `meta.recents`. Ids that no longer name a page are dropped here rather
/// than checked at every use — this is the one place the list enters the
/// session.
fn parse_recents(raw: Option<&str>, ws: &Workspace) -> Vec<PageId> {
    raw.unwrap_or("")
        .split(',')
        .filter_map(|part| part.trim().parse::<u64>().ok())
        .map(PageId)
        .filter(|id| ws.contains(*id))
        .take(MAX_RECENTS)
        .collect()
}

pub fn error_reply(message: &str) -> String {
    serde_json::to_string(&Reply {
        ok: false,
        view: None,
        error: Some(message.to_string()),
        notice: None,
        hits: None,
        data: None,
    })
    .unwrap_or_else(|_| "{\"ok\":false,\"error\":\"bridge failure\"}".to_string())
}
