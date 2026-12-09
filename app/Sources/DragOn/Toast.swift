import AppKit
import SwiftUI

/// 화면 아래 가운데에 잠깐 뜨는 알림 (유리 알약 모양).
/// 진행 중 → 완료처럼 이어지는 알림은 새로 뜨지 않고 떠 있는 알약의 내용만 바꾼다.
///
/// 문구로 모양을 정한다: "…" 로 끝나면 진행 중, "✓ " 로 시작하면 완료, isError 면 실패.
/// "제목: 설명" 꼴이면 제목은 굵게, 설명은 그 아래 작게 보여준다.
/// 실패 알림만 마우스를 받는다: 올려 두면 사라지지 않고, 누르면 문구 전체를 복사한다.
final class Toast {
    enum Kind { case progress, success, error, info }

    /// 알약이 커지고 줄어들 자리. 창은 이 크기로 고정하고 그 안에서 SwiftUI 가 움직인다
    private static let canvas = NSSize(width: 680, height: 200)

    private let model = ToastModel()
    private lazy var panel: NSPanel = makePanel()
    private var hideWork: DispatchWorkItem?
    /// 지금 떠 있는 알림의 원래 문구 (실패 알림을 눌러 복사할 때 씀)
    private var fullText = ""

    init() {
        model.onHover = { [weak self] inside in
            guard let self, self.model.item?.kind == .error else { return }
            if inside { self.hideWork?.cancel() } else { self.scheduleHide(after: 1.5) }
        }
        model.onTap = { [weak self] in
            guard let self, self.model.item?.kind == .error else { return }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(self.fullText, forType: .string)
            self.show("✓ 오류 내용을 복사했습니다")
        }
    }

    func show(_ message: String, isError: Bool = false) {
        var text = message
        let kind: Kind
        if isError { kind = .error }
        else if text.hasPrefix("✓ ") { kind = .success; text.removeFirst(2) }
        else if text.hasSuffix("…") { kind = .progress }
        else { kind = .info }
        fullText = message

        // "제목: 설명" 나누기 (제목이 짧을 때만)
        var title = text, detail: String?
        if let r = text.range(of: ": "), text.distance(from: text.startIndex, to: r.lowerBound) <= 36 {
            title = String(text[..<r.lowerBound])
            detail = String(text[r.upperBound...])
        }

        let mouse = NSEvent.mouseLocation
        let screen = (NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let c = Self.canvas
        panel.setFrame(NSRect(x: screen.midX - c.width / 2, y: screen.minY - 2, width: c.width, height: c.height),
                       display: false)
        panel.ignoresMouseEvents = kind != .error
        panel.orderFrontRegardless()

        let wasShowing = model.item != nil
        // 처음 뜰 때는 천천히, 떠 있는 알약의 내용이 바뀔 때는 짧게
        withAnimation(wasShowing ? .snappy(duration: 0.32) : .smooth(duration: 0.5)) {
            model.serial += 1
            model.item = ToastItem(title: title, detail: detail, kind: kind, serial: model.serial)
        }

        scheduleHide(after: kind == .error ? 5 : (kind == .progress ? 30 : (detail == nil ? 2.2 : 3.2)))
    }

    private func scheduleHide(after delay: Double) {
        hideWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.hide() }
        hideWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func hide() {
        guard model.item != nil else { return }
        withAnimation(.smooth(duration: 0.3)) { model.item = nil }
        let serial = model.serial
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            // 그 사이 새 알림이 오지 않았을 때만 창을 내린다
            guard let self, self.model.item == nil, self.model.serial == serial else { return }
            self.panel.orderOut(nil)
        }
    }

