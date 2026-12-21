use reframe_core::{snap, Rect};
use std::io::{self, Write};
use std::time::Instant;

fn main() {
    println!("ready");
    io::stdout().flush().unwrap();
    let mut input = String::new();
    io::stdin().read_line(&mut input).unwrap();
    let n: u32 = input.trim().parse().unwrap();
    let mut sum: i64 = 0;
    let start = Instant::now();
    for i in 0..n {
        let work = Rect {
            x: ((i / 17) as i32 % 3 - 1) * 2560,
            y: -37,
            width: 1512 + (i % 1049) as i32,
            height: 943 + (i % 471) as i32,
        };
        let window = Rect {
            x: 180,
            y: 40,
            width: 720 + (i % 950) as i32,
            height: 820 + (i % 201) as i32,
        };
        let r = snap(work, window, i % 15 + 1).unwrap();
        sum += i64::from(r.x + r.y * 3 + r.width * 5 + r.height * 7);
    }
    let ns = start.elapsed().as_nanos();
    println!("{sum} {ns}");
}
