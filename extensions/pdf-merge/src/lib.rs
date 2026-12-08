//! PDF 합치기: 파일 순서는 확장이 정하고, 실제 합치기는 앱(PDFKit)이 한다.
use dragon_sdk::{bail, entry, Ctx, Result};

entry!(run);

fn run(ctx: &Ctx) -> Result<()> {
    if ctx.files().len() < 2 {
        bail!("PDF를 2개 이상 끌어와 주세요");
    }
    let mut files = ctx.files().to_vec();
    files.sort_by(|a, b| a.name.to_lowercase().cmp(&b.name.to_lowercase()));
    let name = ctx.pdf_merge(&files, &format!("{} 외 {}개.pdf", files[0].stem(), files.len() - 1))?;
    ctx.notify(&format!("{} 만들었습니다", name))?;
    Ok(())
}
