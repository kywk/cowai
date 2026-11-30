# T7 · Wave 1 群組切換入口基線

2026-11-29，`task/group-entry`，基線 `44905c6`。T7 為 Wave 1 唯一桌面操作者。[產品規格](../../requirements/spec.md) · [macOS 實機驗收](../../guides/acceptance.md)

## 版本與前置條件

| 項目 | 本輪證據 |
| --- | --- |
| 主機 | arm64，macOS 27.2.1（26B131），Swift 6.4.2。`desktop-preflight.log` 回傳 `front=unavailable`、`onConsole=unavailable`、`locked=unavailable`、`displays=0`，也未取得 WindowServer 視窗清單。實際桌面鎖定狀態、螢幕配置及獨立空間設定均未能確認。 |
| cowwai | 此工作樹建出的 0.1（1），正式 ID `local.cowwai.WindowManager`，驗收副本 ID `local.cowwai.WindowManager.Acceptance`。正式、驗收及伴隨 app 的嚴格簽章均驗證通過。 |
| 啟動方式 | Finder 和終端直啟兩種 driver 模式均在 app 啟動前因 `AX=false`、`postEvents=false` 停下。Computer Use 分別拒絕存取 Finder 與準備好的 cowwai 副本，兩者皆無實際啟動紀錄。 |
| Safari | 由已安裝 bundle 讀得 27.2（22625.2.8.11.9）。本輪未開啟 Safari 或伴隨視窗，未輸入文字、移動或關閉任何既有視窗。 |
| BetterStage | `/Applications`、`/System/Applications`、`~/Applications`、`~/Downloads` 及 Homebrew Caskroom 均未找到 BetterStage，桌面工具的 app 清單亦未列出。版本、啟動方式及專用切換器可用性未能實機確認。 |

## 逐入口結果

下表的 `NOT_RUN` 表示前置條件阻塞。各入口的新事件、目標窗、伴隨窗順序及文字落點均未觀測。

| 產品與案例 | 入口 | 結果 | 阻塞點 |
| --- | --- | --- | --- |
| cowwai 狀態項目 | Finder 開啟及重開 | NOT_RUN | Computer Use 回傳 `Computer Use was not approved to use Finder`。直接指定已簽署的隔離 app 又回傳 `Computer Use was not approved to use cowwai`。 |
| cowwai A1 | 建組、移出 Safari B、輸入並重新加入 | NOT_RUN | 兩次 driver 均在建立同程序 A、B 與伴隨窗前停止。 |
| cowwai A2 | 點 Safari B、A 及群組快捷鍵雙向切換 | NOT_RUN | A1 fixture 未建立，無四窗窗框或輸入證據。 |
| cowwai A3／A3a | Dock 啟用 Safari | NOT_RUN | A1 fixture 未建立。只有 app 啟用與取得明確視窗兩種分支均缺本輪實機事件。 |
| cowwai A3／A3a | 原生 ⌘Tab 啟用 Safari | NOT_RUN | A1 fixture 未建立。兩種啟用分支均缺本輪實機事件。 |
| cowwai A2a | macOS 同 App 循環切窗，A→B、B→A | NOT_RUN | A1 fixture 未建立。現有 driver 的 A2 涵蓋點選與群組快捷鍵，同 App 指令須另操作。 |
| cowwai A3／A3a | 快速 A→B→A、Safari A 提示框開啟時按 B 的群組快捷鍵 | NOT_RUN | A1 fixture 未建立。無最終焦點、提示欄輸入或送出紀錄。 |
| BetterStage | Dock 啟用 Safari | NOT_RUN | 未找到已安裝的 BetterStage。 |
| BetterStage | 原生 ⌘Tab 啟用 Safari | NOT_RUN | 未找到已安裝的 BetterStage。 |
| BetterStage | macOS 同 App 循環切窗 | NOT_RUN | 未找到已安裝的 BetterStage。 |
| BetterStage | 專用切換器選取 Safari A 或 B | NOT_RUN | 未找到已安裝的 BetterStage，無法核對專用入口及選窗能力。 |

