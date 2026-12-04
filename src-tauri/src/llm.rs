//! 圈子共享的大模型服务（兼容 OpenAI 接口）：请求由这里调系统 curl 发出，不经过我们的服务器。
//!
//! - API Key 和请求体都从 curl 的标准输入（`-K -` 配置）传进去，不出现在进程参数里，`ps` 看不到。
//! - 和更新检查一样：检测到系统代理就先走代理，代理连不上再直连。
//! - 流式回复按 SSE 逐行解析，通过 Channel 推给前端；可以随时取消。
//! - 对话记录 / 共享配置由前端用本机密钥加密后，原样存在应用配置目录的 llm/ 下（这里只管读写文件）。
use serde::Serialize;
use std::collections::HashMap;
use std::fs;
use std::io::{BufRead, BufReader, Read, Write};
use std::path::PathBuf;
use std::process::{Child, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use tauri::{ipc::Channel, AppHandle, Manager, State};

use crate::updater::{cmd_quiet, detect_system_proxy};

const STATUS_MARK: &str = "@@CB_STATUS ";
const MAX_BODY: usize = 4 * 1024 * 1024;
const MAX_STORE: usize = 16 * 1024 * 1024;

struct Job {
    child: Mutex<Child>,
    cancelled: AtomicBool,
}

#[derive(Default)]
pub struct LlmState(Mutex<HashMap<String, Arc<Job>>>);

#[derive(Serialize, Clone)]
#[serde(tag = "k")]
pub enum LlmEvent {
    /// 正文增量
    #[serde(rename = "d")]
    Delta { t: String },
    /// 推理过程增量（DeepSeek 等的 reasoning_content）
    #[serde(rename = "r")]
    Think { t: String },
}

/* ---------------- 参数检查 ---------------- */

fn check_base(base: &str) -> Result<String, String> {
    let b = base.trim().trim_end_matches('/');
    let ok = (b.starts_with("https://") || b.starts_with("http://"))
        && b.len() <= 300
        && !b.chars().any(|c| c.is_whitespace() || c.is_control() || c == '"' || c == '\\');
    if ok { Ok(b.to_string()) } else { Err("badUrl".into()) }
}

fn check_key(key: &str) -> Result<String, String> {
    let k = key.trim();
    if k.len() > 500 || k.chars().any(|c| c.is_control() || c == '"' || c == '\\') {
        return Err("badKey".into());
    }
    Ok(k.to_string())
}

/// curl 配置文件里的带引号字符串
fn quote(s: &str) -> String {
    let mut o = String::with_capacity(s.len() + 2);
    o.push('"');
    for c in s.chars() {
        match c {
            '\\' => o.push_str("\\\\"),
            '"' => o.push_str("\\\""),
            '\n' => o.push_str("\\n"),
            '\r' => o.push_str("\\r"),
            '\t' => o.push_str("\\t"),
            _ => o.push(c),
        }
    }
    o.push('"');
    o
}

fn config(url: &str, key: &str, body: Option<&str>) -> String {
    let mut c = format!("url = {}\n", quote(url));
    if !key.is_empty() {
        c += &format!("header = {}\n", quote(&format!("Authorization: Bearer {key}")));
    }
    c += "header = \"Accept: application/json, text/event-stream\"\n";
    if let Some(b) = body {
        c += "header = \"Content-Type: application/json\"\n";
        c += &format!("data-binary = {}\n", quote(b));
    }
    c
}

fn spawn(cfg: &str, proxy: Option<&str>, max_time: u32) -> std::io::Result<Child> {
    let mut full = cfg.to_string();
    match proxy {
        Some(p) => full += &format!("proxy = {}\n", quote(p)),
        None => full += "noproxy = \"*\"\n",
    }
    let mut child = cmd_quiet("curl")
        .args(["-sS", "-N", "--connect-timeout", "20", "--max-time", &max_time.to_string(), "-K", "-"])
        .args(["-w", &format!("\n{STATUS_MARK}%{{http_code}}\n")])
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    if let Some(mut stdin) = child.stdin.take() {
        stdin.write_all(full.as_bytes())?;
    }
    Ok(child)
}

/// 出错时从响应里挑一句人能看懂的话
fn error_text(status: u16, raw: &str, stderr: &str) -> String {
    if status == 0 {
        let s = stderr.trim().trim_start_matches("curl: ").trim();
        return if s.is_empty() { "network".into() } else { format!("network: {}", s.chars().take(200).collect::<String>()) };
    }
    let msg = serde_json::from_str::<serde_json::Value>(raw.trim()).ok().and_then(|v| {
        let e = v.get("error")?;
        e.get("message").and_then(|m| m.as_str()).map(str::to_string).or_else(|| e.as_str().map(str::to_string))
    });
    let detail = msg.unwrap_or_else(|| raw.trim().chars().take(200).collect());
    format!("HTTP {status}{}{detail}", if detail.is_empty() { "" } else { ": " })
}

/* ---------------- 模型列表 ---------------- */

fn fetch_models(base: &str, key: &str, proxy: Option<&str>) -> Result<(u16, String, String), String> {
    let child = spawn(&config(&format!("{base}/models"), key, None), proxy, 30).map_err(|e| e.to_string())?;
    let out = child.wait_with_output().map_err(|e| e.to_string())?;
    let text = String::from_utf8_lossy(&out.stdout).to_string();
    let (body, status) = match text.rfind(STATUS_MARK) {
        Some(i) => (text[..i].to_string(), text[i + STATUS_MARK.len()..].trim().parse().unwrap_or(0)),
        None => (text, 0),
    };
    Ok((status, body, String::from_utf8_lossy(&out.stderr).to_string()))
}

#[tauri::command]
pub async fn llm_models(base: String, key: String) -> Result<Vec<String>, String> {
    let base = check_base(&base)?;
    let key = check_key(&key)?;
    tauri::async_runtime::spawn_blocking(move || {
        let proxy = detect_system_proxy();
        let mut r = fetch_models(&base, &key, proxy.as_deref())?;
        if proxy.is_some() && r.0 == 0 {
            r = fetch_models(&base, &key, None)?;
        }
        let (status, body, stderr) = r;
        if !(200..300).contains(&status) {
            return Err(error_text(status, &body, &stderr));
        }
        let v: serde_json::Value = serde_json::from_str(body.trim()).map_err(|_| "badResponse".to_string())?;
        let list = v.get("data").or_else(|| v.get("models")).and_then(|d| d.as_array()).ok_or("badResponse")?;
        let mut ids: Vec<String> = list
            .iter()
            .filter_map(|m| m.get("id").or_else(|| m.get("name")).and_then(|x| x.as_str()))
            .filter(|s| !s.is_empty() && s.len() <= 120)
            .map(str::to_string)
            .collect();
        ids.sort();
        ids.dedup();
        ids.truncate(500);
        Ok(ids)
    })
    .await
    .map_err(|e| e.to_string())?
}

/* ---------------- 对话（流式） ---------------- */

struct Outcome {
    status: u16,
    got: bool,
    raw: String,
    stderr: String,
    error: Option<String>,
}

fn stream_once(state: &LlmState, id: &str, cfg: &str, proxy: Option<&str>, on: &Channel<LlmEvent>) -> Result<Outcome, String> {
    let mut child = spawn(cfg, proxy, 900).map_err(|e| e.to_string())?;
    let stdout = child.stdout.take().ok_or("no stdout")?;
    let mut stderr_pipe = child.stderr.take();
    let job = Arc::new(Job { child: Mutex::new(child), cancelled: AtomicBool::new(false) });
    state.0.lock().unwrap().insert(id.to_string(), job.clone());

    let mut o = Outcome { status: 0, got: false, raw: String::new(), stderr: String::new(), error: None };
    let mut reader = BufReader::new(stdout);
    let mut buf = Vec::new();
    loop {
        buf.clear();
        match reader.read_until(b'\n', &mut buf) {
            Ok(0) | Err(_) => break,
            Ok(_) => {}
        }
        let line = String::from_utf8_lossy(&buf);
        let line = line.trim_end_matches(['\r', '\n']);
        if let Some(s) = line.strip_prefix(STATUS_MARK) {
            o.status = s.trim().parse().unwrap_or(0);
            continue;
        }
        let Some(data) = line.strip_prefix("data:") else {
            if o.raw.len() < 16 * 1024 {
                o.raw.push_str(line);
                o.raw.push('\n');
            }
            continue;
        };
        let data = data.trim();
        if data.is_empty() || data == "[DONE]" {
            continue;
        }
        let Ok(v) = serde_json::from_str::<serde_json::Value>(data) else { continue };
        if let Some(e) = v.get("error") {
            o.error = Some(e.get("message").and_then(|m| m.as_str()).unwrap_or("error").chars().take(300).collect());
            continue;
        }
        let Some(delta) = v.pointer("/choices/0/delta") else { continue };
        if let Some(t) = delta.get("reasoning_content").or_else(|| delta.get("reasoning")).and_then(|x| x.as_str()) {
            if !t.is_empty() {
                o.got = true;
                let _ = on.send(LlmEvent::Think { t: t.to_string() });
            }
        }
        if let Some(t) = delta.get("content").and_then(|x| x.as_str()) {
            if !t.is_empty() {
                o.got = true;
                let _ = on.send(LlmEvent::Delta { t: t.to_string() });
            }
        }
    }
    if let Some(p) = stderr_pipe.as_mut() {
        let _ = p.take(8 * 1024).read_to_string(&mut o.stderr);
    }
    let _ = job.child.lock().unwrap().wait();
    state.0.lock().unwrap().remove(id);
    if job.cancelled.load(Ordering::SeqCst) {
        return Err("cancelled".into());
    }
    Ok(o)
}

/// 发一轮对话。body 是前端拼好的 OpenAI chat/completions 请求（这里强制 stream: true）。
/// 成功返回 Ok(())，内容都已经通过 on_event 推送过了。
#[tauri::command]
pub async fn llm_chat(
    app: AppHandle,
    id: String,
    base: String,
    key: String,
    body: String,
    on_event: Channel<LlmEvent>,
) -> Result<(), String> {
    let base = check_base(&base)?;
    let key = check_key(&key)?;
    if id.is_empty() || id.len() > 64 || body.len() > MAX_BODY {
        return Err("invalid".into());
    }
    let mut v: serde_json::Value = serde_json::from_str(&body).map_err(|_| "invalid".to_string())?;
    v["stream"] = serde_json::Value::Bool(true);
    let cfg = config(&format!("{base}/chat/completions"), &key, Some(&v.to_string()));
    tauri::async_runtime::spawn_blocking(move || {
        let state = app.state::<LlmState>();
        let proxy = detect_system_proxy();
        let mut o = stream_once(&state, &id, &cfg, proxy.as_deref(), &on_event)?;
        // 代理连不上（一个字都没收到）就直连再试一次
        if proxy.is_some() && o.status == 0 && !o.got {
            o = stream_once(&state, &id, &cfg, None, &on_event)?;
        }
        if let Some(e) = o.error {
            return Err(e);
        }
        if !(200..300).contains(&o.status) {
            return Err(error_text(o.status, &o.raw, &o.stderr));
        }
        if !o.got {
            // 有的服务不支持流式，直接回了完整 JSON
            if let Ok(v) = serde_json::from_str::<serde_json::Value>(o.raw.trim()) {
                if let Some(t) = v.pointer("/choices/0/message/content").and_then(|x| x.as_str()) {
                    let _ = on_event.send(LlmEvent::Delta { t: t.to_string() });
                    return Ok(());
                }
            }
            return Err("empty".into());
        }
        Ok(())
    })
    .await
    .map_err(|e| e.to_string())?
}

#[tauri::command]
pub fn llm_cancel(state: State<'_, LlmState>, id: String) {
    let job = state.0.lock().unwrap().get(&id).cloned();
    if let Some(job) = job {
        job.cancelled.store(true, Ordering::SeqCst);
        let _ = job.child.lock().unwrap().kill();
    }
}

impl LlmState {
    pub fn shutdown(&self) {
        for job in self.0.lock().unwrap().values() {
            job.cancelled.store(true, Ordering::SeqCst);
            let _ = job.child.lock().unwrap().kill();
        }
    }
}

/* ---------------- 本地存储（内容由前端加密） ---------------- */

fn store_path(app: &AppHandle, name: &str) -> Result<PathBuf, String> {
    if name.is_empty() || name.len() > 80 || !name.bytes().all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_') {
        return Err("invalid".into());
    }
    let dir = if cfg!(debug_assertions) { "llm.dev" } else { "llm" };
    let d = app.path().app_config_dir().map_err(|e| e.to_string())?.join(dir);
    Ok(d.join(format!("{name}.dat")))
}

