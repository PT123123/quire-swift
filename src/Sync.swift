import SwiftUI
import AVFoundation
import CoreImage

// 同步: this device, the devices it can see, QR transfer, and the two modes.
// The protocol underneath is quire-core's own: the shell only draws what the
// sync state reports.

struct SyncPageView: View {
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    @State private var name = ""
    @State private var nameTouched = false
    @State private var showCode = false
    @State private var scanError: String?
    @State private var scannerPresented = false
    @State private var manualAddress = ""

    var body: some View {
        let sync = session.view?.sync ?? .empty
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                SyncBannerView(sync: sync)
                if let why = sync.unsyncable {
                    SyncGateView(why: why)
                }
                SyncSelfView(sync: sync)

                SyncSectionView(label: "本网络上的设备")
                if sync.devices.isEmpty {
                    SyncEmptyView(text: "没听到别的设备 —— 打开另一台设备就会自动同步，不需要任何设置。")
                }
                ForEach(sync.devices) { row in
                    SyncDeviceView(row: row, session: session)
                }

                qrSection(sync: sync)

                SyncSettingsView(sync: sync, name: $name, nameTouched: $nameTouched, session: session)

                SyncSectionView(label: "最近记录")
                if sync.log.isEmpty {
                    SyncEmptyView(text: "还没有记录。")
                }
                ForEach(Array(sync.log.reversed().prefix(12).enumerated()), id: \.offset) { _, line in
                    SyncLogLineView(line: line)
                }
                SyncFootView()
            }
            .padding(.bottom, 48)
        }
        .refreshable { session.openSync() }
        .onAppear {
            name = sync.selfName
            nameTouched = false
            session.openSync()
        }
        .onChange(of: sync.selfName) { newValue in
            if !nameTouched { name = newValue }
        }
        .sheet(isPresented: $showCode) {
            SyncCodeSheet(sync: sync)
        }
        .sheet(isPresented: $scannerPresented) {
            QRScannerView(
                onScan: { code in
                    scannerPresented = false
                    handleScan(code)
                },
                onCancel: { scannerPresented = false }
            )
            .ignoresSafeArea()
        }
    }

    @ViewBuilder
    private func qrSection(sync: SyncState) -> some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SyncSectionView(label: "二维码传输")
            Text("同一个网络连不上广播时，用码直接把两台设备配到一起：一边出示，一边扫。")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .padding(.horizontal, Spacing.xs)
            HStack(spacing: Spacing.sm) {
                SyncChoiceView(label: "出示二维码", selected: showCode) {
                    showCode.toggle()
                }
                SyncChoiceView(label: sync.busy ? "正在同步…" : "扫码接收", selected: false) {
                    scanError = nil
                    requestCamera { granted in
                        if granted {
                            scannerPresented = true
                        } else {
                            scanError = "没有相机权限就扫不了码 —— 可以在下面直接输入对方页面上的地址，或让两台设备连同一个 Wi-Fi。"
                        }
                    }
                }
            }
            .padding(.horizontal, Spacing.xs)
            HStack(spacing: Spacing.sm) {
                ZStack(alignment: .leading) {
                    if manualAddress.isEmpty {
                        Text("或输入对方地址，如 192.168.1.20")
                            .font(QuireType.caption)
                            .foregroundColor(colors.textMuted)
                            .padding(.horizontal, Spacing.md)
                    }
                    TextField("", text: $manualAddress)
                        .font(QuireType.ui)
                        .foregroundColor(colors.textPrimary)
                        .tint(colors.accent)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                        .keyboardType(.URL)
                        .padding(.horizontal, Spacing.md)
                        .padding(.vertical, 8)
                        .submitLabel(.go)
                        .onSubmit { connectManual() }
                }
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(colors.borderStrong, lineWidth: 1)
                )
                Button("连接") { connectManual() }
                    .font(QuireType.ui)
                    .foregroundColor(manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? colors.textMuted : colors.accentText)
                    .buttonStyle(.plain)
                    .disabled(manualAddress.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(.horizontal, Spacing.xs)
            Text("首次同步请在系统提示里允许「本地网络」；如果之前点过不允许，请到 设置 → 隐私与安全性 → 本地网络 重新打开 Quire。")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .padding(.horizontal, Spacing.xs)
            if let why = scanError {
                Text(why)
                    .font(QuireType.caption)
                    .foregroundColor(colors.danger)
                    .padding(.horizontal, Spacing.xs)
                    .padding(.vertical, 2)
            }
        }
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 3)
    }

    private func connectManual() {
        let address = manualAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !address.isEmpty else {
            scanError = "先输入另一台设备「同步」页上显示的地址"
            return
        }
        scanError = nil
        session.syncConnect(address)
        manualAddress = ""
    }

    private func handleScan(_ code: String) {
        guard let payload = QrPayload.fromJson(code) else {
            scanError = "这个二维码不是 Quire 的同步码 —— 请扫另一台设备「同步」页出示的那一个"
            return
        }
        session.syncQrPull(id: payload.id, name: payload.name, address: payload.address)
    }
}

