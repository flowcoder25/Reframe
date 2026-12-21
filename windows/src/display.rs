use super::*;
use std::{
    collections::BTreeSet,
    time::{Duration, Instant},
};

#[derive(PartialEq, Eq, Clone)]
pub struct Screen {
    pub handle: HMONITOR,
    pub work: Rect,
    pub identity: String,
    pub physical_count: usize,
    pub bounds: Rect,
    primary: bool,
    pub name: [u16; 32],
    label: String,
}

impl Screen {
    pub fn intersects(&self, r: Rect) -> bool {
        let w = self.work;
        r.x < w.x + w.width && r.x + r.width > w.x && r.y < w.y + w.height && r.y + r.height > w.y
    }
}

fn string(buf: &[u16]) -> String {
    String::from_utf16_lossy(&buf[..buf.iter().position(|&v| v == 0).unwrap_or(buf.len())])
}

unsafe extern "system" fn collect(handle: HMONITOR, _: HDC, _: *mut RECT, data: LPARAM) -> i32 {
    let mut info = MONITORINFOEXW::default();
    info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
    if GetMonitorInfoW(handle, &mut info.monitorInfo) == 0 {
        return 0;
    }
    let name = info.szDevice;
    let mut device = DISPLAY_DEVICEW {
        cb: size_of::<DISPLAY_DEVICEW>() as u32,
        ..Default::default()
    };
    let mut identity = String::new();
    let mut physical_count = 0;
    let mut label = String::new();
    for i in 0..32 {
        if EnumDisplayDevicesW(name.as_ptr(), i, &mut device, EDD_GET_DEVICE_INTERFACE_NAME) == 0 {
            break;
        }
        if device.StateFlags & DISPLAY_DEVICE_ACTIVE != 0 {
            physical_count += 1;
            if physical_count == 1 {
                identity = string(&device.DeviceID);
            }
            label = string(&device.DeviceString);
        }
    }
    if label.is_empty() {
        label = string(&name);
    }
    let work = tiles::rect(info.monitorInfo.rcWork);
    if work.width > 0 && work.height > 0 {
        (*(data as *mut Vec<Screen>)).push(Screen {
            handle,
            name,
            identity,
            physical_count,
            label,
            work,
            bounds: tiles::rect(info.monitorInfo.rcMonitor),
            primary: info.monitorInfo.dwFlags & MONITORINFOF_PRIMARY != 0,
        });
    }
    1
}

pub unsafe fn screens() -> Vec<Screen> {
    enumerate().unwrap_or_default()
}
unsafe fn enumerate() -> Option<Vec<Screen>> {
    let mut list: Vec<Screen> = Vec::new();
    if EnumDisplayMonitors(
        null_mut(),
        null(),
        Some(collect),
        (&mut list as *mut Vec<Screen>) as isize,
    ) == 0
    {
        return None;
    }
    list.sort_by_key(|s| (s.work.x, s.work.y));
    Some(list)
}

type Size = (u32, u32, u32);

fn size(mode: &DEVMODEW) -> Size {
    (mode.dmPelsWidth, mode.dmPelsHeight, mode.dmDisplayFrequency)
}

pub struct Mode {
    name: [u16; 32],
    identity: String,
    old: Size,
    new: Size,
    position: Option<Rect>,
    previous: Vec<Rect>,
}

unsafe fn read(name: &[u16; 32], i: u32) -> Option<DEVMODEW> {
    let mut mode = DEVMODEW {
        dmSize: size_of::<DEVMODEW>() as u16,
        ..Default::default()
    };
    (EnumDisplaySettingsW(name.as_ptr(), i, &mut mode) != 0).then_some(mode)
}

unsafe fn choices(screen: &Screen, old: DEVMODEW) -> BTreeSet<Size> {
    let mut modes = BTreeSet::new();
    for i in 0..4096 {
        let Some(mode) = read(&screen.name, i) else {
            break;
        };
        if mode.dmBitsPerPel == old.dmBitsPerPel
            && mode.Anonymous2.dmDisplayFlags & DM_INTERLACED == 0
            && mode.dmDisplayFrequency > 1
            && mode.dmPelsWidth > 0
            && mode.dmPelsHeight > 0
        {
            modes.insert(size(&mode));
        }
    }
    modes
}

