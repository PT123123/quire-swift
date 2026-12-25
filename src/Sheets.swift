import SwiftUI

// The block's menu, the page's menu, rename/confirm, and the settings page.

struct BlockMenuSheet: View {
    @ObservedObject var session: QuireSession
    let block: BlockRow
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeaderView(label: BlockKinds.label(block.kind))
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(BlockKinds.picker.enumerated()), id: \.offset) { _, entry in
                        SheetItemView(label: entry.1, selected: entry.0 == block.kind) {
                            session.setBlockKind(block.id, kind: entry.0)
                        }
                    }
                    Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                    SheetHeaderView(label: "排列")
                    SheetItemView(label: "上移") { session.moveBlock(block.id, delta: -1) }
                    SheetItemView(label: "下移") { session.moveBlock(block.id, delta: 1) }
                    SheetItemView(label: "缩进") { session.indentList(block.id) }
                    SheetItemView(label: "取消缩进") { session.outdentList(block.id) }
                    SheetItemView(label: "在下方插入块") {
                        session.insertBlockAfter(block.id)
                        onDismiss()
                    }
                    Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                    SheetHeaderView(label: "附件")
                    SheetItemView(label: "导入图片…") {
                        session.requestAttachment(block: block.id, imageOnly: true)
                        onDismiss()
                    }
                    SheetItemView(label: "导入文件…") {
                        session.requestAttachment(block: block.id, imageOnly: false)
                        onDismiss()
                    }
                    if block.kind == "image" {
                        ForEach([50, 75, 100], id: \.self) { percent in
                            SheetItemView(
                                label: "图片宽度 \(percent)%",
                                selected: block.imgPercent == percent
                            ) {
                                session.setImageWidth(block.id, percent: percent)
                                onDismiss()
                            }
                        }
                    }
                    Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                    SheetItemView(label: "删除", danger: true) {
                        session.deleteBlock(block.id)
                        onDismiss()
                    }
                }
            }
        }
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

struct PageMenuSheet: View {
    @ObservedObject var session: QuireSession
    let page: PageRow
    let onDismiss: () -> Void
    let onCreateChild: () -> Void
    let onRename: () -> Void
    let onDelete: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetHeaderView(label: page.title.isEmpty ? "无标题" : page.title)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    SheetItemView(label: "新建子页面", action: onCreateChild)
                    SheetItemView(label: "重命名", action: onRename)
                    SheetItemView(label: page.favorite ? "取消收藏" : "收藏") {
                        session.toggleFavorite(page.id)
                    }
                    SheetItemView(label: page.locked ? "取消只读" : "设为只读") {
                        session.setPageLocked(page.id, locked: !page.locked)
                    }
                    Rectangle().fill(colors.divider).frame(height: 1).padding(.vertical, 6)
                    SheetItemView(label: "删除", danger: true, action: onDelete)
                }
            }
        }
        .padding(.top, Spacing.md)
        .padding(.bottom, Spacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

struct RenameDialogView: View {
    let initial: String
    let onConfirm: (String) -> Void
    let onDismiss: () -> Void
    @Environment(\.quireColors) private var colors
    @State private var text: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.lg) {
            Text("重命名页面")
                .font(QuireType.h3)
                .foregroundColor(colors.textPrimary)
            TextField("", text: $text)
                .textFieldStyle(.plain)
                .font(QuireType.body)
                .foregroundColor(colors.textPrimary)
                .tint(colors.accent)
                .padding(.horizontal, Spacing.md)
                .padding(.vertical, 10)
                .background(
                    RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                        .stroke(colors.borderStrong, lineWidth: 1)
                )
                .submitLabel(.done)
                .onSubmit { onConfirm(text) }
            HStack(spacing: Spacing.sm) {
                Spacer()
                Button("取消", action: onDismiss)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .buttonStyle(.plain)
                Button("确定") { onConfirm(text) }
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
            }
        }
        .padding(Spacing.xl)
        .background(colors.surface.ignoresSafeArea())
        .onAppear { text = initial }
    }
}

