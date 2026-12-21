# Reframe Preview

사무실에선 외장 모니터 두 대에 창을 나눠 쓰고, 강의실에선 노트북만 쓰거나 iPad를 연결해 보세요. 화면 구성마다 창 위치를 저장하면 같은 화면이 다시 연결될 때 열려 있는 창을 배치합니다. 앱과 문서를 새로 열지는 않습니다.

macOS 메뉴 막대와 Windows 알림 영역에서 동작합니다. 창 분할 계산은 두 플랫폼이 같은 Rust 코드를 사용합니다. macOS는 SwiftUI·AppKit·CoreGraphics·Accessibility, Windows는 Rust와 Win32로 구현했습니다. 상주 웹 브라우저나 주기적인 창 전체 검색이 필요하지 않습니다.

## 지원 범위

| 기능 | macOS 14 이상 | Windows x64 프리뷰 |
| --- | --- | --- |
| 창 배치 | 여러 이름으로 저장, 화면 구성별 자동 적용 | 모니터와 작업 영역 조합당 한 개, 자동 복원은 메뉴에서 켜기 |
| 창 분할 | 메뉴와 전역 단축키 17종 | 메뉴와 전역 단축키 17종 |
| 해상도와 주사율 | macOS가 제공하는 데스크톱 모드 | 디스플레이 드라이버가 제공하는 비인터레이스 모드 |
| HiDPI | 일반 모드와 HiDPI 모드를 구분해 선택 | 모니터별 DPI를 인식하며 배율 변경은 Windows 설정에서 진행 |
| 화면 배치 | 기준 화면의 상하좌우로 이동, 주 화면 지정 | 보조 화면을 기준 화면의 상하좌우로 이동 |
| 디스플레이 설정 저장 | 이름별 프리셋, 시험 적용 후 로그아웃까지 유지 | 시험 적용 후 확인하면 Windows 설정에 저장 |

**창 배치**와 **디스플레이 설정**은 별개입니다. 모니터를 연결했을 때 자동으로 바뀌는 것은 창 배치입니다. 해상도, 배율, 주사율, 화면 위치는 직접 선택합니다. 미러링, 강제 HiDPI 생성, 사용자 정의 타이밍, DDC/CI 밝기 제어, 가상 모니터는 지원하지 않습니다.

## macOS에서 사용하기

1. 기존 Reframe을 사용 중이라면 테스트하는 동안 기존 앱을 종료하세요. 두 앱의 자동 복원이 동시에 실행될 수 있습니다. 프리뷰는 별도 앱으로, 기존 저장 파일과 로그인 항목을 변경하지 않습니다.
2. macOS ZIP의 **Reframe Preview.app**을 응용 프로그램 폴더에 놓고 엽니다. 이 개발 빌드는 로컬 서명만 되어 있으며 공증되지 않았습니다. 배포처가 불분명한 실행 파일은 열지 말고 소스에서 빌드하세요.
3. 창 제어가 필요하면 시스템 설정의 손쉬운 사용 또는 기기 제어 및 데이터 접근에서 **Reframe Preview**를 허용합니다. 기존 Reframe과 권한을 공유하지 않습니다.
4. 창을 원하는 곳에 두고 **현재 배치 저장**을 누릅니다. 예를 들어 ‘사무실’, ‘맥북 단독’, ‘강의 · iPad’를 각 화면 구성에서 한 번씩 저장하세요. iPad는 먼저 Sidecar 확장 화면으로 연결해야 합니다.
5. 같은 구성에 여러 배치가 있으면 **… → 자동 적용으로 지정**을 선택합니다. 연결 또는 분리가 안정된 뒤 약 2초 후 복원을 시도합니다. 앱을 열 때나 같은 모니터의 해상도만 변경할 때는 자동 복원을 시작하지 않습니다.

<p><img src="Docs/menu.png" width="370" alt="두 외장 화면과 MacBook의 창 배치 메뉴 예시"></p>

**디스플레이 설정**에서 화면 번호를 선택한 뒤 해상도·HiDPI·주사율을 고르세요. 보조 화면을 놓을 때는 기준 화면과 방향을 고릅니다. 화면끼리 겹치지 않고 가장자리가 이어져야 적용할 수 있습니다. 이름을 정해 설정을 저장해 두면 다음에 불러와 다시 시험할 수 있습니다. 저장된 옵션을 현재 장치에서 제공하지 않으면 적용하지 않습니다.

<p><img src="Docs/displays.png" width="534" alt="해상도, HiDPI, 주사율, 물리적 배치와 15초 시험 적용을 다루는 설정 화면 예시"></p>

**15초 시험 적용** 후 **로그아웃까지 유지**를 누르면 현재 세션에 적용합니다. 그대로 두거나 되돌리기를 누르면 이전 설정으로 복원을 시도합니다. 시험 중에 장치를 바꾸지 마세요. 연결이 끊기거나 다른 앱에서 모드를 바꾸면 기존 설정을 강제로 쓰지 않습니다. 문제가 생기면 앱을 종료하고 시스템 설정의 디스플레이를 확인하세요.

로그인 시 시작은 프리뷰에서 기본으로 켜지지 않습니다. 필요할 때 시스템 설정의 로그인 항목에 앱을 추가하거나 설치 후 다음 명령을 사용하세요.

```sh
"/Applications/Reframe Preview.app/Contents/MacOS/Reframe" --enable-login
"/Applications/Reframe Preview.app/Contents/MacOS/Reframe" --login-status
```

## Windows에서 사용하기

