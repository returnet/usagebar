[English](README.md) · [한국어](README.ko.md)

# UsageBar

UsageBar는 Claude, Codex, Agy의 사용 한도가 얼마나 남았는지 백분율로 보여 주는 macOS 메뉴 막대 앱입니다. AppleScript와 AppleScriptObjC로 작성했으며 macOS 기본 도구를 사용합니다.

UsageBar는 비공식 프로젝트이며 Anthropic, OpenAI, Google과 제휴하거나 이들의 보증을 받지 않았습니다.

![다크 모드의 영어 UsageBar 메뉴](docs/images/menu-dark-en.png)
![라이트 모드의 한국어 UsageBar 메뉴](docs/images/menu-light-ko.png)

## 요구 사항

- macOS. Apple Silicon의 macOS 26.2에서 개발하고 시험했습니다. 사용하는 API는 macOS 10.14 Mojave부터 있지만 이전 버전과 Intel Mac에서는 시험하지 않았으며, 각 CLI와 앱에는 더 최신 macOS가 필요할 수 있습니다.
- 모니터링할 에이전트마다 CLI(`claude`, `codex`, `agy`)나 데스크톱 앱(Claude, ChatGPT, Antigravity) 중 하나를 설치하고 로그인하면 됩니다. UsageBar는 `/opt/homebrew/bin`, `/usr/local/bin`, `~/.local/bin`으로 시작하는 자체 PATH에서 CLI를 찾습니다. CLI가 없는 에이전트만 `/Applications`와 `~/Applications`에서 앱을 찾습니다. 둘 다 없으면 사용량 목록과 막대에서 숨겨지고 **표시할 에이전트** 체크 항목이 비활성화됩니다.

## 빌드, 설치, 실행

UsageBar에는 Xcode 프로젝트나 패키지 관리자가 없습니다. 소스는 AppleScript 파일이고, 스크립트 하나가 이를 일반 `.app` 번들로 만듭니다.

### 1. 빌드

```sh
git clone https://github.com/returnet/usagebar.git
cd usagebar
osascript build.applescript
```

