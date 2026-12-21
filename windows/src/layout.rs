use super::*;
use std::{
    collections::hash_map::DefaultHasher,
    fs,
    hash::{Hash, Hasher},
    path::PathBuf,
};

fn hash(value: impl Hash) -> u64 {
    let mut h = DefaultHasher::new();
    value.hash(&mut h);
    h.finish()
}

fn file(name: &str) -> Option<PathBuf> {
    let root = PathBuf::from(std::env::var_os("LOCALAPPDATA")?).join("Reframe");
    root.is_absolute().then(|| root.join(name))
}

fn write(name: &str, text: &str) -> Option<()> {
    let path = file(name)?;
    fs::create_dir_all(path.parent()?).ok()?;
    let temp = path.with_extension("pending");
    fs::write(&temp, text).ok()?;
    fs::rename(temp, path).ok()
}

pub fn enabled() -> bool {
    file("automatic")
        .and_then(|p| fs::read_to_string(p).ok())
        .as_deref()
        == Some("1")
}

pub unsafe fn toggle(owner: HWND) {
    if write("automatic", if enabled() { "0" } else { "1" }).is_none() {
        notice(owner, "자동 복원 설정을 저장하지 못했습니다.");
    }
}

// Debounce by the actual hardware set. Resolution previews and rollbacks
// also broadcast WM_DISPLAYCHANGE but must never move unrelated windows.
pub unsafe fn hardware_changed() -> bool {
    thread_local! {
        static PREVIOUS: Cell<Option<u64>> = const {Cell::new(None)};
    }
    let list = display::screens();
    if !display::identified(&list) {
        return false;
    }
    let mut ids: Vec<_> = list.iter().map(|s| &s.identity).collect();
    ids.sort_unstable();
    let current = hash(ids);
    PREVIOUS
        .replace(Some(current))
        .is_some_and(|old| old != current)
}

pub fn profile(screens: &[display::Screen], manual: bool) -> Option<String> {
    if let [screen] = screens {
        if manual && screen.physical_count <= 1 && screen.identity.is_empty() && screen.name[0] != 0
        {
            let r = screen.work;
            let b = screen.bounds;
            let key = (screen.name, r.x, r.y, r.width, r.height, b.width, b.height);
            return Some(format!("layout-logical-v1-{:016x}.txt", hash(key)));
        }
    }
    if !display::identified(screens) {
        return None;
    }
    let key: Vec<_> = screens
        .iter()
        .map(|s| {
            let r = s.work;
            (&s.identity, r.x, r.y, r.width, r.height)
        })
        .collect();
    Some(format!("layout-v1-{:016x}.txt", hash(key)))
}

#[derive(PartialEq, Eq, Clone, Copy)]
struct Entry {
    app: u64,
    id: u64,
    rect: Rect,
}

impl Entry {
    fn encode(&self) -> String {
        let r = self.rect;
        format!(
            "{} {} {} {} {} {}\n",
            self.app, self.id, r.x, r.y, r.width, r.height
        )
    }

    fn parse(line: &str) -> Option<Self> {
        let mut v = line.split_ascii_whitespace();
        let app = v.next()?.parse().ok()?;
        let id = v.next()?.parse().ok()?;
        let rect = Rect {
            x: v.next()?.parse().ok()?,
            y: v.next()?.parse().ok()?,
            width: v.next()?.parse().ok()?,
            height: v.next()?.parse().ok()?,
        };
        if v.next().is_some()
            || !(1..=100000).contains(&rect.width)
            || !(1..=100000).contains(&rect.height)
            || rect.x.unsigned_abs() > 1000000
            || rect.y.unsigned_abs() > 1000000
        {
            return None;
        }
        Some(Self { app, id, rect })
    }
}

struct Live {
    hwnd: HWND,
    entry: Entry,
}

pub unsafe fn identity(h: HWND) -> Option<(u64, u64)> {
    if !tiles::eligible(h) {
        return None;
    }
    let pid = tiles::pid(h);
    let process = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, 0, pid);
    if process.is_null() {
        return None;
    }
    let mut path = [0u16; 2048];
    let mut len = path.len() as u32;
    let ok = QueryFullProcessImageNameW(process, 0, path.as_mut_ptr(), &mut len);
    CloseHandle(process);
    let mut class = [0u16; 256];
    let n = GetClassNameW(h, class.as_mut_ptr(), class.len() as i32);
    if ok == 0 || n <= 0 {
        return None;
    }
    let app = hash((&path[..len as usize], &class[..n as usize]));
    Some((app, hash((h as usize, pid))))
}
unsafe fn identify(h: HWND) -> Option<Entry> {
    if IsZoomed(h) != 0 {
        return None;
    }
    let (app, id) = identity(h)?;
    Some(Entry {
        app,
        id,
        rect: tiles::current(h)?,
    })
}

unsafe extern "system" fn collect(h: HWND, data: LPARAM) -> i32 {
    if let Some(entry) = identify(h) {
        (*(data as *mut Vec<Live>)).push(Live { hwnd: h, entry });
    }
    1
}

unsafe fn windows() -> Vec<Live> {
    let mut list: Vec<Live> = Vec::new();
    if EnumWindows(Some(collect), (&mut list as *mut Vec<Live>) as isize) == 0 {
        return Vec::new();
    }
    list
}