ZIP을 풀고 일반 사용자 권한으로 `Reframe.exe`를 실행합니다. Windows 프리뷰는 코드 서명이 없습니다. 알림 영역에서 아이콘을 눌러 **현재 창 배치 저장**, **이 구성의 창 배치 복원**, **모니터 변경 시 자동 복원**을 사용할 수 있습니다. 해상도나 작업 표시줄 위치 등으로 작업 영역이 달라졌다면 배치를 새로 저장하세요. 복원 대상이 모호한 같은 앱의 여러 창은 건너뛸 수 있습니다.

물리 모니터 ID를 읽지 못한 단일 화면에서는 논리 장치명, 화면 크기와 작업 영역으로 수동 배치만 구분합니다. 식별이 불확실하면 자동 복원과 직접 모드 전환을 중단하므로 Windows 설정에서 조정하세요.

각 화면의 하위 메뉴에서 해상도와 주사율 또는 화면 위치를 선택합니다. 해상도를 바꾸려면 다른 화면의 위치까지 조정해야 하는 경우 Windows 설정에서 진행합니다. 변경 내용을 유지하려면 15초 안에 확인하세요. 아니요를 누르거나 응답하지 않으면 이전 설정으로 복원을 시도합니다. 모니터 조합이 바뀌면 Windows 디스플레이 설정에서 확인하세요. 관리자 권한 앱, 최소화한 창, 최대화 상태의 배치 저장 등은 제한됩니다.

## 단축키

macOS는 **Control + Option + Command**, Windows는 **Ctrl + Alt**를 누른 상태에서 아래 키를 누릅니다. 현재 앱에서 크기를 바꿀 수 있는 일반 창으로 먼저 확인하세요. 다른 프로그램이 먼저 등록한 조합은 메뉴에서 단축키 표시가 생략될 수 있습니다.

| 키 | 동작 |
| --- | --- |
| ← → ↑ ↓ | 해당 방향의 절반 |
| U I J K | 왼쪽 위, 오른쪽 위, 왼쪽 아래, 오른쪽 아래 |
| D F G | 왼쪽, 가운데, 오른쪽 3분의 1 |
| E T | 왼쪽, 오른쪽 3분의 2 |
| Return 또는 Enter | 작업 영역 채우기 |
| C | 가운데 정렬 |
| N | 다음 모니터로 이동 |
| Z | 같은 창의 직전 분할 되돌리기 |

## 데이터와 한계

- macOS는 `~/Library/Application Support/Reframe Preview/layouts.json`에 배치 이름, 화면 식별 정보, 앱 ID, 창 제목의 해시와 위치 비율을 저장합니다. 화면 설정 프리셋은 앱의 UserDefaults에 보관합니다. 저장 파일에는 개인 정보가 포함될 수 있으므로 공개 이슈에 첨부하지 마세요.
- Windows는 `%LOCALAPPDATA%\Reframe`에 창 식별용 해시, 위치, 자동 복원 설정을 저장합니다. 두 플랫폼의 저장 형식은 서로 다릅니다. 계정이나 클라우드 동기화는 사용하지 않습니다.
- macOS에서는 현재 Space에서 찾을 수 있는 일반 창이 대상입니다. 전체 화면, 최소화, 앱별 최소 크기, OS 권한에 따라 이동이 제한됩니다. 창 분할은 메뉴와 단축키로 실행합니다. 드래그 스냅은 지원하지 않습니다.

## 빌드와 검증

macOS는 Swift 6 계열 도구와 macOS SDK, Rust stable과 Cargo가 필요합니다. 테스트는 실제 디스플레이 모드를 변경하지 않습니다. MacChecks는 자체 창 하나를 연결된 화면 사이에서 이동합니다. 화면 없는 환경에서는 `REFRAME_HEADLESS=1 Scripts/check-all.sh`로 실행합니다.

```sh
Scripts/check-all.sh
.build/DisplayChecks --read-only
Scripts/build.sh
```

Windows에서 Rust stable과 MSVC 빌드 도구를 사용합니다. PowerShell에서 다음 명령을 실행합니다.

```powershell
cargo test --locked --manifest-path engine/Cargo.toml
cargo test --locked --manifest-path windows/Cargo.toml
cargo build --locked --release --manifest-path windows/Cargo.toml
$test = Start-Process .\windows\target\release\reframe.exe -ArgumentList '--self-test' -Wait -PassThru
$test.ExitCode
```

자체 테스트는 숨긴 테스트 창, 분할 계산, 화면 모드 조회, 배치 데이터, 취소 타이머를 검사합니다. 실제 화면 설정이나 기존 앱 창은 건드리지 않습니다. 필요하면 쓰기 가능한 임시 폴더에서 두 옵션 `--self-test --self-test-report`를 함께 지정해 종료 코드와 화면 수 등 진단 수치를 실행 파일 옆 `reframe-check.txt`에 기록할 수 있습니다. 같은 이름의 파일은 덮어쓰지 않습니다. 종료 코드 0은 전체 성공입니다. 2~6은 출력 장치 또는 DPI 확인이 제한된 환경입니다. 7과 8은 복제 화면이나 식별이 모호한 출력이 포함된 환경입니다. CI는 2~6만 경고로 기록하며, 그 밖의 0이 아닌 값은 실패로 처리합니다.

[성능 측정과 재현 방법](Docs/performance.md) · [MIT 라이선스](LICENSE) · [외부 구성 요소 고지](THIRD_PARTY.md)

기능을 비교할 때 [BetterDisplay](https://github.com/waydabber/BetterDisplay)의 모드 관리, [Rectangle](https://rectangleapp.com/)의 단축키 분할, [FancyZones](https://learn.microsoft.com/en-us/windows/powertoys/fancyzones)의 다중 화면 사용 방식을 참고했습니다. 각 도구와 독립적으로 구현했습니다.
