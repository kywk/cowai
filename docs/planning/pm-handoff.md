# Kawai PM 交接基線 6bdb3fc

以下保留交接時的派工與重現方式。後續需求已改為 macOS 狀態列工具，本輪結果與剩餘子案例見[整合紀錄](../tracking/integration.md)。

接手基線為本機 `develop` 的 `6bdb3fc`。T1–T6 已整合，上輪 29 項自動測試通過。日用版的主要缺口是使用者從真實 app 操作時，群組成員、前景視窗與實際輸入偶爾不一致。各案例已取得的證據見[整合驗收紀錄](../tracking/integration.md)。

交接時只有主 worktree。簡化版柯基圖示已打包驗證，`Resources/Kawai.png`、`Resources/Kawai.icns` 及 `scripts/build-app.sh` 仍在工作樹。PM 建立新 worktree 前先核對並獨立提交這三項，再收錄本交接文件，讓新分支帶到正確圖示。

| 順序／負責角色 | 接手工作 | 可結案的證據 |
|---|---|---|
| Wave 1・選單與群組 | A1 從浮動面板移出 Safari B 後，B 仍顯示兩個成員。追蹤開選單前的目標視窗、命令實際收到的視窗，以及重開選單後的成員資料。 | 兩組起始各兩窗，移除後 B 剩一窗；原 Safari B 仍可輸入且不觸發 B；重新加入後回到兩窗。 |
| Wave 1・焦點協調 | A2 點選雙向已通過，快捷鍵切換後文字比對曾逾時。A3 切至 B 的伴隨視窗時群組狀態曾不符。把快捷鍵、AX 焦點、前景順序與輸入欄位記在同一時間線，再判斷是產品還是驗收工具的問題。 | 真實 app 以快捷鍵雙向切組，文字只進入目標 Safari，四窗位置保持；Dock／⌘Tab 僅啟用 app 時維持群組，快速 A→B→A 停在 A，對話框可繼續操作。 |
| Wave 1・啟動與驗收環境 | Finder 啟動的隔離副本曾回報缺少輔助使用權限。核對測試副本路徑、bundle ID、簽章與啟動方式。 | 從 Finder 啟動該副本，確認 AX 可操作測試視窗；若仍受阻，記錄具體組合與所需人工步驟。終端機啟動可繼續驗行為。 |
| Wave 2・實機 QA | 補 A4 桌面重排、A5 拖曳吸附與分隔線。取得第二螢幕時合併驗 A5 跨螢幕與 A6 拔插。 | 重排後兩桌面各自保留分割；拖曳預覽、實際落點與還原一致；拔除後視窗可見，接回後原配置恢復。缺硬體的子案例標 NOT_RUN。 |
| 收尾・PM | 彙整每案結果、環境、重現方式與剩餘風險，完成一次整合測試與打包。 | 更新驗收紀錄、合併 develop、核對已合併分支及乾淨 worktree 後清理。另列 macOS 13／Swift 5.9 實測狀態。 |

**第一次重現**　在解鎖的 macOS 圖形工作階段執行下列命令，再按輸出路徑從已授權終端機執行 `kawai-acceptance --terminal-host --groups-only`。每次只讓一個 worker 操作桌面，其他人可平行讀碼、分析回播與修正。測試只操作本輪建立的 Safari 與 AppKit 視窗。[驗收工具說明](../../Tools/Acceptance/README.md) · [A1–A6 判準](../guides/acceptance.md)

```sh
scripts/build-app.sh
Tools/Acceptance/prepare.sh .build/Kawai.app
```

## 給下一位 PM agent 的 prompt

```text
你是 Kawai 下一輪 PM 兼整合負責人。請在 /Users/kywk/workspace/kawai 接手，先讀 AGENTS.md、docs/planning/pm-handoff.md、docs/tracking/integration.md 和 docs/guides/acceptance.md。請實際推進到整合交付。

先核對 develop、git status 與 worktree，保留並獨立提交已驗證的簡化柯基圖示和打包變更。從 develop 建立 feature 分支，依交接表安排 wave。以 herdr-core 可辨識及管理的 GPT-6.2-sol、reasoning effort=max workers 派工；每個可平行任務使用獨立 worktree，將 worker ID、負責檔案和驗收條件登記到 docs/planning/tasks.md。A2/A3 共用焦點協調器，由同一負責人整合；整台 Mac 同時只安排一人操作 GUI。

先重現 A1 面板移除、A2 快捷鍵輸入、A3 伴隨視窗啟用，再按證據修正。分別記錄實際 app、直接協調器及合成測試結果。每項只做必要驗證，每個 wave 合回 feature 後檢查交界。缺少權限或第二螢幕時列出受阻子案例，繼續其他項目。

最後執行 scripts/test.sh、scripts/build-app.sh 與簽章驗證。依驗收表更新 PASS、FAIL、NOT_RUN 及重現證據，合回本機 develop，清理已合併的任務分支和乾淨 worktree。回報提交、通過案例、剩餘阻塞及下一步；遠端推送需另有授權。
```