基線原始碼提供選單內的群組切換與群組快捷鍵。T7 比對的專用選窗入口是後續介面評估項目。目前組可在輸入讀回後透過選單的勾選標記核對。選單關閉時的群組名稱顯示留待 R7 實作後合驗。[群組辨識實作計畫](../../planning/implementation-plan.md)

## 可重現證據

`Tools/Acceptance/prepare.sh .build/cowwai.app` 已產出簽署副本與 driver。本輪原始紀錄在工作樹的 `.build/t7/`。

| 指令或紀錄 | 結果 |
| --- | --- |
| `cowwai-acceptance --finder-host --groups-only`，`finder-host.log` | Run `8B6BBD44`，前置輸出 `displays=0 separateSpaces=false AX=false postEvents=false`，A1、A2、A3 各回報 NOT_RUN，退出碼 2。 |
| `cowwai-acceptance --terminal-host --groups-only`，`terminal-host.log` | Run `097536BC`，相同前置輸出與結果，退出碼 2。兩次均回報 `PASS cleanup`，當時沒有已建立的 fixture。 |
| `focus-probe --live`，`focus-probe-live.log` | `axTrusted=false screens=0 frontmostPID=0`，接著 `blocked start error=accessibilityNotTrusted`，退出碼 2。 |
| Release 建置與簽章，`build-native.log`、`package-app.log`、`codesign.log`、`prepare.log` | PASS。初始建置先遇到家目錄模組快取寫入被拒，改用工作樹快取後遇到 SwiftPM 的 `sandbox-exec: sandbox_apply: Operation not permitted`。以工作樹快取及 `--disable-sandbox --manifest-cache local --build-system native` 執行 release 建置，再以相同 SwiftPM 參數執行 `scripts/build-app.sh` 打包。 |
| `scripts/test.sh`，`tests-swiftbuild.log` | PASS，35/35。使用工作樹快取、`--disable-sandbox --manifest-cache local` 和預設 Swift Build 引擎。`GroupSwitchReplayTests` 的 9 項包含同 PID 不同視窗、單有 app 啟用、快速 A→B→A 與對話框。 |
| `cowwai-acceptance --replay-focus`、`focus-probe --replay`、兩個 standalone 驗收測試 | PASS。合成檢查涵蓋輸入只落在目標欄、焦點預期事件、狀態項目命中與 Safari fixture 身分。 |

## 實機重跑

1. 在可操作的 macOS 桌面記錄螢幕、獨立空間及權限。依驗收工具指引從 Finder 開啟準備好的隔離副本，核對單一狀態項目及重開結果。結束該副本後，使用有 AX 和事件派送權限的終端執行 `cowwai-acceptance --finder-host --groups-only`，提示後從 Finder 開同一副本。保留 `FOCUS`、`Safari baseline`、`Owned Safari`、`Closed owned` 與 `Safari preserved` 記錄。另有終端直啟時單獨標記啟動方式。[驗收工具指引](../../../Tools/Acceptance/README.md)
2. 以同樣的 A1 兩組四窗配置獨立重做 macOS 同 App 切窗。Safari A、B 使用同 PID、不同文件及 WindowServer ID，各配可辨識的伴隨窗。在 Safari A 有輸入焦點且選單關閉時使用系統設定中的同 App 切窗指令，再由 B 回到 A。用 `focus-probe --live` 記錄 app 啟用和 AX 視窗事件。每次先核對焦點仍在測試欄位再輸入唯一 marker，讀回兩欄，並記下兩伴隨窗前後順序與四窗窗框。兩欄讀回後才開選單看勾選標記。若系統入口落到既有使用者視窗，記錄事件並停止該次輸入。
3. 有已安裝的 BetterStage 時，以相同配置在獨立一輪操作 Dock、原生 ⌘Tab、同 App 切窗與其專用切換器。記錄版本、啟動方式、專用入口能否明確選 Safari A 或 B，以及各次實際焦點、伴隨窗和輸入結果。只建立及清理由本輪辨認的視窗與測試群組。

T9 可使用上述回播驗證已知的焦點分支。T7 的入口對照與 T11 的選窗介面判斷仍需實機資料。
