#[cfg(debug_assertions)]
mod audit;
mod ai;
mod attachment_output;
mod auth;
mod auth_service;
mod commands;
mod events;
mod gui_links;
mod html_preview;
mod lifecycle;
mod menu;
mod note_output;
mod ocr;
mod ocr_queue;
mod ocr_service;
mod pdf;
mod protocol;
mod rich_text;
mod rich_text_service;
mod routing;
mod session_monitor;
mod settings_window;
mod speech;
mod ui_bootstrap;
mod updater;
mod workspace;

use tauri::Manager;

pub fn run() {
    // Reject an invalid audit configuration before opening any database or creating
    // a runtime. Audit mode never falls back to the ordinary user workspace.
    #[cfg(debug_assertions)]
    let audit_configuration = audit::AuditConfiguration::from_environment()
        .unwrap_or_else(|error| {
            eprintln!("Invalid native audit configuration: {error}");
            std::process::exit(2);
        });
    #[cfg(not(debug_assertions))]
    if std::env::var_os("AEXUS_CROSS_AUDIT_RESULT").is_some() {
        eprintln!("Native audit mode requires a debug build.");
        std::process::exit(2);
    }

    #[cfg(debug_assertions)]
    let explicit = audit_configuration.as_ref()
        .map(|configuration| configuration.database_path().to_path_buf());
    #[cfg(not(debug_assertions))]
    let explicit = None;
    let (selector, mut store) = workspace::Selector::open(explicit).unwrap_or_else(|error| {
        #[cfg(debug_assertions)]
        if let Some(configuration) = &audit_configuration {
            configuration.fail_before_runtime(&error);
        }
        let message = format!("Cannot open the independent Aexus-Note workspace: {error}");
        show_startup_error("Aexus-Note", &message);
        std::process::exit(1);
    });

    // Native idle locking must drain every editor before clearing session plaintext.
    store.set_host_managed_session_expiry(true);
    let native_auth = auth::NativeAuth::new(store.path()).unwrap_or_else(|error| {
        #[cfg(debug_assertions)]
        if let Some(configuration) = &audit_configuration {
            configuration.fail_before_runtime(&error);
        }
        let message = format!("Cannot initialize native authentication scope: {error}");
        show_startup_error("Aexus-Note", &message);
        std::process::exit(1);
    });

    let context = tauri::generate_context!();
    #[cfg(debug_assertions)]
    let context = {
        let mut context = context;
        if let Some(configuration) = &audit_configuration {
            configuration.hide_windows(&mut context);
        }
        context
    };

    let english = store.execute("settings.resolvedLanguage", serde_json::Value::Null)
        .map_or(true, |settings| settings["language"] != "zhHans");
    let initial_theme = store.execute("settings.get", serde_json::Value::Null)
        .ok()
        .and_then(|settings| settings["appearance"].as_str().and_then(menu::parse_theme));
    let builder = tauri::Builder::default();
    #[cfg(target_os = "windows")]
    let builder = {
        #[cfg(debug_assertions)]
        let single_instance = audit_configuration.is_none();
        #[cfg(not(debug_assertions))]
        let single_instance = true;
        if single_instance {
            builder.plugin(tauri_plugin_single_instance::init(gui_links::forwarded))
        } else {
            builder
        }
    };
    let builder = builder
        .plugin(tauri_plugin_dialog::init())
        .plugin(tauri_plugin_fs::init())
        .plugin(tauri_plugin_clipboard_manager::init())
        .manage(routing::Store::new(store))
        .manage(selector)
        .manage(workspace::Picker::default())
        .manage(workspace::StoragePicker::default())
        .manage(settings_window::ImportDestination::default())
        .manage(workspace::retention::RetentionState::default())
        .manage(auth_service::AuthScope::new(native_auth))
        .manage(pdf::PdfExportState::default())
        .manage(html_preview::Previews::default())
        .append_invoke_initialization_script(html_preview::GUARD)
        .register_uri_scheme_protocol("aexus-preview", |context, request| {
            context.app_handle().state::<html_preview::Previews>().respond(context.webview_label(), request)
        })
        .manage(lifecycle::LifecycleState::default())
        .manage(gui_links::Pending::default())
        .manage(menu::MenuState::new(english, initial_theme))
        .manage(note_output::QuickNoteWindowState::default())
        .manage(session_monitor::SessionMonitor::default())
        .manage(speech::SpeechState::default())
        .manage(ai::AiState::default())
        .manage(updater::UpdaterState::default())
        .register_asynchronous_uri_scheme_protocol("aexus-drawio", |context, request, responder| {
            let handle = context.app_handle().clone();
            let resources = handle.try_state::<protocol::DrawioResources>()
                .map(|state| state.inner().clone());
            drop(tauri::async_runtime::spawn_blocking(move || {
                // Tauri creates configured webviews before the setup callback.
                let resources = resources
                    .unwrap_or_else(|| protocol::DrawioResources::discover(&handle));
                responder.respond(resources.respond(request));
            }));
        })
        .register_uri_scheme_protocol("aexus-export", |context, request| {
            context.app_handle().state::<pdf::PdfExportState>().respond(request)
        })
        .on_menu_event(menu::on_menu_event)
        .on_window_event(lifecycle::on_window_event)
        .setup(|app| {
            #[cfg(all(debug_assertions, target_os = "macos"))]
            if audit::is_active(app.handle()) {
                app.handle().set_activation_policy(tauri::ActivationPolicy::Prohibited)?;
            }
            app.manage(protocol::DrawioResources::discover(app.handle()));
            if let Err(error) = ocr::configure_resources(app.handle()) {
                events::native_error(app.handle(), "pdf.resources", None, &error);
            }
            if let Some(window) = app.get_webview_window("main") {
                #[cfg(target_os = "macos")]
                window.set_title_bar_style(tauri::TitleBarStyle::Overlay)?;
                let theme = menu::current_theme(app.handle());
                let _ = window.set_theme(theme);
                let _ = window.set_background_color(Some(menu::window_background_color_for(Some(&window), theme)));
                #[cfg(debug_assertions)]
                let is_audit = audit::is_active(app.handle());
                #[cfg(not(debug_assertions))]
                let is_audit = false;
                if !is_audit {
                    let _ = window.show();
                    let _ = window.set_focus();
                }
            }
            for target in std::env::args_os().skip(1) {
                if let Some(target) = target.to_str() {
                    gui_links::accept(app.handle(), target);
                }
            }
            Ok(())
        });

    // The hidden audit must not install either the product or macOS default menu.
    #[cfg(debug_assertions)]
    let builder = if audit_configuration.is_some() {
        builder.enable_macos_default_menu(false)
    } else {
        builder.menu(move |app| menu::build(app, english))
    };
    #[cfg(not(debug_assertions))]
    let builder = builder.menu(move |app| menu::build(app, english));
    #[cfg(all(debug_assertions, target_os = "macos"))]
    let builder = if audit_configuration.is_some() {
        builder.activate_ignoring_other_apps(false)
    } else {
        builder
    };

    macro_rules! app_invoke_handler {
        ($($extra:path),* $(,)?) => {
            tauri::generate_handler![
                commands::request,
                html_preview::create_html_preview_url,
                html_preview::release_html_preview_url,
                html_preview::open_external_url,
                commands::pick_page_cover,
                commands::migrate_legacy_page_cover,
                attachment_output::reveal_attachment,
                attachment_output::start_attachment_drag,
                attachment_output::get_attachment_file_icon,
                attachment_output::get_attachment_pdf_preview,
                workspace::workspace_import_availability,
                workspace::pick_workspace_database,
                workspace::import_workspace_copy,
                workspace::storage::workspace_storage_info,
                workspace::storage::pick_storage_directory,
                workspace::storage::prepare_reset_storage_directory,
                workspace::storage::apply_storage_directory,
                workspace::storage::reveal_storage_directory,
                session_monitor::record_user_activity,
                ui_bootstrap::get_ui_bootstrap,
                speech::native_speech_capabilities,
                speech::speech_begin_upload,
                speech::speech_append_audio,
                speech::speech_start,
                speech::speech_cancel,
                pdf::export_vector_pdf,
                note_output::export_note_pdf,
                note_output::print_note,
                note_output::open_note_window,
                note_output::open_quick_note_window,
                settings_window::open_settings_window,
                settings_window::set_settings_import_folder,
                settings_window::get_settings_import_folder,
                note_output::pending_quick_note_opens,
                note_output::complete_quick_note_open,
                note_output::current_quick_note_owner,
                rich_text_service::native_import_rich_text,
                rich_text_service::native_convert_rich_text_folder,
                rich_text_service::native_export_rich_text,
                auth_service::native_auth_status,
                auth_service::enable_native_auth,
                auth_service::disable_native_auth,
                auth_service::unlock_note_native,
                lifecycle::frontend_ready,
                gui_links::pending_gui_links,
                gui_links::show_main_workspace,
                lifecycle::complete_close,
                lifecycle::cancel_close,
                menu::dispatch_menu_command,
                menu::set_menu_context,
                menu::set_menu_language,
                menu::set_window_theme,
                menu::set_window_floating,
                updater::updater_check,
                updater::updater_install,
                updater::updater_cancel,
                updater::updater_open_release_page,
                $($extra,)*
            ]
        };
    }

    #[cfg(debug_assertions)]
    let builder = builder
        .manage(audit::AuditState::new(audit_configuration.clone()))
        .on_page_load(audit::on_page_load)
        .invoke_handler(app_invoke_handler![
            audit::audit_snapshot,
            audit::audit_report,
        ]);
    #[cfg(not(debug_assertions))]
    let builder = builder.invoke_handler(app_invoke_handler![]);

    let app = builder.build(context).unwrap_or_else(|error| {
        #[cfg(debug_assertions)]
        if let Some(configuration) = &audit_configuration {
            configuration.fail_before_runtime(&error.to_string());
        }
        let message = format!("Cannot initialize Aexus-Note: {error}");
        show_startup_error("Aexus-Note", &message);
        std::process::exit(1);
    });
    #[cfg(all(debug_assertions, target_os = "macos"))]
    let mut app = app;
    #[cfg(all(debug_assertions, target_os = "macos"))]
    if audit::is_active(app.handle()) {
        // This updates the runtime before run() creates configured windows.
        app.set_activation_policy(tauri::ActivationPolicy::Prohibited);
    }
    #[cfg(debug_assertions)]
    if let Err(error) = audit::start_deadline(app.handle()) {
        if let Some(configuration) = &audit_configuration {
            configuration.fail_before_runtime(&error);
        }
    }
    session_monitor::start(app.handle()).unwrap_or_else(|error| {
        let message = format!("Cannot initialize native session monitoring: {error}");
        show_startup_error("Aexus-Note", &message);
        std::process::exit(1);
    });
    if app.state::<workspace::Selector>().is_managed() {
        if let Err(error) = workspace::retention::start(app.handle()) {
            events::native_error(app.handle(), "trash.expire", None, &error);
        }
    }
    app.run(|handle, event| {
        #[cfg(target_os = "macos")]
        if let tauri::RunEvent::Opened { urls } = &event {
            for url in urls {
                gui_links::accept(handle, url.as_str());
            }
        }
        if matches!(&event, tauri::RunEvent::Exit) {
            handle.state::<session_monitor::SessionMonitor>().stop();
            handle.state::<workspace::retention::RetentionState>().stop();
            handle.state::<speech::SpeechState>().cancel_all();
            handle.state::<ai::AiState>().cancel_all();
        }
        lifecycle::on_run_event(handle, event);
    });
}

fn show_startup_error(title: &str, message: &str) {
    eprintln!("{title}: {message}");
    #[cfg(target_os = "macos")]
    {
        let _ = std::process::Command::new("osascript")
            .args([
                "-e",
                "on run argv\ndisplay alert (item 1 of argv) message (item 2 of argv) as critical\nend run",
                "--",
                title,
                message,
            ])
            .status();
    }
    #[cfg(target_os = "windows")]
    {
        use std::ffi::OsStr;
        use std::os::windows::ffi::OsStrExt;
        #[link(name = "user32")]
        unsafe extern "system" {
            fn MessageBoxW(hwnd: *mut std::ffi::c_void, text: *const u16, caption: *const u16, kind: u32) -> i32;
        }
        let wide = |s: &str| OsStr::new(s).encode_wide().chain(std::iter::once(0)).collect::<Vec<u16>>();
        let text = wide(message);
        let caption = wide(title);
        // SAFETY: Both pointers are null-terminated UTF-16 buffers kept alive across the synchronous call.
        unsafe { MessageBoxW(std::ptr::null_mut(), text.as_ptr(), caption.as_ptr(), 0x10); }
    }
}
