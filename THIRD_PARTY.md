# Third-party notices

Reframe's original code is released under the MIT license in LICENSE. This source tree does not contain BetterDisplay, Rectangle or PowerToys code or assets.

The native binaries link the Rust standard library. The binary distributions carry its copyright notices and license texts under `rust/` in the Windows archive and under `Contents/Resources/rust/` in the macOS bundle when the compiler documentation is installed. The Windows cross-build also includes LLVM-MinGW's notice under `llvm-mingw/`.

## Windows API bindings

The Windows build uses [windows-sys 0.61.2](https://crates.io/crates/windows-sys/0.61.2) and [windows-link 0.2.1](https://crates.io/crates/windows-link/0.2.1) from Microsoft. Their shared MIT notice follows.

MIT License

Copyright (c) Microsoft Corporation.

Permission is hereby granted, free of charge, to any person obtaining a copy
of this software and associated documentation files (the "Software"), to deal
in the Software without restriction, including without limitation the rights
to use, copy, modify, merge, publish, distribute, sublicense, and/or sell
copies of the Software, and to permit persons to whom the Software is
furnished to do so, subject to the following conditions:

The above copyright notice and this permission notice shall be included in all
copies or substantial portions of the Software.

THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY,
FITNESS FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE
AUTHORS OR COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER
LIABILITY, WHETHER IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM,
OUT OF OR IN CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE
SOFTWARE
