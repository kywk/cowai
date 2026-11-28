# 技術堆疊

[主規範](../AGENTS.md)

透過 Swift Package Manager 建置。平台宣告 macOS 13+，應用程式使用 AppKit、Accessibility 與 Carbon 快捷鍵。測試使用 Swift Testing；主機已驗證工具鏈為 Swift 6.4.2。部署目標的設定與舊版 macOS 實機相容性分開記錄。

使用 `scripts/test.sh` 執行套件測試；定向驗證可傳入 `--filter`。使用 `scripts/build-app.sh` 產生本機 ad hoc 簽署的 app bundle。