fn overlap(a: Rect, b: Rect) -> (i32, i32) {
    (
        (a.x + a.width).min(b.x + b.width) - a.x.max(b.x),
        (a.y + a.height).min(b.y + b.height) - a.y.max(b.y),
    )
}

// Reject overlap and isolated islands before passing the mode to the driver.
fn connected(all: &[Rect]) -> bool {
    if all.is_empty() {
        return false;
    }
    let mut reached = vec![false; all.len()];
    reached[0] = true;
    for _ in 0..all.len() {
        for (i, &a) in all.iter().enumerate() {
            for (j, &b) in all.iter().enumerate().skip(i + 1) {
                let (x, y) = overlap(a, b);
                if x > 0 && y > 0 {
                    return false;
                }
                if (x == 0 && y > 0) || (y == 0 && x > 0) {
                    reached[i] = reached[i] || reached[j];
                    reached[j] = reached[i];
                }
            }
        }
    }
    reached.into_iter().all(|v| v)
}

fn adjacent(source: Rect, reference: Rect) -> [(&'static str, Rect); 4] {
    let Rect {
        x,
        y,
        width,
        height,
    } = reference;
    [
        (
            "왼쪽",
            Rect {
                x: x - source.width,
                y,
                ..source
            },
        ),
        (
            "오른쪽",
            Rect {
                x: x + width,
                y,
                ..source
            },
        ),
        (
            "위쪽",
            Rect {
                x,
                y: y - source.height,
                ..source
            },
        ),
        (
            "아래쪽",
            Rect {
                x,
                y: y + height,
                ..source
            },
        ),
    ]
}

pub fn identified(all: &[Screen]) -> bool {
    let mut unique = BTreeSet::new();
    !all.is_empty()
        && all.iter().all(|s| {
            s.physical_count == 1
                && !s.identity.is_empty()
                && unique.insert(s.identity.to_ascii_uppercase())
        })
}

fn compatible(bounds: &[Rect], index: usize, width: u32, height: u32) -> bool {
    if width == 0 || height == 0 || width > 100000 || height > 100000 {
        return false;
    }
    let mut proposed = bounds.to_vec();
    let Some(target) = proposed.get_mut(index) else {
        return false;
    };
    target.width = width as i32;
    target.height = height as i32;
    connected(&proposed)
}

pub unsafe fn add_menus(menu: HMENU, modes: &mut Vec<Mode>, all: &[Screen]) {
    let previous: Vec<_> = all.iter().map(|s| s.bounds).collect();
    for (index, screen) in all.iter().enumerate() {
        let current = read(&screen.name, ENUM_CURRENT_SETTINGS);
        if !identified(all) || current.is_none() {
            let label = if screen.identity.is_empty() {
                "가상 또는 미식별 화면"
            } else {
                "화면"
            };
            let b = screen.bounds;
            item(
                menu,
                SCALE,
                &format!(
                    "{} · {label}  {} × {} · Windows 설정 열기",
                    index + 1,
                    b.width,
                    b.height
                ),
                0,
            );
            continue;
        }
        let Some(old) = current else {
            continue;
        };
        let (w, h, hz) = size(&old);
        let sub = CreatePopupMenu();
        if sub.is_null() {
            continue;
        }
        item(
            menu,
            sub as usize,
            &format!(
                "{} · {}  {w} × {h}  {hz} Hz",
                index + 1,
                screen.label.replace('&', "&&")
            ),
            MF_POPUP,
        );
        if !screen.primary && !screen.identity.is_empty() {
            for (i, reference) in all.iter().enumerate() {
                if index == i {
                    continue;
                }
                let positions = CreatePopupMenu();
                if positions.is_null() {
                    continue;
                }
                item(
                    sub,
                    positions as usize,
                    &format!("모니터 {} 기준 배치", i + 1),
                    MF_POPUP,
                );
                for (label, dest) in adjacent(screen.bounds, reference.bounds) {
                    let mut test = previous.clone();
                    test[index] = dest;
                    let flags = if dest == screen.bounds {
                        MF_CHECKED | MF_GRAYED
                    } else if !connected(&test) {
                        MF_GRAYED
                    } else {
                        0
                    };
                    item(positions, MODES + modes.len(), label, flags);
                    modes.push(Mode {
                        name: screen.name,
                        identity: screen.identity.clone(),
                        old: size(&old),
                        new: size(&old),
                        position: Some(dest),
                        previous: previous.clone(),
                    });
                }
            }
            item(sub, 0, "", MF_SEPARATOR);
        }
        let mut last = None;
        let mut rates = null_mut();
        for new @ (x, y, rate) in choices(screen, old).into_iter().rev() {
            if !compatible(&previous, index, x, y) {
                if last != Some((x, y)) {
                    item(
                        sub,
                        SCALE,
                        &format!("{x} × {y} · 배치 조정 필요 · Windows 설정 열기"),
                        0,
                    );
                    last = Some((x, y));
                }
                continue;
            }
            if last != Some((x, y)) {
                rates = CreatePopupMenu();
                if rates.is_null() {
                    break;
                }
                item(
                    sub,
                    rates as usize,
                    &format!("{x} × {y}"),
                    MF_POPUP | if (x, y) == (w, h) { MF_CHECKED } else { 0 },
                );
                last = Some((x, y));
            }
            item(
                rates,
                MODES + modes.len(),
                &format!("{rate} Hz"),
                if new == size(&old) { MF_CHECKED } else { 0 },
            );
            modes.push(Mode {
                name: screen.name,
                identity: screen.identity.clone(),
                old: size(&old),
                new,
                position: None,
                previous: previous.clone(),
            });
        }
    }
}

unsafe fn change(name: &[u16; 32], mode: &DEVMODEW, flags: u32) -> bool {
    ChangeDisplaySettingsExW(name.as_ptr(), mode, null_mut(), flags, null())
        == DISP_CHANGE_SUCCESSFUL
}

pub unsafe fn timeout(owner: HWND) {
    EnumThreadWindows(GetCurrentThreadId(), Some(close_prompt), owner as isize);
}

unsafe extern "system" fn close_prompt(dialog: HWND, data: LPARAM) -> i32 {
    let owner = data as HWND;
    if !dialog.is_null()
        && GetWindow(dialog, GW_OWNER) == owner
        && !GetDlgItem(dialog, IDNO).is_null()
    {
        SendMessageW(
            dialog,
            WM_COMMAND,
            IDNO as usize,
            GetDlgItem(dialog, IDNO) as isize,
        );
        return 0;
    }
    1
}

#[derive(PartialEq, Eq)]
struct Output {
    name: [u16; 32],
    identity: String,
    primary: bool,
    bounds: Rect,
    size: Size,
    bits: u32,
    flags: u32,
    orientation: u32,
}

// Compare every output, including modes, so a second settings app or a hot
// unplug during the modal prompt takes precedence over both commit and undo.
unsafe fn snapshot() -> Option<Vec<Output>> {
    for attempt in 0..5 {
        if attempt != 0 {
            std::thread::sleep(Duration::from_millis(80));
        }
        if let Some(outputs) = read_snapshot().filter(|list| !list.is_empty()) {
            return Some(outputs);
        }
    }
    None
}

unsafe fn read_snapshot() -> Option<Vec<Output>> {
    let mut outputs = Vec::new();
    let list = enumerate()?;
    if !identified(&list) {
        return None;
    }
    for s in list {
        let mode = read(&s.name, ENUM_CURRENT_SETTINGS)?;
        outputs.push(Output {
            name: s.name,
            identity: s.identity,
            primary: s.primary,
            bounds: s.bounds,
            size: size(&mode),
            bits: mode.dmBitsPerPel,
            flags: mode.Anonymous2.dmDisplayFlags,
            orientation: mode.Anonymous1.Anonymous2.dmDisplayOrientation,
        });
    }
    outputs.sort_by_key(|s| s.name);
    Some(outputs)
}

fn same_hardware(before: &[Output], after: &[Output]) -> bool {
    before.len() == after.len()
        && before
            .iter()
            .zip(after)
            .all(|(a, b)| a.name == b.name && a.identity == b.identity && a.primary == b.primary)
}

fn isolated_change(before: &[Output], after: &[Output], target: &[u16; 32]) -> bool {
    same_hardware(before, after)
        && before.iter().any(|s| s.name == *target)
        && before.iter().zip(after).all(|(a, b)| {
            a.name == *target
                || (a.size == b.size
                    && a.orientation == b.orientation
                    && a.flags == b.flags
                    && a.bits == b.bits)
        })
}

const LIMIT: Duration = Duration::from_secs(15);
fn remaining(elapsed: Duration) -> Option<u32> {
    LIMIT
        .checked_sub(elapsed)
        .filter(|d| !d.is_zero())
        .map(|d| d.as_millis().max(1) as u32)
}

pub unsafe fn preview(owner: HWND, choice: &Mode) {
    if choice.old == choice.new && choice.position.is_none() {
        return;
    }
    let Some(before) = snapshot() else {
        notice(owner, "디스플레이 상태를 확인할 수 없습니다.");
        return;
    };
    let Some(mut old) = read(&choice.name, ENUM_CURRENT_SETTINGS) else {
        return;
    };
    if choice.identity.is_empty()
        || before.iter().any(|s| s.identity.is_empty())
        || !before
            .iter()
            .any(|s| s.name == choice.name && s.identity == choice.identity)
        || size(&old) != choice.old
        || !screens()
            .iter()
            .map(|s| s.bounds)
            .eq(choice.previous.iter().copied())
    {
        notice(
            owner,
            "디스플레이 구성이 변경됐습니다. 메뉴를 다시 열어 주세요.",
        );
        return;
    }
    let bounds: Vec<_> = before.iter().map(|s| s.bounds).collect();
    let Some(index) = before.iter().position(|s| s.name == choice.name) else {
        return;
    };
    if choice.position.is_none() && !compatible(&bounds, index, choice.new.0, choice.new.1) {
        notice(
            owner,
            "화면 배치 조정이 필요합니다. Windows 디스플레이 설정을 이용하세요.",
        );
        return;
    }
    old.dmFields = DM_POSITION
        | DM_PELSWIDTH
        | DM_PELSHEIGHT
        | DM_DISPLAYFREQUENCY
        | DM_DISPLAYFLAGS
        | DM_BITSPERPEL;
    let mut new = old;
    if let Some(dest) = choice.position {
        old.dmFields = DM_POSITION | DM_PELSWIDTH | DM_PELSHEIGHT;
        new.dmFields = old.dmFields;
        new.Anonymous1.Anonymous2.dmPosition = POINTL {
            x: dest.x,
            y: dest.y,
        };
    } else {
        (new.dmPelsWidth, new.dmPelsHeight, new.dmDisplayFrequency) = choice.new;
        new.Anonymous2.dmDisplayFlags = 0;
    }
    if !change(&choice.name, &new, CDS_TEST)
        || snapshot().as_ref() != Some(&before)
        || !change(&choice.name, &new, 0)
    {
        notice(owner, "이 디스플레이 설정을 적용할 수 없습니다.");
        return;
    }
    let started = Instant::now();
    let changed =
        "디스플레이 상태가 달라져 추가 변경을 중단했습니다. Windows 디스플레이 설정을 확인하세요.";
    let Some(preview) = snapshot() else {
        notice(owner, changed);
        return;
    };
    if !isolated_change(&before, &preview, &choice.name) {
        notice(owner, changed);
        return;
    }
    let expected = choice.position.unwrap_or(Rect {
        width: choice.new.0 as i32,
        height: choice.new.1 as i32,
        ..bounds[index]
    });
    let applied = preview.iter().zip(&before).all(|(s, prior)| {
        if s.name == choice.name {
            s.size == choice.new && s.bounds == expected
        } else {
            s == prior
        }
    });
    // A driver-adjusted mode is never offered for confirmation. Restore it
    // before showing a notice, only while the observed preview still matches.
    let confirmed = applied
        && remaining(started.elapsed())
            .is_some_and(|ms| SetTimer(owner, MODE_TIMER, ms, None) != 0)
        && MessageBoxW(
            owner,
            w!("이 디스플레이 설정을 유지할까요?\n15초 후 이전 설정으로 돌아갑니다."),
            w!("Reframe"),
            MB_YESNO | MB_DEFBUTTON2 | MB_TOPMOST | MB_ICONQUESTION,
        ) == IDYES
        && remaining(started.elapsed()).is_some();
    KillTimer(owner, MODE_TIMER);
    if snapshot().as_ref() != Some(&preview) {
        notice(owner, changed);
        return;
    }
    if confirmed && change(&choice.name, &new, CDS_UPDATEREGISTRY) {
        if snapshot().as_ref() != Some(&preview) {
            notice(owner, changed);
        }
        return;
    }
    if confirmed && snapshot().as_ref() != Some(&preview) {
        notice(owner, changed);
        return;
    }
    if (preview != before && !change(&choice.name, &old, 0)) || snapshot().as_ref() != Some(&before)
    {
        notice(
            owner,
            "이전 설정을 복원하지 못했습니다. Windows 디스플레이 설정을 확인하세요.",
        );
    } else if !applied {
        notice(owner, "요청한 설정과 달라 이전 설정으로 돌아갔습니다.");
    } else if confirmed {
        notice(owner, "설정을 저장하지 못해 이전 설정으로 돌아갔습니다.");
    }
}

pub unsafe fn available_modes(all: &[Screen]) -> usize {
    all.iter()
        .filter_map(|s| read(&s.name, ENUM_CURRENT_SETTINGS).map(|old| choices(s, old).len()))
        .sum()
}

pub fn fallback_checked(all: &[Screen]) -> bool {
    matches!(all,[s] if s.identity.is_empty())
        && layout::profile(all, true).is_some()
        && layout::profile(all, false).is_none()
        && !identified(all)
}

pub unsafe fn self_test() -> u8 {
    let Some(list) = enumerate() else {
        return 30;
    };
    let menu = CreatePopupMenu();
    if menu.is_null() {
        return 31;
    }
    let mut modes = Vec::new();
    add_menus(menu, &mut modes, &list);
    let count = GetMenuItemCount(menu);
    DestroyMenu(menu);
    if count < 0 {
        return 32;
    }
    if list.is_empty() {
        return 2;
    }
    if count as usize != list.len() {
        return 34;
    }
    if !identified(&list) {
        if !modes.is_empty() || layout::profile(&list, false).is_some() {
            return 36;
        }
        if list.len() == 1
            && list[0].physical_count <= 1
            && list[0].identity.is_empty()
            && !fallback_checked(&list)
        {
            return 37;
        }
        return if list.iter().all(|s| s.physical_count == 0) {
            3
        } else {
            7
        };
    }
    if list
        .iter()
        .any(|s| read(&s.name, ENUM_CURRENT_SETTINGS).is_none())
    {
        return 33;
    }
    if modes.is_empty() {
        return 35;
    }
    0
}

#[test]
fn arrangement_edges() {
    let r = Rect {
        x: 0,
        y: 0,
        width: 1920,
        height: 1080,
    };
    let vertical = Rect {
        width: 1080,
        height: 1920,
        ..r
    };
    for (_, dest) in adjacent(vertical, r) {
        assert!(connected(&[dest, r]));
    }
    assert!(!connected(&[r, r]));
    assert!(!connected(&[
        r,
        Rect {
            x: 1920,
            y: 1080,
            ..r
        }
    ]));
    assert!(!connected(&[r, Rect { x: 1921, ..r }]));
    assert!(connected(&[
        r,
        Rect { x: 3840, ..r },
        Rect { x: 1920, ..r }
    ]));
}

#[test]
fn changes_during_confirmation_invalidate_the_preview() {
    let make = || Output {
        name: [1; 32],
        identity: "monitor-a".to_string(),
        primary: true,
        bounds: Rect {
            x: 0,
            y: 0,
            width: 1920,
            height: 1080,
        },
        size: (1920, 1080, 60),
        bits: 32,
        flags: 0,
        orientation: 0,
    };
    let preview = [make()];
    let mut external = [make()];
    external[0].size.2 = 120;
    assert!(same_hardware(&preview, &external));
    assert!(preview != external);
    assert!(isolated_change(&preview, &external, &[1; 32]));
    let mut neighbor = make();
    neighbor.name = [2; 32];
    let mut other = make();
    other.name = [2; 32];
    other.size.2 = 90;
    assert!(!isolated_change(
        &[make(), neighbor],
        &[make(), other],
        &[1; 32]
    ));
    external[0].identity = "monitor-b".to_string();
    assert!(!same_hardware(&preview, &external));
    assert!(!same_hardware(&preview, &[]));
    let mut moved = [make()];
    moved[0].bounds.x = -1920;
    assert!(preview != moved);
}

#[test]
fn unknown_single_output_is_manual_only_and_separate() {
    let rect = Rect {
        x: 0,
        y: 0,
        width: 1920,
        height: 1200,
    };
    let output = Screen {
        handle: null_mut(),
        work: rect,
        bounds: rect,
        identity: String::new(),
        physical_count: 0,
        name: [1; 32],
        label: String::new(),
        primary: true,
    };
    let mut list = [output.clone()];
    assert!(fallback_checked(&list));
    let manual = layout::profile(&list, true);
    assert!(manual.is_some());
    list[0].work.height -= 1;
    assert_ne!(manual, layout::profile(&list, true));
    list[0] = output.clone();
    list[0].name[0] = 2;
    assert_ne!(manual, layout::profile(&list, true));
    list[0] = output.clone();
    list[0].bounds.width -= 1;
    assert_ne!(manual, layout::profile(&list, true));
    list[0] = output.clone();
    list[0].identity = "monitor-a".into();
    list[0].physical_count = 1;
    assert_ne!(manual, layout::profile(&list, true));
    assert!(layout::profile(&list, false).is_some());
    let mixed = [output, list[0].clone()];
    assert!(!identified(&mixed));
    assert!(layout::profile(&mixed, true).is_none());
    assert!(layout::profile(&mixed, false).is_none());
}

#[test]
fn delayed_timer_cannot_extend_confirmation() {
    assert_eq!(remaining(Duration::ZERO), Some(15000));
    assert_eq!(remaining(Duration::from_millis(14999)), Some(1));
    assert_eq!(remaining(Duration::from_secs(15)), None);
    assert_eq!(remaining(Duration::from_secs(16)), None);
}

#[test]
fn cloned_or_duplicate_outputs_are_ambiguous() {
    let r = Rect {
        x: 0,
        y: 0,
        width: 1920,
        height: 1080,
    };
    let mut s = Screen {
        handle: null_mut(),
        work: r,
        bounds: r,
        identity: "A".into(),
        physical_count: 2,
        name: [1; 32],
        label: String::new(),
        primary: true,
    };
    assert!(!identified(&[s.clone()]));
    assert!(layout::profile(&[s.clone()], false).is_none());
    s.physical_count = 1;
    let mut other = s.clone();
    other.name = [2; 32];
    other.identity = "a".into();
    assert!(!identified(&[s.clone(), other.clone()]));
    other.identity.clear();
    assert!(!identified(&[s.clone(), other.clone()]));
    other.identity = "B".into();
    assert!(identified(&[s, other]));
}

#[test]
fn resolution_preserves_other_origins() {
    let a = Rect {
        x: 0,
        y: 0,
        width: 1920,
        height: 1080,
    };
    let b = Rect { x: 1920, ..a };
    assert!(!compatible(&[a, b], 0, 2560, 1440));
    assert!(!compatible(&[a, b], 0, 1280, 720));
    assert!(compatible(&[a, b], 1, 1280, 720));
}
