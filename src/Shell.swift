import SwiftUI
import UniformTypeIdentifiers

// The root and the shell: the palette, the startup state, and — once the library
// is open — the drawer, the four destinations, and the overlays that outlive any
// one of them.

struct QuireRoot: View {
    @ObservedObject var session: QuireSession
    @Environment(\.colorScheme) private var systemScheme

    var body: some View {
        let palette = resolveTheme(session.view?.theme ?? "midnight", systemDark: systemScheme == .dark)
        let colors = colorsFor(palette)
        ZStack {
            PageBackground(palette: palette)
            if let view = session.view {
                ShellView(session: session, view: view)
            } else {
                StartupView(error: session.error)
            }
            // Above every destination, so the palette is reachable from the
            // editor, the notes, the tasks and the settings alike.
            if session.paletteOpen {
                PaletteView(session: session)
                    .transition(.opacity)
                    .zIndex(20)
            }
        }
        .environment(\.quireColors, colors)
        .environment(\.themePalette, palette)
        .preferredColorScheme(preferredScheme(palette))
    }

    private func preferredScheme(_ palette: ThemePalette) -> ColorScheme? {
        if session.view?.theme == "system" { return nil }
        return palette.light ? .light : .dark
    }
}

struct StartupView: View {
    let error: String?
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(spacing: Spacing.md) {
            if let error = error {
                Text("资料库打不开")
                    .font(QuireType.h3)
                    .foregroundColor(colors.textPrimary)
                Text(error)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .multilineTextAlignment(.center)
                Text("如果提示找不到 native 库，说明应用包里没有 libquire_bridge.a —— 需要先把 rust/ 交叉编译到 aarch64-apple-ios 并放进 lib/ 目录。")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                    .multilineTextAlignment(.center)
            } else {
                ProgressView()
                    .progressViewStyle(CircularProgressViewStyle(tint: colors.accent))
                Text("正在打开资料库…")
                    .font(QuireType.ui)
                    .foregroundColor(colors.textMuted)
            }
        }
        .padding(Spacing.xxl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum ShellArea {
    case pages
    case notes
    case tasks
    case settings
}

struct ShellView: View {
    @ObservedObject var session: QuireSession
    let view: QuireView
    @Environment(\.quireColors) private var colors

    @State private var area: ShellArea = .notes
    @State private var drawerOpen = false
    @State private var blockMenuFor: Int64?
    @State private var pageMenuFor: Int64?
    @State private var renameFor: Int64?
    @State private var settingsTab = 0

    var body: some View {
        ZStack(alignment: .leading) {
            VStack(spacing: 0) {
                topBar
                if let notice = session.notice, !notice.isEmpty {
                    NoticeBarView(message: notice, onDismiss: session.dismissNotice)
                }
                if let error = session.error, !error.isEmpty {
                    ErrorBarView(message: error, onDismiss: session.dismissError)
                }
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            VStack {
                Spacer()
                if let bar = session.undoBar {
                    UndoBarView(bar: bar)
                } else if let flash = session.flash {
                    SentToastView(flash: flash)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .padding(.bottom, 72)

            drawerLayer
        }
        .onChange(of: session.flash?.token) { token in
            guard let token = token else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 3.0) {
                session.clearFlash(token: token)
            }
        }
        .onAppear { session.openNotes() }
        // The palette can open a page from any destination; the editor is where
        // that page actually shows up.
        .onChange(of: session.pagesAreaRequests) { _ in
            area = .pages
        }
        // M5: the system picker, driven by the block menu. The URL it hands back
        // is security-scoped and dies when this closure returns — copying it is
        // `session.importAttachment`'s first job.
        .fileImporter(
            isPresented: Binding(
                get: { session.attachRequest != nil },
                set: { if !$0 { session.attachRequest = nil } }
            ),
            allowedContentTypes: session.attachRequest?.imageOnly == true ? [.image] : [.item],
            allowsMultipleSelection: false
        ) { result in
            let request = session.attachRequest
            session.attachRequest = nil
            guard let request = request, case .success(let urls) = result, let url = urls.first else {
                return
            }
            session.importAttachment(block: request.block, image: request.imageOnly, url: url)
        }
        .onChange(of: session.orgCompose) { compose in
            if compose == .closed {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                    if let message = session.takeStagedFlash() {
                        session.flashSent(message)
                    }
                }
            }
        }
        .sheet(item: Binding(
            get: { blockMenuFor.map { MenuId(id: $0) } },
            set: { blockMenuFor = $0?.id }
        )) { item in
            if let block = view.blocks.first(where: { $0.id == item.id }) {
                BlockMenuSheet(session: session, block: block) { blockMenuFor = nil }
            }
        }
        .sheet(item: Binding(
            get: { pageMenuFor.map { MenuId(id: $0) } },
            set: { pageMenuFor = $0?.id }
        )) { item in
            if let page = view.pages.first(where: { $0.id == item.id }) {
                PageMenuSheet(
                    session: session,
                    page: page,
                    onDismiss: { pageMenuFor = nil },
                    onCreateChild: {
                        session.createPage(parent: page.id)
                        pageMenuFor = nil
                    },
                    onRename: {
                        pageMenuFor = nil
                        renameFor = page.id
                    },
                    onDelete: {
                        pageMenuFor = nil
                        withAnimation { drawerOpen = false }
                        session.deletePage(page.id)
                    }
                )
            }
        }
        .sheet(item: Binding(
            get: { renameFor.map { MenuId(id: $0) } },
            set: { renameFor = $0?.id }
        )) { item in
            if let page = view.pages.first(where: { $0.id == item.id }) {
                RenameDialogView(initial: page.title) { title in
                    session.renamePage(page.id, title: title)
                    renameFor = nil
                } onDismiss: {
                    renameFor = nil
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        switch area {
        case .notes:
            NotesPageView(session: session)
        case .tasks:
            TasksPageView(session: session)
        case .settings:
            SettingsPageView(session: session, view: view, selectedTab: $settingsTab)
        case .pages:
            EditorScreenView(session: session, view: view) { id in
                blockMenuFor = id
            }
        }
    }

    @ViewBuilder
    private var topBar: some View {
        switch area {
        case .notes:
            if session.orgNoteSel >= 0 {
                NoteDetailBarView(session: session)
            } else {
                NotesBarView(session: session) { openDrawer() }
            }
        case .tasks:
            TasksBarView(session: session) { openDrawer() }
        case .settings:
            SettingsBarView { openDrawer() }
        case .pages:
            PageTopBarView(view: view, onOpenDrawer: { openDrawer() }, session: session)
        }
    }

    private func openDrawer() {
        withAnimation(.easeOut(duration: 0.2)) { drawerOpen = true }
    }

    private func closeDrawer() {
        withAnimation(.easeIn(duration: 0.18)) { drawerOpen = false }
    }

    @ViewBuilder
    private var drawerLayer: some View {
        if drawerOpen {
            ZStack(alignment: .leading) {
                colors.scrim
                    .ignoresSafeArea()
                    .onTapGesture { closeDrawer() }
                SidebarView(
                    session: session,
                    view: view,
                    activeDestination: destination,
                    onOpenPage: { id in
                        closeDrawer()
                        area = .pages
                        session.openPage(id)
                    },
                    onNewPage: {
                        closeDrawer()
                        area = .pages
                        session.createPage(parent: nil)
                    },
                    onOpenNotes: {
                        closeDrawer()
                        session.openNotes()
                        area = .notes
                    },
                    onOpenTasks: {
                        closeDrawer()
                        session.openTasks()
                        area = .tasks
                    },
                    onOpenSettings: {
                        closeDrawer()
                        area = .settings
                    },
                    onPageMenu: { id in pageMenuFor = id }
                )
                .frame(width: 300)
                .transition(.move(edge: .leading))
            }
            .transition(.opacity)
        }
    }

    private var destination: Int {
        switch area {
        case .notes: return DEST_NOTES
        case .tasks: return DEST_TASKS
        case .settings, .pages: return DEST_PAGES
        }
    }
}

/// A sheet's `item:` needs an Identifiable; the id alone is the whole state.
struct MenuId: Identifiable {
    let id: Int64
}

// ─── shared chrome ──────────────────────────────────────────────────────────

struct BarIconButton: View {
    let system: String
    let label: String
    var tint: Color? = nil
    let action: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: action) {
            Image(systemName: system)
                .font(.system(size: 18, weight: .medium))
                .foregroundColor(tint ?? colors.textSecondary)
                .frame(width: 40, height: 40)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(label))
    }
}

struct QuireTopBar<Trailing: View>: View {
    let title: String
    let leading: AnyView?
    let trailing: () -> Trailing
    @Environment(\.quireColors) private var colors

    init(title: String, leading: AnyView? = nil, @ViewBuilder trailing: @escaping () -> Trailing) {
        self.title = title
        self.leading = leading
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: Spacing.xxs) {
            if let leading = leading {
                leading
            }
            Text(title.isEmpty ? "Quire" : title)
                .font(.system(size: 16, weight: .medium))
                .foregroundColor(colors.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: Spacing.sm)
            trailing()
        }
        .padding(.horizontal, Spacing.xs)
        .frame(height: 52)
        .frame(maxWidth: .infinity)
        .background(colors.background)
    }
}

extension QuireTopBar where Trailing == EmptyView {
    init(title: String, leading: AnyView? = nil) {
        self.init(title: title, leading: leading) { EmptyView() }
    }
}

struct NoticeBarView: View {
    let message: String
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Text(message)
                .font(QuireType.caption)
                .foregroundColor(colors.accentText)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(colors.accentText)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("知道了"))
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.xs)
        .frame(minHeight: 44)
        .background(colors.accentSoft)
    }
}

