import SwiftUI
import UIKit

// M5 · attachments.
//
// The bytes live in `AttachmentStore` beside `quire.db` (Rust's side of the
// bridge); this file only knows how to find them and how to draw them. Two
// things are deliberately not here: the picking (a `fileImporter` on the shell,
// because iOS hands back a security-scoped URL that must be copied before it is
// released) and the sizing (`setImageWidth`, which is a document fact).

// ─── the reply shape ────────────────────────────────────────────────────────

struct AttachmentInfo: Equatable {
    let id: Int64
    /// The downscaled copy when there is one — what the editor paints.
    let path: String
    /// The bytes as imported — what "save as" would hand the system.
    let source: String
    let name: String
    let mime: String
    let bytes: Int64
    /// Original pixel size, 0 when the file is not a picture.
    let width: Int64
    let height: Int64

    var isImage: Bool { mime.hasPrefix("image/") }

    var sizeLabel: String {
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var index = 0
        while value >= 1024 && index < units.count - 1 {
            value /= 1024
            index += 1
        }
        return index == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[index])
    }
}

func parseAttachmentPaths(_ json: JSON) -> [Int64: AttachmentInfo] {
    guard let rows = json["attachments"] as? JSON else { return [:] }
    var out: [Int64: AttachmentInfo] = [:]
    for (key, value) in rows {
        guard let dict = value as? JSON, let id = Int64(key) else { continue }
        out[id] = AttachmentInfo(
            id: id,
            path: jstr(dict, "path"),
            source: jstr(dict, "source"),
            name: jstr(dict, "name"),
            mime: jstr(dict, "mime"),
            bytes: jlong(dict, "bytes"),
            width: jlong(dict, "width"),
            height: jlong(dict, "height")
        )
    }
    return out
}

// ─── decoded pictures, once ─────────────────────────────────────────────────

/// Decoding a photograph on the main thread is a dropped frame per picture, and
/// a page of ten pictures is a visibly stuck editor. One cache, filled off the
/// main thread, keyed by attachment id — the path never changes for an id.
final class AttachmentImages: ObservableObject {
    static let shared = AttachmentImages()

    @Published private(set) var images: [Int64: UIImage] = [:]
    private var loading: Set<Int64> = []

    /// The picture if it is already decoded; asks for it and returns nil
    /// otherwise. Safe to call from `body`.
    func image(id: Int64, path: String) -> UIImage? {
        if let hit = images[id] { return hit }
        request(id: id, path: path)
        return nil
    }

    private func request(id: Int64, path: String) {
        guard !loading.contains(id), !path.isEmpty else { return }
        loading.insert(id)
        DispatchQueue.global(qos: .userInitiated).async {
            let raw = UIImage(contentsOfFile: path)
            let image = raw?.preparingForDisplay() ?? raw
            DispatchQueue.main.async {
                self.loading.remove(id)
                if let image = image { self.images[id] = image }
            }
        }
    }
}

// ─── the row body ───────────────────────────────────────────────────────────

struct AttachmentMediaView: View {
    @ObservedObject var session: QuireSession
    let row: BlockRow
    let onOpenMenu: () -> Void
    @Environment(\.quireColors) private var colors
    @ObservedObject private var images = AttachmentImages.shared

    var body: some View {
        Group {
            if let id = row.attachment, let info = session.attachments[id] {
                if row.kind == "image" && info.isImage {
                    picture(info, id: id)
                } else {
                    fileRow(info)
                }
            } else {
                pending
            }
        }
        .onLongPressGesture(minimumDuration: 0.4) { onOpenMenu() }
    }

    private var pending: some View {
        HStack(spacing: Spacing.xs) {
            Image(systemName: "paperclip")
                .font(.system(size: 13))
                .foregroundColor(colors.textMuted)
            Text(row.attachment == nil ? "空附件" : "正在读取附件…")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(colors.surfaceHover)
        )
        .padding(.vertical, 4)
    }

    private func picture(_ info: AttachmentInfo, id: Int64) -> some View {
        let percent = max(10, min(100, row.imgPercent))
        let column = UIScreen.main.bounds.width - 40
        let width = column * CGFloat(percent) / 100
        let ratio: CGFloat = info.width > 0 && info.height > 0
            ? CGFloat(info.height) / CGFloat(info.width)
            : 0.66
        let height = min(width * ratio, 520)
        return Group {
            if let image = images.image(id: id, path: info.path) {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: width, height: height, alignment: .center)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: Radius.sm, style: .continuous))
            } else {
                RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                    .fill(colors.surfaceHover)
                    .frame(width: width, height: min(height, 220))
                    .overlay(
                        ProgressView()
                            .progressViewStyle(CircularProgressViewStyle(tint: colors.textMuted))
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 4)
        .accessibilityLabel(Text(info.name))
    }

    private func fileRow(_ info: AttachmentInfo) -> some View {
        HStack(spacing: Spacing.sm) {
            Image(systemName: "doc.fill")
                .font(.system(size: 16))
                .foregroundColor(colors.textSecondary)
            VStack(alignment: .leading, spacing: Spacing.xxs) {
                Text(info.name.isEmpty ? "文件" : info.name)
                    .font(QuireType.ui)
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(1)
                Text(info.sizeLabel)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(colors.surfaceHover)
        )
        .padding(.vertical, 4)
    }
}
