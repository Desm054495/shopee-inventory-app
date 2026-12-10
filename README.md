# 蝦皮商品盤點 App（首版）

iPhone／Android 內部試用版，首版範圍已收斂為：先下載商品總表，再提供掃碼查詢與商品搜尋／詳情／本機修改。

## 首版功能

- 員工以自己的 Google 帳號登入，讀取有權限的 Google 試算表「商品主檔」；若找不到該頁籤，讀第一個工作表。
- 初次使用先貼上商品主檔試算表網址或 ID，下載完整商品資料並保存於手機。
- 已下載商品可離線查詢；支援相機掃碼、手動輸入條碼或商品編號。
- 商品頁可搜尋品名、編號、型號、關鍵詞、廠牌、庫位與條碼；可查看詳情與修改商品資料、綁定條碼。
- 同一個商品編號的多個規格收成同一個品項：標題寫「N 個規格」，下面一列一個規格，點哪個規格就開哪一筆。
- 本機修改目前只保存在該支手機，不會回寫 Google 試算表；重新下載會取代本機商品總表，因此 App 會先要求確認。
- 若商品主檔目前只在 CubeLV：先由 CubeLV「蝦皮商品盤點台」上傳商品主檔到 Google 試算表，再由 App 下載。手機 App 首版不直接讀取 CubeLV 內部資料。

## 尚未完成

- Google 登入與下載必須先設定 Google Cloud 專案、啟用 Google Sheets API、註冊 Android／iOS OAuth 用戶端，並把測試員加入 OAuth 測試名單。
- OAuth Client ID 透過編譯參數傳入，不提交到程式碼：
  `--dart-define=GOOGLE_WEB_CLIENT_ID=... --dart-define=GOOGLE_SERVER_CLIENT_ID=...`
- Android OAuth 用戶端須設定此 App 的 package name 與簽署 SHA-1；iOS 須設定 Google OAuth URL scheme。
- 員工 Google 帳號需有商品主檔試算表檢視權限。
- 首版未提供雲端回寫、Excel／CSV 匯入比對與盤點單流程。

## 開發與建置

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --debug
```

Debug APK 位於 `build/app/outputs/flutter-apk/app-debug.apk`，可供 Android 內部安裝測試；未公開上架。iOS 內部安裝需 Apple Developer／TestFlight 或簽署設定。
