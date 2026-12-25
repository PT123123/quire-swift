import SwiftUI

// The drawer: the page tree, the favorites, and the way into settings.
// Settings live here rather than on the main surface; the theme switch and the
// read-only switch are global settings, in the same place the desktop keeps them.

struct SidebarView: View {
    @ObservedObject var session: QuireSession
    let view: QuireView
    let activeDestination: Int
    let onOpenPage: (Int64) -> Void
    let onNewPage: () -> Void
    let onOpenNotes: () -> Void
    let onOpenTasks: () -> Void
    let onOpenSettings: () -> Void
    let onPageMenu: (Int64) -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text("Quire")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundColor(colors.textPrimary)
                Text(view.pageCount == 1 ? "1 个页面" : "\(view.pageCount) 个页面")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, 6)

            SidebarActionRow(label: "笔记", system: "square.and.pencil", selected: activeDestination == DEST_NOTES, action: onOpenNotes)
            SidebarActionRow(label: "任务", system: "checkmark.circle", selected: activeDestination == DEST_TASKS, action: onOpenTasks)

            Rectangle()
                .fill(colors.divider)
                .frame(height: 1)
                .padding(.vertical, Spacing.xs)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    SidebarActionRow(label: "新建页面", system: "plus", selected: false, action: onNewPage)
                        .padding(.horizontal, Spacing.sm)

                    let hidden = session.pendingPageDelete.map { PageTree.subtreeIds(view.pages, $0.id) } ?? Set<Int64>()
                    let favorites = view.pages.filter { $0.favorite && !hidden.contains($0.id) }
                    if !favorites.isEmpty {
                        SidebarSectionHeader(label: "收藏")
                        ForEach(favorites) { page in
                            PageTreeRowView(
                                page: page,
                                selected: activeDestination == DEST_PAGES && page.id == view.activePage,
                                onOpen: { onOpenPage(page.id) },
                                onToggleExpanded: { session.toggleExpanded(page.id) },
                                onMenu: { onPageMenu(page.id) }
                            )
                        }
                    }

                    SidebarSectionHeader(label: "文档")
                    let pages = view.pages.filter { !hidden.contains($0.id) }
                    ForEach(Array(pages.enumerated()), id: \.offset) { _, page in
                        PageTreeRowView(
                            page: page,
                            selected: activeDestination == DEST_PAGES && page.id == view.activePage,
                            onOpen: { onOpenPage(page.id) },
                            onToggleExpanded: { session.toggleExpanded(page.id) },
                            onMenu: { onPageMenu(page.id) }
                        )
                    }

                    let recents = recentRows(hidden: hidden)
                    if !recents.isEmpty {
                        SidebarSectionHeader(label: "最近")
                        ForEach(recents.indices, id: \.self) { index in
                            SidebarActionRow(
                                label: recents[index].1,
                                system: "doc.text",
                                selected: false,
                                action: { onOpenPage(recents[index].0) }
                            )
                            .padding(.horizontal, Spacing.sm)
                        }
                    }
                }
            }

            Rectangle()
                .fill(colors.divider)
                .frame(height: 1)

            Button(action: onOpenSettings) {
                HStack(spacing: Spacing.md) {
                    Image(systemName: "gearshape")
                        .font(.system(size: 16))
                        .foregroundColor(colors.textSecondary)
                    Text("设置")
                        .font(QuireType.ui)
                        .foregroundColor(colors.textPrimary)
                    Spacer()
                    Text("v\(appVersion())")
                        .font(QuireType.caption)
                        .foregroundColor(colors.textMuted)
                        .lineLimit(1)
                }
                .padding(.horizontal, Spacing.lg)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, Spacing.sm)
            .padding(.vertical, Spacing.xs)
        }
        .padding(.top, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.sidebar.ignoresSafeArea())
    }

    private func recentRows(hidden: Set<Int64>) -> [(Int64, String)] {
        var titles: [Int64: String] = [:]
        for page in view.pages { titles[page.id] = page.title }
        var out: [(Int64, String)] = []
        for id in view.recents {
            if id == view.activePage || hidden.contains(id) { continue }
            guard let title = titles[id] else { continue }
            out.append((id, title.isEmpty ? "无标题" : title))
        }
        return out
    }
}

private func appVersion() -> String {
    let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
    return version.isEmpty ? "?" : version
}

struct SidebarActionRow: View {
    let label: String
    let system: String
    let selected: Bool
    let action: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: system)
                    .font(.system(size: 16))
                    .foregroundColor(selected ? colors.textPrimary : colors.textMuted)
                    .frame(width: 20)
                Text(label)
                    .font(.system(size: 14, weight: selected ? .medium : .regular))
                    .foregroundColor(selected ? colors.textPrimary : colors.textSecondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(selected ? colors.surfaceSelected : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 1)
    }
}

struct PageTreeRowView: View {
    let page: PageRow
    let selected: Bool
    let onOpen: () -> Void
    let onToggleExpanded: () -> Void
    let onMenu: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(spacing: 0) {
            ZStack {
                if page.hasChildren {
                    Button(action: onToggleExpanded) {
                        Image(systemName: "chevron.down")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundColor(colors.textMuted)
                            .rotationEffect(.degrees(page.expanded ? 0 : -90))
                            .frame(width: 26, height: 34)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(Text(page.expanded ? "折叠" : "展开"))
                }
            }
            .frame(width: 26, height: 34)

            Spacer().frame(width: Spacing.xs)

            Text(page.icon.isEmpty ? page.initial : page.icon)
                .font(QuireType.ui)
                .foregroundColor(colors.textSecondary)
                .lineLimit(1)
                .frame(minWidth: 16)

            Spacer().frame(width: Spacing.sm)

            Text(page.title.isEmpty ? "无标题" : page.title)
                .font(.system(size: 14, weight: selected ? .medium : .regular))
                .foregroundColor(selected ? colors.textPrimary : colors.textSecondary)
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(6 + page.depth * 14))
        .padding(.trailing, Spacing.xs)
        .frame(minHeight: 42)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(selected ? colors.surfaceSelected : Color.clear)
        )
        .contentShape(Rectangle())
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 1)
        .onTapGesture { onOpen() }
        .onLongPressGesture(minimumDuration: 0.4) { onMenu() }
    }
}

struct SidebarSectionHeader: View {
    let label: String
    @Environment(\.quireColors) private var colors

    var body: some View {
        Text(label)
            .font(QuireType.caption)
            .foregroundColor(colors.textMuted)
            .padding(.leading, Spacing.lg)
            .padding(.top, 14)
            .padding(.bottom, Spacing.xs)
    }
}