#[tauri::command]
pub fn store_get(app: AppHandle, name: String) -> Option<String> {
    let p = store_path(&app, &name).ok()?;
    let s = fs::read_to_string(p).ok()?;
    (!s.is_empty() && s.len() <= MAX_STORE).then_some(s)
}

#[tauri::command]
pub fn store_set(app: AppHandle, name: String, value: String) -> Result<(), String> {
    if value.len() > MAX_STORE {
        return Err("tooLarge".into());
    }
    let p = store_path(&app, &name)?;
    fs::create_dir_all(p.parent().unwrap()).map_err(|e| e.to_string())?;
    let tmp = p.with_extension("tmp");
    fs::write(&tmp, value).map_err(|e| e.to_string())?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        let _ = fs::set_permissions(&tmp, fs::Permissions::from_mode(0o600));
    }
    fs::rename(tmp, p).map_err(|e| e.to_string())
}

#[tauri::command]
pub fn store_delete(app: AppHandle, name: String) {
    if let Ok(p) = store_path(&app, &name) {
        let _ = fs::remove_file(p);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quote_escapes() {
        assert_eq!(quote(r#"a"b\c"#), r#""a\"b\\c""#);
        assert_eq!(quote("x\ny"), r#""x\ny""#);
    }

    #[test]
    fn base_checks() {
        assert_eq!(check_base("https://api.x.com/v1/").unwrap(), "https://api.x.com/v1");
        assert!(check_base("ftp://x").is_err());
        assert!(check_base("https://a b").is_err());
        assert!(check_key("sk-\"x").is_err());
    }

    #[test]
    fn errors_readable() {
        assert_eq!(error_text(401, r#"{"error":{"message":"bad key"}}"#, ""), "HTTP 401: bad key");
        assert!(error_text(0, "", "curl: (7) Failed").starts_with("network: (7)"));
    }
}

