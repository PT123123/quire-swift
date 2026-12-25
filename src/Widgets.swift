import SwiftUI

// The small pieces both organizer pages share: a chip, the checkbox, the search
// line, the empty state, and the floating ＋.

struct OrgChipView: View {
    let label: String
    var selected: Bool = false
    var accent: Bool = false
    var small: Bool = false
    var colorSlot: Int? = nil
    var excluded: Bool = false
    var onLongClick: (() -> Void)? = nil
    var onExcludeToggle: (() -> Void)? = nil
    var onClick: () -> Void
    @Environment(\.quireColors) private var colors

    init(
        label: String,
        selected: Bool = false,
        accent: Bool = false,
        small: Bool = false,
        colorSlot: Int? = nil,
        excluded: Bool = false,
        onLongClick: (() -> Void)? = nil,
        onExcludeToggle: (() -> Void)? = nil,
        onClick: @escaping () -> Void
    ) {
        self.label = label
        self.selected = selected
        self.accent = accent
        self.small = small
        self.colorSlot = colorSlot
        self.excluded = excluded
        self.onLongClick = onLongClick
        self.onExcludeToggle = onExcludeToggle
        self.onClick = onClick
    }

    var body: some View {
        HStack(spacing: 6) {
            if let slot = colorSlot, slot > 0 {
                Circle()
                    .fill(blockTextColor(slot, colors.isDark))
                    .frame(width: 8, height: 8)
            }
            Text(label)
                .font(small ? QuireType.caption : QuireType.ui)
                .strikethrough(excluded)
                .foregroundColor(
                    excluded ? colors.danger
                        : (selected ? colors.textPrimary : (accent ? colors.accentText : colors.textSecondary))
                )
                .lineLimit(1)
            if let toggle = onExcludeToggle {
                Button(action: toggle) {
                    ZStack {
                        Circle()
                            .fill(excluded ? colors.danger.opacity(0.12) : Color.clear)
                        Circle()
                            .stroke(excluded ? colors.danger : colors.borderStrong, lineWidth: 1)
                        Rectangle()
                            .fill(excluded ? colors.danger : colors.textMuted)
                            .frame(width: 9, height: 1.5)
                    }
                    .frame(width: 17, height: 17)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(excluded ? "取消隐藏该标签" : "隐藏该标签"))
            }
        }
        .padding(.leading, (colorSlot ?? 0) > 0 ? Spacing.sm : 10)
        .padding(.trailing, onExcludeToggle != nil ? Spacing.xs : ((colorSlot ?? 0) > 0 ? Spacing.sm : 10))
        .frame(height: small ? 30 : 34)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(selected ? colors.surfaceHover : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .stroke(selected ? colors.border : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .onTapGesture { onClick() }
        .onLongPressGesture(minimumDuration: 0.45) {
            onLongClick?()
        }
    }
}

struct OrgCheckView: View {
    let checked: Bool
    var round: Bool = false
    var size: CGFloat = 18
    let onToggle: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onToggle) {
            ZStack {
                RoundedRectangle(cornerRadius: round ? size / 2 : Radius.sm, style: .continuous)
                    .fill(checked ? colors.accent : Color.clear)
                RoundedRectangle(cornerRadius: round ? size / 2 : Radius.sm, style: .continuous)
                    .stroke(checked ? colors.accent : colors.borderStrong, lineWidth: 1.5)
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: max(8, size - 8), weight: .bold))
                        .foregroundColor(colors.background)
                }
            }
            .frame(width: size, height: size)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(checked ? "标为未完成" : "标为完成"))
    }
}

struct OrgEmptyView: View {
    let text: String
    let hint: String
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(spacing: Spacing.xs) {
            Text(text)
                .font(QuireType.ui)
                .foregroundColor(colors.textMuted)
            Text(hint)
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted.opacity(0.8))
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 72)
    }
}

struct OrgSearchFieldView: View {
    @Binding var value: String
    let placeholder: String
    var onChange: (String) -> Void = { _ in }
    let onClose: () -> Void
    @Environment(\.quireColors) private var colors
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: Spacing.xs) {
            ZStack(alignment: .leading) {
                if value.isEmpty {
                    Text(placeholder)
                        .font(QuireType.ui)
                        .foregroundColor(colors.textMuted)
                        .lineLimit(1)
                }
                TextField("", text: $value)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textPrimary)
                    .tint(colors.accent)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit { focused = false }
                    .onChange(of: value) { newValue in onChange(newValue) }
            }
            .padding(.horizontal, Spacing.md)
            .frame(minHeight: 42)
            .background(
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(colors.card)
            )
            .frame(maxWidth: .infinity)

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundColor(colors.textMuted)
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("关闭搜索"))
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, Spacing.xs)
        .onAppear {
            DispatchQueue.main.async { focused = true }
        }
    }
}

struct QuireFabView: View {
    let label: String
    let onClick: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onClick) {
            Image(systemName: "plus")
                .font(.system(size: 24, weight: .medium))
                .foregroundColor(colors.background)
                .frame(width: 56, height: 56)
                .background(Circle().fill(colors.accent))
                .shadow(color: Color.black.opacity(0.2), radius: 8, x: 0, y: 3)
        }
        .buttonStyle(.plain)
        .padding(Spacing.lg)
        .accessibilityLabel(Text(label))
    }
}

let orgSuccessColor = Color(hex: 0x3FB950)

func instant(_ epochSeconds: Int64?) -> String {
    guard let epochSeconds = epochSeconds else { return "—" }
    let formatter = DateFormatter()
    formatter.dateFormat = "yyyy-MM-dd HH:mm"
    formatter.locale = Locale.current
    return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epochSeconds)))
}