[Releases](https://github.com/returnet/usagebar/releases) 페이지에서 소스 ZIP을 받아 그 폴더에서 마지막 명령만 실행해도 됩니다. Apple 개발자 계정은 필요 없습니다. 다른 사람에게는 빌드한 앱 대신 소스를 전달하세요. 공증받지 않은 앱을 내려받으면 macOS가 차단할 수 있습니다.

| 소스 | 결과물 |
| --- | --- |
| `src/UsageBar.applescript` | `build/UsageBar.app`: 상시 실행형 애플릿, 메뉴바 전용(Dock 아이콘 없음), ad-hoc 서명 |
| `src/UsageFetch.applescript` | `build/UsageBar.app/Contents/Resources/fetch.scpt`: 앱이 백그라운드에서 실행하는 수집기 |

검증한 번들을 **`~/Applications/UsageBar.app`**(사용자 전용 응용 프로그램 폴더, 관리자 권한 불필요)에 설치합니다. 해당 경로의 앱이 실행 중이면 종료를 확인한 뒤 교체하고 다시 실행합니다. 다른 폴더에 설치하려면 `osascript build.applescript "/경로/Applications"`를 실행합니다.

스크립트 편집기의 *내보내기 → 응용 프로그램*으로는 만들지 마세요. 그렇게 내보내면 수집기, 메뉴바 전용 설정, 그리고 설정이 저장되는 번들 ID가 빠집니다. `build.applescript`를 쓰세요.

### 2. 앱을 둘 위치 고르기

| 위치 | 방법 | 다시 빌드한 뒤 |
| --- | --- | --- |
| `~/Applications/UsageBar.app` (기본) | 할 일 없음. 빌드가 여기에 설치합니다. | 자동으로 교체됨 |
| `/Applications/UsageBar.app`에 링크 (공용 응용 프로그램 폴더에 두고 싶을 때 권장) | `sudo ln -s ~/Applications/UsageBar.app /Applications/UsageBar.app` | 링크가 새 빌드를 그대로 가리킴 |
| `/Applications/UsageBar.app`에 복사 | UsageBar를 종료하고 Finder에서 `build/UsageBar.app`을 **응용 프로그램**으로 끌어다 놓거나 `sudo ditto build/UsageBar.app /Applications/UsageBar.app` 실행. 사본이 하나만 남도록 `~/Applications/UsageBar.app`은 지웁니다. | 빌드할 때마다 다시 복사 |

설치한 앱을 실행하세요. 프로젝트가 `~/Documents` 아래에 있으면 `build/`에서 앱을 실행할 때 macOS가 문서 폴더 접근 권한을 물을 수 있습니다. 다시 빌드할 때마다 `build/UsageBar.app`도 교체됩니다. 링크는 위 표와 같이 설치한 앱을 가리키도록 설정하세요.

앱은 내 Mac에서 직접 빌드·서명되므로 Gatekeeper 격리 대상이 아닙니다. `sudo`는 macOS가 `/Applications`에 쓰기를 거부할 때만 필요합니다.

### 3. 실행

```sh
open ~/Applications/UsageBar.app
```

Finder에서 더블클릭하거나 Spotlight로 실행해도 됩니다. 메뉴바에 아이콘이 생기고 Dock 아이콘이나 창은 없습니다. 종료는 메뉴의 **UsageBar 종료**(⌘Q)로 합니다. 재실행 없이 7일 동안 켜져 있으면 메뉴가 닫혀 있고 조회 중이 아닐 때 스스로 다시 실행됩니다.

### 4. 로그인 시 자동 실행

**시스템 설정:** **시스템 설정 → 일반 → 로그인 항목**(일부 버전에서는 **로그인 항목 및 확장 프로그램**)에서 **로그인 시 열기** 아래 **+**를 누르고, 홈 폴더의 **응용 프로그램** 폴더에서 `UsageBar.app`을 고릅니다. Mojave에서는 **시스템 환경설정 → 사용자 및 그룹 → 로그인 항목**을 이용합니다.

**터미널:**

```sh
# 등록 (처음 한 번 터미널이 System Events를 제어하도록 허용할지 묻습니다)
osascript -e "tell application \"System Events\" to make login item at end with properties {path:\"$HOME/Applications/UsageBar.app\", hidden:false}"
# 확인
osascript -e 'tell application "System Events" to get the name of every login item'
# 해제
osascript -e 'tell application "System Events" to delete login item "UsageBar"'
```

로그인 항목에는 `build/`가 아니라 실제 앱 경로(`~/Applications/UsageBar.app`, 복사본을 쓴다면 `/Applications/UsageBar.app`)를 등록합니다. 다시 빌드해도 같은 경로에 설치되므로 로그인 항목을 다시 등록할 필요는 없습니다.

### 5. 업데이트

소스를 받거나 고친 뒤 `osascript build.applescript`를 다시 실행합니다. `/Applications`에 복사본을 두었다면 그 뒤에 다시 복사합니다.

### 6. 제거

1. **UsageBar 종료**를 고르고 로그인 항목에서 뺍니다.
2. `~/Applications/UsageBar.app`을 휴지통으로 옮깁니다. `/Applications/UsageBar.app`(링크 또는 사본)과 `build/`가 있으면 함께 지웁니다.
3. 설정과 캐시를 지웁니다.

```sh
defaults delete local.usagebar.UsageBar
rm -rf ~/Library/Caches/UsageBar
```

UsageBar만을 위해 Claude 상태 표시줄을 설정했다면 그 설정도 지우고, 스크립트와 `~/.cache/claude-usage/rate_limits.json` 스냅샷을 삭제합니다.

## 메뉴 읽기

**100%**는 해당 기간의 한도를 아직 쓰지 않았다는 뜻입니다. 막대의 채워진 부분은 남은 비율이고, 페이스 눈금은 기간 전체에 걸쳐 한도를 균등하게 썼을 때 남아 있을 비율입니다. 잔량이 15% 이하이거나 페이스 눈금보다 낮으면 **여유 적음**으로 표시됩니다. 5% 이하에서는 **거의 소진**이 우선합니다.

상단 요약에는 전체 또는 대표 에이전트(메뉴 맨 위 에이전트)에서 가장 적게 남은 한도가 표시됩니다. 상단 요약과 모든 아이콘은 에이전트별로 가장 긴 기간만 비교합니다. 예를 들어 5시간 한도와 주간 한도가 함께 있으면 주간 한도를 사용합니다. Agy는 상단 요약과 아이콘에 Gemini 한도만 사용하며, 별도로 관리되는 Claude / GPT 한도는 아래 행에 표시합니다. 요약 아래에는 모든 기간의 잔량과 리셋 시간이 나옵니다. 스냅샷 경과 시간과 리셋까지 남은 시간은 현재 시각을 기준으로 계산합니다. 각 에이전트의 첫 한도 행에서 스냅샷 경과 시간을 알 수 없거나 10분을 넘으면 비용 아래에 표시됩니다. 하단에는 마지막 캐시 갱신 시각, 캐시 상태, 조회 진행 여부나 실패가 표시됩니다.

![컬러와 흑백으로 표시한 네 가지 아이콘 스타일](docs/images/icons.png)

메뉴 아래쪽에는 **새로 고침**, **설정**, **UsageBar 종료**가 있습니다. 옵션은 모두 **설정** 안에 있습니다.

- **표시 설정**에서 메뉴바 아이콘을 세로 막대, 가로 막대, **최저 %**, **대표 에이전트 %** 중에서 고를 수 있습니다. 막대는 메뉴 순서대로 놓이며 각각 해당 에이전트에서 가장 적게 남은 한도를 나타냅니다. 백분율 모드에서는 전체 또는 대표 에이전트(메뉴 맨 위 에이전트)에서 가장 적게 남은 한도를 표시합니다. **컬러 아이콘**을 켜거나 꺼서 컬러와 흑백을 전환합니다.
- 같은 하위 메뉴의 **표시할 에이전트**에서 에이전트마다 체크를 켜고 끌 수 있습니다. 메뉴가 닫히지 않아 여러 개를 한 번에 바꿀 수 있습니다. 체크한 에이전트만 메뉴와 아이콘에 나오고, 조회도 그 에이전트만 합니다.
- 에이전트 순서를 바꾸려면 메뉴를 열고 에이전트 영역을 1.2초 동안 누르고 있다가, 반투명한 영역이 떠올라 커서를 따라오면 위아래로 끕니다. 놓으면 순서가 저장됩니다.
- **컬러 아이콘** 아래의 **페이스 대비 표시**는 기본적으로 꺼져 있으며 두 백분율 모드에서 사용할 수 있습니다. 실제 잔량에서 예상 잔량을 뺀 값 중 최솟값을 표시합니다. **+12%p**는 페이스보다 12%p 여유, **−8%p**는 8%p 초과 사용, **0%p**는 페이스와 같다는 뜻입니다. 아이콘이 비교하는 최장 기간 모두에서 페이스를 알 수 없으면 실제 잔량을 표시합니다. 상단 요약은 아이콘과 같은 에이전트를 따르되 항상 실제 잔량을 표시하고, 그 기간에 페이스가 있으면 **남음** 위에 페이스 대비 값을 작게 +/−로 표시합니다.
- **사용금액 분석**은 기본적으로 켜져 있습니다. 끄면 금액과 배수를 숨기고 이를 위한 로그 스캔도 멈춥니다. 요금제 배지와 한도는 그대로 표시합니다. 다시 켜면 바로 조회합니다.
- **Claude 리셋 후 5시간 창 자동 시작**은 기본적으로 꺼져 있습니다. 켜면 Claude의 5시간 창이 끝날 때마다 아주 작은 프롬프트 하나(`hi`, Haiku, low effort, 사고·도구·사용자 설정 끔)를 보내 다음 창을 바로 시작합니다. 프롬프트를 보내고 한도를 쓰는 유일한 기능입니다. 화면이 잠겨 있거나 디스플레이가 꺼져 있어도 동작하지만 Mac이 잠자기 중이면 동작하지 않습니다. 실시간 한도 조회가 돼야 하며, 주간 한도를 다 썼거나 Claude를 숨겼으면 보내지 않습니다. 실패하면 15분 뒤 다시 시도합니다.
- **재조회 간격**은 절반부터 두 배까지 10단계(0.5, 0.6, 0.7, 0.8, 0.9, 1, 1.25, 1.5, 1.75, 2배)로 조절합니다. 아래의 두 자동 조회 간격을 30/150초에서 120/600초까지 함께 바꿉니다. 긴 눈금이 기본값인 60/300초입니다. 바꾸면 바로 적용됩니다.
- **언어**에서 **자동 (시스템)**, **English**, **한국어**를 고를 수 있습니다. 자동 모드에서는 시스템의 첫 번째 선호 언어가 한국어(`ko`, `ko-KR` 등)이면 한국어를, 그 외에는 영어를 사용합니다.

**새로 고침**(⌘R)은 즉시 조회를 요청합니다. **UsageBar 종료**는 앱을 종료합니다.

UsageBar는 실행할 때 백그라운드 조회가 가능한지 확인합니다. 기본 설정에서는 마지막 조회 시도 후 300초가 지났는지 평소에는 10초마다, 메뉴가 열려 있을 때는 1초마다 확인합니다. 메뉴를 열면 마지막 조회 시도로부터 60초가 지난 경우에 다시 조회합니다. 수동 새로 고침에는 이 대기 시간이 적용되지 않습니다. 조회 중에 다시 요청하면 진행 중인 조회를 그대로 사용합니다. 디스플레이가 잠들었거나 화면 보호기가 켜져 있거나 화면이 잠겼거나 세션이 비활성 상태일 때는 백그라운드 조회가 일시 중지됩니다.

### 요금제와 비용

**Claude [Pro] $138.21 / $3.10 x44.5**에서 앞 금액은 기록된 토큰을 표준 API 요금으로 환산한 추정액입니다. 뒤 금액은 1주 구독료에 주간 쿼터 사용률과 시간 경과율(페이스) 중 큰 값을 곱한 금액입니다. 페이스보다 덜 쓰면 지나간 시간만큼 비용이 잡혀 배수가 낮아지고, 페이스 이상으로 쓰면 실제로 쓴 쿼터의 효율이 표시됩니다. 두 금액 모두 현재 주간 한도 기간의 시작부터 마지막 조회 시각까지 계산합니다. Agy는 Gemini 주간 한도를 기준으로 Gemini 모델 사용량만 계산하며, Agy의 Claude / GPT 사용량은 제외합니다. 주간 한도가 없거나 리셋 시각을 모르거나 이미 지났으면 최근 7일을 사용하고 배수는 숨깁니다. 금액에 마우스를 올리면 설명이, 줄여 표시한 배지에 올리면 요금제 전체 이름이 나옵니다.

배수는 반올림 전 API 추정액을 구독료로 나눈 뒤 소수점 둘째 자리부터 버려 표시합니다. 배수에만 색을 입힙니다. 1배 미만은 빨간색이며 0.96배는 **x0.9**로 표시합니다. 1배 이상은 초록색입니다. 최솟값이 1배 미만이면 실제로는 1배 이상일 수 있어 회색으로 표시합니다. 반올림 전 주간 잔량이 98% 이상이거나, 계산 중이거나, 한쪽 금액을 알 수 없거나, 구독료가 0이면 배수를 숨깁니다. 숫자가 메뉴 폭에 들어가지 않으면 10,000 이상인 값을 **$1.23M**처럼 줄여 표시합니다. 마우스를 올리면 전체 숫자가 나옵니다.

이 Mac에 기록된 사용량으로 추정하므로 다른 기기 사용량, 세금과 할인은 반영하지 않습니다. Codex 한도를 다 쓴 뒤 크레딧으로 처리된 요청은 API 추정액에서 제외합니다. **≥**는 일부 모델의 단가나 사용 기록을 확인할 수 없어 표시 금액 이상이라는 뜻입니다. 배수를 알 수 없는 Max나 Ultra처럼 가격이 불분명하면 **–**가 표시됩니다. **계산 중…**이면 다음 조회 때 이어서 계산합니다.

월 구독료를 평균 한 달(365.25 / 12일)로 나눠 계산합니다.

| 에이전트 | 기본 월 요금 |
| --- | --- |
| Claude | Pro $20 · Max 5x $100 · Max 20x $200 |
| Codex | Plus $20 · Pro 100(`prolite`) $100 · Pro(`pro`) $200 |
| Agy | Google AI Plus $4.99 · Pro $19.99 · Ultra 5x $99.99 · Ultra 20x $199.99 |

원하는 항목의 월 요금을 달러로 지정하고 새로 고침하세요. 해당 키를 삭제하면 자동 가격으로 돌아갑니다.

```sh
defaults write local.usagebar.UsageBar claudeMonthlyUSD -float 20
defaults write local.usagebar.UsageBar codexMonthlyUSD -float 100
defaults write local.usagebar.UsageBar agyMonthlyUSD -float 19.99
defaults delete local.usagebar.UsageBar agyMonthlyUSD
```

## 데이터 출처

### Claude

UsageBar는 사용자 설정을 끈 상태로 `claude -p /usage`를 실행해 구조화된 결과를 읽습니다. 로컬 명령이라 프롬프트를 보내거나 토큰을 쓰지 않으며, 터미널, 데스크톱 앱, 다른 기기의 사용량이 모두 반영됩니다. (위의 자동 시작 설정을 켠 경우만 예외로 프롬프트를 보냅니다.)

실패하면 마지막 정상 결과와 선택 사항인 `~/.cache/claude-usage/rate_limits.json` 스냅샷 중 더 최신인 값을 사용합니다. 스냅샷은 터미널 세션에서만 갱신되므로 데스크톱 앱을 쓰는 동안에는 오래된 값이 됩니다. Claude Code의 `statusLine` 명령은 표준 입력으로 받은 JSON에서 이 파일을 만들 수 있습니다. 스냅샷 최상위에는 `captured_at` 타임스탬프와 `rate_limits` 객체가 필요합니다. 두 한도 기간 중 하나가 없어도 됩니다. 포함된 기간에는 숫자형 `used_percentage`가 필요합니다. `resets_at`이 없거나 null이면 리셋 시간을 알 수 없는 것으로 처리합니다. 타임스탬프는 Unix epoch 초 단위입니다. 아래는 가상 데이터 예시입니다. [Claude Code 상태 표시줄 레퍼런스](https://code.claude.com/docs/en/statusline)

```json
{
  "captured_at": 1893456000,
  "rate_limits": {
    "five_hour": { "used_percentage": 0, "resets_at": 1893474000 },
    "seven_day": { "used_percentage": 0, "resets_at": null }
  }
}
```

`/usr/bin/jq`가 있는 macOS에서는 아래 예시를 `~/.claude/usagebar-statusline.sh`에 저장합니다. 지원되는 기간이 하나 이상 있을 때만 스냅샷을 갱신합니다. UsageBar 자체에는 `jq`가 필요하지 않습니다.

```sh
#!/bin/sh
set -eu
dir="$HOME/.cache/claude-usage"
mkdir -p "$dir"
tmp=$(mktemp "$dir/rate_limits.XXXXXX")
trap 'rm -f "$tmp"' EXIT
if /usr/bin/jq -ce '
  (.rate_limits // {} | {five_hour, seven_day} | with_entries(select(.value != null))) as $limits
  | select($limits != {})
  | {captured_at: (now | floor), rate_limits: $limits}
' >"$tmp"; then
  mv -f "$tmp" "$dir/rate_limits.json"
fi
```

아래 설정을 `~/.claude/settings.json`에 병합합니다. 이미 상태 표시줄을 사용 중이라면 기존 명령에 스냅샷 기록 부분을 통합하고, 스냅샷 기록과 기존 상태 표시줄 양쪽에 원본 JSON 입력을 전달합니다. Claude Code에서 프롬프트를 보내 한도 데이터를 받은 뒤 UsageBar에서 새로 고침합니다. [Claude Code 상태 표시줄 설정](https://code.claude.com/docs/en/statusline)

```json
{
  "statusLine": {
    "type": "command",
    "command": "/bin/sh ~/.claude/usagebar-statusline.sh"
  }
}
```

### 데스크톱 앱만 쓰는 경우

CLI가 없는 에이전트는 데스크톱 앱에서 읽습니다. 둘을 함께 읽지는 않습니다.

- **ChatGPT**: 앱에 내장된 `codex`를 실행합니다. 결과는 CLI와 같습니다.
- **Antigravity**: 앱에 내장된 서버를 2초쯤 띄워 한도와 요금제를 조회한 뒤 종료합니다. 앱을 열어 둘 필요는 없지만 로그인은 되어 있어야 합니다. 임시 서버의 파일은 앱 데이터와 분리해 UsageBar 캐시 폴더에 둡니다.
- **Claude**: 앱에 내장된 Claude Code가 따로 로그인되어 있으면 그것을 실행합니다. 앱은 자체 세션에서만 내장 Claude Code를 로그인시키므로 보통은 로그인되어 있지 않습니다. 이때는 앱이 `~/Library/Application Support/Claude/plan-usage-history.json`에 저장한 사용량 기록을 읽습니다. 이 기록은 앱을 시작할 때처럼 앱이 직접 사용량을 확인할 때만 추가됩니다. 그래서 메뉴에 값의 경과 시간이 표시되고 리셋 시간과 요금제 이름은 나오지 않습니다. 마지막 기록이 5시간을 넘으면 5시간 행은 숨깁니다. 실시간 값이 필요하면 Claude Code CLI를 설치하고 한 번 로그인하세요.

### Codex와 Agy

- **Codex**는 `codex app-server`에 `account/rateLimits/read`를 요청합니다. 실시간 조회에서 쓸 수 있는 응답이나 기간 행을 얻지 못하면, 가장 최근에 수정된 `~/.codex/sessions/*/*/*/rollout-*.jsonl` 로그 다섯 개의 끝부분에서 기록 시각과 한도 값을 읽을 수 있는 완전한 `token_count` 행 중 가장 최근 것을 사용합니다.
- **Agy**는 `agy usage`(없는 버전에서는 `agy -p /usage`)를 실행합니다. 탭으로 구분된 출력에서 **Gemini**와 **Claude / GPT**의 5시간 및 주간 잔량 백분율과, 제공되는 경우 리셋 시간을 읽습니다. 잔량을 해석할 수 없으면 해당 기간에만 사용량 오류를 표시합니다. 주간 한도를 다 쓰면 Agy가 5시간 한도를 `disabled`로 알리는데, 이때는 0%와 오류를 함께 표시합니다. 리셋 시간만 읽지 못하면 잔량은 그대로 표시합니다.

## 개인정보 및 권한

UsageBar는 직접 네트워크 요청을 보내지 않습니다. 인증과 네트워크 통신은 실행한 CLI와 앱 구성 요소가 처리합니다. 임시 Antigravity 서버와는 이 Mac 안에서만, 실행할 때마다 새로 만든 임의 토큰으로 통신합니다. UsageBar에는 손쉬운 사용이나 화면 기록 권한이 필요하지 않습니다. Agy CLI는 데스크탑, 문서, 다운로드, iCloud Drive와 다른 클라우드 폴더에 접근하지 못하게 막고 실행합니다. Agy가 스킬을 찾는 위치가 이런 폴더로 연결되어 있으면 macOS가 UsageBar의 접근을 허용할지 묻기 때문입니다.

수집기는 Claude 스냅샷이나 앱의 사용량 기록을 읽고, 로컬 Claude 프로젝트 로그와 Codex 롤아웃 로그, 읽기 전용으로 연 Agy 대화 DB에서 사용량을 계산합니다. 요금제는 `claude auth status --json`, Codex 한도 정보, Agy 상태 표시줄에서 가져옵니다. Agy는 하루에 한 번까지 전용 빈 폴더에서 실행하며 키 입력을 보내지 않습니다. 상태 표시줄 명령이 메모리에서 계정 정보를 걸러 내고 검증된 요금제 이름만 임시 파일에 씁니다. UsageBar는 인증 파일이나 키체인을 직접 열지 않습니다.

`~/Library/Caches/UsageBar/`에는 한도와 비용을 담은 `usage.json`, 마지막 Agy 요금제와 조회 시각, 임시 Antigravity 서버의 파일, 스캔 진행 정보, 중복 조회 방지용 잠금 파일이 있습니다. 스캔 캐시에는 로컬 경로, 시각, 식별자, 해시, 읽은 위치와 토큰 수를 저장합니다. 대화 내용이나 계정 정보는 저장하지 않습니다. 환경설정 도메인은 `local.usagebar.UsageBar`입니다. 선택 사항인 Claude 상태 표시줄은 별도로 스냅샷을 기록합니다.

## 문제 해결

| 메뉴 문구 또는 증상 | 의미와 확인할 사항 |
| --- | --- |
| **설치되지 않음**, 또는 에이전트가 숨겨지고 체크 항목이 비활성화됨 | UsageBar의 PATH에서 CLI를 찾지 못했고 데스크톱 앱도 없습니다. 설치 위치를 확인한 뒤 새로 고침하세요. 이 상태는 보통 에이전트와 함께 숨겨집니다. |
| **스냅샷 없음** | `claude -p /usage`에서 한도를 얻지 못했고 스냅샷 파일도 없습니다. 터미널에서 이 명령이 동작하는지 확인하세요. 스냅샷을 쓴다면 상태 표시줄 명령 설정을 확인하고 Claude Code에서 프롬프트를 보내세요. |
| **스냅샷을 읽을 수 없음** | 스냅샷은 읽을 수 있는 1 MiB 이하의 UTF-8 JSON 파일이어야 하며, 숫자형 `captured_at`과 `rate_limits` 객체가 필요합니다. JSON과 최상위 필드를 예시와 비교하세요. |
| **앱에 로그인하세요** | Antigravity 앱이 로그아웃된 상태입니다. 앱을 열어 로그인한 뒤 새로 고침하세요. |
| **데이터 없음** | Claude에 지원되는 한도 기간이 없거나, Claude 앱이 아직 사용량을 저장하지 않았거나, Codex가 실시간 조회와 로그에서 기간 정보를 찾지 못했습니다. CLI 설정을 확인한 뒤 사용량이 기록되는 세션에서 다시 시도하세요. |
| **시간 초과** | Agy 명령이 제한 시간 안에 끝나지 않았습니다. 터미널에서 `agy -p /usage`가 완료되는지 확인하세요. Codex는 실시간 조회 시간이 초과되면 로그를 찾아보고, 데이터가 없으면 **데이터 없음**을 표시할 수 있습니다. |
| **agy 오류 (n)** | Agy가 오류로 종료되었습니다. 괄호 안 숫자는 종료 상태입니다. `agy -p /usage`를 실행해 출력을 확인하세요. |
| **출력을 해석할 수 없음** | Agy 출력에서 인식할 수 있는 한도 행이 없었습니다. 예상 그룹과 탭으로 구분된 한도 필드가 있는지 확인하세요. |
| **데이터를 읽을 수 없음** | 데이터 수집 중 출처에 오류가 발생했습니다. CLI와 입력 데이터에 접근할 수 있는지 확인하세요. |
| **사용량을 읽을 수 없음**, **리셋 시간을 읽을 수 없음**, **사용량 기간을 읽을 수 없음** | 사용량, 리셋 타임스탬프 또는 기간 길이의 값이 유효하지 않습니다. 원본 데이터의 해당 필드가 숫자인지 확인하세요. |
| **리셋 시간 알 수 없음** 또는 **리셋됨 · 갱신 대기** | 리셋 타임스탬프가 없거나 캐시에 기록된 기간이 만료되었습니다. 새 데이터를 불러올 때까지 마지막으로 수집한 잔량이 표시됩니다. |
| **사용량을 불러오는 중…** | 첫 캐시 갱신을 기다리는 중입니다. |
| **설치된 지원 CLI나 앱이 없습니다** | 수집기가 지원하는 CLI나 앱을 하나도 찾지 못했습니다. |

캐시 스키마, 테스트, 미리보기는 [개발자 가이드](docs/DEVELOPMENT.md)를 참고하세요.

## 라이선스

[MIT](LICENSE)
