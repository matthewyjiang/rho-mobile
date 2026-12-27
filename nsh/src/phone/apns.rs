use super::Check;
use block2::RcBlock;
use dispatch2::DispatchQueue;
use nsh_platform_ios::{ApplicationEvent, on_application_event};
use objc2::{MainThreadMarker, runtime::Bool};
use objc2_foundation::NSError;
use objc2_ui_kit::UIApplication;
use objc2_user_notifications::{UNAuthorizationOptions as Options, UNUserNotificationCenter};
use std::{
    cell::Cell,
    fmt::Write,
    sync::{Mutex, Once},
};
use tokio::sync::oneshot;

thread_local! {
    static REQUEST: Cell<Option<oneshot::Sender<Check<String>>>> = const { Cell::new(None) };
}

/// Called from the native module before NSH chooses its delegate class.
pub(crate) fn observe() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        on_application_event(|event| {
            let result = match event {
                ApplicationEvent::RegisteredForRemoteNotifications { device_token, .. } => {
                    let mut token = String::new();
                    for byte in *device_token {
                        write!(token, "{byte:02x}").unwrap();
                    }
                    Ok(token)
                }
                ApplicationEvent::FailedToRegisterForRemoteNotifications { .. } => {
                    Err("APNs registration failed")
                }
                _ => return,
            };
            if let Some(request) = REQUEST.take() {
                let _ = request.send(result);
            }
        })
    });
}

pub(super) async fn device_token() -> Check<String> {
    let (sender, receiver) = oneshot::channel();
    let sender = Mutex::new(Some(sender));
    let completion = RcBlock::new(move |granted: Bool, error: *mut NSError| {
        let Some(sender) = sender.lock().unwrap().take() else {
            return;
        };
        if !error.is_null() {
            let _ = sender.send(Err("Authorization failed"));
        } else if !granted.as_bool() {
            let _ = sender.send(Err("Notifications denied"));
        } else {
            DispatchQueue::main().exec_async(move || {
                if sender.is_closed() {
                    return;
                }
                REQUEST.set(Some(sender));
                UIApplication::sharedApplication(MainThreadMarker::new().unwrap())
                    .registerForRemoteNotifications();
            });
        }
    });
    UNUserNotificationCenter::currentNotificationCenter()
        .requestAuthorizationWithOptions_completionHandler(
            Options::Alert | Options::Sound | Options::Badge,
            &completion,
        );
    drop(completion);
    receiver.await.map_err(|_| "APNs interrupted")?
}
