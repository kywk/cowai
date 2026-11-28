# Kawai

Kawai 是規劃中的 macOS 視窗管理工具。你可以把編輯器和一個 Safari 文件視窗放在開發組，再把另一個 Safari 視窗和備忘錄放在寫作組。選到寫作組的 Safari 時，備忘錄一起回到前景，鍵盤仍可直接在 Safari 輸入。每個原生桌面各自保留分割方式。

目前交付為設計文件。第一個可操作版本的完成條件，是上述流程能在同一桌面雙向切換，並在往返第二個桌面後維持各自配置。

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
Tools/Acceptance/prepare.sh .build/Kawai.app
```

工具以兩個同程序的 Safari 視窗與兩個 AppKit 測試視窗驗證 A1、A2、A3 及 A5 的半屏和還原。執行條件與結果說明見 [GUI 驗收工具](Tools/Acceptance/README.md)。
