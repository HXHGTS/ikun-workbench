use base64::Engine;
use futures_util::StreamExt;
use serde::{Deserialize, Serialize};
use std::collections::HashMap;
use std::ffi::{CStr, CString};
use std::os::raw::c_char;
use std::path::Path;
use std::sync::OnceLock;
use std::time::{Duration, Instant};
use tokio::io::AsyncWriteExt;

static RUNTIME: OnceLock<tokio::runtime::Runtime> = OnceLock::new();

fn runtime() -> &'static tokio::runtime::Runtime {
    RUNTIME.get_or_init(|| {
        tokio::runtime::Builder::new_multi_thread()
            .worker_threads(4)
            .enable_all()
            .build()
            .expect("failed to build tokio runtime")
    })
}

fn to_c_str(s: String) -> *mut c_char {
    match CString::new(s) {
        Ok(cs) => cs.into_raw(),
        Err(_) => CString::new("{\"ok\":false,\"error\":\"null byte in response\"}")
            .unwrap()
            .into_raw(),
    }
}

#[no_mangle]
pub extern "C" fn ikun_free_string(ptr: *mut c_char) {
    if !ptr.is_null() {
        unsafe {
            let _ = CString::from_raw(ptr);
        }
    }
}

#[derive(Deserialize, Default, Clone)]
#[serde(rename_all = "camelCase")]
pub struct ProxyConfig {
    #[serde(default)]
    pub mode: String, // "system" | "custom" | "none"
    pub url: Option<String>,
    pub username: Option<String>,
    pub password: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MultipartFilePart {
    pub field: String,
    pub filename: String,
    pub mime: String,
    pub file_path: Option<String>,
    pub data_b64: Option<String>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HttpRequestArgs {
    pub method: String,
    pub url: String,
    #[serde(default)]
    pub headers: HashMap<String, String>,
    pub body: Option<String>,
    pub multipart_fields: Option<HashMap<String, String>>,
    pub multipart_files: Option<Vec<MultipartFilePart>>,
    pub proxy: Option<ProxyConfig>,
    pub timeout_ms: Option<u64>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct HttpResponseOut {
    pub ok: bool,
    pub status: u16,
    pub headers: HashMap<String, String>,
    pub body_text: Option<String>,
    pub body_b64: Option<String>,
    pub error: Option<String>,
    pub elapsed_ms: u64,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadArgs {
    pub url: String,
    #[serde(default)]
    pub headers: HashMap<String, String>,
    pub save_path: String,
    pub proxy: Option<ProxyConfig>,
    pub timeout_ms: Option<u64>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct DownloadOut {
    pub ok: bool,
    pub status: u16,
    pub bytes: u64,
    pub mime: Option<String>,
    pub path: String,
    pub error: Option<String>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SystemProxyInfo {
    pub enabled: bool,
    pub url: Option<String>,
    pub raw: Option<String>,
}

#[cfg(target_os = "windows")]
fn read_windows_system_proxy() -> SystemProxyInfo {
    use winreg::enums::HKEY_CURRENT_USER;
    use winreg::RegKey;

    let hkcu = RegKey::predef(HKEY_CURRENT_USER);
    let Ok(key) = hkcu.open_subkey("Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings")
    else {
        return SystemProxyInfo {
            enabled: false,
            url: None,
            raw: None,
        };
    };

    let enable: u32 = key.get_value("ProxyEnable").unwrap_or(0);
    let raw: String = key.get_value("ProxyServer").unwrap_or_default();
    let raw_trimmed = raw.trim().to_string();
    if enable == 0 || raw_trimmed.is_empty() {
        return SystemProxyInfo {
            enabled: false,
            url: None,
            raw: if raw_trimmed.is_empty() { None } else { Some(raw_trimmed) },
        };
    }

    let url = parse_windows_proxy_string(&raw_trimmed);
    SystemProxyInfo {
        enabled: url.is_some(),
        url,
        raw: Some(raw_trimmed),
    }
}

#[cfg(target_os = "windows")]
fn parse_windows_proxy_string(raw: &str) -> Option<String> {
    if !raw.contains('=') {
        return Some(if raw.contains("://") {
            raw.to_string()
        } else {
            format!("http://{}", raw)
        });
    }
    let mut http_p = None;
    let mut https_p = None;
    let mut socks_p = None;
    for part in raw.split(';') {
        let p = part.trim();
        if let Some((k, v)) = p.split_once('=') {
            let kl = k.trim().to_ascii_lowercase();
            let vt = v.trim();
            if vt.is_empty() {
                continue;
            }
            match kl.as_str() {
                "https" => https_p = Some(format!("http://{}", vt)),
                "http" => http_p = Some(format!("http://{}", vt)),
                "socks" => socks_p = Some(format!("socks5h://{}", vt)),
                _ => {}
            }
        }
    }
    https_p.or(http_p).or(socks_p)
}

#[cfg(not(target_os = "windows"))]
fn read_windows_system_proxy() -> SystemProxyInfo {
    for env_key in ["HTTPS_PROXY", "https_proxy", "HTTP_PROXY", "http_proxy", "ALL_PROXY", "all_proxy"] {
        if let Ok(v) = std::env::var(env_key) {
            let t = v.trim();
            if !t.is_empty() {
                return SystemProxyInfo {
                    enabled: true,
                    url: Some(t.to_string()),
                    raw: Some(t.to_string()),
                };
            }
        }
    }
    SystemProxyInfo {
        enabled: false,
        url: None,
        raw: None,
    }
}

fn build_client(proxy: Option<&ProxyConfig>, timeout_ms: u64) -> Result<reqwest::Client, String> {
    let mut builder = reqwest::Client::builder()
        .timeout(Duration::from_millis(timeout_ms))
        .connect_timeout(Duration::from_millis(timeout_ms.min(30_000)));

    let mode = proxy.map(|p| p.mode.as_str()).unwrap_or("system");
    match mode {
        "none" => {
            builder = builder.no_proxy();
        }
        "custom" => {
            let raw_url = proxy
                .and_then(|p| p.url.as_deref())
                .map(str::trim)
                .unwrap_or("");
            if raw_url.is_empty() {
                return Err("自定义代理地址不能为空".to_string());
            }
            let normalized = if raw_url.contains("://") {
                raw_url.to_string()
            } else {
                format!("http://{}", raw_url)
            };
            let mut rp = reqwest::Proxy::all(&normalized)
                .map_err(|e| format!("代理地址无效 ({}): {}", normalized, e))?;
            if let Some(cfg) = proxy {
                let user = cfg.username.as_deref().unwrap_or("").trim();
                let pass = cfg.password.as_deref().unwrap_or("");
                if !user.is_empty() {
                    rp = rp.basic_auth(user, pass);
                }
            }
            builder = builder.no_proxy().proxy(rp);
        }
        _ => {
            // "system": 优先使用调用方从 Android/Windows 注入的 system proxy URL；
            // 若未提供，Windows 读注册表，Android/其它保持默认直连（兼容 VPN TUN）。
            if let Some(sys_url) = proxy.and_then(|p| p.url.as_deref()).map(str::trim).filter(|s| !s.is_empty()) {
                let normalized = if sys_url.contains("://") {
                    sys_url.to_string()
                } else {
                    format!("http://{}", sys_url)
                };
                let rp = reqwest::Proxy::all(&normalized)
                    .map_err(|e| format!("系统代理地址解析失败 ({}): {}", normalized, e))?;
                builder = builder.no_proxy().proxy(rp);
            } else {
                #[cfg(target_os = "windows")]
                {
                    let info = read_windows_system_proxy();
                    if let Some(u) = info.url {
                        if let Ok(rp) = reqwest::Proxy::all(&u) {
                            builder = builder.no_proxy().proxy(rp);
                        }
                    }
                }
                #[cfg(not(target_os = "windows"))]
                {
                    // Android TUN VPN 场景下无系统 HTTP ProxyInfo，no_proxy 让流量自然走内核路由
                    let info = read_windows_system_proxy();
                    if let Some(u) = info.url {
                        if let Ok(rp) = reqwest::Proxy::all(&u) {
                            builder = builder.no_proxy().proxy(rp);
                        }
                    } else {
                        builder = builder.no_proxy();
                    }
                }
            }
        }
    }

    builder.build().map_err(|e| format!("创建 HTTP 客户端失败: {}", e))
}

async fn exec_http(args: HttpRequestArgs) -> HttpResponseOut {
    let t0 = Instant::now();
    let timeout = args.timeout_ms.unwrap_or(180_000);
    let client = match build_client(args.proxy.as_ref(), timeout) {
        Ok(c) => c,
        Err(e) => {
            return HttpResponseOut {
                ok: false,
                status: 0,
                headers: HashMap::new(),
                body_text: None,
                body_b64: None,
                error: Some(e),
                elapsed_ms: t0.elapsed().as_millis() as u64,
            }
        }
    };

    let method = reqwest::Method::from_bytes(args.method.trim().to_ascii_uppercase().as_bytes())
        .unwrap_or(reqwest::Method::GET);
    let mut rb = client.request(method, &args.url);
    for (k, v) in &args.headers {
        rb = rb.header(k.as_str(), v.as_str());
    }

    if args.multipart_fields.is_some() || args.multipart_files.is_some() {
        let mut form = reqwest::multipart::Form::new();
        if let Some(fields) = args.multipart_fields {
            for (k, v) in fields {
                form = form.part(k, reqwest::multipart::Part::text(v));
            }
        }
        if let Some(files) = args.multipart_files {
            for f in files {
                let bytes = if let Some(fp) = &f.file_path {
                    match tokio::fs::read(fp).await {
                        Ok(b) => b,
                        Err(e) => {
                            return HttpResponseOut {
                                ok: false,
                                status: 0,
                                headers: HashMap::new(),
                                body_text: None,
                                body_b64: None,
                                error: Some(format!("读取文件失败 {}: {}", fp, e)),
                                elapsed_ms: t0.elapsed().as_millis() as u64,
                            }
                        }
                    }
                } else if let Some(b64) = &f.data_b64 {
                    match base64::engine::general_purpose::STANDARD.decode(b64) {
                        Ok(b) => b,
                        Err(e) => {
                            return HttpResponseOut {
                                ok: false,
                                status: 0,
                                headers: HashMap::new(),
                                body_text: None,
                                body_b64: None,
                                error: Some(format!("Base64 解码失败: {}", e)),
                                elapsed_ms: t0.elapsed().as_millis() as u64,
                            }
                        }
                    }
                } else {
                    continue;
                };
                let part = match reqwest::multipart::Part::bytes(bytes)
                    .file_name(f.filename)
                    .mime_str(&f.mime)
                {
                    Ok(p) => p,
                    Err(e) => {
                        return HttpResponseOut {
                            ok: false,
                            status: 0,
                            headers: HashMap::new(),
                            body_text: None,
                            body_b64: None,
                            error: Some(format!("无效 MIME {}: {}", f.mime, e)),
                            elapsed_ms: t0.elapsed().as_millis() as u64,
                        }
                    }
                };
                form = form.part(f.field, part);
            }
        }
        rb = rb.multipart(form);
    } else if let Some(b) = args.body {
        rb = rb.body(b);
    }

    let resp = match rb.send().await {
        Ok(r) => r,
        Err(e) => {
            return HttpResponseOut {
                ok: false,
                status: 0,
                headers: HashMap::new(),
                body_text: None,
                body_b64: None,
                error: Some(format!("网络请求失败: {}", e)),
                elapsed_ms: t0.elapsed().as_millis() as u64,
            }
        }
    };

    let status = resp.status().as_u16();
    let ok = resp.status().is_success();
    let mut headers = HashMap::new();
    for (k, v) in resp.headers() {
        headers.insert(
            k.as_str().to_ascii_lowercase(),
            v.to_str().unwrap_or("").to_string(),
        );
    }
    let ct = headers.get("content-type").cloned().unwrap_or_default();
    let bytes = match resp.bytes().await {
        Ok(b) => b,
        Err(e) => {
            return HttpResponseOut {
                ok: false,
                status,
                headers,
                body_text: None,
                body_b64: None,
                error: Some(format!("读取响应失败: {}", e)),
                elapsed_ms: t0.elapsed().as_millis() as u64,
            }
        }
    };

    let is_text = ct.contains("json")
        || ct.contains("text/")
        || ct.contains("xml")
        || ct.contains("javascript")
        || ct.is_empty();

    let (body_text, body_b64) = if is_text {
        (Some(String::from_utf8_lossy(&bytes).into_owned()), None)
    } else {
        (None, Some(base64::engine::general_purpose::STANDARD.encode(&bytes)))
    };

    HttpResponseOut {
        ok,
        status,
        headers,
        body_text,
        body_b64,
        error: None,
        elapsed_ms: t0.elapsed().as_millis() as u64,
    }
}

async fn exec_download(args: DownloadArgs) -> DownloadOut {
    let timeout = args.timeout_ms.unwrap_or(300_000);
    let client = match build_client(args.proxy.as_ref(), timeout) {
        Ok(c) => c,
        Err(e) => {
            return DownloadOut {
                ok: false,
                status: 0,
                bytes: 0,
                mime: None,
                path: args.save_path,
                error: Some(e),
            }
        }
    };

    let mut rb = client.get(&args.url);
    for (k, v) in &args.headers {
        rb = rb.header(k.as_str(), v.as_str());
    }

    let resp = match rb.send().await {
        Ok(r) => r,
        Err(e) => {
            return DownloadOut {
                ok: false,
                status: 0,
                bytes: 0,
                mime: None,
                path: args.save_path,
                error: Some(format!("下载连接失败: {}", e)),
            }
        }
    };

    let status = resp.status().as_u16();
    let mime = resp
        .headers()
        .get("content-type")
        .and_then(|v| v.to_str().ok())
        .map(|s| s.split(';').next().unwrap_or(s).trim().to_string());

    if !resp.status().is_success() {
        let msg = resp.text().await.unwrap_or_default();
        return DownloadOut {
            ok: false,
            status,
            bytes: 0,
            mime,
            path: args.save_path,
            error: Some(format!("HTTP {}: {}", status, msg.chars().take(300).collect::<String>())),
        };
    }

    if let Some(parent) = Path::new(&args.save_path).parent() {
        if let Err(e) = tokio::fs::create_dir_all(parent).await {
            return DownloadOut {
                ok: false,
                status,
                bytes: 0,
                mime,
                path: args.save_path,
                error: Some(format!("创建目录失败: {}", e)),
            };
        }
    }

    let mut file = match tokio::fs::File::create(&args.save_path).await {
        Ok(f) => f,
        Err(e) => {
            return DownloadOut {
                ok: false,
                status,
                bytes: 0,
                mime,
                path: args.save_path,
                error: Some(format!("创建文件失败: {}", e)),
            }
        }
    };

    let mut total: u64 = 0;
    let mut stream = resp.bytes_stream();
    while let Some(chunk) = stream.next().await {
        match chunk {
            Ok(data) => {
                if let Err(e) = file.write_all(&data).await {
                    return DownloadOut {
                        ok: false,
                        status,
                        bytes: total,
                        mime,
                        path: args.save_path,
                        error: Some(format!("写入文件失败: {}", e)),
                    };
                }
                total += data.len() as u64;
            }
            Err(e) => {
                return DownloadOut {
                    ok: false,
                    status,
                    bytes: total,
                    mime,
                    path: args.save_path,
                    error: Some(format!("流式读取中断: {}", e)),
                };
            }
        }
    }
    let _ = file.flush().await;

    DownloadOut {
        ok: true,
        status,
        bytes: total,
        mime,
        path: args.save_path,
        error: None,
    }
}

#[no_mangle]
pub extern "C" fn ikun_http_request(req_json: *const c_char) -> *mut c_char {
    if req_json.is_null() {
        return to_c_str("{\"ok\":false,\"status\":0,\"headers\":{},\"error\":\"null req\",\"elapsedMs\":0}".into());
    }
    let raw = unsafe { CStr::from_ptr(req_json) }.to_string_lossy().into_owned();
    let args: HttpRequestArgs = match serde_json::from_str(&raw) {
        Ok(a) => a,
        Err(e) => {
            let err = HttpResponseOut {
                ok: false,
                status: 0,
                headers: HashMap::new(),
                body_text: None,
                body_b64: None,
                error: Some(format!("请求 JSON 解析失败: {}", e)),
                elapsed_ms: 0,
            };
            return to_c_str(serde_json::to_string(&err).unwrap_or_default());
        }
    };
    let out = runtime().block_on(exec_http(args));
    to_c_str(serde_json::to_string(&out).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn ikun_download_file(req_json: *const c_char) -> *mut c_char {
    if req_json.is_null() {
        return to_c_str("{\"ok\":false,\"status\":0,\"bytes\":0,\"path\":\"\",\"error\":\"null req\"}".into());
    }
    let raw = unsafe { CStr::from_ptr(req_json) }.to_string_lossy().into_owned();
    let args: DownloadArgs = match serde_json::from_str(&raw) {
        Ok(a) => a,
        Err(e) => {
            let err = DownloadOut {
                ok: false,
                status: 0,
                bytes: 0,
                mime: None,
                path: String::new(),
                error: Some(format!("下载参数解析失败: {}", e)),
            };
            return to_c_str(serde_json::to_string(&err).unwrap_or_default());
        }
    };
    let out = runtime().block_on(exec_download(args));
    to_c_str(serde_json::to_string(&out).unwrap_or_default())
}

#[no_mangle]
pub extern "C" fn ikun_get_win_system_proxy() -> *mut c_char {
    let info = read_windows_system_proxy();
    to_c_str(serde_json::to_string(&info).unwrap_or_else(|_| "{\"enabled\":false}".into()))
}
