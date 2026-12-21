//! Integer window geometry in top-left desktop coordinates.

#[repr(C)]
#[derive(Debug, Copy, Clone, Eq, PartialEq)]
pub struct Rect {
    pub x: i32,
    pub y: i32,
    pub width: i32,
    pub height: i32,
}

impl Rect {
    fn valid(self) -> bool {
        self.width > 0
            && self.height > 0
            && self.x.checked_add(self.width).is_some()
            && self.y.checked_add(self.height).is_some()
    }
}

/// Action numbers are shared by both native front ends. Each partition uses
/// common edges so rounding never leaves a gap or overlap between neighbors.
pub fn snap(work: Rect, window: Rect, action: u32) -> Option<Rect> {
    if !work.valid() || !window.valid() {
        return None;
    }
    let (w, h) = (work.width, work.height);
    let (half, mid) = (w / 2, h / 2);
    let third = w / 3;
    let two = (i64::from(w) * 2 / 3) as i32;
    let (x, y, right, bottom) = match action {
        1 => (0, 0, half, h),
        2 => (half, 0, w, h),
        3 => (0, 0, w, mid),
        4 => (0, mid, w, h),
        5 => (0, 0, half, mid),
        6 => (half, 0, w, mid),
        7 => (0, mid, half, h),
        8 => (half, mid, w, h),
        9 => (0, 0, third, h),
        10 => (third, 0, two, h),
        11 => (two, 0, w, h),
        12 => (0, 0, two, h),
        13 => (third, 0, w, h),
        14 => (0, 0, w, h),
        15 => {
            let width = window.width.min(w);
            let height = window.height.min(h);
            let x = (w - width) / 2;
            let y = (h - height) / 2;
            (x, y, x + width, y + height)
        }
        _ => return None,
    };
    let result = Rect {
        x: work.x + x,
        y: work.y + y,
        width: right - x,
        height: bottom - y,
    };
    result.valid().then_some(result)
}

/// A zero-size rectangle signals an unsupported action or invalid geometry.
#[no_mangle]
pub extern "C" fn reframe_snap(work: Rect, window: Rect, action: u32) -> Rect {
    snap(work, window, action).unwrap_or(Rect {
        x: 0,
        y: 0,
        width: 0,
        height: 0,
    })
}
