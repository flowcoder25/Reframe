#![windows_subsystem = "windows"]

use reframe_core::{snap, Rect};
use std::{
    cell::Cell,
    mem::size_of,
    ptr::{null, null_mut},
};
use windows_sys::{
    core::w,
    Win32::{
        Foundation::*,
        Graphics::{Dwm::*, Gdi::*},
        System::{LibraryLoader::GetModuleHandleW, Threading::*},
        UI::{
            Accessibility::*, HiDpi::*, Input::KeyboardAndMouse::*, Shell::*,
            WindowsAndMessaging::*,
        },
    },
};

mod display;
mod layout;
mod tiles;

const TRAY: u32 = WM_APP + 1;
const RESTORE_TIMER: usize = 1;
const MODE_TIMER: usize = 2;
const SAVE: usize = 100;
const LOAD: usize = 101;
const AUTO: usize = 102;
const EXIT: usize = 103;
const SCALE: usize = 104;
const MODES: usize = 1000;

thread_local! {
    static TEST_CANCELLED: Cell<bool> = const { Cell::new(false) };
    static TASKBAR: Cell<u32> = const { Cell::new(0) };
    static BUSY: Cell<bool> = const { Cell::new(false) };
    static REGISTERED: Cell<u32> = const { Cell::new(0) };
}

fn wide(value: &str) -> Vec<u16> {
    value.encode_utf16().chain([0]).collect()
}

unsafe fn notice(owner: HWND, text: &str) {
    MessageBoxW(
        owner,
        wide(text).as_ptr(),
        w!("Reframe"),
        MB_OK | MB_TOPMOST,
    );
}

unsafe fn tray(hwnd: HWND, op: u32) -> bool {
    let mut data = NOTIFYICONDATAW {
        cbSize: size_of::<NOTIFYICONDATAW>() as u32,
        hWnd: hwnd,
        uID: 1,
        uFlags: NIF_ICON | NIF_MESSAGE | NIF_TIP,
        uCallbackMessage: TRAY,
        hIcon: LoadIconW(null_mut(), IDI_APPLICATION),
        ..Default::default()
    };
    let tip = wide("Reframe · 창과 디스플레이");
    data.szTip[..tip.len()].copy_from_slice(&tip);
    Shell_NotifyIconW(op, &data) != 0
}

unsafe fn item(menu: HMENU, id: usize, label: &str, flags: u32) {
    AppendMenuW(menu, flags, id, wide(label).as_ptr());
}

unsafe fn popup(owner: HWND) {
    let target = tiles::target();
    let menu = CreatePopupMenu();
    if menu.is_null() {
        return;
    }
    let mut modes = Vec::new();
    for (i, (label, _, key)) in tiles::KEYS.iter().enumerate() {
        if matches!(i, 4 | 8 | 13) {
            item(menu, 0, "", MF_SEPARATOR);
        }
        let hint = if REGISTERED.get() & (1 << i) != 0 {
            format!("\tCtrl+Alt+{key}")
        } else {
            String::new()
        };
        item(
            menu,
            i + 1,
            &format!("{label}{hint}"),
            if target.is_null() { MF_GRAYED } else { 0 },
        );
    }
    item(menu, 0, "", MF_SEPARATOR);
    let screens = display::screens();
    let known = display::identified(&screens);
    let manual = if layout::profile(&screens, true).is_some() {
        0
    } else {
        MF_GRAYED
    };
    item(menu, SAVE, "현재 창 배치 저장", manual);
    item(menu, LOAD, "이 구성의 창 배치 복원", manual);
    item(
        menu,
        AUTO,
        if known {
            "모니터 변경 시 자동 복원"
        } else {
            "미식별 화면 · 자동 복원 중지"
        },
        if !known {
            MF_GRAYED
        } else if layout::enabled() {
            MF_CHECKED
        } else {
            0
        },
    );
    item(menu, 0, "", MF_SEPARATOR);
    display::add_menus(menu, &mut modes, &screens);
    item(menu, SCALE, "HiDPI 배율 · Windows 디스플레이 설정 열기", 0);
    item(menu, 0, "", MF_SEPARATOR);
    item(menu, EXIT, "Reframe 종료", 0);
    let mut pos = POINT::default();
    GetCursorPos(&mut pos);
    SetForegroundWindow(owner);
    let id = TrackPopupMenu(
        menu,
        TPM_RETURNCMD | TPM_RIGHTBUTTON,
        pos.x,
        pos.y,
        0,
        owner,
        null(),
    ) as usize;
    PostMessageW(owner, WM_NULL, 0, 0);
    DestroyMenu(menu);
    if !matches!(id, 0 | SCALE | EXIT) && display::screens() != screens {
        notice(owner, "화면 구성이 바뀌었습니다. 메뉴를 다시 열어 주세요.");
        return;
    }
    match id {
        0 => {}
        SAVE => layout::save(owner),
        LOAD => layout::restore(Some(owner)),
        AUTO => layout::toggle(owner),
        SCALE => {
            if ShellExecuteW(
                owner,
                w!("open"),
                w!("ms-settings:display"),
                null(),
                null(),
                SW_SHOWNORMAL,
            ) as isize
                <= 32
            {
                notice(owner, "Windows 디스플레이 설정을 열지 못했습니다.");
            }
        }
        EXIT => {
            DestroyWindow(owner);
        }
        MODES.. => {
            if let Some(mode) = modes.get(id - MODES) {
                display::preview(owner, mode);
            }
        }
        _ => tiles::apply(target, id as u32),
    }
}

