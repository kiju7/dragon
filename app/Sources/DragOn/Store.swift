import AppKit
import SwiftUI
import DragOnCore

/// 확장 스토어: 공식 목록(Config.registryURL) + GitHub 의 `dragon-extension` 저장소
/// - 공개 저장소는 누구나 검색·설치, 비공개 저장소는 GitHub 로그인한 본인만 "내 확장" 에서 봄
final class StoreModel: ObservableObject {
    /// 스토어에 보이는 확장 하나
    struct Item: Identifiable {
        enum Source {
            case official(URL)
            case github(GitHub.Package)
        }
        var entry: RegistryEntry
        var source: Source
        var id: String { "\(sourceName)#\(entry.id)" }
        var manifest: Manifest { entry.manifest }
        var repo: GitHub.Repo? { if case .github(let p) = source { return p.repo }; return nil }
        var isOfficial: Bool { if case .official = source { return true }; return false }
        var isPrivate: Bool { repo?.isPrivate ?? false }
        var sourceName: String { repo?.fullName ?? "공식" }
        var sourceURL: URL? {
            if let r = repo { return URL(string: r.htmlURL) }
            return entry.source.flatMap { URL(string: $0) }
        }
        var origin: Origin {
            if let r = repo { return Origin(kind: .github, repo: r.fullName, isPrivate: r.isPrivate) }
            return Origin(kind: .official)
        }
    }

    enum Scope: String, CaseIterable, Identifiable {
        case all = "전체", mine = "개인"
        var id: String { rawValue }
    }

    @Published var items: [Item] = []
    @Published var query = ""
    @Published var scope: Scope = .all
    @Published var loading = false
    @Published var status = ""
    /// 로그인한 GitHub 아이디
    @Published var login: String?
    /// 기기 로그인 중: 사용자가 브라우저에 넣을 코드
    @Published var device: GitHub.DeviceCode?
    @Published var selected: Item?

    private weak var settings: SettingsModel?
    private var token: String? = GitHub.Token.load()
    private var loginTask: Task<Void, Never>?
    private var loaded = false

    init(settings: SettingsModel) {
        self.settings = settings
    }

    var visible: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return items.filter { item in
            switch scope {
            case .all: break
            case .mine:
                guard let r = item.repo, r.isPrivate || r.owner.lowercased() == login?.lowercased() else { return false }
            }
            guard !q.isEmpty else { return true }
            let m = item.manifest
            return [m.name, m.id, m.description, m.author, item.sourceName]
                .contains { $0.lowercased().contains(q) }
        }
    }

    // MARK: 목록

    @MainActor
    func loadOnce() async {
        guard !loaded else { return }
        loaded = true
        if let token, login == nil { login = try? await GitHub.login(token: token) }
        await refresh()
    }

    /// 공식 목록, 공개 저장소 검색 결과, (로그인했으면) 내 저장소를 함께 불러온다.
    /// 저장소 하나가 실패해도 나머지는 보여준다
    @MainActor
    func refresh() async {
        loading = true; defer { loading = false }
        status = "불러오는 중…"
        let registryURL = settings?.config.registryURL ?? Config.defaultRegistry
        let token = self.token
        let search = query.trimmingCharacters(in: .whitespaces)
        var problems: [String] = []

        async let official = Result { try await Registry.fetch(registryURL) }
        async let found = Result { try await GitHub.search(search, token: token) }
        async let mine = Result { token == nil ? [] : try await GitHub.myRepos(token: token!) }

        var list: [Item] = []
        switch await official {
        case .success(let (index, base)): list += index.extensions.map { Item(entry: $0, source: .official(base)) }
        case .failure(let e): problems.append("공식 목록: \(e.localizedDescription)")
        }
        var repos: [GitHub.Repo] = []
        switch await mine {
        case .success(let r): repos += r
        case .failure(let e): problems.append("내 저장소: \(e.localizedDescription)")
        }
        switch await found {
        case .success(let r): repos += r.filter { s in !repos.contains { $0.fullName == s.fullName } }
        case .failure(let e): problems.append("검색: \(e.localizedDescription)")
        }

        // 저장소마다 최신 Release 의 dragon.json 을 읽는다 (Release 가 아직 없는 저장소는 건너뜀)
        var noRelease = 0
        await withTaskGroup(of: GitHub.Package?.self) { group in
            for repo in repos {
                group.addTask { try? await GitHub.package(repo, token: token) }
            }
            for await pkg in group {
                guard let pkg else { noRelease += 1; continue }
                list += pkg.index.extensions.map { Item(entry: $0, source: .github(pkg)) }
            }
        }
        items = list.sorted {
            if $0.isOfficial != $1.isOfficial { return $0.isOfficial }
            return ($0.repo?.stars ?? 0, $1.manifest.name) > ($1.repo?.stars ?? 0, $0.manifest.name)
        }
        var msg = "확장 \(items.count)개"
        if noRelease > 0 { msg += " · 배포 파일이 없는 저장소 \(noRelease)개는 뺌" }
        if !problems.isEmpty { msg += " · " + problems.joined(separator: " · ") }
        status = msg
    }

    // MARK: 설치

    func installed(_ item: Item) -> InstalledExtension? { settings?.ext(item.entry.id) }

    /// 설치 상태: 없음 / 같은 버전 / 업데이트 있음 / 다른 출처에서 설치됨
    enum State { case none, current, update, otherSource }
    func state(_ item: Item) -> State {
        guard let e = installed(item) else { return .none }
        let same = e.origin == item.origin || (e.origin == nil && item.isOfficial)
        if !same { return .otherSource }
        return e.manifest.version == item.manifest.version ? .current : .update
    }

    @MainActor
    func install(_ item: Item) async {
        guard let settings,
              settings.confirmInstall(item.manifest, unverified: item.isOfficial ? nil : item.sourceName)
        else { return }
        loading = true; defer { loading = false }
        do {
            switch item.source {
            case .official(let base):
                try await Registry.install(item.entry, indexURL: base, origin: item.origin)
            case .github(let pkg):
                try await GitHub.install(item.entry, from: pkg, token: token)
            }
            settings.reloadInstalled()
            settings.onChange?(settings.config)
            status = "설치 완료: \(item.manifest.name)"
        } catch {
            status = "설치 실패: \(error.localizedDescription)"
        }
    }

    // MARK: GitHub 로그인

    /// 기기 로그인: 코드를 받아 클립보드에 넣고 브라우저를 연 뒤, 사용자가 코드를 넣을 때까지 기다린다
    @MainActor
    func startLogin() {
        loginTask?.cancel()
        loginTask = Task { @MainActor in
            do {
                let code = try await GitHub.startLogin()
                device = code
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(code.userCode, forType: .string)
                if let url = URL(string: code.verificationURI) { NSWorkspace.shared.open(url) }
                let t = try await GitHub.finishLogin(code)
                try GitHub.Token.save(t)
                token = t
                device = nil
                login = try? await GitHub.login(token: t)
                status = "GitHub 로그인: \(login ?? "")"
                await refresh()
            } catch is CancellationError {
                device = nil
            } catch {
                device = nil
                status = error.localizedDescription
            }
        }
    }

    @MainActor
    func cancelLogin() {
        loginTask?.cancel()
        device = nil
    }

    @MainActor
    func logout() {
        GitHub.Token.delete()
        token = nil
        login = nil
        Task { await refresh() }
    }
}

