# Wave 2 原生視窗驗收

2026-11-28。Herdr `t1j`／`task/native-qa` 負責 A4 與 A5，作業範圍為 `Tools/Acceptance/Wave2/` 及本紀錄。PM 負責共用分工表與整合。

## 環境與證據

- arm64、macOS 27.2.1（26B131）、Swift 6.4.2。IOKit 的 `IOMobileFramebuffer` 顯示一個 `NormalModeActive = Yes` 的內建面板。外接控制器為 `NormalModeActive = No`，`DCPAVServiceProxy` 只回報 `Embedded`。`defaults read com.apple.dock mru-spaces` 回傳 `0`。圖形階段開始時由工具記錄實際工作區、Spaces 設定及 AX／事件權限。
- `/tmp/kawai-qa/SpaceAcceptance.swift` 和 `switch.swift` 提供先前的雙桌面配置、三次往返與原生 Control＋方向鍵做法。`mission.swift` 曾探測 Dock 的 AX 階層。新工具讓桌面操作者在 Mission Control 拖曳縮圖，由 SkyLight 快照核對實際順序、目前桌面及身分。窗格、選單及輸入沿用共用的 AppKit、Safari 與 AX 工具。先前的往返、半屏與重啟證據另見[上一輪實測](host-ax-probe.md)及[整合結果](../integration.md)。
- 終端機驗證通過 `bash -n`、正式 app 建置、Wave 2 driver（macOS 13 部署目標）與 fixture 編譯，以及 app bundles 的 `codesign --verify --strict`。`--help` 回傳 `0`，缺少 lease 旗標或輸入未支援的案例回傳 `64`。本輪圖形步驟與原生結果均等待 GUI lease。

| 子案例 | 本輪狀態 | 驗收證據或前置條件 |
|---|---|---|
| A4 重排及還原 | NOT_RUN | 等待 GUI lease。依 managed ID、可用 UUID 和四個 fixture window ID 核對原順序、對調後順序及還原。先往返三次。對調後在每個桌面移動一個 fixture 窗，再從 Kawai 選單重選同一群組，核對成員、60/40 或上下均分矩形及實際焦點。 |
| A5 邊緣與角落吸附 | NOT_RUN | 等待 GUI lease。拖動兩個 Safari fixture，核對放開前 Kawai 程序的預覽框、吸附後的 AX 矩形及還原結果。 |
| A5 拖離 | NOT_RUN | 等待 GUI lease。拖到邊緣後移回內部，核對放開前預覽消失，放開後視窗以原尺寸自由移動。 |
| A5 分隔線比例 | NOT_RUN | 等待 GUI lease。兩組各包含同一 Safari 程序的一個視窗及一個伴隨窗。拖動 A 組共用邊界至 60/40，核對兩窗可輸入。切到 B 後把 A 暫移回均分，再切回 A，核對 60/40 與 A 組焦點。 |
| A5 移至相鄰顯示器 | NOT_RUN | 需要另一台實體顯示器、轉接線及延伸桌面。記錄上下或左右排列、來源／目的顯示器及移動後工作區內的矩形。 |
| A6 拔除與接回顯示器 | NOT_RUN | 同一台外接螢幕需可由現場操作者拔插。把 fixture 配置存於外接螢幕，拔除後核對視窗仍可見，接回後比對外接螢幕身分及原配置。 |

## 執行

從受測 checkout 建置並準備隔離副本。準備命令可在終端機執行。

```sh
scripts/build-app.sh
Tools/Acceptance/Wave2/prepare.sh .build/Kawai.app
```

取得明確 GUI lease 後，從已解鎖且獲授權的終端機執行準備命令列出的 `kawai-wave2 --gui-lease a4` 或 `kawai-wave2 --gui-lease a5`。兩案各自啟動已簽署的 `local.kawai.WindowManager.Acceptance.Wave2`，請先退出其他 Kawai 副本。隔離副本需要輔助使用權限，A5 還需要輸入監聽及當前桌面上的 Safari。

- A4 從兩個相鄰一般桌面之一開始，確認 Control＋左右方向鍵可切換，並關閉依使用狀況排序 Spaces。依提示展開 Mission Control 的 Spaces 列、交換指定縮圖，點提示中的位置返回桌面。驗完後依第二次提示拖回原順序並選取起始桌面。每次 Mission Control 操作等待 45 秒，以完整順序及目前 ID 為準。過程中只使用這兩個既有桌面與當次建立的窗格。
- A5 執行期間保留滑鼠與鍵盤給工具。日誌列出 Kawai 預覽視窗 ID、預覽框、落點、恢復位置、輸入與最終焦點。以主顯示器測量這三項拖曳子案例。
- 將每案的輸出保留至驗收結束。結束碼 `0` 表示案例和清理均通過，`1` 表示斷言或清理失敗，`2` 表示前置條件未滿足。A4 清理必須看到原順序及原桌面，工具另會關閉自己的 fixture 並清除隔離設定。
