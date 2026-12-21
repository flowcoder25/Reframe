# Reframe 성능 측정

측정 환경은 Apple Silicon arm64, macOS 27.0.1, Swift 6.4, Rust 1.95.0, Go 1.27.5입니다. 수치는 이 컴퓨터의 로컬 측정 결과입니다. Windows, 다른 Mac, 다른 앱의 반응 속도를 예측하는 값으로는 쓸 수 없습니다.

## 언어 선택

동일한 유효 입력을 넣어 좌표 계산 15종을 반복했습니다. Rust는 실제 `reframe_core::snap`, Go는 벤치마크용으로 같은 동작을 구현한 함수입니다. 실행 순서를 번갈아 바꿔 각각 2회 준비 후 10회 측정한 중앙값입니다. 각 실행은 300만 건을 처리했고, 두 구현의 결과 합계가 모두 39,631,122,442로 일치했습니다.

| 실행 파일 | 프로세스 생성부터 준비까지 | 입력 대기 중 물리 메모리 | 한 건 평균 계산 시간 | 파일 크기 |
| --- | ---: | ---: | ---: | ---: |
| Rust | 3.041 ms | 1.172 MiB | 4.26 ns | 358,688 B |
| Go | 3.363 ms | 3.001 MiB | 4.98 ns | 1,671,634 B |

두 구현 모두 좌표 계산 자체는 충분히 빠릅니다. 이 실험에서는 대기 메모리와 실행 파일 크기가 작은 Rust를 택했습니다. macOS에서 C ABI로 정적 링크하고 Windows에서는 같은 crate를 직접 사용합니다. Go는 비교 실험에만 사용하며 앱 빌드에 필요하지 않습니다.

준비 시간에는 Python이 프로세스를 생성하고 표준 출력에서 첫 줄을 받기까지의 비용이 포함됩니다. 계산 시간에는 입력 생성, 결과 합산도 들어갑니다. OS와 통신하는 실제 창 이동 시간은 포함하지 않습니다. 메모리는 준비된 상태에서 약 30 ms 뒤에 macOS의 `proc_pid_rusage`로 읽은 `ri_phys_footprint`입니다.

```sh
# From the source root with Python 3.9+, Rust stable, and Go 1.21+ on PATH
python3 Benchmarks/compare.py
```

## macOS 메뉴 화면

테스트 프로세스에 동일한 합성 화면 3대, 저장된 배치 1개와 창 11개를 넣었습니다. 첫 실행을 빼고 8번의 시작 시간 중앙값을 기록했습니다. 대기 상태는 별도 실행에서 2초간 안정화한 뒤 30초 동안 측정했습니다. CPU는 코어 하나를 100%로 두고 사용자·시스템 누적 시간의 차이를 측정한 값입니다.

| 테스트 조건 | 준비 시간 | 물리 메모리 | 대기 CPU |
| --- | ---: | ---: | ---: |
| 1.1 화면 생성 | 94.6 ms | 13.33 MiB | 0.002% |
| 프리뷰 화면 생성 | 103.0 ms | 14.91 MiB | 0.002% |
| 프리뷰 화면 생성 전 | 63.1 ms | 5.45 MiB | 0.003% |

첫 메뉴 표시 이후에 필요한 메모리는 늘었습니다. 이에 따라 로그인 시 SwiftUI 메뉴 화면을 미리 만들지 않고 처음 열 때 생성해 재사용합니다. 테스트는 화면을 실제 표시하지 않고 메뉴 화면을 준비합니다. 메뉴 막대 아이콘, 단축키 등록, 권한 검사, 디스플레이 설정 창, 실제 앱과의 통신을 제외하므로 **설치한 앱 전체의 메모리 또는 실행 시간으로 해석할 수 없습니다**. 0.001%p 정도의 CPU 차이도 유의미하게 해석하지 않았습니다.

```sh
mkdir -p .build/bench
cargo build --release --locked --manifest-path engine/Cargo.toml --target-dir engine/target
swiftc -swift-version 5 -parse-as-library -target "$(uname -m)-apple-macosx14.0" -D UI_CHECK -O \
    -import-objc-header engine/include/ReframeCore.h Sources/{Core,Mac,App}/*.swift \
    Benchmarks/Panel.swift engine/target/release/libreframe_core.a -o .build/bench/preview
python3 Benchmarks/panel.py .build/bench/preview
```

위 명령은 프리뷰의 두 조건을 비교합니다. 기존 1.1 소스를 별도로 보유했다면 그 소스와 같은 Panel.swift를 Rust 연결 없이 컴파일하고, `panel.py`의 첫 번째 인자로 이전 버전의 테스트 실행 파일을 넣어 비교할 수 있습니다. 1.1 소스와 사용자 배치 데이터는 프리뷰 배포본에 포함하지 않습니다.