private extension Result where Failure == Error {
    init(catching body: () async throws -> Success) async {
        do { self = .success(try await body()) } catch { self = .failure(error) }
    }
}

// MARK: - 화면

/// 설정 창의 '확장 둘러보기' 탭
struct StoreView: View {
    @ObservedObject var model: SettingsModel
    var body: some View { StoreContent(store: model.store, settings: model) }
}

private struct StoreContent: View {
    @ObservedObject var store: StoreModel
    @ObservedObject var settings: SettingsModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Picker("", selection: $store.scope) {
                    ForEach(StoreModel.Scope.allCases) { s in
                        Text(s.rawValue).tag(s)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                TextField("확장 검색 (Enter 로 GitHub 에서도 찾기)", text: $store.query)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { Task { await store.refresh() } }
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(store.loading)
                    .help("다시 불러오기")
                account
            }
            if let code = store.device { deviceBanner(code) }
            if store.scope == .mine && store.visible.isEmpty && !store.loading {
                Text(store.login == nil
                     ? "GitHub 로그인하면 내 확장이 여기에 나옵니다. 비공개 저장소의 확장은 나만 볼 수 있습니다."
                     : "`\(GitHub.topic)` 토픽을 붙인 내 저장소의 확장이 여기에 나옵니다. 비공개 저장소의 확장은 나만 볼 수 있습니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            List(store.visible) { item in
                StoreRow(item: item, state: store.state(item), busy: store.loading) {
                    Task { await store.install(item) }
                }
                .contentShape(Rectangle())
                .onTapGesture { store.selected = item }
            }
            .glassList()
            .overlay { if store.loading && store.items.isEmpty { ProgressView() } }
            Text(store.status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
        }
        .task { await store.loadOnce() }
        .sheet(item: $store.selected) { item in
            StoreDetail(item: item, state: store.state(item), busy: store.loading,
                        installed: store.installed(item)) {
                Task { await store.install(item) }
            } close: { store.selected = nil }
        }
    }

    @ViewBuilder private var account: some View {
        if let login = store.login {
            Menu {
                Button("로그아웃") { store.logout() }
            } label: {
                Label(login, systemImage: "person.crop.circle")
            }
            .fixedSize()
        } else {
            Button {
                store.startLogin()
            } label: {
                Label("GitHub 로그인", systemImage: "person.crop.circle.badge.plus")
            }
            .disabled(store.device != nil)
            .help("로그인하면 내 비공개 확장도 보입니다")
        }
    }

    private func deviceBanner(_ code: GitHub.DeviceCode) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("브라우저에 이 코드를 넣으세요 (클립보드에 복사됨)").font(.caption).foregroundStyle(.secondary)
                Text(code.userCode).font(.system(size: 22, weight: .semibold, design: .monospaced)).textSelection(.enabled)
            }
            Spacer()
            ProgressView().controlSize(.small)
            Button("브라우저 열기") {
                if let url = URL(string: code.verificationURI) { NSWorkspace.shared.open(url) }
            }
            Button("취소") { store.cancelLogin() }
        }
        .padding(10)
        .background(Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

/// 출처 표시 (공식 · 비공개 · 검증 안 됨 · 스크립트)
private struct Badges: View {
    let item: StoreModel.Item
    var body: some View {
        HStack(spacing: 4) {
            if item.isOfficial {
                badge("공식", "checkmark.seal.fill", Brand.color)
            } else {
                if item.isPrivate { badge("비공개", "lock.fill", .secondary) }
                badge("검증 안 됨", "exclamationmark.shield", .orange)
            }
            if item.manifest.kind != .wasm { badge(item.manifest.kind.label, "terminal", .secondary) }
        }
    }

    private func badge(_ text: String, _ icon: String, _ color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2)
            .foregroundStyle(color)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
    }
}

