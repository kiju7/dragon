//! DragOn 확장 SDK.
//!
//! 확장은 `run(&Ctx) -> Result<()>` 함수 하나만 만들면 된다.
//!
//! ```ignore
//! dragon_sdk::entry!(run);
//!
//! fn run(ctx: &dragon_sdk::Ctx) -> dragon_sdk::Result<()> {
//!     for f in ctx.files() {
//!         let bytes = ctx.read(f)?;
//!         ctx.write(&format!("{}.copy.{}", f.stem(), f.ext), &bytes)?;
//!     }
//!     Ok(())
//! }
//! ```
//!
//! 앱과의 통신 규약(ABI)은 docs/abi.md 참고.

use serde::Deserialize;
use serde_json::{json, Value};

pub use serde_json;

/// 확장이 쓰는 ABI 버전. manifest.json 의 apiVersion 과 같아야 한다.
pub const API_VERSION: u32 = 1;

pub type Result<T> = core::result::Result<T, Error>;

#[derive(Debug)]
pub struct Error(pub String);

// Error 는 일부러 Display 를 구현하지 않는다:
// 아래 From<E: Display> 덕분에 어떤 에러든 `?` 로 바로 넘길 수 있다.
impl<E: core::fmt::Display> From<E> for Error {
    fn from(e: E) -> Self {
        Error(e.to_string())
    }
}

/// 에러를 간단히 만드는 매크로: `bail!("{}는 지원하지 않습니다", ext)`
#[macro_export]
macro_rules! bail {
    ($($t:tt)*) => { return Err($crate::Error(format!($($t)*))) };
}

/// 사용자가 원형 메뉴에 떨어뜨린 파일 하나.
/// 경로는 알려주지 않는다. 확장은 index 로만 파일을 읽을 수 있다.
#[derive(Debug, Clone, Deserialize)]
pub struct InputFile {
    pub index: u32,
    /// 파일 이름 (예: "photo.heic")
    pub name: String,
    /// 소문자 확장자, 점 없이 (예: "heic")
    pub ext: String,
    pub size: u64,
}

impl InputFile {
    /// 확장자를 뺀 이름 (예: "photo")
    pub fn stem(&self) -> &str {
        match self.name.rfind('.') {
            Some(i) if i > 0 => &self.name[..i],
            _ => &self.name,
        }
    }
}

#[derive(Deserialize)]
struct RunRequest {
    files: Vec<InputFile>,
    #[serde(default)]
    options: Value,
}

/// 확장이 앱 기능을 쓰는 창구.
pub struct Ctx {
    files: Vec<InputFile>,
    options: Value,
}

impl Ctx {
    /// 이번 실행에 들어온 파일들
    pub fn files(&self) -> &[InputFile] {
        &self.files
    }

    /// 사용자 옵션 (manifest 의 options 기본값 + 사용자 설정)
    pub fn options(&self) -> &Value {
        &self.options
    }

    /// 입력 파일 내용을 읽는다.
    pub fn read(&self, file: &InputFile) -> Result<Vec<u8>> {
        let (_, body) = call(json!({"method": "input.read", "index": file.index}), &[])?;
        Ok(body)
    }

    /// 결과 파일을 쓴다. 입력 파일과 같은 폴더에 저장되며,
    /// 이름이 겹치면 앱이 " 2", " 3" 을 붙인다. 실제 저장된 이름을 돌려준다.
    pub fn write(&self, name: &str, bytes: &[u8]) -> Result<String> {
        let (h, _) = call(json!({"method": "output.write", "name": name}), bytes)?;
        Ok(h["name"].as_str().unwrap_or(name).to_string())
    }

    /// [권한: image] 이미지 형식 변환. to: "jpg" | "png" | "heic" | "tiff"
    /// quality: 0.0~1.0 (jpg/heic), max_size: 긴 변 픽셀 제한
    pub fn image_convert(
        &self,
        file: &InputFile,
        to: &str,
        quality: Option<f64>,
        max_size: Option<u32>,
    ) -> Result<String> {
        let (h, _) = call(
            json!({"method": "image.convert", "index": file.index, "to": to,
                   "quality": quality, "maxSize": max_size}),
            &[],
        )?;
        Ok(h["name"].as_str().unwrap_or_default().to_string())
    }

