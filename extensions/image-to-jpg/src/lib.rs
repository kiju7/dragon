//! JPG로 변환: 무거운 디코딩은 앱(macOS ImageIO)에 맡기는 예제.
use dragon_sdk::{entry, Ctx, Result};

entry!(run);

fn run(ctx: &Ctx) -> Result<()> {
    let quality = ctx.options()["quality"].as_f64().unwrap_or(0.9);
    for f in ctx.files() {
        if f.ext == "jpg" || f.ext == "jpeg" {
            continue;
        }
        ctx.image_convert(f, "jpg", Some(quality), None)?;
    }
    ctx.notify(&format!("이미지 {}개를 JPG로 변환했습니다", ctx.files().len()))?;
    Ok(())
}
