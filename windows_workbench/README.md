# Windows 商品作業台（可安裝版）

獨立 Flutter Windows 桌面程式。此版本提供本機管理員首次設定、在同一台電腦建立與停用操作人員帳號、CSV 商品匯入匯出、搜尋、單筆與批次欄位編輯、平台文案草稿，以及條碼文字對點。

## 安裝

下載 GitHub Actions 產出的 `windows-product-workbench-installer`，解壓後執行 `Windows商品作業台-Setup.exe`。安裝程式只安裝到目前 Windows 使用者的程式資料夾，不要求管理員權限；可選擇建立桌面捷徑。安裝時會一併安裝 Microsoft Visual C++ 執行階段。適用於 Windows x64。

第一次啟動時建立本機管理員帳號；再由管理員在帳號管理中新增操作人員。請只從你信任的來源取得安裝程式。此安裝程式目前未經程式碼簽署，Windows SmartScreen 可能顯示未辨識的發行者提示。

## 本機資料限制

- 帳號資料保存在目前 Windows 使用者的安全儲存區；操作人員帳號只能由建立它的那台電腦管理。
- 商品資料保存在該台電腦的本機資料區，不會和其他電腦或 CubeLV 中央商品資料同步。
- 若要在另一台電腦使用，需在那台電腦另外安裝、建立本機管理員與操作人員帳號；CSV 可手動匯入匯出，但不會自動同步。
- 管理員可停用同台電腦的操作人員；密碼重設與中央撤銷尚未接入。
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
