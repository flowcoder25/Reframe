use reframe_core::{reframe_snap, snap, Rect};

fn rect(x: i32, y: i32, width: i32, height: i32) -> Rect {
    Rect {
        x,
        y,
        width,
        height,
    }
}

#[test]
fn action_contract() {
    let work = rect(-115, -50, 101, 75);
    let window = rect(20, 30, 42, 50);
    let expected = [
        rect(-115, -50, 50, 75),
        rect(-65, -50, 51, 75),
        rect(-115, -50, 101, 37),
        rect(-115, -13, 101, 38),
        rect(-115, -50, 50, 37),
        rect(-65, -50, 51, 37),
        rect(-115, -13, 50, 38),
        rect(-65, -13, 51, 38),
        rect(-115, -50, 33, 75),
        rect(-82, -50, 34, 75),
        rect(-48, -50, 34, 75),
        rect(-115, -50, 67, 75),
        rect(-82, -50, 68, 75),
        work,
        rect(-86, -38, 42, 50),
    ];
    for (i, target) in expected.into_iter().enumerate() {
        assert_eq!(reframe_snap(work, window, i as u32 + 1), target);
    }
    assert_eq!(snap(work, rect(0, 0, 300, 200), 15), Some(work));
}

#[test]
fn neighbors_cover_every_pixel() {
    for width in (3..4097).chain([i32::MAX]) {
        let area = rect(i32::MIN, -10, width, width);
        for group in [
            &[1, 2][..],
            &[9, 10, 11],
            &[9, 13],
            &[12, 11],
            &[5, 6],
            &[7, 8],
        ] {
            let mut x = area.x;
            for &action in group {
                let cell = snap(area, area, action).unwrap();
                assert_eq!(cell.x, x);
                x += cell.width;
            }
            assert_eq!(x, area.x + width);
        }
        for (a, b) in [(3, 4), (5, 7), (6, 8)] {
            let top = snap(area, area, a).unwrap();
            let bottom = snap(area, area, b).unwrap();
            assert_eq!(top.y + top.height, bottom.y);
            assert_eq!(top.height + bottom.height, width);
        }
    }
}

#[test]
fn rejects_bad_inputs_without_panicking() {
    let good = rect(0, 0, 100, 100);
    for bad in [
        rect(i32::MAX, 0, 1, 1),
        rect(0, 1, 1, i32::MAX),
        rect(1, 2, 0, 5),
        rect(0, 0, 5, i32::MIN),
    ] {
        assert_eq!(snap(bad, good, 1), None);
        assert_eq!(snap(good, bad, 14), None);
        assert_eq!(reframe_snap(bad, good, 1), rect(0, 0, 0, 0));
    }
    for action in [0, 16, u32::MAX] {
        assert_eq!(snap(good, good, action), None);
    }
    assert_eq!(snap(rect(0, 0, 1, 1), good, 5), None);
}