private func requestCamera(_ completion: @escaping (Bool) -> Void) {
    switch AVCaptureDevice.authorizationStatus(for: .video) {
    case .authorized:
        completion(true)
    case .notDetermined:
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async { completion(granted) }
        }
    default:
        completion(false)
    }
}

struct SyncBannerView: View {
    let sync: SyncState
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                Circle()
                    .fill(sync.running ? colors.accent : colors.textMuted)
                    .frame(width: 8, height: 8)
                Text(
                    sync.running
                        ? "广播发现运行中 —— 同一局域网内的设备会自动出现在下面（UDP \(sync.discoveryPort) / HTTP \(sync.port)）"
                        : "还没启动 —— 打开应用即会自动开始，无需任何设置"
                )
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !sync.status.isEmpty {
                Text(sync.status)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.sm)
    }
}

struct SyncGateView: View {
    let why: String
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            Text("这个资料库暂时不能同步")
                .font(QuireType.ui)
                .foregroundColor(colors.danger)
            Text(why)
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
        }
        .padding(Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .fill(colors.calloutBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                .stroke(colors.danger.opacity(0.4), lineWidth: 1)
        )
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.xs)
    }
}

struct SyncSelfView: View {
    let sync: SyncState
    @Environment(\.quireColors) private var colors

    private var shownAddress: String {
        let address = sync.selfAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        return address.isEmpty || address.hasPrefix(":") ? "未获取到局域网地址（检查 Wi-Fi）" : address
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("本机")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            Text(sync.selfName.isEmpty ? "（未命名）" : sync.selfName)
                .font(.system(size: 14, weight: .medium))
                .foregroundColor(colors.textPrimary)
            Text("\(shownAddress)  ·  ID: \(sync.selfId)")
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
                .lineLimit(2)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.xs)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SyncSectionView: View {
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

struct SyncEmptyView: View {
    let text: String
    @Environment(\.quireColors) private var colors

    var body: some View {
        Text(text)
            .font(QuireType.caption)
            .foregroundColor(colors.textMuted)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.xs)
    }
}

struct SyncDeviceView: View {
    let row: SyncRow
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            HStack(spacing: Spacing.sm) {
                Text(row.name.isEmpty ? "（未命名设备）" : row.name)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(colors.textPrimary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                SyncBadgeView(label: row.online ? "在线" : "离线", tint: row.online ? colors.accentText : colors.textMuted)
                SyncBadgeView(label: kindLabel(row.kind), tint: colors.textMuted)
            }
            Text("\(row.address.isEmpty ? "没有地址" : row.address)  ·  \(row.lastSync.isEmpty ? "还没同步过" : "上次同步 \(row.lastSync)")")
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
                .lineLimit(2)
            HStack {
                Button("立即同步") { session.syncNow(row.id) }
                    .font(QuireType.ui)
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
                    .padding(.vertical, Spacing.sm)
                Spacer()
                Button {
                    session.syncForget(row.id)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 15))
                        .foregroundColor(colors.textMuted)
                        .frame(width: 36, height: 36)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("不再与这台设备同步"))
            }
        }
        .padding(.leading, Spacing.md)
        .padding(.trailing, Spacing.xs)
        .padding(.vertical, Spacing.sm)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
        .padding(.horizontal, Spacing.sm)
        .padding(.vertical, 3)
    }
}