    private func makePanel() -> NSPanel {
        let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.canvas),
                        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false
        p.backgroundColor = .clear
        p.hasShadow = false  // 그림자는 SwiftUI 쪽에서 둥글게
        p.level = .statusBar
        p.ignoresMouseEvents = true
        p.collectionBehavior = [.canJoinAllSpaces, .transient, .fullScreenAuxiliary]
        let host = ClickThroughHostingView(rootView: ToastHost(model: model))
        host.frame = NSRect(origin: .zero, size: Self.canvas)
        host.autoresizingMask = [.width, .height]
        p.contentView = host
        return p
    }
}

struct ToastItem: Equatable {
    var title: String
    var detail: String?
    var kind: Toast.Kind
    /// 알림마다 바뀌는 번호. 같은 종류의 알림이 이어져도 아이콘 효과를 다시 돌리는 데 씀
    var serial: Int
}

final class ToastModel: ObservableObject {
    @Published var item: ToastItem?
    var serial = 0
    var onHover: (Bool) -> Void = { _ in }
    var onTap: () -> Void = {}
}

/// 앞에 나와 있지 않은 창이라도 첫 클릭을 바로 받게 한다
private final class ClickThroughHostingView<V: View>: NSHostingView<V> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

private struct ToastHost: View {
    @ObservedObject var model: ToastModel

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let item = model.item {
                ToastPill(item: item)
                    .contentShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                    .onHover { model.onHover($0) }
                    .onTapGesture { model.onTap() }
                    .transition(.asymmetric(
                        insertion: .modifier(active: PillMotion(scale: 0.9, y: 14, blur: 10, opacity: 0), identity: .rest),
                        removal: .modifier(active: PillMotion(scale: 0.95, y: 6, blur: 6, opacity: 0), identity: .rest)))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
    }
}

/// 알약이 뜨고 사라질 때 오가는 상태 (rest 가 제자리)
private struct PillMotion: ViewModifier {
    var scale: CGFloat, y: CGFloat, blur: CGFloat, opacity: Double
    static let rest = PillMotion(scale: 1, y: 0, blur: 0, opacity: 1)

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale, anchor: .bottom)
            .offset(y: y)
            .blur(radius: blur)
            .opacity(opacity)
    }
}

private struct ToastPill: View {
    let item: ToastItem
    /// 이미지로 그릴 때는 유리를 뺀다 (ImageRenderer 가 유리를 못 그림)
    var glass = true

    private var tint: Color {
        switch item.kind {
        case .progress: return Brand.color
        case .success: return Color(red: 0.19, green: 0.82, blue: 0.35)
        case .error: return Color(red: 1, green: 0.35, blue: 0.32)
        case .info: return Color.primary.opacity(0.75)
        }
    }

    var body: some View {
        HStack(spacing: 11) {
            badge
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(item.detail == nil ? 3 : 1)
                if let d = item.detail {
                    Text(d)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: 460, alignment: .leading)
            .fixedSize(horizontal: false, vertical: true)
            .contentTransition(.interpolate)
            if item.kind == .error {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tertiary)
                    .help("눌러서 오류 내용 복사")
            }
        }
        .padding(.leading, 7).padding(.trailing, 20).padding(.vertical, 7)
        .modifier(PillBackground(tint: tint, kind: item.kind, glass: glass))
        .fixedSize()
        .padding(.bottom, 52)  // 그림자 자리 (잘리지 않게)
    }

    private var badge: some View {
        let solid = item.kind == .success || item.kind == .error
        return ZStack {
            Circle().fill(solid ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(tint.opacity(0.18)))
            if !solid { Circle().strokeBorder(tint.opacity(0.3), lineWidth: 0.75) }
            if item.kind == .progress {
                Spinner(color: tint).padding(7)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(solid ? Color.white : tint)
                    .symbolEffect(.bounce, value: item.serial)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .frame(width: 32, height: 32)
        .animation(.snappy(duration: 0.3), value: item.kind)
    }

    private var symbol: String {
        switch item.kind {
        case .progress: return ""
        case .success: return "checkmark"
        case .error: return "exclamationmark"
        case .info: return "info"
        }
    }
}

private struct Spinner: View {
    let color: Color
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle().stroke(color.opacity(0.25), lineWidth: 2.4)
            Circle()
                .trim(from: 0, to: 0.3)
                .stroke(color, style: StrokeStyle(lineWidth: 2.4, lineCap: .round))
        }
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                withAnimation(.linear(duration: 0.85).repeatForever(autoreverses: false)) { spin = true }
            }
    }
}