struct ErrorBarView: View {
    let message: String
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.sm) {
            Text(message)
                .font(QuireType.caption)
                .foregroundColor(colors.danger)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(colors.danger)
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("关闭"))
        }
        .padding(.leading, Spacing.lg)
        .padding(.trailing, Spacing.xs)
        .frame(minHeight: 44)
        .background(colors.calloutBackground)
    }
}

struct UndoBarView: View {
    let bar: QuireSession.UndoBar
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.md) {
            Text(bar.message)
                .font(QuireType.ui)
                .foregroundColor(colors.textPrimary)
                .lineLimit(2)
            Spacer(minLength: Spacing.sm)
            Button("撤销") { bar.undo() }
                .font(.system(size: 14, weight: .semibold))
                .foregroundColor(colors.accentText)
                .buttonStyle(.plain)
                .padding(.horizontal, Spacing.sm)
                .padding(.vertical, Spacing.xs)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(colors.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(colors.plateBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)
        .padding(.horizontal, Spacing.lg)
    }
}

struct SentToastView: View {
    let flash: QuireSession.Flash
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 16))
                .foregroundColor(colors.accentText)
            Text(flash.message)
                .font(QuireType.ui)
                .foregroundColor(colors.textPrimary)
        }
        .padding(.horizontal, Spacing.md)
        .padding(.vertical, Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .fill(colors.sidebar)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                .stroke(colors.plateBorder, lineWidth: 1)
        )
        .shadow(color: Color.black.opacity(0.22), radius: 10, x: 0, y: 4)
    }
}

struct PageTopBarView: View {
    let view: QuireView
    let onOpenDrawer: () -> Void
    let session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        QuireTopBar(title: view.title.isEmpty ? "Quire" : view.title, leading: AnyView(
            BarIconButton(system: "line.3.horizontal", label: "页面列表", action: onOpenDrawer)
        )) {
            HStack(spacing: 0) {
                BarIconButton(system: "magnifyingglass", label: "搜索全部页面") {
                    session.openPalette()
                }
                BarIconButton(
                    system: "text.magnifyingglass",
                    label: "页内查找",
                    tint: session.findOpen ? colors.accentText : nil
                ) {
                    session.toggleFind()
                }
            }
        }
    }
}
