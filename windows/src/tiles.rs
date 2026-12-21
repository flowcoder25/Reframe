use super::*;

pub const KEYS: [(&str, u16, &str); 17] = [
    ("왼쪽 절반", VK_LEFT, "←"),
    ("오른쪽 절반", VK_RIGHT, "→"),
    ("위쪽 절반", VK_UP, "↑"),
    ("아래쪽 절반", VK_DOWN, "↓"),
    ("왼쪽 위", VK_U, "U"),
    ("오른쪽 위", VK_I, "I"),
    ("왼쪽 아래", VK_J, "J"),
    ("오른쪽 아래", VK_K, "K"),
    ("왼쪽 ⅓", VK_D, "D"),
    ("가운데 ⅓", VK_F, "F"),
    ("오른쪽 ⅓", VK_G, "G"),
    ("왼쪽 ⅔", VK_E, "E"),
    ("오른쪽 ⅔", VK_T, "T"),
    ("작업 영역 채우기", VK_RETURN, "Enter"),
    ("가운데로", VK_C, "C"),
    ("다음 모니터로", VK_N, "N"),
    ("직전 배치 취소", VK_Z, "Z"),
];

#[derive(Clone, Copy)]
struct Undo {
    handle: HWND,
    identity: (u64, u64),
    placement: WINDOWPLACEMENT,
    monitor: HMONITOR,
    work: Rect,
}
thread_local! {
    static LAST: Cell<(HWND,u32)> = const { Cell::new((null_mut(),0)) };
    static UNDO: Cell<Option<Undo>> = const {Cell::new(None)};
}

pub unsafe fn pid(h: HWND) -> u32 {
    let mut id = 0;
    GetWindowThreadProcessId(h, &mut id);
    id
}

pub unsafe fn eligible(h: HWND) -> bool {
    if h.is_null()
        || IsWindowVisible(h) == 0
        || IsIconic(h) != 0
        || h == GetShellWindow()
        || GetWindowLongW(h, GWL_STYLE) as u32 & WS_THICKFRAME == 0
        || GetWindowLongW(h, GWL_EXSTYLE) as u32 & WS_EX_TOOLWINDOW != 0
        || !GetWindow(h, GW_OWNER).is_null()
        || pid(h) == GetCurrentProcessId()
    {
        return false;
    }
    let mut cloaked = 0u32;
    DwmGetWindowAttribute(
        h,
        DWMWA_CLOAKED as u32,
        (&mut cloaked as *mut u32).cast(),
        4,
    );
    cloaked == 0
}

pub unsafe extern "system" fn foreground(
    _: HWINEVENTHOOK,
    _: u32,
    h: HWND,
    _: i32,
    _: i32,
    _: u32,
    _: u32,
) {
    if eligible(h) {
        LAST.set((h, pid(h)));
    }
}

pub unsafe fn target() -> HWND {
    let h = GetForegroundWindow();
    if eligible(h) {
        LAST.set((h, pid(h)));
        return h;
    }
    let (prev, id) = LAST.get();
    if eligible(prev) && pid(prev) == id {
        prev
    } else {
        null_mut()
    }
}

pub fn rect(r: RECT) -> Rect {
    Rect {
        x: r.left,
        y: r.top,
        width: r.right - r.left,
        height: r.bottom - r.top,
    }
}

// DWM excludes the transparent resize border from the visible frame.
unsafe fn frame(h: HWND) -> Option<(Rect, Rect)> {
    let mut outer = RECT::default();
    if GetWindowRect(h, &mut outer) == 0 {
        return None;
    }
    let mut visible = outer;
    if IsWindowVisible(h) == 0
        || DwmGetWindowAttribute(
            h,
            DWMWA_EXTENDED_FRAME_BOUNDS as u32,
            (&mut visible as *mut RECT).cast(),
            size_of::<RECT>() as u32,
        ) < 0
        || visible.right <= visible.left
        || visible.bottom <= visible.top
    {
        visible = outer;
    }
    Some((rect(outer), rect(visible)))
}

pub unsafe fn current(h: HWND) -> Option<Rect> {
    frame(h).map(|v| v.1)
}

