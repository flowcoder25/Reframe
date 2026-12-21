use std::{env, fs, path::PathBuf};

fn main() {
    println!("cargo:rerun-if-changed=build.rs");
    if env::var("TARGET").as_deref() != Ok("x86_64-pc-windows-gnullvm") {
        return;
    }
    // Prefer LLVM-MinGW's static unwind archive over its import library so
    // the packaged .exe runs on Windows without shipping libunwind.dll.
    let linker =
        PathBuf::from(env::var_os("RUSTC_LINKER").expect("Set an absolute LLVM-MinGW linker path"));
    let root = linker
        .parent()
        .and_then(|p| p.parent())
        .expect("Expected <llvm-mingw>/bin/<linker>");
    let archive = root.join("x86_64-w64-mingw32/lib/libunwind.a");
    let out = PathBuf::from(env::var_os("OUT_DIR").unwrap());
    println!("cargo:rerun-if-changed={}", archive.display());
    fs::copy(archive, out.join("libunwind.a"))
        .expect("Expected the LLVM-MinGW static unwind library");
    println!("cargo:rustc-link-search=native={}", out.display());
}