struct ConfirmDialogView: View {
    let title: String
    let message: String
    var confirmLabel: String = "删除"
    let onDismiss: () -> Void
    let onConfirm: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.md) {
            Text(title)
                .font(QuireType.h3)
                .foregroundColor(colors.textPrimary)
            Text(message)
                .font(QuireType.ui)
                .foregroundColor(colors.textSecondary)
            HStack(spacing: Spacing.sm) {
                Spacer()
                Button("取消", action: onDismiss)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textSecondary)
                    .buttonStyle(.plain)
                Button(confirmLabel, action: onConfirm)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(colors.danger)
                    .buttonStyle(.plain)
            }
        }
        .padding(Spacing.xl)
        .background(colors.surface.ignoresSafeArea())
    }
}

// ─── settings ────────────────────────────────────────────────────────────────

struct SettingsBarView: View {
    let onOpenDrawer: () -> Void

    var body: some View {
        QuireTopBar(title: "设置", leading: AnyView(
            BarIconButton(system: "line.3.horizontal", label: "页面列表", action: onOpenDrawer)
        ))
    }
}

struct SwatchEntry: Identifiable {
    let id: String
    let label: String
    let palette: ThemePalette
}

struct SettingsPageView: View {
    @ObservedObject var session: QuireSession
    let view: QuireView
    @Binding var selectedTab: Int
    @Environment(\.quireColors) private var colors
    @Environment(\.themePalette) private var resolvedPalette

    private let tabs = ["外观", "笔记", "当前页面", "同步", "关于"]

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 0) {
                    ForEach(tabs.indices, id: \.self) { index in
                        Button { selectedTab = index } label: {
                            VStack(spacing: 0) {
                                Text(tabs[index])
                                    .font(.system(size: 14, weight: selectedTab == index ? .medium : .regular))
                                    .foregroundColor(selectedTab == index ? colors.accentText : colors.textSecondary)
                                    .padding(.horizontal, Spacing.lg)
                                    .frame(height: 44)
                                Rectangle()
                                    .fill(selectedTab == index ? colors.accent : Color.clear)
                                    .frame(height: 2)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, Spacing.xs)
            }
            .background(colors.background)

            if selectedTab == 3 {
                SyncPageView(session: session)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        if selectedTab == 0 { appearanceTab }
                        if selectedTab == 1 { notesTab }
                        if selectedTab == 2 { pageTab }
                        if selectedTab == 4 { aboutTab }
                    }
                    .padding(.bottom, Spacing.xl)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var entries: [SwatchEntry] {
        var list: [SwatchEntry] = [
            SwatchEntry(id: "system", label: "跟随系统", palette: resolvedPalette)
        ]
        for theme in quireThemeCatalog {
            list.append(SwatchEntry(id: theme.id, label: "\(theme.emoji) \(theme.name)", palette: theme))
        }
        return list
    }

    @ViewBuilder
    private var appearanceTab: some View {
        SheetHeaderView(label: "外观")
        let all = entries
        let rows = stride(from: 0, to: all.count, by: 3).map { start in
            Array(all[start..<min(start + 3, all.count)])
        }
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
            HStack(spacing: Spacing.sm) {
                ForEach(row) { entry in
                    ThemeSwatchView(entry: entry, active: view.theme == entry.id) {
                        session.setTheme(entry.id)
                    }
                    .frame(maxWidth: .infinity)
                }
                ForEach(0..<(3 - row.count), id: \.self) { _ in
                    Color.clear.frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, Spacing.xs)
        }
    }

    @ViewBuilder
    private var notesTab: some View {
        SheetHeaderView(label: "笔记")
        SheetItemView(
            label: "打开笔记页时自动弹出输入框",
            trailing: AnyView(ToggleIndicator(on: view.autoInput)),
            action: { session.setAutoInput(!view.autoInput) }
        )
    }

    @ViewBuilder
    private var pageTab: some View {
        SheetHeaderView(label: "当前页面")
        SheetItemView(
            label: "只读",
            trailing: AnyView(ToggleIndicator(on: view.locked)),
            action: { if let id = view.activePage { session.setPageLocked(id, locked: !view.locked) } }
        )
    }

    @ViewBuilder
    private var aboutTab: some View {
        SheetHeaderView(label: "关于")
        let version = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "—"
        VStack(alignment: .leading, spacing: Spacing.xxs) {
            Text("Quire 的 iOS 原生外壳：Swift + SwiftUI 画界面，quire-core 管数据。资料库与其它平台的外壳共用同一份 quire.db。")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .padding(.horizontal, 20)
                .padding(.vertical, Spacing.xs)
            Text("\(view.pageCount) 个页面 · 主题 \(view.theme)")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .padding(.horizontal, 20)
                .padding(.vertical, Spacing.xxs)
            Text("版本 \(version.isEmpty ? "—" : version)")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .padding(.horizontal, 20)
                .padding(.vertical, Spacing.xxs)
        }
        .textSelection(.enabled)
    }
}

struct ThemeSwatchView: View {
    let entry: SwatchEntry
    let active: Bool
    let onClick: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onClick) {
            ZStack {
                LinearGradient(
                    colors: [entry.palette.bg.color, entry.palette.grad2.color],
                    startPoint: .top,
                    endPoint: .bottom
                )
                Text(entry.label)
                    .font(QuireType.caption)
                    .foregroundColor(entry.palette.fg.color)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 6)
                    .lineLimit(2)
            }
            .frame(height: 56)
            .clipShape(RoundedRectangle(cornerRadius: Radius.md, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Radius.md, style: .continuous)
                    .stroke(active ? colors.accent : colors.border, lineWidth: active ? 2 : 1)
            )
        }
        .buttonStyle(.plain)
    }
}

