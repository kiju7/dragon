import AppKit
import SwiftUI
import DragOnCore

/// 원형 메뉴 칸을 눌렀을 때 칸 옆에 뜨는 카드.
/// 빈 칸: 확장·앱·단축어를 아이콘 타일로 골라 넣기 / 찬 칸: 단축키·바꾸기·비우기·칸 없애기
struct SlotCard: View {
    @ObservedObject var model: SettingsModel
    /// 넣을 칸 (nil 이면 첫 빈 칸, 없으면 칸을 늘림)
    let slot: Int?
    let launcher: Bool
    let close: () -> Void
    /// 찬 칸에서 '다른 걸로 바꾸기' 를 누르면 고르기 화면으로
    @State private var choosing = false

    var body: some View {
        Group {
            if let slot, !choosing, SlotItem(model.config.slots(for: model.key)[safe: slot] ?? "") != .empty {
                SlotActions(model: model, slot: slot, close: close) {
                    withAnimation(.easeOut(duration: 0.15)) { choosing = true }
                }
            } else {
                SlotPicker(model: model, slot: slot, launcher: launcher, close: close)
            }
        }
        .tint(Brand.color)
        .focusEffectDisabled()
        .environment(\.colorScheme, .dark)
    }
}

// MARK: - 고르기 (빈 칸)

struct SlotPicker: View {
    @ObservedObject var model: SettingsModel
    let slot: Int?
    let launcher: Bool
    let close: () -> Void

    enum Tab: String, CaseIterable, Identifiable {
        case ext = "확장", app = "앱", shortcut = "단축어", share = "공유"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .ext: return "puzzlepiece.extension"
            case .app: return "app.badge"
            case .shortcut: return "square.2.layers.3d"
            case .share: return "square.and.arrow.up"
            }
        }
    }

    @State private var tab: Tab?
    @State private var query = ""
    @State private var apps: [InstalledApps.App] = InstalledApps.cached ?? []

    /// 파일 메뉴: 확장·앱(그 앱으로 열기)·단축어(파일을 입력으로 받음)·공유(AirDrop 등) / 실행 메뉴: 앱·단축어
    private var tabs: [Tab] { launcher ? [.app, .shortcut] : [.ext, .app, .shortcut, .share] }
    private var current: Tab { tab ?? tabs[0] }
    private var slots: [String] { model.config.slots(for: model.key) }
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("검색", text: $query).textFieldStyle(.plain)
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            if tabs.count > 1 { tabBar }

            ScrollView {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(tiles) { t in
                        PickTile(tile: t) { choose(t.item) }
                    }
                }
                .padding(.vertical, 2)
                if tiles.isEmpty {
                    Text(emptyText).font(.caption).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .frame(maxHeight: .infinity)

            if current == .app {
                Button {
                    close()
                    model.pickApp(into: slot)
                } label: {
                    Label("다른 위치의 앱 고르기…", systemImage: "folder").font(.caption)
                }
                .buttonStyle(.plain).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(14)
        .frame(width: 380, height: 400)
        .task(id: current) {
            if current == .app, apps.isEmpty { apps = await InstalledApps.load() }
            if current == .shortcut, model.shortcuts.isEmpty { model.loadShortcuts() }
        }
    }

    private var emptyText: String {
        if !query.isEmpty { return "'\(query)' 에 맞는 항목이 없습니다" }
        switch current {
        case .ext: return "설치된 확장이 없습니다. 확장 둘러보기에서 설치하세요"
        case .app: return "앱 목록을 읽는 중…"
        case .shortcut: return "단축어 앱에서 만든 단축어가 여기 보여요"
        case .share: return ""
        }
    }

    private var tabBar: some View {
        HStack(spacing: 2) {
            ForEach(tabs) { t in
                let on = current == t
                Button {
                    withAnimation(.easeOut(duration: 0.15)) { tab = t }
                } label: {
                    Label(t.rawValue, systemImage: t.icon)
                        .font(.system(size: 12, weight: on ? .semibold : .medium))
                        .frame(maxWidth: .infinity).padding(.vertical, 6)
                        .foregroundStyle(on ? Color.white : Color.white.opacity(0.7))
                        .background(Capsule().fill(on ? Brand.color : Color.clear))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .background(Capsule().fill(Color.white.opacity(0.06)))
    }

    private var tiles: [PickTile.Tile] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        func ok(_ s: String) -> Bool { q.isEmpty || s.lowercased().contains(q) }
        switch current {
        case .ext:
            return model.installed.filter { ok($0.manifest.name) || ok($0.id) }.map {
                .init(item: .ext($0.id), name: $0.manifest.name, symbol: $0.manifest.icon, image: nil,
                      inRing: slots.contains($0.id))
            }
        case .app:
            return apps.filter { ok($0.name) }.map {
                let item = SlotItem.app($0.path)
                return .init(item: item, name: $0.name, symbol: "app", image: SlotLook.image(item),
                             inRing: slots.contains(item.raw))
            }
        case .shortcut:
            return model.shortcuts.filter(ok).map {
                let item = SlotItem.shortcut($0)
                return .init(item: item, name: $0, symbol: "square.2.layers.3d.fill", image: nil,
                             inRing: slots.contains(item.raw))
            }
        case .share:
            return SlotItem.shareTargets.filter { ok($0.name) }.map {
                let item = SlotItem.share($0.id)
                return .init(item: item, name: $0.name, symbol: SlotLook.symbol(item, nil), image: nil,
                             inRing: slots.contains(item.raw))
            }
        }
    }

    private func choose(_ item: SlotItem) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { model.place(item, at: slot) }
        close()
    }
}

/// 아이콘 타일 하나 (올리면 밝아지고, 이미 메뉴에 있으면 점 표시)
struct PickTile: View {
    struct Tile: Identifiable {
        var item: SlotItem
        var name: String
        var symbol: String
        var image: NSImage?
        var inRing: Bool
        var id: String { item.raw }
    }
    let tile: Tile
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .topTrailing) {
                    Group {
                        if let img = tile.image {
                            Image(nsImage: img).resizable().interpolation(.high).frame(width: 36, height: 36)
                        } else {
                            Image(systemName: tile.symbol).font(.system(size: 18))
                                .frame(width: 36, height: 36)
                                .background(RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .fill(Color.white.opacity(0.08)))
                        }
                    }
                    if tile.inRing {
                        Circle().fill(Brand.color).frame(width: 9, height: 9)
                            .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1))
                            .offset(x: 3, y: -3)
                    }
                }
                Text(tile.name)
                    .font(.system(size: 10.5, weight: .medium))
                    .lineLimit(2).multilineTextAlignment(.center)
                    .frame(height: 28, alignment: .top)
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 10).padding(.bottom, 4).padding(.horizontal, 4)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(hover ? Brand.color.opacity(0.28) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 10))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hover = h } }
        .help(tile.inRing ? "\(tile.name) · 이미 메뉴에 있음 (누르면 이 칸으로 옮김)" : tile.name)
    }
}

