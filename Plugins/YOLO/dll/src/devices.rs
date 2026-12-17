use std::{ffi::OsString, os::windows::ffi::OsStringExt, path::PathBuf, sync::OnceLock};
use windows::{
    core::w,
    Win32::{
        Graphics::Dxgi::{CreateDXGIFactory1, IDXGIFactory1, DXGI_ADAPTER_FLAG_SOFTWARE},
        System::LibraryLoader::{GetModuleFileNameW, GetModuleHandleW},
    },
};

pub const AUTO: i32 = -1;
pub const DML_BASE: i32 = 1000;

// 进程内可能已加载语音插件的 CPU 版 ORT，必须按内核的绝对路径绑定。
pub fn init() -> Result<(), String> {
    static READY: OnceLock<Result<(), String>> = OnceLock::new();
    READY.get_or_init(|| {
        let module = unsafe { GetModuleHandleW(w!("RMT_YOLO.dll")) }.map_err(|e| e.to_string())?;
        let mut buf = vec![0; 32768];
        let len = unsafe { GetModuleFileNameW(Some(module), &mut buf) } as usize;
        if len == 0 || len >= buf.len() {
            return Err("RMT_YOLO.dll path".into());
        }
        let mut path = PathBuf::from(OsString::from_wide(&buf[..len]));
        path.set_file_name("onnxruntime.dll");
        ort::init_from(path).map(|_| ()).map_err(|e| e.to_string())
    }).clone()
}

#[derive(serde::Serialize)]
pub struct Adapter {
    pub id: i32,
    name: String,
    #[serde(skip)]
    memory: usize,
}

pub fn available() -> &'static [Adapter] {
    static GPU: OnceLock<Vec<Adapter>> = OnceLock::new();
    GPU.get_or_init(|| std::panic::catch_unwind(probe).unwrap_or_default())
}

fn probe() -> Vec<Adapter> {
    let mut list = Vec::new();
    if init().is_err() { return list; }
    let Ok(factory) = (unsafe { CreateDXGIFactory1::<IDXGIFactory1>() }) else { return list };
    // 只创建 Options。进程唯一的 Environment 由 ultralytics-inference 持有。
    let Some(dml) = ort::ep::directml::api() else { return list };
    let api = ort::api();
    // DirectML 的 device_id 是原始 DXGI 序号，过滤软件适配器后不能重排编号。
    for index in 0.. {
        let Ok(adapter) = (unsafe { factory.EnumAdapters1(index) }) else { break };
        let Ok(desc) = (unsafe { adapter.GetDesc1() }) else { continue };
        if desc.Flags & DXGI_ADAPTER_FLAG_SOFTWARE.0 as u32 != 0 { continue; }
        unsafe {
            let mut options = std::ptr::null_mut();
            if ort::Error::result_from_status((api.CreateSessionOptions)(&mut options)).is_err() {
                continue;
            }
            let status = (dml.SessionOptionsAppendExecutionProvider_DML)(options, index as i32);
            (api.ReleaseSessionOptions)(options);
            if ort::Error::result_from_status(status).is_err() { continue; }
        }
        let end = desc.Description.iter().position(|&v| v == 0).unwrap_or(desc.Description.len());
        list.push(Adapter {
            id: DML_BASE + index as i32,
            name: String::from_utf16_lossy(&desc.Description[..end]),
            memory: desc.DedicatedVideoMemory,
        });
    }
    list.sort_by_key(|gpu| std::cmp::Reverse(gpu.memory));
    list
}