func kindLabel(_ kind: String) -> String {
    switch kind {
    case "android": return "安卓"
    case "windows": return "Windows"
    case "macos": return "macOS"
    case "linux": return "Linux"
    case "ios": return "iOS"
    default: return "其他"
    }
}

struct SyncBadgeView: View {
    let label: String
    let tint: Color

    var body: some View {
        Text(label)
            .font(QuireType.caption)
            .foregroundColor(tint)
            .lineLimit(1)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(tint.opacity(0.35), lineWidth: 1)
            )
    }
}

struct SyncChoiceView: View {
    let label: String
    let selected: Bool
    let onClick: () -> Void
    @Environment(\.quireColors) private var colors

    var body: some View {
        Button(action: onClick) {
            Text(label)
                .font(QuireType.caption)
                .foregroundColor(selected ? colors.textPrimary : colors.textSecondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .frame(minHeight: 32)
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .fill(selected ? colors.surfaceSelected : colors.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(selected ? colors.accent : colors.border, lineWidth: 1)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SyncSettingsView: View {
    let sync: SyncState
    @Binding var name: String
    @Binding var nameTouched: Bool
    @ObservedObject var session: QuireSession
    @Environment(\.quireColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: Spacing.xs) {
            SyncSectionView(label: "设置")
            Text("同步模式")
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
            HStack(spacing: Spacing.xxs) {
                SyncChoiceView(label: "实时", selected: sync.auto) {
                    session.syncSetAuto(true)
                }
                SyncChoiceView(label: "仅手动", selected: !sync.auto) {
                    session.syncSetAuto(false)
                }
            }
            if sync.auto {
                Text("改动后即时推送 · 后台每 60 秒对账一次")
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
            }
            HStack(spacing: Spacing.sm) {
                ZStack(alignment: .leading) {
                    if name.isEmpty {
                        Text("本机别名")
                            .font(QuireType.caption)
                            .foregroundColor(colors.textMuted)
                            .padding(.horizontal, Spacing.md)
                    }
                    TextField("", text: Binding(
                        get: { name },
                        set: { newValue in
                            name = newValue
                            nameTouched = true
                        }
                    ))
                    .font(QuireType.ui)
                    .foregroundColor(colors.textPrimary)
                    .tint(colors.accent)
                    .padding(.horizontal, Spacing.md)
                    .padding(.vertical, 10)
                    .submitLabel(.done)
                    .onSubmit { session.syncSetName(name) }
                }
                .background(
                    RoundedRectangle(cornerRadius: Radius.sm, style: .continuous)
                        .stroke(colors.borderStrong, lineWidth: 1)
                )
                .frame(maxWidth: .infinity)
                Button("保存") {
                    session.syncSetName(name)
                }
                .font(QuireType.ui)
                .foregroundColor(name != sync.selfName ? colors.accentText : colors.textMuted)
                .buttonStyle(.plain)
                .disabled(name == sync.selfName)
            }
            .frame(minHeight: 56)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, Spacing.xs)
    }
}

struct SyncLogLineView: View {
    let line: SyncLogRow
    @Environment(\.quireColors) private var colors

    var body: some View {
        HStack(alignment: .top, spacing: Spacing.sm) {
            Text(line.ok ? "✓" : "✕")
                .font(QuireType.caption)
                .foregroundColor(line.ok ? colors.accentText : colors.danger)
            Text(line.at)
                .font(QuireType.caption)
                .foregroundColor(colors.textMuted)
                .lineLimit(1)
            Text(line.peer.isEmpty ? line.message : "\(line.peer)  \(line.message)")
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Spacing.lg)
        .padding(.vertical, 2)
    }
}

struct SyncFootView: View {
    @Environment(\.quireColors) private var colors

    var body: some View {
        Text("同步搬运：页面、正文、笔记与任务，以及表格本身。表格的内容与图片附件不在本机同步：表格请回桌面端编辑，本机资料库里存有附件时不会同步。")
            .font(QuireType.caption)
            .foregroundColor(colors.textMuted)
            .padding(.horizontal, Spacing.lg)
            .padding(.vertical, Spacing.sm)
    }
}

// ─── QR payload and views ───────────────────────────────────────────────────

struct QrPayload {
    let v: Int
    let t: String
    let id: String
    let name: String
    let address: String
    let url: String

    static let version = 1
    static let type = "quire-sync"

    init(id: String, name: String, address: String) {
        self.v = QrPayload.version
        self.t = QrPayload.type
        self.id = id
        self.name = name
        self.address = address
        self.url = "http://\(address)"
    }

    init(v: Int, t: String, id: String, name: String, address: String, url: String) {
        self.v = v
        self.t = t
        self.id = id
        self.name = name
        self.address = address
        self.url = url
    }

    func toJson() -> String {
        let object: [String: Any] = [
            "v": v,
            "t": t,
            "id": id,
            "name": name,
            "addr": address,
            "url": url
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: object),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }

    static func ofSelf(_ sync: SyncState) -> QrPayload? {
        let address = sync.selfAddress.trimmingCharacters(in: .whitespacesAndNewlines)
        let host = address.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        if sync.selfId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || host.isEmpty { return nil }
        return QrPayload(id: sync.selfId, name: sync.selfName, address: address)
    }

    static func fromJson(_ text: String?) -> QrPayload? {
        let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.hasPrefix("{") { return nil }
        guard let data = trimmed.data(using: .utf8),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        let v = (json["v"] as? NSNumber)?.intValue ?? 0
        let t = json["t"] as? String ?? ""
        let id = json["id"] as? String ?? ""
        let name = json["name"] as? String ?? ""
        let rawAddr = json["addr"] as? String ?? ""
        let url = json["url"] as? String ?? ""
        let address = rawAddr.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? stripScheme(url) : rawAddr
        if t != type || v != version { return nil }
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || address.isEmpty { return nil }
        return QrPayload(v: v, t: t, id: id, name: name, address: address, url: url)
    }

    private static func stripScheme(_ url: String) -> String {
        var value = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if value.hasPrefix("http://") { value.removeFirst("http://".count) }
        if let slash = value.firstIndex(of: "/") { value = String(value[..<slash]) }
        return value
    }
}

func qrImage(_ content: String, sizePx: CGFloat) -> UIImage? {
    guard let data = content.data(using: .utf8) else { return nil }
    guard let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
    filter.setValue(data, forKey: "inputMessage")
    filter.setValue("M", forKey: "inputCorrectionLevel")
    guard let output = filter.outputImage else { return nil }
    let scale = sizePx / output.extent.width
    let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
    let context = CIContext()
    guard let cg = context.createCGImage(transformed, from: transformed.extent) else { return nil }
    return UIImage(cgImage: cg)
}

struct SyncCodeSheet: View {
    let sync: SyncState
    @Environment(\.quireColors) private var colors
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let payload = QrPayload.ofSelf(sync)
        VStack(alignment: .leading, spacing: Spacing.lg) {
            HStack(alignment: .firstTextBaseline) {
                Text("让另一台设备扫这个码")
                    .font(QuireType.h3)
                    .foregroundColor(colors.textPrimary)
                Spacer()
                Button("关闭") { dismiss() }
                    .font(QuireType.ui)
                    .foregroundColor(colors.accentText)
                    .buttonStyle(.plain)
            }
            if let payload = payload {
                QrShareCardView(payload: payload)
            } else {
                VStack(alignment: .leading, spacing: Spacing.xs) {
                    Text("这台设备现在没有局域网地址，出不了码。")
                        .font(QuireType.ui)
                        .foregroundColor(colors.textPrimary)
                    Text("连上 Wi-Fi 后下拉刷新本页，地址栏就会填上；手机热点、飞行模式下的地址都是拿不到的。")
                        .font(QuireType.caption)
                        .foregroundColor(colors.textSecondary)
                }
            }
        }
        .padding(Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(colors.surface.ignoresSafeArea())
    }
}

struct QrShareCardView: View {
    let payload: QrPayload
    @Environment(\.quireColors) private var colors

    var body: some View {
        let content = payload.toJson()
        let image = qrImage(content, sizePx: 640)
        VStack(spacing: Spacing.sm) {
            if let image = image {
                Image(uiImage: image)
                    .interpolation(.none)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 260, height: 260)
                    .padding(Spacing.sm)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: Radius.xs, style: .continuous))
                    .accessibilityLabel(Text("同步二维码"))
            } else {
                Text("这个二维码生成不出来")
                    .font(QuireType.ui)
                    .foregroundColor(colors.danger)
            }
            Text(payload.address)
                .font(QuireType.code)
                .foregroundColor(colors.textPrimary)
                .multilineTextAlignment(.center)
            Text("让另一台设备在「同步」页点「扫码接收」，对着这个码扫一下。")
                .font(QuireType.caption)
                .foregroundColor(colors.textSecondary)
                .multilineTextAlignment(.center)
            HStack(spacing: Spacing.sm) {
                Text(payload.name.isEmpty ? "（未命名）" : payload.name)
                    .font(QuireType.caption)
                    .foregroundColor(colors.textMuted)
                Spacer().frame(width: Spacing.xs)
                Text("ID \(String(payload.id.prefix(8)))")
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundColor(colors.textMuted)
            }
            Spacer().frame(height: Spacing.xs)
        }
        .padding(Spacing.md)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .fill(colors.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: Radius.lg, style: .continuous)
                .stroke(colors.cardBorder, lineWidth: 1)
        )
    }
}

