# Wave 2 原生視窗驗收

2026-11-28。Herdr `t1j`／`task/native-qa` 負責 A4 與 A5，作業範圍為 `Tools/Acceptance/Wave2/` 及本紀錄。PM 負責共用分工表與整合。

## 環境與證據

- arm64、macOS 27.2.1（26B131）、Swift 6.4.2。IOKit 的 `IOMobileFramebuffer` 顯示一個 `NormalModeActive = Yes` 的內建面板。外接控制器為 `NormalModeActive = No`，`DCPAVServiceProxy` 只回報 `Embedded`。`defaults read com.apple.dock mru-spaces` 回傳 `0`。圖形階段開始時由工具記錄實際工作區、Spaces 設定及 AX／事件權限。
- `/tmp/kawai-qa/SpaceAcceptance.swift` 和 `switch.swift` 提供先前的雙桌面配置、三次往返與原生 Control＋方向鍵做法。`mission.swift` 曾探測 Dock 的 AX 階層。新工具讓桌面操作者在 Mission Control 拖曳縮圖，由 SkyLight 快照核對實際順序、目前桌面及身分。窗格、選單及輸入沿用共用的 AppKit、Safari 與 AX 工具。先前的往返、半屏與重啟證據另見[上一輪實測](host-ax-probe.md)及[整合結果](../integration.md)。
- 終端機驗證通過 `bash -n`、正式 app 建置、Wave 2 driver（macOS 13 部署目標）與 fixture 編譯，以及 app bundles 的 `codesign --verify --strict`。`--help` 回傳 `0`，缺少 lease 旗標或輸入未支援的案例回傳 `64`。
- 實機使用主 checkout 的 `.build/Kawai.app`，其產品來源為 `a95bac5`。隔離副本及 fixture 已重簽並驗簽。工具沿用 `19a5614` 整合的 Safari fixture 及 `159bb6b` 的選單追蹤修正。實機回報單顯示器、工作區 `(0, 30, 1440, 870)`、獨立 Spaces 關閉、AX 和事件發送可用。

| 子案例 | 本輪狀態 | 驗收證據或前置條件 |
|---|---|---|
| A4 兩桌面配置 | FAIL | `1007429F` 在 Space 4 套用左右 `(864, 576)` 寬窗格，AX 回讀相符。Control＋方向鍵切到 Space 1，兩個上下分割 fixture 已出現。當時 Kawai 的 AX 視窗清單為空，指令入口逾時。清理回到 Space 4 並核對原順序 `[4, 1]`。 |
| A4 Mission Control 重排及還原 | NOT_RUN | 展開後 Dock AX 只回報 Dock 和一個 `AXList`，缺少桌面縮圖。局部 `screencapture` 回報 `could not create image from rect`，Computer Use 讀取 Dock 逾時。縮圖身分無法核對。送出 Escape 後再次讀到起始 Space 4 和順序 `[4, 1]`。 |
| A5 邊緣與角落吸附 | PASS | `68F2AA79` 中 Safari A、B 同為 PID 32816，Quartz ID 為 1990、1995。Kawai PID 58045 建立預覽窗 2006。貼合左半屏 `(0, 30, 720, 870)`、左上角 `(0, 30, 720, 435)` 後，Kawai 各自還原至 `(72, 134, 778, 522)`、`(144, 221, 778, 522)`。 |
| A5 拖離 | FAIL | `68F2AA79` 在滑鼠未放開時觀察到 Kawai 邊緣預覽消失。放開後等待同尺寸的原生移動逾時。加入按住與放開後框體讀值後，定向重跑 `EC442013` 在 Safari A 的螢幕上 Quartz ID 取得逾時，該次拖離為 NOT_RUN。 |
| A5 分隔線比例 | PASS | `68F2AA79` 兩組各包含同一 Safari 程序的一個視窗及一個伴隨窗。A 的共用邊界由 x=720 移至 x=864，放開前預覽寬 4 pt。Safari A 和伴隨窗均收到記號。切到 B 並把 A 移回均分後，重選 A 還原寬度 `(864, 576)`，焦點回到 Safari A。兩桌面工具的清理及此輪 A5 清理均 PASS。 |
| A5 移至相鄰顯示器 | NOT_RUN | 需要另一台實體顯示器、轉接線及延伸桌面。記錄上下或左右排列、來源／目的顯示器及移動後工作區內的矩形。 |
| A6 拔除與接回顯示器 | NOT_RUN | 同一台外接螢幕需可由現場操作者拔插。把 fixture 配置存於外接螢幕，拔除後核對視窗仍可見，接回後比對外接螢幕身分及原配置。 |