    /// [권한: pdf] 여러 PDF를 순서대로 합친다.
    pub fn pdf_merge(&self, files: &[InputFile], name: &str) -> Result<String> {
        let indices: Vec<u32> = files.iter().map(|f| f.index).collect();
        let (h, _) = call(json!({"method": "pdf.merge", "indices": indices, "name": name}), &[])?;
        Ok(h["name"].as_str().unwrap_or_default().to_string())
    }

    /// [권한: notify] 완료 알림을 띄운다.
    pub fn notify(&self, message: &str) -> Result<()> {
        call(json!({"method": "notify", "message": message}), &[])?;
        Ok(())
    }

    /// 디버그 로그 (dg run 으로 실행하면 터미널에 보인다)
    pub fn log(&self, message: &str) {
        let _ = call(json!({"method": "log", "message": message}), &[]);
    }
}

// ───────────────────────── ABI (앱과의 통신) ─────────────────────────
//
// 메시지 형식: [헤더 길이 u32 LE][헤더 JSON][본문 바이트]

#[link(wasm_import_module = "dragon")]
extern "C" {
    /// 메시지를 앱에 보낸다. 응답 길이를 돌려준다.
    #[link_name = "call"]
    fn host_call(ptr: *const u8, len: usize) -> i32;
    /// 직전 응답을 dst 에 복사한다.
    #[link_name = "take"]
    fn host_take(dst: *mut u8);
}

fn encode(header: &Value, body: &[u8]) -> Vec<u8> {
    let h = serde_json::to_vec(header).unwrap_or_default();
    let mut out = Vec::with_capacity(4 + h.len() + body.len());
    out.extend_from_slice(&(h.len() as u32).to_le_bytes());
    out.extend_from_slice(&h);
    out.extend_from_slice(body);
    out
}

fn decode(msg: &[u8]) -> Result<(Value, Vec<u8>)> {
    if msg.len() < 4 {
        bail!("잘못된 메시지");
    }
    let hl = u32::from_le_bytes([msg[0], msg[1], msg[2], msg[3]]) as usize;
    if msg.len() < 4 + hl {
        bail!("잘못된 메시지 헤더");
    }
    let header: Value = serde_json::from_slice(&msg[4..4 + hl])?;
    Ok((header, msg[4 + hl..].to_vec()))
}

fn call(header: Value, body: &[u8]) -> Result<(Value, Vec<u8>)> {
    let msg = encode(&header, body);
    let len = unsafe { host_call(msg.as_ptr(), msg.len()) };
    if len < 0 {
        bail!("앱 호출 실패");
    }
    let mut buf = vec![0u8; len as usize];
    unsafe { host_take(buf.as_mut_ptr()) };
    let (h, b) = decode(&buf)?;
    if let Some(err) = h.get("error").and_then(|e| e.as_str()) {
        bail!("{}", err);
    }
    Ok((h, b))
}

#[doc(hidden)]
pub fn __alloc(len: usize) -> *mut u8 {
    let mut v = Vec::<u8>::with_capacity(len.max(1));
    let p = v.as_mut_ptr();
    core::mem::forget(v);
    p
}

#[doc(hidden)]
pub fn __run(ptr: *mut u8, len: usize, f: fn(&Ctx) -> Result<()>) -> i32 {
    let msg = unsafe { Vec::from_raw_parts(ptr, len, len.max(1)) };
    let result = decode(&msg)
        .and_then(|(h, _)| serde_json::from_value::<RunRequest>(h).map_err(Error::from))
        .and_then(|req| {
            let ctx = Ctx { files: req.files, options: req.options };
            f(&ctx)
        });
    match result {
        Ok(()) => 0,
        Err(e) => {
            let _ = call(json!({"method": "fail", "message": e.0}), &[]);
            1
        }
    }
}

/// 확장의 시작 함수를 등록한다. 확장 lib.rs 에 한 번만 쓴다.
#[macro_export]
macro_rules! entry {
    ($f:path) => {
        #[no_mangle]
        pub extern "C" fn yp_alloc(len: usize) -> *mut u8 {
            $crate::__alloc(len)
        }

        #[no_mangle]
        pub extern "C" fn yp_run(ptr: *mut u8, len: usize) -> i32 {
            $crate::__run(ptr, len, $f)
        }

        #[no_mangle]
        pub extern "C" fn yp_api_version() -> u32 {
            $crate::API_VERSION
        }
    };
}
