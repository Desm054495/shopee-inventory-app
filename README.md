# 蝦皮商品手機盤點 App

iPhone／Android 內部試用版。功能包含員工 Google 登入、手機條碼掃描、商品查詢與修正、離線本機草稿、Excel／CSV 匯入與差異預覽、Google 試算表讀寫。

## 目前狀態

- Android／iOS Flutter 專案已建立。
- 本機樣本商品可離線查詢與編輯。
- 手機相機條碼掃描頁已接上。
- Excel `.xlsx` 與 CSV 可匯入；先做差異預覽，預設只加新商品，不覆蓋既有商品。
- Google 登入與 Sheets API 程式已接；正式使用仍需建立 Google Cloud 專案、啟用 Google Sheets API、註冊 Android/iOS OAuth 用戶端、把測試員加入 OAuth 測試名單，並設定商品主檔試算表 ID／共用權限。
- Google OAuth client ID 以編譯參數傳入，不提交密鑰：`--dart-define=GOOGLE_WEB_CLIENT_ID=... --dart-define=GOOGLE_SERVER_CLIENT_ID=...`。Android 另需把 OAuth Client 設定對應 package name 與 SHA-1；iOS 需將 URL scheme 配到 Google OAuth client。App 內已支援選擇既有試算表 ID；建立時會先讀取商品主檔，依商品編號合併，保留雲端欄位與多餘列。
- 目前資料以本機為主；登入及同步要先完成 OAuth 設定，才能做真實帳號端到端測試。
- 尚未連接多人共用後端；試算表直接同步採用使用者明確指定的試算表，App 不會自行建立或覆蓋表格。

## 開發

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

測試包不公開上架。Android 可用私下 APK 安裝測試；iOS 內部安裝還需要 Apple Developer／TestFlight 或簽署設定。