struct QRScannerView: UIViewControllerRepresentable {
    let onScan: (String) -> Void
    let onCancel: () -> Void

    func makeUIViewController(context: Context) -> ScannerViewController {
        let controller = ScannerViewController()
        controller.onScan = onScan
        controller.onCancel = onCancel
        return controller
    }

    func updateUIViewController(_ uiViewController: ScannerViewController, context: Context) {}
}

final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScan: ((String) -> Void)?
    var onCancel: (() -> Void)?
    private let session = AVCaptureSession()
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private let promptLabel = UILabel()
    private let cancelButton = UIButton(type: .system)
    private var handled = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device),
              session.canAddInput(input) else {
            addChrome()
            return
        }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        if session.canAddOutput(output) {
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) {
                output.metadataObjectTypes = [.qr]
            }
        }

        let layer = AVCaptureVideoPreviewLayer(session: session)
        layer.videoGravity = .resizeAspectFill
        layer.frame = view.bounds
        view.layer.addSublayer(layer)
        previewLayer = layer
        addChrome()
    }

    private func addChrome() {
        promptLabel.text = "对准另一台设备出示的同步码"
        promptLabel.font = .systemFont(ofSize: 15, weight: .medium)
        promptLabel.textColor = .white
        promptLabel.textAlignment = .center
        promptLabel.numberOfLines = 2
        promptLabel.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(promptLabel)

        cancelButton.setTitle("取消", for: .normal)
        cancelButton.titleLabel?.font = .systemFont(ofSize: 16, weight: .medium)
        cancelButton.setTitleColor(.white, for: .normal)
        cancelButton.backgroundColor = UIColor.black.withAlphaComponent(0.55)
        cancelButton.layer.cornerRadius = 18
        cancelButton.addTarget(self, action: #selector(cancelTapped), for: .touchUpInside)
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(cancelButton)

        NSLayoutConstraint.activate([
            cancelButton.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 16),
            cancelButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 12),
            cancelButton.widthAnchor.constraint(equalToConstant: 72),
            cancelButton.heightAnchor.constraint(equalToConstant: 36),
            promptLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor, constant: 24),
            promptLabel.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -24),
            promptLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -40),
        ])
    }

    @objc private func cancelTapped() {
        stopSession()
        onCancel?()
    }

    private func stopSession() {
        if session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.stopRunning()
            }
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        if !session.isRunning {
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                self?.session.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        stopSession()
    }

    func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        if handled { return }
        guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              object.type == .qr,
              let value = object.stringValue else { return }
        handled = true
        stopSession()
        onScan?(value)
    }
}
