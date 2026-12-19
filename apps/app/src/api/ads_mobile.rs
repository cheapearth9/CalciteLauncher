//! Mobile stand-in for the ads plugin: CalciteLauncher shows no ads, and the
//! native webview overlay APIs the desktop version needs don't exist on iOS.
use tauri::Runtime;
use tauri::plugin::TauriPlugin;

type AdsResult = crate::api::Result<()>;

#[tauri::command]
pub async fn init_ads_window() {}

#[tauri::command]
pub async fn hide_ads_window(_reset: Option<bool>) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn update_ads_window_hold(_acquire: bool, _dpr: f32) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn show_ads_consent_ui(_notification_enabled: bool) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn expand_ads_consent_webview() -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn open_ads_consent_preferences() -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn finish_ads_consent_flow(_dpr: Option<f32>) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn should_show_ads_consent_popup() -> crate::api::Result<bool> {
    Ok(false)
}

#[tauri::command]
pub async fn perform_ads_consent_action(_action: String) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn record_ads_click() -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn open_link(_path: String, _origin: String) -> AdsResult {
    Ok(())
}

#[tauri::command]
pub async fn get_ads_personalization() -> crate::api::Result<bool> {
    Ok(false)
}

#[tauri::command]
pub async fn get_ads_debug_state() -> crate::api::Result<Option<serde_json::Value>>
{
    Ok(None)
}

#[tauri::command]
pub async fn report_ads_debug_state(_debug_state: serde_json::Value) -> AdsResult {
    Ok(())
}

pub fn init<R: Runtime>() -> TauriPlugin<R> {
    tauri::plugin::Builder::<R>::new("ads")
        .invoke_handler(tauri::generate_handler![
            init_ads_window,
            hide_ads_window,
            update_ads_window_hold,
            show_ads_consent_ui,
            expand_ads_consent_webview,
            open_ads_consent_preferences,
            finish_ads_consent_flow,
            should_show_ads_consent_popup,
            perform_ads_consent_action,
            record_ads_click,
            open_link,
            get_ads_personalization,
            get_ads_debug_state,
            report_ads_debug_state,
        ])
        .build()
}
