import AppKit
import SwiftUI
import UniformTypeIdentifiers
import DragOnCore

/// 확장 스토어: 공식 목록(Config.registryURL) + GitHub 의 `dragon-extension` 저장소
/// - 공개 저장소는 누구나 검색·설치, 비공개 저장소는 GitHub 로그인한 본인만 "개인" 에서 봄
/// - 이 맥에 직접 설치했거나 zip 으로 받은 확장도 "개인" 에 나오고, zip 으로 보내기·가져오기를 할 수 있다
final class StoreModel: ObservableObject {
    /// 스토어에 보이는 확장 하나
    struct Item: Identifiable {
        enum Source {
            case official(URL)
            case github(GitHub.Package)
            /// 이 맥에만 있는 확장 (직접 설치 또는 zip 으로 받음)
            case local(InstalledExtension)
        }
        /// 스토어에서 받을 수 있는 것만 있음 (local 은 nil)
        var entry: RegistryEntry?
        var manifest: Manifest
        var source: Source
        var id: String { "\(sourceName)#\(manifest.id)" }
        var repo: GitHub.Repo? { if case .github(let p) = source { return p.repo }; return nil }
        var isOfficial: Bool { if case .official = source { return true }; return false }
        var isLocal: Bool { if case .local = source { return true }; return false }
        var isPrivate: Bool { repo?.isPrivate ?? false }
        var sourceName: String {
            switch source {
            case .official: return "공식"
            case .github(let p): return p.repo.fullName
            case .local(let e): return e.origin?.kind == .file ? "파일로 받음" : "이 맥에 직접 설치"
            }
        }
        var sourceURL: URL? {
            if let r = repo { return URL(string: r.htmlURL) }
            return entry?.source.flatMap { URL(string: $0) }
        }
        var origin: Origin? {
            switch source {
            case .official: return Origin(kind: .official)
            case .github(let p): return Origin(kind: .github, repo: p.repo.fullName, isPrivate: p.repo.isPrivate)
            case .local(let e): return e.origin
            }
        }
        /// 크기 (실행 파일 + 함께 설치하는 파일)
        var size: Int {
            if let e = entry { return e.size + (e.files ?? []).reduce(0) { $0 + $1.size } }
            guard case .local(let ext) = source else { return 0 }
            let fm = FileManager.default
            return ([ext.manifest.payloadName] + (ext.manifest.files ?? [])).reduce(0) {
                $0 + ((try? fm.attributesOfItem(atPath: ext.directory.appendingPathComponent($1).path)[.size] as? Int) ?? 0)
            }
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

    /// 내 확장인가: 내 저장소(비공개 포함)의 확장이거나 이 맥에만 있는 확장
    func isPersonal(_ item: Item) -> Bool {
        if item.isLocal { return true }
        guard let r = item.repo else { return false }
        return r.isPrivate || r.owner.lowercased() == login?.lowercased()
    }

    /// 이 맥에만 있는 확장: 출처가 없거나(직접 설치) zip 으로 받았거나 비공개 저장소에서 받은 것 중,
    /// 스토어 목록에 같은 확장이 없는 것 (앱에 들어 있는 기본 확장은 공식 목록에 있어서 빠짐)
    private var localItems: [Item] {
        let listed = Set(items.map(\.manifest.id))
        return (settings?.installed ?? []).filter { e in
            guard !listed.contains(e.id) else { return false }
            guard let o = e.origin else { return true }
            return o.kind == .file || o.isPrivate
        }
        .map { Item(entry: nil, manifest: $0.manifest, source: .local($0)) }
    }

    var visible: [Item] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return (items + localItems).filter { item in
            if scope == .mine && !isPersonal(item) { return false }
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
        case .success(let (index, base)): list += index.extensions.map { Item(entry: $0, manifest: $0.manifest, source: .official(base)) }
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
                list += pkg.index.extensions.map { Item(entry: $0, manifest: $0.manifest, source: .github(pkg)) }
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

    func installed(_ item: Item) -> InstalledExtension? { settings?.ext(item.manifest.id) }

    /// 설치 상태: 없음 / 같은 버전 / 업데이트 있음 / 다른 출처에서 설치됨
    enum State { case none, current, update, otherSource }
    func state(_ item: Item) -> State {
        guard let e = installed(item) else { return .none }
        if item.isLocal { return .current }
        let same = e.origin == item.origin || (e.origin == nil && item.isOfficial)
        if !same { return .otherSource }
        return Self.newer(item.manifest.version, than: e.manifest.version) ? .update : .current
    }

    /// a 가 b 보다 새 버전인가 (1.10.0 > 1.9.0 처럼 숫자로 비교)
    static func newer(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedDescending
    }

    /// 설치된 확장의 새 버전: 같은 곳(출처)에서 받을 수 있는 더 높은 버전
    func update(for ext: InstalledExtension) -> Item? {
        items.first { item in
            guard item.manifest.id == ext.id, Self.newer(item.manifest.version, than: ext.manifest.version) else { return false }
            return ext.origin == item.origin || (ext.origin == nil && item.isOfficial)
        }
    }

    @MainActor
    func install(_ item: Item) async {
        guard let settings, let entry = item.entry,
              settings.confirmInstall(item.manifest, unverified: item.isOfficial ? nil : item.sourceName)
        else { return }
        loading = true; defer { loading = false }
        do {
            switch item.source {
            case .official(let base):
                try await Registry.install(entry, indexURL: base, origin: item.origin)
            case .github(let pkg):
                try await GitHub.install(entry, from: pkg, token: token)
            case .local:
                return
            }
            settings.reloadInstalled()
            settings.onChange?(settings.config)
            status = "설치 완료: \(item.manifest.name)"
        } catch {
            status = "설치 실패: \(error.localizedDescription)"
        }
    }

    // MARK: zip 으로 보내기·가져오기

    /// 설치된 확장을 zip 으로 저장한다 (메신저·메일로 보내기용)
    @MainActor
    func export(_ item: Item) {
        guard let ext = installed(item) else { return }
        let panel = NSSavePanel()
        panel.title = "\(ext.manifest.name) 보내기"
        panel.message = "이 zip 파일을 받은 사람은 DragOn 설정의 확장 둘러보기 → 개인 → 가져오기로 설치합니다"
        panel.nameFieldStringValue = Library.exportName(ext)
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Library.export(ext, to: url)
            NSWorkspace.shared.activateFileViewerSelecting([url])
            status = "\(url.lastPathComponent) 로 저장했습니다"
        } catch {
            status = "보내기 실패: \(error.localizedDescription)"
        }
    }

    /// zip 파일 고르기 창을 띄워 가져온다
    @MainActor
    func pickImport() {
        let panel = NSOpenPanel()
        panel.title = "확장 가져오기"
        panel.message = "다른 사람이 보낸 확장 zip 파일을 고르세요"
        panel.allowedContentTypes = [.zip]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        importFiles(panel.urls)
    }

    /// 받은 zip 을 풀어 검사하고, 내용을 보여준 뒤 동의하면 설치한다
    @MainActor
    func importFiles(_ urls: [URL]) {
        guard let settings else { return }
        var done: [String] = []
        for url in urls where url.pathExtension.lowercased() == "zip" {
            do {
                let (dir, cleanup) = try Library.unpack(url)
                defer { try? FileManager.default.removeItem(at: cleanup) }
                let m = try InstalledExtension.load(from: dir).manifest
                let problems = m.problems()
                guard problems.isEmpty else { throw HostError(problems.joined(separator: ", ")) }
                var from = "파일 \(url.lastPathComponent)"
                if let old = settings.ext(m.id) { from += " (설치된 \(old.manifest.name) \(old.manifest.version) 을 바꿈)" }
                guard settings.confirmInstall(m, unverified: from) else { continue }
                try Library.install(fromDirectory: dir, origin: Origin(kind: .file))
                done.append(m.name)
            } catch {
                status = "\(url.lastPathComponent) 가져오기 실패: \(error.localizedDescription)"
            }
        }
        guard !done.isEmpty else { return }
        settings.reloadInstalled()
        settings.onChange?(settings.config)
        scope = .mine
        status = "가져옴: " + done.joined(separator: ", ")
    }

    // MARK: GitHub 로그인

    /// 기기 로그인: 코드를 받아 클립보드에 넣고 브라우저를 연 뒤, 사용자가 코드를 넣을 때까지 기다린다
    @MainActor
    func startLogin() {
        if GitHub.clientID.isEmpty {
            loginWithGh()
            return
        }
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

    /// 기기 로그인을 쓸 수 없을 때(Client ID 없음): 이 맥의 gh 로그인을 물어보고 쓴다
    @MainActor
    func loginWithGh() {
        guard let t = GitHub.ghToken() else {
            status = "GitHub 로그인을 아직 쓸 수 없습니다 (OAuth Client ID 미설정, gh 로그인도 없음)"
            return
        }
        Task { @MainActor in
            guard let who = try? await GitHub.login(token: t) else {
                status = "gh 로그인 정보로 GitHub 에 연결하지 못했습니다"
                return
            }
            let alert = NSAlert()
            alert.messageText = "gh 로그인 정보로 로그인할까요?"
            alert.informativeText = "이 맥의 GitHub 명령줄 도구(gh)에 \(who) 계정으로 로그인돼 있습니다. "
                + "그 정보를 DragOn 키체인에 저장해 내 비공개 확장을 불러옵니다."
            alert.addButton(withTitle: "로그인")
            alert.addButton(withTitle: "취소")
            guard alert.runModal() == .alertFirstButtonReturn else { return }
            do {
                try GitHub.Token.save(t)
                token = t
                login = who
                status = "GitHub 로그인: \(who)"
                await refresh()
            } catch {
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
                if store.scope == .mine {
                    Button { store.pickImport() } label: { Label("가져오기", systemImage: "square.and.arrow.down") }
                        .help("다른 사람이 보낸 확장 zip 설치 (창에 끌어다 놓아도 됨)")
                }
                Button { Task { await store.refresh() } } label: { Image(systemName: "arrow.clockwise") }
                    .disabled(store.loading)
                    .help("다시 불러오기")
                account
            }
            if let code = store.device { deviceBanner(code) }
            if store.scope == .mine && store.visible.isEmpty && !store.loading {
                Text("이 맥에 직접 설치했거나 zip 으로 받은 확장, 그리고 GitHub 로그인하면 `\(GitHub.topic)` 토픽을 붙인 내 저장소의 확장이 여기에 나옵니다.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            List(store.visible) { item in
                StoreRow(item: item, state: store.state(item), busy: store.loading,
                         canExport: store.isPersonal(item) && store.installed(item) != nil,
                         export: { store.export(item) }) {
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
        // 받은 zip 을 창에 끌어다 놓으면 가져오기
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            Task { @MainActor in
                var urls: [URL] = []
                for p in providers {
                    if let u = try? await p.loadItem(forTypeIdentifier: UTType.fileURL.identifier) as? Data,
                       let url = URL(dataRepresentation: u, relativeTo: nil) { urls.append(url) }
                }
                store.importFiles(urls)
            }
            return true
        }
        .sheet(item: $store.selected) { item in
            StoreDetail(item: item, state: store.state(item), busy: store.loading,
                        installed: store.installed(item),
                        canExport: store.isPersonal(item) && store.installed(item) != nil,
                        export: { store.export(item) }) {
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
            } else if item.isLocal {
                badge("개인", "person.fill", .secondary)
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
    let canExport: Bool
    let export: () -> Void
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
            if canExport {
                Button(action: export) { Image(systemName: "square.and.arrow.up") }
                    .help("zip 파일로 저장해서 다른 사람에게 보내기")
            }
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
    let canExport: Bool
    let export: () -> Void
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
                row("크기", ByteCountFormatter.string(fromByteCount: Int64(item.size), countStyle: .file))
                row("출처", item.sourceName)
                row("받는 파일", m.accepts.joined(separator: ", "))
                row("권한", m.permissions.isEmpty ? "없음" : m.permissions.joined(separator: ", "))
                if let r = item.repo {
                    row("별", "\(r.stars)")
                    row("최근 수정", String(r.updatedAt.prefix(10)))
                }
            }
            .font(.callout)
            let consent = m.consentItems
            if (!item.isOfficial && !item.isLocal) || !consent.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    if !item.isOfficial && !item.isLocal {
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
                if canExport {
                    Button(action: export) { Label("보내기", systemImage: "square.and.arrow.up") }
                }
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