### 定向重跑與清理

- `/private/tmp/kawai-wave2-leased-a4-reopen.log` 及 `kawai-wave2-leased-a4-reopen-safari.log` 在起始桌面的選單開啟階段逾時。查 `CGSessionCopyCurrentDictionary` 時 `onConsole=1`、未提供 `CGSSessionScreenIsLocked`，前景為 Safari。
- `/private/tmp/kawai-wave2-leased-a4-final.log`（`5D3B2700`）走正常 Launch Services reopen，回傳同一 PID 61350，AX 見 `Kawai` 窗，Quartz 的該 PID 螢幕上視窗清單為空。再次開啟選單逾時，Space 1 的正常 reopen 及上下分割定向重跑為 NOT_RUN。本次未得到可驗證的產品修正。
- `/private/tmp/kawai-wave2-leased-a5-away.log`（`EC442013`）的清理回報無法確認兩個起始 Safari 窗都還在。後續唯讀檢查確認 Kawai／Companion 測試程序退出，Safari PID 32816 仍在，帶當次標記的測試窗為零。AX 成功回傳一個 Safari 窗，兩個既有窗的保留情形待確認。已釋放 GUI lease 給 PM，供 A3 使用。
- 初次實機原始日誌為 `/private/tmp/kawai-wave2-leased-a4.log` 和 `/private/tmp/kawai-wave2-leased-a5.log`。

## 執行

從受測 checkout 建置並準備隔離副本。準備命令可在終端機執行。

```sh
scripts/build-app.sh
Tools/Acceptance/Wave2/prepare.sh .build/Kawai.app
```

取得明確 GUI lease 後，從已解鎖且獲授權的終端機執行準備命令列出的 `kawai-wave2 --gui-lease a4` 或 `kawai-wave2 --gui-lease a5`。兩案各自啟動已簽署的 `local.kawai.WindowManager.Acceptance.Wave2`，請先退出其他 Kawai 副本。隔離副本需要輔助使用權限，A5 還需要輸入監聽及當前桌面上的 Safari。

- A4 從兩個相鄰一般桌面之一開始，確認 Control＋左右方向鍵可切換，並關閉依使用狀況排序 Spaces。依提示展開 Mission Control 的 Spaces 列、交換指定縮圖，點提示中的位置返回桌面。驗完後依第二次提示拖回原順序並選取起始桌面。每次 Mission Control 操作等待 45 秒，以完整順序及目前 ID 為準。過程中只使用這兩個既有桌面與當次建立的窗格。
- A5 執行期間保留滑鼠與鍵盤給工具。日誌列出 Kawai 預覽視窗 ID、預覽框、落點、恢復位置、輸入與最終焦點。以主顯示器測量這三項拖曳子案例。
- `--gui-lease a4-layouts` 定向檢查兩桌面配置與三次往返。發現指令入口缺失時以正常 reopen 要求顯示面板，再確認 PID 與桌面。`--gui-lease a5-drag-away` 用 Safari 和 AppKit fixture 的原生框體讀值比較拖離，直接查 Kawai 預覽。
- 將每案的輸出保留至驗收結束。結束碼 `0` 表示案例和清理均通過，`1` 表示斷言或清理失敗，`2` 表示前置條件未滿足。A4 清理必須看到原順序及原桌面，工具另會關閉自己的 fixture 並清除隔離設定。
