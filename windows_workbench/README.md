# Windows 商品作業台

獨立 Flutter Windows 桌面程式，員工帳號由 CubeLV 盤點台集中授權。支援商品 CSV 匯入匯出、搜尋、單筆與批次編輯、平台文案草稿及條碼文字對點。

## 員工登入

1. 管理者登入 CubeLV，打開「蝦皮商品盤點台」的「設定 → Windows 員工帳號」。
2. 輸入員工姓名與 Email，產生一次性設定碼；請透過公司內部安全管道交給該員工。設定碼 72 小時後失效。
3. 員工在 Windows 作業台選「第一次使用」，輸入 Email、設定碼並自行設定至少 10 字元的密碼。
4. 後續在任何已安裝作業台的 Windows 電腦，使用同一組帳號與密碼登入。

密碼以 scrypt 雜湊後存於 CubeLV 中央資料庫，不保存明文；登入憑證保存在 Windows 安全儲存區，12 小時到期。管理者停用帳號或重新授權時，舊登入憑證會撤銷。

## 安裝

下載 GitHub Actions 產出的 `windows-product-workbench-installer`，解壓後執行 `Windows商品作業台-Setup.exe`。安裝程式只安裝到目前 Windows 使用者的程式資料夾，不要求管理員權限；可選擇建立桌面捷徑。安裝時會一併安裝 Microsoft Visual C++ 執行階段。適用於 Windows x64。

此安裝程式目前未經程式碼簽署，Windows SmartScreen 可能顯示未辨識的發行者提示。

## 商品資料範圍

- 本次改為中央帳號登入與集中授權。
- 商品資料目前仍保存在各台電腦，不會因為登入同一帳號就自動同步；可使用 CSV 手動匯入匯出。
- 文案是草稿，不會自動上架或發布；去背、平台照片規格轉換與出貨單截圖 OCR 尚未接入。

## 從原始碼建置

在 Windows 安裝 Flutter stable，於此目錄執行：

```powershell
flutter create --platforms=windows --project-name windows_product_workbench .
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

安裝包使用 Inno Setup 6 編譯，需先取得 Microsoft 官方 x64 Visual C++ Redistributable，並將安裝包腳本 `installer/windows-workbench.iss` 編譯。