pub unsafe fn place(h: HWND, dest: Rect) -> bool {
    if IsZoomed(h) != 0 {
        ShowWindowAsync(h, SW_RESTORE);
    }
    let Some((outer, visible)) = frame(h) else {
        return false;
    };
    SetWindowPos(
        h,
        null_mut(),
        dest.x + outer.x - visible.x,
        dest.y + outer.y - visible.y,
        dest.width + outer.width - visible.width,
        dest.height + outer.height - visible.height,
        SWP_NOACTIVATE | SWP_NOZORDER | SWP_NOOWNERZORDER | SWP_ASYNCWINDOWPOS,
    ) != 0
}

fn restore_placement(
    saved: WINDOWPLACEMENT,
    mut set: impl FnMut(&WINDOWPLACEMENT) -> bool,
) -> bool {
    // First restore the original workspace rectangle on its original monitor.
    // Maximizing on the current monitor alone loses the pre-move placement.
    if saved.showCmd == SW_SHOWMAXIMIZED as u32 {
        let mut normal = saved;
        normal.showCmd = SW_SHOWNOACTIVATE as u32;
        if !set(&normal) {
            return false;
        }
    }
    set(&saved)
}

pub unsafe fn apply(h: HWND, id: u32) {
    if !eligible(h) {
        return;
    }
    let screens = display::screens();
    if id == 17 {
        if let Some(saved) = UNDO.get() {
            if saved.handle == h
                && screens
                    .iter()
                    .any(|s| s.handle == saved.monitor && s.work == saved.work)
                && restore_placement(saved.placement, |placement| {
                    layout::identity(h) == Some(saved.identity)
                        && SetWindowPlacement(h, placement) != 0
                })
                && MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST) == saved.monitor
                && (IsZoomed(h) != 0) == (saved.placement.showCmd == SW_SHOWMAXIMIZED as u32)
            {
                UNDO.set(None);
            }
        }
        return;
    }
    let monitor = MonitorFromWindow(h, MONITOR_DEFAULTTONEAREST);
    let Some(i) = screens.iter().position(|s| s.handle == monitor) else {
        return;
    };
    let Some(original) = current(h) else {
        return;
    };
    let target = if id == 16 {
        if screens.len() < 2 {
            return;
        }
        snap(screens[(i + 1) % screens.len()].work, original, 15)
    } else {
        snap(screens[i].work, original, id)
    };
    if let Some(r) = target {
        let Some(identity) = layout::identity(h) else {
            return;
        };
        let mut placement: WINDOWPLACEMENT = std::mem::zeroed();
        placement.length = size_of::<WINDOWPLACEMENT>() as u32;
        if GetWindowPlacement(h, &mut placement) != 0 && place(h, r) {
            UNDO.set(Some(Undo {
                handle: h,
                identity,
                placement,
                monitor,
                work: screens[i].work,
            }));
        }
    }
}

pub unsafe fn self_test(h: HWND) -> u8 {
    let work = display::screens().first().map(|s| s.work).unwrap_or(Rect {
        x: 0,
        y: 0,
        width: 1280,
        height: 720,
    });
    let Some(original) = current(h) else {
        return 20;
    };
    for id in 1..=15 {
        let Some(r) = snap(work, original, id) else {
            return 21;
        };
        if r.width <= 0 || r.height <= 0 {
            return 22;
        }
    }
    let r = Rect {
        x: original.x + 12,
        y: original.y + 12,
        ..original
    };
    if !place(h, r) {
        return 23;
    }
    if current(h) != Some(r) {
        return 24;
    }
    if IsWindowVisible(h) != 0 {
        return 25;
    }
    0
}

#[test]
fn undo_restores_workspace_before_maximize_and_propagates_failure() {
    let mut p: WINDOWPLACEMENT = unsafe { std::mem::zeroed() };
    p.showCmd = SW_SHOWMAXIMIZED as u32;
    p.rcNormalPosition.left = -1550;
    let mut calls = Vec::new();
    assert!(restore_placement(p, |wp| {
        calls.push((wp.showCmd, wp.rcNormalPosition.left));
        true
    }));
    assert_eq!(
        calls,
        [
            (SW_SHOWNOACTIVATE as u32, -1550),
            (SW_SHOWMAXIMIZED as u32, -1550)
        ]
    );
    assert!(!restore_placement(p, |_| false));
    assert!(!restore_placement(p, |wp| wp.showCmd != SW_SHOWMAXIMIZED as u32));
}