unsafe extern "system" fn dispatch(hwnd: HWND, msg: u32, wp: WPARAM, lp: LPARAM) -> LRESULT {
    match msg {
        WM_HOTKEY if !BUSY.get() => tiles::apply(GetForegroundWindow(), wp as u32),
        TRAY if matches!(lp as u32, WM_LBUTTONUP | WM_RBUTTONUP) && !BUSY.replace(true) => {
            popup(hwnd);
            BUSY.set(false);
        }
        WM_DISPLAYCHANGE => {
            SetTimer(hwnd, RESTORE_TIMER, 1600, None);
        }
        WM_TIMER if wp == RESTORE_TIMER => {
            if !BUSY.get() {
                KillTimer(hwnd, RESTORE_TIMER);
                if layout::hardware_changed() && layout::enabled() {
                    layout::restore(None);
                }
            }
        }
        WM_TIMER if wp == MODE_TIMER => display::timeout(hwnd),
        WM_COMMAND if wp == IDNO as usize => TEST_CANCELLED.set(true),
        WM_DESTROY => {
            tray(hwnd, NIM_DELETE);
            PostQuitMessage(0);
        }
        _ if msg != 0 && msg == TASKBAR.get() => {
            tray(hwnd, NIM_ADD);
        }
        _ => return DefWindowProcW(hwnd, msg, wp, lp),
    }
    0
}

// Exercise the same owner timer and cancellation route using only hidden test
// controls. Never display a prompt, switch display modes or touch other apps.
unsafe fn timer_test(owner: HWND, class: *const u16, instance: HINSTANCE) -> u8 {
    let dialog = CreateWindowExW(
        0,
        class,
        null(),
        WS_POPUP,
        0,
        0,
        100,
        100,
        owner,
        null_mut(),
        instance,
        null(),
    );
    if dialog.is_null() {
        return 40;
    }
    let button = CreateWindowExW(
        0,
        w!("BUTTON"),
        null(),
        WS_CHILD,
        0,
        0,
        10,
        10,
        dialog,
        IDNO as HMENU,
        instance,
        null(),
    );
    if button.is_null() {
        return 41;
    }
    if SetTimer(owner, MODE_TIMER, 20, None) == 0 {
        return 42;
    }
    let start = std::time::Instant::now();
    let mut message = MSG::default();
    let mut delivered = false;
    while start.elapsed().as_secs() < 2 && !TEST_CANCELLED.get() {
        if PeekMessageW(&mut message, owner, WM_TIMER, WM_TIMER, PM_REMOVE) != 0 {
            delivered |= message.wParam == MODE_TIMER;
            DispatchMessageW(&message);
        } else {
            std::thread::sleep(std::time::Duration::from_millis(5));
        }
    }
    KillTimer(owner, MODE_TIMER);
    DestroyWindow(dialog);
    if !delivered {
        43
    } else if !TEST_CANCELLED.get() {
        44
    } else {
        0
    }
}