private struct InstallButton: View {
    let state: StoreModel.State
    let busy: Bool
    let action: () -> Void
    var body: some View {
        switch state {
        case .current:
            Text("설치됨").font(.caption).foregroundStyle(.secondary)
        case .none, .update, .otherSource:
            Button(state == .none ? "설치" : state == .update ? "업데이트" : "이걸로 바꾸기", action: action)
                .disabled(busy)
                .help(state == .otherSource ? "같은 id 의 확장이 다른 출처에서 설치돼 있습니다" : "")
        }
    }
}

private struct StoreRow: View {
    let item: StoreModel.Item
    let state: StoreModel.State
    let busy: Bool
    let install: () -> Void

    var body: some View {
        let m = item.manifest
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: m.icon)
                .font(.system(size: 18))
                .frame(width: 36, height: 36)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(m.name).bold()
                    Text(m.version).font(.caption).foregroundStyle(.secondary)
                    Badges(item: item)
                }
                Text(m.description).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 8) {
                    Text(item.isOfficial ? m.author : item.sourceName)
                    if let r = item.repo { Label("\(r.stars)", systemImage: "star") }
                }
                .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
            InstallButton(state: state, busy: busy, action: install)
        }
        .padding(.vertical, 3)
    }
}

/// 확장 상세 (목록에서 누르면 열림)
private struct StoreDetail: View {
    let item: StoreModel.Item
    let state: StoreModel.State
    let busy: Bool
    let installed: InstalledExtension?
    let install: () -> Void
    let close: () -> Void

    var body: some View {
        let m = item.manifest
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: m.icon)
                    .font(.system(size: 30))
                    .frame(width: 60, height: 60)
                    .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 4) {
                    Text(m.name).font(.title2.bold())
                    Text("\(m.author) · \(item.sourceName)").foregroundStyle(.secondary)
                    Badges(item: item)
                }
                Spacer()
                InstallButton(state: state, busy: busy, action: install)
            }
            Text(m.description)
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                row("버전", m.version + (installed.map { $0.manifest.version != m.version ? " (설치된 버전 \($0.manifest.version))" : "" } ?? ""))
                row("종류", m.kind.label)
                row("크기", ByteCountFormatter.string(fromByteCount: Int64(item.entry.size + (item.entry.files ?? []).reduce(0) { $0 + $1.size }), countStyle: .file))
                row("받는 파일", m.accepts.joined(separator: ", "))
                row("권한", m.permissions.isEmpty ? "없음" : m.permissions.joined(separator: ", "))
                if let r = item.repo {
                    row("별", "\(r.stars)")
                    row("최근 수정", String(r.updatedAt.prefix(10)))
                }
            }
            .font(.callout)
            let consent = m.consentItems
            if !item.isOfficial || !consent.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !item.isOfficial {
                        Text("공식 확장이 아닙니다. 소스를 확인하고 설치하세요.")
                    }
                    ForEach(consent, id: \.self) { Text("• " + $0) }
                }
                .font(.caption)
                .foregroundStyle(.orange)
            }
            Spacer()
            HStack {
                if let url = item.sourceURL { Link("소스 보기", destination: url) }
                Spacer()
                Button("닫기", action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(22)
        .frame(width: 520, height: 460)
    }

    private func row(_ k: String, _ v: String) -> some View {
        GridRow {
            Text(k).foregroundStyle(.secondary)
            Text(v).textSelection(.enabled)
        }
    }
}
