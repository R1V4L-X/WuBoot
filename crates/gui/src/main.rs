#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod commands;

use base64::Engine;
use tao::event::{Event, WindowEvent};
use tao::event_loop::{ControlFlow, EventLoopBuilder, EventLoopProxy};
use tao::window::{Icon, WindowBuilder};
use wry::{WebViewBuilder, http::Response as HttpResponse};

const HTML: &str = include_str!("../src-ui/index.html");
const CSS: &str = include_str!("../src-ui/styles.css");
const JS: &str = include_str!("../src-ui/app.js");
const ICON_PNG: &[u8] = include_bytes!("../icons/32x32.png");

enum UserEvent {
    EvalScript(String),
    ResizeWindow(u32, u32),
}

fn load_window_icon() -> Option<Icon> {
    let img = image::load_from_memory_with_format(ICON_PNG, image::ImageFormat::Png).ok()?;
    let rgba = img.to_rgba8();
    let (w, h) = rgba.dimensions();
    Icon::from_rgba(rgba.into_raw(), w, h).ok()
}

fn main() {
    let event_loop = EventLoopBuilder::<UserEvent>::with_user_event().build();
    let proxy: EventLoopProxy<UserEvent> = event_loop.create_proxy();

    let icon_b64 = base64::engine::general_purpose::STANDARD.encode(ICON_PNG);

    let mut window_builder = WindowBuilder::new()
        .with_title("WuBoot \u{2014} Windows-in-File Installer")
        .with_inner_size(tao::dpi::LogicalSize::new(900.0, 640.0))
        .with_min_inner_size(tao::dpi::LogicalSize::new(700.0, 520.0));

    if let Some(icon) = load_window_icon() {
        window_builder = window_builder.with_window_icon(Some(icon));
    }

    let window = window_builder
        .build(&event_loop)
        .expect("Failed to create window");

    let page = HTML
        .replace(
            "<link rel=\"stylesheet\" href=\"styles.css\">",
            &format!("<style>{CSS}</style>"),
        )
        .replace(
            "<script src=\"app.js\"></script>",
            &format!("<script>{JS}</script>"),
        )
        .replace(
            "WUBOOT_ICON_DATA",
            &format!("data:image/png;base64,{icon_b64}"),
        );

    let webview = WebViewBuilder::new()
        .with_html(&page)
        .with_ipc_handler(move |request| {
            let body = request.body();
            let parsed: serde_json::Value =
                serde_json::from_str(body).unwrap_or_default();
            let id = parsed["id"].as_str().unwrap_or_default().to_string();
            let cmd = parsed["cmd"].as_str().unwrap_or_default();

            if cmd == "resize_window" {
                let w = parsed["args"]["width"].as_u64().unwrap_or(900) as u32;
                let h = parsed["args"]["height"].as_u64().unwrap_or(640) as u32;
                let _ = proxy.send_event(UserEvent::ResizeWindow(w, h));
                let response = commands::IpcResponse {
                    ok: true,
                    data: serde_json::Value::Null,
                    error: None,
                };
                let response_json =
                    serde_json::to_string(&response).unwrap_or_else(|_| "null".into());
                let escaped_id = id.replace('\\', "\\\\").replace('\'', "\\'");
                let script = format!(
                    "window.__wuboot_respond('{}', {});",
                    escaped_id, response_json
                );
                let _ = proxy.send_event(UserEvent::EvalScript(script));
            } else {
                let response = commands::handle_ipc(body);
                let response_json =
                    serde_json::to_string(&response).unwrap_or_else(|_| "null".into());
                let escaped_id = id.replace('\\', "\\\\").replace('\'', "\\'");
                let script = format!(
                    "window.__wuboot_respond('{}', {});",
                    escaped_id, response_json
                );
                let _ = proxy.send_event(UserEvent::EvalScript(script));
            }
        })
        .with_custom_protocol("wuboot".into(), |_webview, request| {
            let path = request.uri().path();
            let (content_type, body) = match path {
                "/styles.css" => ("text/css", CSS.as_bytes().to_vec()),
                "/app.js" => ("application/javascript", JS.as_bytes().to_vec()),
                _ => ("text/html", HTML.as_bytes().to_vec()),
            };
            HttpResponse::builder()
                .header("Content-Type", content_type)
                .body(body.into())
                .unwrap()
        })
        .build(&window)
        .expect("Failed to create WebView2");

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Wait;
        match event {
            Event::WindowEvent {
                event: WindowEvent::CloseRequested,
                ..
            } => {
                *control_flow = ControlFlow::Exit;
            }
            Event::UserEvent(UserEvent::EvalScript(script)) => {
                let _ = webview.evaluate_script(&script);
            }
            Event::UserEvent(UserEvent::ResizeWindow(w, h)) => {
                window.set_inner_size(tao::dpi::LogicalSize::new(w as f64, h as f64));
            }
            _ => {}
        }
    });
}
