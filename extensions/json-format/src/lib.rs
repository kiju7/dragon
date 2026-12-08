//! JSON 정리: 파싱·정렬·들여쓰기를 모두 WASM 안에서 처리하는 예제.
use dragon_sdk::{bail, entry, serde_json, Ctx, Result};

entry!(run);

fn run(ctx: &Ctx) -> Result<()> {
    let indent = ctx.options()["indent"].as_u64().unwrap_or(2) as usize;

    let mut done = 0;
    for f in ctx.files() {
        let bytes = ctx.read(f)?;
        // serde_json 기본 설정상 객체 키는 이름순으로 정렬되어 나온다
        let value: serde_json::Value = match serde_json::from_slice(&bytes) {
            Ok(v) => v,
            Err(e) => bail!("{}: JSON이 아닙니다 ({})", f.name, e),
        };
        let out = pretty(&value, indent)?;
        ctx.write(&format!("{}.pretty.json", f.stem()), &out)?;
        done += 1;
    }
    ctx.notify(&format!("JSON {}개 정리 완료", done))?;
    Ok(())
}

fn pretty(v: &serde_json::Value, indent: usize) -> Result<Vec<u8>> {
    use serde::Serialize;
    let pad = vec![b' '; indent];
    let fmt = serde_json::ser::PrettyFormatter::with_indent(&pad);
    let mut out = Vec::new();
    let mut ser = serde_json::Serializer::with_formatter(&mut out, fmt);
    v.serialize(&mut ser)?;
    out.push(b'\n');
    Ok(out)
}