pub unsafe fn save(owner: HWND) {
    let screens = display::screens();
    let Some(name) = profile(&screens, true) else {
        notice(owner, "모니터를 식별할 수 없어 저장하지 않았습니다.");
        return;
    };
    let mut text = String::new();
    let mut count = 0;
    for window in windows() {
        if screens.iter().any(|s| s.intersects(window.entry.rect)) {
            text.push_str(&window.entry.encode());
            count += 1;
        }
    }
    if count == 0 {
        notice(owner, "저장할 일반 창이 없습니다.");
        return;
    }
    if file(&name).is_some_and(|p| p.exists())
        && MessageBoxW(
            owner,
            w!("이 모니터 구성의 기존 배치를 덮어쓸까요?"),
            w!("Reframe"),
            MB_YESNO | MB_DEFBUTTON2 | MB_TOPMOST,
        ) != IDYES
    {
        return;
    }
    if screens != display::screens() {
        notice(owner, "화면 구성이 바뀌어 저장하지 않았습니다.");
        return;
    }
    if write(&name, &text).is_some() {
        notice(owner, &format!("창 {count}개의 배치를 저장했습니다."));
    } else {
        notice(owner, "창 배치를 저장하지 못했습니다.");
    }
}

// Only fall back to executable and class if both sides are unambiguous.
fn matching<'a>(entry: &Entry, saved: &[Entry], live: &'a [Live]) -> Option<&'a Live> {
    let mut same = live.iter().filter(|l| l.entry.app == entry.app);
    if let Some(exact) = same.clone().find(|l| l.entry.id == entry.id) {
        return Some(exact);
    }
    let first = same.next()?;
    (same.next().is_none() && saved.iter().filter(|s| s.app == entry.app).count() == 1)
        .then_some(first)
}

fn guarded_restore<T>(
    moves: impl Iterator<Item = T>,
    mut unchanged: impl FnMut() -> bool,
    mut apply: impl FnMut(T) -> bool,
) -> (usize, bool) {
    let mut count = 0;
    for item in moves {
        if !unchanged() {
            return (count, false);
        }
        if apply(item) {
            count += 1;
        }
    }
    (count, true)
}

pub unsafe fn restore(owner: Option<HWND>) {
    let screens = display::screens();
    let expected = profile(&screens, owner.is_some());
    let saved = expected
        .clone()
        .and_then(|name| file(&name))
        .and_then(|path| {
            if fs::metadata(&path).ok()?.len() > 1024 * 1024 {
                return None;
            }
            fs::read_to_string(path)
                .ok()?
                .lines()
                .map(Entry::parse)
                .collect::<Option<Vec<_>>>()
        });
    let Some(saved) = saved else {
        if let Some(h) = owner {
            notice(h, "이 모니터 구성에 저장된 배치가 없습니다.");
        }
        return;
    };
    let live = windows();
    let moves = saved.iter().filter_map(|entry| {
        let window = matching(entry, &saved, &live)?;
        (screens.iter().any(|s| s.intersects(entry.rect))
            && identify(window.hwnd).is_some_and(|e| e.app == entry.app && e.id == window.entry.id))
        .then_some((window.hwnd, entry.rect))
    });
    let (count, stable) = guarded_restore(
        moves,
        || {
            let current = display::screens();
            current == screens && profile(&current, owner.is_some()) == expected
        },
        |(h, r)| tiles::place(h, r),
    );
    if !stable {
        if let Some(h) = owner {
            notice(h, "화면 구성이 바뀌어 나머지 창 복원을 중단했습니다.");
        }
        return;
    }
    if let Some(h) = owner {
        notice(
            h,
            &format!(
                "저장한 창 {}개 중 {count}개에 복원을 요청했습니다.",
                saved.len()
            ),
        );
    }
}

pub fn self_test() -> bool {
    let e = Entry {
        app: 14,
        id: 30,
        rect: Rect {
            x: -1080,
            y: 0,
            width: 1080,
            height: 720,
        },
    };
    let a = Entry { id: 32, ..e };
    let live = [
        Live {
            hwnd: null_mut(),
            entry: a,
        },
        Live {
            hwnd: null_mut(),
            entry: e,
        },
    ];
    Entry::parse(&e.encode()) == Some(e)
        && Entry::parse("1 2 0 0 -1 43").is_none()
        && matching(&e, &[e], &live[..1]).is_some()
        && matching(&e, &[e, a], &live[..1]).is_none()
        && matching(&e, &[e, a], &live).is_some_and(|l| l.entry == e)
        && matching(&Entry { id: 2, ..e }, &[e], &live).is_none()
}

#[test]
fn layout_round_trip_and_ambiguity() {
    assert!(self_test());
}

#[test]
fn restore_stops_when_device_or_work_area_changes() {
    for changed in [("B", 1920), ("A", 1280)] {
        let mut states = [("A", 1920), changed, ("A", 1920)].into_iter();
        let mut moved = Vec::new();
        let result = guarded_restore(
            0..3,
            || states.next() == Some(("A", 1920)),
            |i| {
                moved.push(i);
                true
            },
        );
        assert_eq!(result, (1, false));
        assert_eq!(moved, [0]);
    }
}
