//! 书摊挂书用的原生文件选择框：只允许选 txt / md，其他文件在系统对话框里直接是灰色不可选。
//!
//! WebView 自带的 <input type=file accept> 在 macOS 上只是建议，用户能切到「所有文件」；
//! 这里用系统对话框的扩展名过滤，选中的路径记在内存里，前端只能凭一次性的编号读取这些文件，读不到别的路径。
use std::{collections::HashMap, path::PathBuf, sync::Mutex};

use serde::Serialize;
use tauri::{ipc::Response, AppHandle, State};
use tauri_plugin_dialog::DialogExt;

const EXTS: [&str; 3] = ["txt", "md", "markdown"];
const MAX_FILE: u64 = 20 * 1024 * 1024;

#[derive(Default)]
pub struct PickerState(Mutex<HashMap<String, PathBuf>>);

#[derive(Serialize)]
pub struct Picked {
    id: String,
    name: String,
    size: u64,
}

fn allowed(p: &std::path::Path) -> bool {
    p.extension()
        .and_then(|e| e.to_str())
        .map(|e| EXTS.iter().any(|x| x.eq_ignore_ascii_case(e)))
        .unwrap_or(false)
}

#[tauri::command]
pub async fn pick_texts(app: AppHandle, state: State<'_, PickerState>, title: Option<String>) -> Result<Vec<Picked>, String> {
    let mut dlg = app.dialog().file().add_filter("txt / md", &EXTS);
    if let Some(t) = title {
        dlg = dlg.set_title(t);
    }
    let files = dlg.blocking_pick_files().unwrap_or_default();
    let mut map = state.0.lock().map_err(|_| "busy")?;
    map.clear(); // 上一次选的作废
    let mut out = Vec::new();
    for f in files {
        let Ok(path) = f.into_path() else { continue };
        let name = path.file_name().and_then(|n| n.to_str()).unwrap_or("").to_string();
        // 对话框已过滤；这里再兜底一次（比如拖进来的快捷方式）
        if !allowed(&path) || !path.is_file() {
            out.push(Picked { id: String::new(), name, size: 0 });
            continue;
        }
        let size = std::fs::metadata(&path).map(|m| m.len()).unwrap_or(0);
        let id = uuid::Uuid::new_v4().to_string();
        map.insert(id.clone(), path);
        out.push(Picked { id, name, size });
    }
    Ok(out)
}

/// 读一个刚选中的文件（每个编号只能读一次），原样返回字节
#[tauri::command]
pub fn read_picked(state: State<'_, PickerState>, id: String) -> Result<Response, String> {
    let path = state.0.lock().map_err(|_| "busy")?.remove(&id).ok_or("not picked")?;
    if std::fs::metadata(&path).map_err(|e| e.to_string())?.len() > MAX_FILE {
        return Err("tooLarge".into());
    }
    Ok(Response::new(std::fs::read(&path).map_err(|e| e.to_string())?))
}