// MARK: - 찬 칸

struct SlotActions: View {
    @ObservedObject var model: SettingsModel
    let slot: Int
    let close: () -> Void
    let replace: () -> Void

    var body: some View {
        let slots = model.config.slots(for: model.key)
        let item = SlotItem(slots[safe: slot] ?? "")
        let ext = model.ext(item.raw)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SlotIcon(item: item, ext: ext, size: 22)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(Color.white.opacity(0.08)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(SlotLook.name(item, ext)).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(kind(item, ext)).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
            }
            VStack(spacing: 2) {
                if let ext {
                    let label = model.config.hotkeys[ext.id]?.label
                    row(label == nil ? "단축키 설정" : "단축키 바꾸기", "keyboard", detail: label) {
                        close(); model.startRecording(ext.id)
                    }
                    if label != nil {
                        row("단축키 지우기", "xmark.circle") { model.setHotkey(ext.id, nil); close() }
                    }
                }
                row("다른 걸로 바꾸기", "arrow.left.arrow.right", action: replace)
                row("비우기", "minus.circle") {
                    withAnimation(.easeOut(duration: 0.2)) { model.assign(slot, "") }
                    close()
                }
                if slots.count > Config.minSlots {
                    Divider().padding(.vertical, 4)
                    row("칸 없애기", "trash", destructive: true) {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { model.removeSlot(at: slot) }
                        close()
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 260)
    }

    private func kind(_ item: SlotItem, _ ext: InstalledExtension?) -> String {
        switch item {
        case .ext: return ext.map { "확장 · \($0.manifest.kind.label)" } ?? "설치되지 않은 확장"
        case .app: return "앱"
        case .shortcut: return "단축어"
        case .share: return "공유"
        case .empty: return ""
        }
    }

    private func row(_ title: String, _ icon: String, detail: String? = nil, destructive: Bool = false,
                     action: @escaping () -> Void) -> some View {
        ActionRow(title: title, icon: icon, detail: detail, destructive: destructive, action: action)
    }
}

private struct ActionRow: View {
    let title: String
    let icon: String
    let detail: String?
    let destructive: Bool
    let action: () -> Void
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 18)
                Text(title)
                Spacer()
                if let detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
            }
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(destructive ? Color.red : Color.primary)
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(hover ? (destructive ? Color.red.opacity(0.18) : Brand.color.opacity(0.28)) : Color.clear))
            .contentShape(RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hover = h } }
    }
}

// MARK: - 설치된 앱 목록

enum InstalledApps {
    struct App: Hashable, Sendable {
        var name: String
        var path: String
    }

    @MainActor static var cached: [App]?

    /// 응용 프로그램 폴더들의 앱 (Finder 에 보이는 이름순). 한 번 읽은 것은 기억해 둔다
    @MainActor
    static func load() async -> [App] {
        if let cached { return cached }
        let list = await Task.detached(priority: .userInitiated) { scan() }.value
        cached = list
        return list
    }

    nonisolated static func scan() -> [App] {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let dirs = ["/Applications", "/Applications/Utilities", "/System/Applications",
                    "/System/Applications/Utilities", home + "/Applications"]
        var seen = Set<String>()
        var out: [App] = []
        for d in dirs {
            for name in (try? fm.contentsOfDirectory(atPath: d)) ?? [] where name.hasSuffix(".app") {
                let path = d + "/" + name
                let shown = (fm.displayName(atPath: path) as NSString).deletingPathExtension
                guard seen.insert(shown).inserted else { continue }
                out.append(App(name: shown, path: path))
            }
        }
        return out.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
