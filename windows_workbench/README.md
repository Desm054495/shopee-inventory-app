# Windows 商品作業台

獨立 Flutter Windows 桌面程式，使用 CubeLV 中央管理員／操作人員帳號登入，並與「蝦皮商品盤點台」共用商品資料。管理員可新增操作人員、停用或重新啟用帳號、重設密碼。支援 CSV 匯入匯出、搜尋、單筆與批次欄位編輯、蝦皮／酷澎／露天文案草稿，以及條碼文字對點清單。

## 本機建置

在 Windows 安裝 Flutter stable，於此目錄執行：

```powershell
flutter create --platforms=windows --project-name windows_product_workbench .
flutter pub get
flutter analyze
flutter test
flutter build windows --release
```

## 中央帳號設定

1. 先發布 CubeLV「蝦皮商品盤點台」包含中央登入功能的版本。
2. 在盤點台「設定 → Google 雲端硬碟接線」區塊由擁有人建立唯一中央管理員。
3. 複製畫面提供的 CubeLV HTTPS API 網址到 Windows 作業台登入畫面。
4. 之後由管理員在 Windows 作業台新增操作人員並設定初始密碼。

登入憑證存在 Windows 作業系統安全儲存區；中央服務僅保留加鹽密碼雜湊與工作階段 token 摘要，密碼重設或停用帳號後該員工的登入即失效。商品資料以中央庫存商品檔為準，不在本機建立另一份權威資料。

## 目前限制

- 去背、各平台照片規格轉換尚未接入；出貨單目前需先貼上 OCR 文字，尚不能直接辨識截圖。
- 文案為模板草稿，不會自動上架或發布。
- CSV 匯入只更新 CubeLV 已有的商品編號；新增商品請先在 CubeLV 盤點台建立商品檔。
