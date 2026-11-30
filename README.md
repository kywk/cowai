# cowwai

cowwai 是開發中的 macOS 選單列視窗管理工具。你可以把編輯器和一個 Safari 文件視窗放在開發組，再把另一個 Safari 視窗和備忘錄放在寫作組。選到寫作組的 Safari 時，備忘錄一起回到前景，鍵盤仍可直接在 Safari 輸入。每個原生桌面各自保留分割方式。

## 啟動與操作

在 macOS 安裝 Swift 工具鏈後，從專案根目錄執行：

```sh
scripts/build-app.sh
open .build/cowwai.app
```

1. 點選單列的分割視窗圖示，依提示授予輔助使用權限。要使用拖曳預覽時，依選單提示啟用輸入監聽。
2. 開啟「實驗性原生桌面識別」以使用每桌面配置與焦點自動切組。此選項使用唯讀 SkyLight 私有介面；公開模式支援在目前可見視窗上的手動操作。
3. 建立群組後，先點要加入的視窗，再從該群組選單選「將目前視窗加入此群組」。同一個 Safari 程序的兩個視窗可以分屬不同組。
4. 在群組的「此顯示器的配置」選左右均分、左右 60/40 或上下均分，亦可記錄現有窗格。新群組依可用序號分配 ⌃⌥1 到 ⌃⌥9，可從群組選單修改。
5. 單窗操作可直接從主選單選取，例如「半屏 → 左」或「還原」，選單會顯示可用快捷鍵。以 ⌃⌥ 加方向鍵做半屏排列。

執行 `scripts/test.sh` 可跑整合套件；指定 `--filter` 可只跑一項測試。實機驗收的步驟及涵蓋範圍列於下方文件。

| 想了解的問題 | 閱讀入口 |
|---|---|
| 哪些行為屬於首版？ | [產品規格](docs/requirements/spec.md) |
| 為何獨立開發？ | [競品與選型](docs/research/alternatives.md) |
| 焦點、群組與桌面如何協作？ | [架構與時序圖](docs/architecture/architecture.md) |
| 先做什麼、由誰接手？ | [實作計畫](docs/planning/implementation-plan.md)、[分工任務](docs/planning/tasks.md) |
| 如何判定功能可用？ | [實機驗收](docs/guides/acceptance.md) |
| 如何參與開發？ | [開發規範](AGENTS.md) |

## macOS GUI 驗收

以整合版 `scripts/build-app.sh` 產生的 app 準備驗收工具，再從已授權的桌面終端機執行輸出的命令。

```bash
Tools/Acceptance/prepare.sh .build/cowwai.app
```

工具以兩個同程序的 Safari 視窗與兩個 AppKit 測試視窗驗證 A1、A2、A3 及 A5 的半屏和還原。執行條件與結果說明見 [GUI 驗收工具](Tools/Acceptance/README.md)。

cowwai 常駐 macOS 選單列，從圖示選單的「結束 cowwai」可退出。重啟後，cowwai 會依文件識別重新綁定視窗；遇到多個可能的視窗，可在「重新綁定視窗」中手動指定。只有取得穩定桌面 UUID 的配置能跨程序復原。[整合驗收結果](docs/tracking/integration.md)

正式版使用 bundle ID `local.cowwai.WindowManager`，群組設定鍵為 `cowwai.AppState`，視窗配置儲存在 `~/Library/Application Support/local.cowwai.WindowManager/recovery.json`。

## GitHub CI/CD

分支 push、目標為 main 或 develop 的 PR，以及手動執行都會在 macOS runner 執行 Swift 測試、建置 Apple Silicon release app，並解壓核對簽章。成功後可從 Actions 的 `cowwai-macOS-arm64` artifact 下載 ZIP 與 SHA256SUMS。

推送 `vX.Y.Z`（或 `vX.Y.Z-alpha` 等預發行）標籤會使用該版本號打包，並將同一次測試通過的 ZIP 與 SHA-256 校驗檔發布至 GitHub Release（含 `-` 後綴時自動標記為 Pre-release）。套件沿用 ad hoc 簽署，未經 Apple 公證；雙 Safari 與實體螢幕拔插仍依實機驗收指南執行。
