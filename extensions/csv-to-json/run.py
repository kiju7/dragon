"""CSV → JSON (Python 확장 예제)

sys.argv[1:]          끌어온 파일 경로들
DRAGON_OUTPUT_DIR     결과를 둘 폴더
DRAGON_OPTIONS        옵션(JSON)
표준입력              위 내용 전체가 JSON으로 들어옴 (원하면 json.load(sys.stdin))
print("notify: ...")  완료 알림
"""
import csv
import json
import os
import sys

opts = json.loads(os.environ.get("DRAGON_OPTIONS") or "{}")
out_dir = os.environ["DRAGON_OUTPUT_DIR"]


def unique(name: str) -> str:
    base, ext = os.path.splitext(name)
    path, n = os.path.join(out_dir, name), 1
    while os.path.exists(path):
        n += 1
        path = os.path.join(out_dir, f"{base} {n}{ext}")
    return path


for src in sys.argv[1:]:
    with open(src, newline="", encoding="utf-8-sig") as f:
        text = f.read()
    delim = opts.get("delimiter", "auto")
    if delim == "auto":
        delim = "\t" if src.lower().endswith(".tsv") else csv.Sniffer().sniff(text[:4096], ",;\t|").delimiter
    rows = list(csv.DictReader(text.splitlines(), delimiter=delim))
    dst = unique(os.path.splitext(os.path.basename(src))[0] + ".json")
    with open(dst, "w", encoding="utf-8") as f:
        json.dump(rows, f, ensure_ascii=False, indent=2)
    print(f"{os.path.basename(src)}: {len(rows)}행")

print(f"notify: CSV {len(sys.argv) - 1}개를 JSON으로 바꿨습니다")
