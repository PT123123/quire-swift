import SwiftUI

// M4 · search. Two panels, one model file.
//
// The palette asks the whole library (FTS5, ranked, one hit per page) and the
// find bar asks the open page (every occurrence, by block and byte range). Both
// answers arrive under `hits` — see `rust/src/session.rs`'s `Search` / `Find` —
// because a query changes nothing and a shell that repainted the editor per
// keystroke would be paying for a view it already has.

// ─── the reply shapes ───────────────────────────────────────────────────────

struct SearchHit: Identifiable, Equatable {
    let page: Int64
    let title: String
    let snippet: String
    /// The block to land on when the page opens; `None` when the title matched.
    let block: Int64?
    let score: Double

    var id: String { "\(page)#\(block ?? -1)" }
}

struct FindHit: Identifiable, Equatable {
    let block: Int64
    let start: Int
    let end: Int

    var id: String { "\(block)#\(start)" }
}

/// One matched span, handed to the editor untouched (byte offsets, UTF-8).
/// The text view converts to UTF-16 at the last moment — the same line
/// `Marks.swift` draws, and the one place a Chinese character breaks if it
/// is drawn anywhere else.
struct TextSelection: Equatable {
    let block: Int64
    let start: Int
    let end: Int
}

struct FindPayload: Equatable {
    let term: String
    let page: Int64
    let total: Int
    let hits: [FindHit]

    static let empty = FindPayload(term: "", page: -1, total: 0, hits: [])
}

func parseSearchHit(_ json: JSON) -> SearchHit {
    return SearchHit(
        page: jlong(json, "page"),
        title: jstr(json, "title"),
        snippet: jstr(json, "snippet"),
        block: joptLong(json, "block"),
        score: (json["score"] as? Double) ?? 0
    )
}

func parseFind(_ json: JSON) -> FindPayload {
    return FindPayload(
        term: jstr(json, "term"),
        page: jlong(json, "page", -1),
        total: jint(json, "total"),
        hits: jdicts(json, "hits").map { hit in
            FindHit(
                block: jlong(hit, "block"),
                start: jint(hit, "start"),
                end: jint(hit, "end")
            )
        }
    )
}

// ─── the palette ────────────────────────────────────────────────────────────

/// The page palette: type, and the library answers. A row opens its page and
/// puts the caret on the matched block; Enter opens the best hit.
struct PaletteView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @FocusState private var focused: Bool

    var body: some View {
        ZStack(alignment: .top) {
            colors.scrim
                .ignoresSafeArea()
                .onTapGesture { session.closePalette() }

            VStack(spacing: 0) {
                field
                Rectangle()
                    .fill(colors.divider)
                    .frame(height: 1)
                results
                footer
            }
            .background(
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .fill(colors.sidebar)
            )
            .overlay(
                RoundedRectangle(cornerRadius: Radius.xl, style: .continuous)
                    .stroke(colors.plateBorder, lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.35), radius: 24, x: 0, y: 12)
            .padding(.horizontal, Spacing.lg)
            .padding(.top, 56)
        }
        .onAppear {
            session.paletteOpened()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }

    private var field: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(colors.textMuted)
            TextField("搜索全部页面", text: Binding(
                get: { session.paletteQuery },
                set: { session.paletteChanged($0) }
            ))
            .font(QuireType.body)
            .foregroundColor(colors.textPrimary)
            .tint(colors.accent)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled(true)
            .submitLabel(.go)
            .focused($focused)
            .onSubmit {
                if let first = session.paletteHits.first { session.pickPaletteHit(first) }
            }
            if session.paletteBusy {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: colors.textMuted))
                    .scaleEffect(0.7)
            } else if !session.paletteQuery.isEmpty {
                Button(action: { session.paletteChanged("") }) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundColor(colors.textMuted)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .frame(height: 52)
    }

    @ViewBuilder
    private var results: some View {
        let hits = session.paletteHits
        if hits.isEmpty {
            VStack(spacing: Spacing.xs) {
                Text(session.paletteQuery.trimmingCharacters(in: .whitespaces).isEmpty
                     ? "输入关键词，搜标题和正文"
                     : (session.paletteBusy ? "正在搜索…" : "没有匹配的页面"))
                    .font(QuireType.ui)
                    .foregroundColor(colors.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, Spacing.xl)
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(hits) { hit in
                        PaletteRowView(hit: hit) { session.pickPaletteHit(hit) }
                    }
                }
                .padding(.vertical, Spacing.xs)
            }
            .frame(maxHeight: 360)
        }
    }

    private var footer: some View {
        HStack(spacing: Spacing.sm) {
            Text("\(session.paletteHits.count) 个页面")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            Spacer()
            Text("回车打开第一个")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            Button("关闭") { session.closePalette() }
                .font(QuireType.caption)
                .foregroundColor(colors.accentText)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
        .background(colors.surface)
    }
}

struct PaletteRowView: View {
    let hit: SearchHit
    let action: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                HStack(spacing: Spacing.xs) {
                    Text(hit.title.isEmpty ? "未命名页面" : hit.title)
                        .font(QuireType.ui)
                        .foregroundColor(colors.textPrimary)
                        .lineLimit(1)
                    if hit.block == nil {
                        Text("标题")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundColor(colors.accentText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                RoundedRectangle(cornerRadius: Radius.xs, style: .continuous)
                                    .fill(colors.accentSoft)
                            )
                    }
                }
                if !hit.snippet.isEmpty {
                    Text(hit.snippet)
                        .font(QuireType.caption)
                        .foregroundColor(colors.textSecondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// ─── the in-page find bar ───────────────────────────────────────────────────

/// Sits above the page: the term, "3 / 12", and two steppers. The cursor lives
/// in `QuireSession` — it is view state, and a session that remembered it would
/// have to invalidate it on every edit.
struct FindBarView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "text.magnifyingglass")
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(colors.textMuted)
            TextField("页内查找", text: Binding(
                get: { session.findTerm },
                set: { session.findChanged($0) }
            ))
            .font(QuireType.ui)
            .foregroundColor(colors.textPrimary)
            .tint(colors.accent)
            .autocorrectionDisabled(true)
            .textInputAutocapitalization(.never)
            .submitLabel(.search)
            .focused($focused)
            .onSubmit { session.findStep(1) }

            Text(counter)
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .monospacedDigit()

            Button(action: { session.findStep(-1) }) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(colors.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(session.findHits.isEmpty)
            .accessibilityLabel(Text("上一个"))

            Button(action: { session.findStep(1) }) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundColor(colors.textSecondary)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .disabled(session.findHits.isEmpty)
            .accessibilityLabel(Text("下一个"))

            Button(action: { session.closeFind() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(colors.textMuted)
                    .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("关闭查找"))
        }
        .padding(.horizontal, Spacing.md)
        .frame(height: 44)
        .background(colors.surface)
        .overlay(alignment: .bottom) {
            Rectangle().fill(colors.divider).frame(height: 1)
        }
        .onAppear {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true }
        }
    }

    private var counter: String {
        let term = session.findTerm.trimmingCharacters(in: .whitespaces)
        if term.isEmpty { return "" }
        if session.findHits.isEmpty { return "无匹配" }
        return "\(session.findIndex + 1) / \(session.findHits.count)"
    }
}