unsafe fn run(test: bool) -> u8 {
    // A manifest or host may have locked process awareness before main.
    // Verify the actual UI thread, including an already per-monitor context.
    let aware = || {
        GetAwarenessFromDpiAwarenessContext(GetThreadDpiAwarenessContext())
            == DPI_AWARENESS_PER_MONITOR_AWARE
    };
    if !aware() {
        SetProcessDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    if !aware() {
        SetThreadDpiAwarenessContext(DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2);
    }
    let dpi = aware();
    if !dpi && !test {
        return 10;
    }
    let class = w!("Reframe.Tray.1");
    if !test && !FindWindowW(class, null()).is_null() {
        return 0;
    }
    let wc = WNDCLASSW {
        hInstance: GetModuleHandleW(null()),
        lpszClassName: class,
        lpfnWndProc: Some(dispatch),
        ..Default::default()
    };
    if RegisterClassW(&wc) == 0 {
        return 11;
    }
    let hwnd = CreateWindowExW(
        WS_EX_TOOLWINDOW,
        class,
        w!("Reframe"),
        WS_OVERLAPPEDWINDOW,
        0,
        0,
        600,
        400,
        null_mut(),
        null_mut(),
        wc.hInstance,
        null(),
    );
    if hwnd.is_null() {
        return 12;
    }
    if test {
        // Run independent checks even when this desktop has no active outputs.
        let checks = [
            tiles::self_test(hwnd),
            if layout::self_test() { 0 } else { 50 },
            timer_test(hwnd, class, wc.hInstance),
            display::self_test(),
        ];
        DestroyWindow(hwnd);
        let result = checks.into_iter().find(|&c| c != 0).unwrap_or(0);
        return match (dpi, result) {
            (false, 0) => 4,
            (false, 2) => 5,
            (false, 3) => 6,
            (false, 7) => 8,
            _ => result,
        };
    }
    layout::hardware_changed();
    TASKBAR.set(RegisterWindowMessageW(w!("TaskbarCreated")));
    if !tray(hwnd, NIM_ADD) {
        return 13;
    }
    let hook = SetWinEventHook(
        EVENT_SYSTEM_FOREGROUND,
        EVENT_SYSTEM_FOREGROUND,
        null_mut(),
        Some(tiles::foreground),
        0,
        0,
        WINEVENT_OUTOFCONTEXT | WINEVENT_SKIPOWNPROCESS,
    );
    tiles::target();
    for (i, (_, key, _)) in tiles::KEYS.iter().enumerate() {
        if RegisterHotKey(
            hwnd,
            i as i32 + 1,
            MOD_CONTROL | MOD_ALT | MOD_NOREPEAT,
            *key as u32,
        ) != 0
        {
            REGISTERED.set(REGISTERED.get() | (1 << i));
        }
    }
    let mut msg = MSG::default();
    let success = loop {
        match GetMessageW(&mut msg, null_mut(), 0, 0) {
            0 => break 0,
            -1 => break 14,
            _ => {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }
    };
    if !hook.is_null() {
        UnhookWinEvent(hook);
    }
    success
}

fn report(code: u8) -> std::io::Result<()> {
    use std::io::Write;
    let path = std::env::current_exe()?.with_file_name("reframe-check.txt");
    let mut file = std::fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(path)?;
    let screens = unsafe { display::screens() };
    let physical: usize = screens.iter().map(|s| s.physical_count).sum();
    let logical = screens.len();
    let modes = unsafe { display::available_modes(&screens) };
    let fallback = u8::from(display::fallback_checked(&screens));
    let auto_blocked = u8::from(layout::profile(&screens, false).is_none());
    let preview_blocked = u8::from(!display::identified(&screens));
    writeln!(file,"exit_code={code}\nphysical_displays={physical}\nlogical_displays={logical}\navailable_modes={modes}\nmanual_fallback_checked={fallback}\nauto_restore_blocked={auto_blocked}\nmode_preview_blocked={preview_blocked}")
}

fn main() -> std::process::ExitCode {
    let test = std::env::args_os().skip(1).any(|a| a == "--self-test");
    let requested = std::env::args_os()
        .skip(1)
        .any(|a| a == "--self-test-report");
    if requested && !test {
        return 60.into();
    }
    let code = unsafe { run(test) };
    if requested && report(code).is_err() {
        return 61.into();
    }
    code.into()
}