extension Toast {
    /// 화면 확인용: 알림 모양들을 밝은·어두운 바탕 위에 그려 PNG로 저장
    @MainActor static func renderDemo(to path: String) {
        let items: [ToastItem] = [
            .init(title: "문서 파싱 (jdoc) 실행 중…", detail: nil, kind: .progress, serial: 0),
            .init(title: "경로 복사", detail: "복사함: src/app/main.swift", kind: .success, serial: 0),
            .init(title: "PDF 합치기 실패", detail: "암호가 걸린 PDF는 합칠 수 없습니다", kind: .error, serial: 0),
            .init(title: "받을 수 없는 파일 2개는 빼고 실행합니다", detail: nil, kind: .info, serial: 0),
        ]
        let bgs = [Color.white, Color(white: 0.82), Color(red: 0.2, green: 0.3, blue: 0.5)]
        let view = HStack(spacing: 0) {
            ForEach(bgs.indices, id: \.self) { b in
                VStack(spacing: -8) { ForEach(items.indices, id: \.self) { ToastPill(item: items[$0], glass: false) } }
                    .padding(24).background(bgs[b])
            }
        }
        .environment(\.colorScheme, .dark)
        let r = ImageRenderer(content: view)
        r.scale = 2
        if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
            try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
    }
}

/// 알약 바탕. macOS 26 이상은 Liquid Glass 에 종류 색을 옅게 입히고,
/// 그 아래 버전이나 이미지로 그릴 때는 어두운 반투명 바탕으로 대신한다
private struct PillBackground: ViewModifier {
    let tint: Color
    let kind: Toast.Kind
    let glass: Bool
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 26, style: .continuous) }

    func body(content: Content) -> some View {
        if glass, #available(macOS 26, *) {
            // 뒤 화면 밝기에 따라 유리와 글자색이 함께 바뀐다 (흰 바탕이면 밝은 유리 + 검은 글자)
            // 설정의 유리 불투명도를 따른다: 0.35 미만은 .clear 유리, 0.65 초과면 안내 알림을 검게 덮는다 (나머지는 종류 색)
            let t = GlassTint.effective
            let base: Glass = t < 0.35 ? .clear : .regular
            let cover: Color? = kind != .info ? tint.opacity(0.18)
                : (t > 0.65 ? Color.black.opacity(0.9 * (t - 0.65)) : nil)
            // 흰 바탕 위에서는 유리만으로 알약 경계가 잘 안 보여서 그림자와 가는 테두리를 더한다
            content
                .glassEffect(base.tint(cover), in: shape)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.55), .black.opacity(0.08)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.75)
                }
                .shadow(color: .black.opacity(0.08), radius: 1.5, y: 1)
                .shadow(color: .black.opacity(0.16), radius: 16, y: 8)
        } else {
            content
                .background {
                    ZStack {
                        shape.fill(Color(white: 0.08).opacity(glass ? 0.45 + 0.45 * GlassTint.effective : 0.86))
                        shape.fill(LinearGradient(colors: [tint.opacity(0.16), .clear], startPoint: .leading, endPoint: .center))
                    }
                }
                .background(glass ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear), in: shape)
                .overlay { shape.strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75) }
                .shadow(color: tint.opacity(kind == .info ? 0 : 0.25), radius: 18, y: 6)
                .shadow(color: .black.opacity(0.3), radius: 14, y: 6)
                .environment(\.colorScheme, .dark)
        }
    }
}