// ─── the sheet's own furniture ───────────────────────────────────────────────

struct SheetHeaderView: View {
    let label: String
    @Environment(\.quireColors) private var colors

    var body: some View {
        Text(label)
            .font(QuireType.caption)
            .foregroundColor(colors.textMuted)
            .padding(.leading, Spacing.xl)
            .padding(.top, Spacing.md)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ToggleIndicator: View {
    let on: Bool
    @Environment(\.quireColors) private var colors

    var body: some View {
        ZStack(alignment: on ? .trailing : .leading) {
            Capsule()
                .fill(on ? colors.accent : colors.borderStrong)
                .frame(width: 42, height: 24)
            Circle()
                .fill(Color.white)
                .frame(width: 18, height: 18)
                .padding(3)
        }
        .animation(.easeInOut(duration: 0.15), value: on)
    }
}

struct SheetItemView: View {
    let label: String
    var selected: Bool = false
    var danger: Bool = false
    var leadingDotSlot: Int? = nil
    var trailing: AnyView? = nil
    let action: () -> Void
    @Environment(\.quireColors) private var colors

    init(
        label: String,
        selected: Bool = false,
        danger: Bool = false,
        leadingDotSlot: Int? = nil,
        trailing: AnyView? = nil,
        action: @escaping () -> Void
    ) {
        self.label = label
        self.selected = selected
        self.danger = danger
        self.leadingDotSlot = leadingDotSlot
        self.trailing = trailing
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if let slot = leadingDotSlot, slot > 0 {
                    Circle()
                        .fill(blockTextColor(slot, colors.isDark))
                        .frame(width: 8, height: 8)
                }
                Text(label)
                    .font(QuireType.ui)
                    .foregroundColor(danger ? colors.danger : (selected ? colors.accentText : colors.textPrimary))
                Spacer(minLength: Spacing.sm)
                if selected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundColor(colors.accent)
                }
                if let trailing = trailing { trailing }
                Spacer().frame(width: Spacing.xs)
            }
            .padding(.leading, Spacing.md)
            .padding(.trailing, Spacing.sm)
            .frame(minHeight: 52)
            .background(selected ? colors.accentSoft : colors.surface)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.xs)
        .padding(.vertical, 1)
    }
}


