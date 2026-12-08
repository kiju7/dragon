import Foundation

/// 새 스크립트 확장 뼈대 만들기 (`dg new`).
/// 만든 폴더는 그대로 `dg check` 를 통과하고, 설정 창(받는 파일·옵션·기본 동작)과
/// 원형 메뉴(세부 동작 펼치기)에 바로 나타나는 구조를 갖춘다.
public enum Scaffold {
    public static func create(id: String, runtime: Runtime, in parent: URL) throws -> URL {
        guard id.range(of: #"^[a-z0-9][a-z0-9-]{1,40}$"#, options: .regularExpression) != nil else {
            throw HostError("id는 소문자·숫자·하이픈 2~41자여야 합니다: \(id)")
        }
        guard runtime != .wasm else { throw HostError("WASM 확장은 docs/extension-guide.md 의 Rust 안내를 따라 만드세요") }
        let dir = parent.appendingPathComponent(id, isDirectory: true)
        guard !FileManager.default.fileExists(atPath: dir.path) else { throw HostError("이미 있습니다: \(dir.path)") }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let entry: String
        let script: String
        switch runtime {
        case .python: entry = "run.py"; script = python
        case .shell: entry = "run.sh"; script = shell
        default: entry = "run.applescript"; script = applescript
        }
        let manifest = """
        {
          "id": "\(id)",
          "name": "\(id)",
          "version": "0.1.0",
          "author": "",
          "description": "끌어온 파일로 무엇을 하는지 한 문장으로 적어 주세요.",
          "icon": "sparkles",
          "accepts": ["*"],
          "permissions": [],
          "options": { "example": "기본값" },
          "settings": [ { "key": "example", "label": "예시 옵션" } ],
          "actions": [],
          "runtime": "\(runtime.rawValue)",
          "entry": "\(entry)",
          "timeout": 60,
          "apiVersion": \(Manifest.supportedAPIVersion)
        }

        """
        try manifest.write(to: dir.appendingPathComponent("manifest.json"), atomically: true, encoding: .utf8)
        let scriptURL = dir.appendingPathComponent(entry)
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
        return dir
    }

    static let guide = """
    구조 (manifest.json) — 여기에 적으면 앱이 알아서 연결한다
      accepts      받는 확장자. 사용자가 설정 창에서 바꿀 수 있음 ("*" 는 모든 파일)
      options      옵션 기본값. 사용자가 바꾼 값과 합쳐져 DRAGON_OPTIONS(JSON) 로 들어옴
      settings     설정 창에 보일 옵션 이름표 [{key, label, choices?}]
      actions      세부 동작 [{id, name, icon?}]. 원형 메뉴에서 칸 위에서 ⇧ 를 한 번 더 누르면 펼쳐지고,
                   고른 id 가 옵션 "action" 으로 옴 (설정 창의 "기본 동작" 도 같은 자리)
      permissions  network(인터넷) · files(결과 폴더 밖에 쓰기) · automation(다른 앱 조종) · preview(결과 창)
    출력 (표준출력 한 줄씩)
      notify: 메시지                                  완료 알림
      result: {"file": 경로, "text": 내용, "format": "text"|"markdown"}   결과 창 (preview 권한 필요)
    실패는 0이 아닌 종료 코드 + 표준오류 마지막 줄
    시험: dg run <폴더> <파일> [--action 동작] [--option 이름=값]
    """

    static let python = """
    \"\"\"새 확장. 끌어온 파일들이 명령줄 인자로 들어온다.

    \(guide)\"\"\"
    import json
    import os
    import sys

    OPTS = json.loads(os.environ.get("DRAGON_OPTIONS") or "{}")
    ACTION = OPTS.get("action") or ""          # 세부 동작 id (없으면 기본 동작)
    OUT_DIR = os.environ.get("DRAGON_OUTPUT_DIR", ".")  # 결과 파일을 쓸 곳


    def main(files):
        for f in files:
            # TODO: 파일 f 를 처리해서 OUT_DIR 에 결과를 쓴다
            pass
        print(f"notify: 파일 {len(files)}개 처리 (동작: {ACTION or '기본'}, 옵션: {OPTS.get('example')})")


    if __name__ == "__main__":
        main(sys.argv[1:])

    """

    static let shell = """
    #!/bin/zsh
    # 새 확장. 끌어온 파일들이 "$@" 로 들어온다.
    #
    \(guide.split(separator: "\n", omittingEmptySubsequences: false).map { "# " + $0 }.joined(separator: "\n"))
    set -uo pipefail

    opt() { /usr/bin/plutil -extract "$1" raw -o - - <<<"$DRAGON_OPTIONS" 2>/dev/null; }
    action="$(opt action)"       # 세부 동작 id (없으면 기본 동작)
    example="$(opt example)"
    out="$DRAGON_OUTPUT_DIR"     # 결과 파일을 쓸 곳

    for f in "$@"; do
      : # TODO: 파일 "$f" 를 처리해서 "$out" 에 결과를 쓴다
    done

    echo "notify: 파일 ${#}개 처리 (동작: ${action:-기본}, 옵션: $example)"

    """

    static let applescript = """
    -- 새 확장. 끌어온 파일 경로들이 argv 로 들어온다. 옵션은 system attribute "DRAGON_OPTIONS" (JSON)
    --
    \(guide.split(separator: "\n", omittingEmptySubsequences: false).map { "-- " + $0 }.joined(separator: "\n"))
    on run argv
    \t-- TODO: argv 의 파일들을 처리한다
    \treturn "notify: 파일 " & (count of argv) & "개 처리"
    end run

    """
}
