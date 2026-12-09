# Windows 商品作業台（基礎版）

獨立 Flutter Windows 桌面程式，不使用 CubeLV 介面。此版本提供本機個人帳號／管理員停用帳號、CSV 商品匯入匯出、搜尋、單筆與批次欄位編輯、蝦皮／酷澎／露天文案草稿，以及條碼文字對點清單。

## 本機建置

在 Windows 安裝 Flutter stable，於此目錄執行：

```powershell
flutter create --platforms=windows --project-name windows_product_workbench .
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

## 目前限制（不可當正式營運版）

- 帳號只存在於目前 Windows 使用者的安全儲存區，非中央人員目錄，無法遠端撤銷、跨電腦同步或集中查稽核紀錄。
- 現有商品 API 僅有手機共用通行碼端點，沒有個人登入／管理員授權 API；因此雲端同步停用，沒有把共用通行碼放進程式。
- 去背、各平台照片規格轉換尚未接入；出貨單目前需先貼上 OCR 文字，尚不能直接辨識截圖。
- 文案為模板草稿，不會自動上架或發布。

GitHub Actions 會在 Windows 執行器建立原生 runner、建置並上傳 EXE 產物供測試；正式使用前仍須完成中央授權與雲端 API 改造、影像服務及 OCR 整合。
