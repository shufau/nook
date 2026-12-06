# NOOK — 離線收藏視覺辨識與防重複購買管家

**NOOK** 是一款專為模型、娃娃、立牌、扭蛋與各類實體收藏品打造的 **100% 離線行動端收藏管理 App**。透過手機相機即時取景或相簿選圖，在裝置端完成視覺特徵向量提取與高速相似度比對，協助你在實體店面或市集購買前快速確認是否已經收藏過同款商品。

---

## 核心功能

### 1. 即時鏡頭與定格縮放視覺辨識
- **即時串流掃描**：開啟相機對準目標物，自動擷取中央瞄準框畫面並進行即時比對，支援雙指捏合與滑桿變焦。
- **定格拍照與相簿選圖**：定格畫面或匯入相簿照片後，支援**雙指縮放與單指拖曳**微調框內範圍，系統會自動重新提取特徵並更新相似度排序。
- **重複購買預警**：當最高相似度達到自訂門檻（預設 `80%`，可於設定頁面調整 `0%–100%`）時，自動跳出重複收藏警示與歷史紀錄卡片。

### 2. 毫秒級本機向量檢索架構
- **全離線特徵提取**：不依賴雲端 API，所有圖像特徵擷取與比對皆於本機完成，無網路環境（如地下街、展場）也能流暢使用。
- **記憶體 L2 正規化快取（`NookVectorCache`）**：啟動時將 SQLite 內的特徵向量載入記憶體並完成 L2 正規化，透過內積運算在毫秒內完成 Top-K 餘弦相似度檢索。

### 3. 彈性搜尋、多標籤與垃圾桶管理
- **即時搜尋與 `#標籤` 篩選**：搜尋輸入時即時顯示搜尋紀錄（支援單筆刪除與全部刪除）、相符收藏建議與 `#標籤` 篩選建議；點選 `#標籤` 或直接輸入 `#標籤名稱` 即可套用與點選標籤列相同的篩選效果，送出後會顯示本次查詢到的資料筆數，查無結果時也會即時提示。
- **固定頂部標籤列與多標籤篩選**：標籤列的「展開 / 收合」按鈕固定於右側頂部，不會隨展開內容被往下推擠；支援多標籤篩選與「符合全部 / 符合任一」切換。
- **全域標籤管理（`TagManagementSheet`）**：支援拖曳自訂標籤全域排序、新增、重新命名、自動合併同名標籤，以及刪除標籤時選擇是否由其他標籤繼承。
- **批量分類**：可針對單一標籤快速勾選或移除多件收藏品。
- **刪除確認與 30 天垃圾桶（`TrashBinSheet`）**：刪除收藏前會跳出確認視窗並移入垃圾桶，保留 **30 天**（啟動時自動清理逾 30 天項目），期間支援一鍵還原或立即永久刪除。

### 4. 多幣別記帳與完整 ZIP 備份還原
- **多幣別支援與匯率換算**：支援 **TWD（新台幣）、JPY（日圓）、KRW（韓元）、USD（美元）**，自動換算為新台幣並支援依價格高低排序。
- **一鍵完整備份（`BackupService`）**：將 `nook.db` 資料庫與 `images/` 收藏照片打包為單一 ZIP 檔匯出；換機時匯入 ZIP 即可自動還原資料、修正圖片路徑並重建向量快取。
- **繁體中文與 Material 3 介面**：完整支援繁體中文系統文字選取工具列，並提供深色模式、淺色模式與跟隨系統外觀切換。

---

## 專案架構

```text
lib/
├── main.dart                         # 應用程式進入點、繁體中文本地化、主題設定與向量快取初始化
├── models/
│   └── collection_item.dart          # 收藏資料模型 (CollectionItem)、垃圾桶剩餘天數與比對結果
├── screens/
│   ├── home_shell.dart               # 底部導覽列架構與系統返回鍵手勢控制
│   ├── scan_screen.dart              # 即時相機辨識、定格/相簿手勢縮放與重複預警頁面
│   ├── collection_screen.dart        # 收藏庫網格瀏覽、即時搜尋建議、#標籤篩選與排序
│   └── settings_screen.dart          # 外觀主題、重複靈敏度門檻、匯率與垃圾桶/空間管理
├── services/
│   ├── nook_database.dart            # SQLite 資料庫操作、垃圾桶生命週期、標籤排序與事務管理
│   ├── vector_cache.dart             # 記憶體 L2 正規化向量快取與 Top-K 相似度搜尋
│   ├── feature_extractor.dart        # 視覺特徵向量提取與視口座標裁切演算法
│   ├── backup_service.dart           # 資料庫與圖片的 ZIP 打包匯出與還原服務
│   ├── exchange_rate_service.dart    # 多幣別格式化與匯率換算服務
│   └── settings_service.dart         # 使用者偏好設定與搜尋紀錄持久化管理
└── widgets/
    ├── add_edit_item_sheet.dart      # 新增 / 編輯收藏表單與存檔前重複偵測對話框
    ├── match_result_card.dart        # 辨識結果卡片與收藏詳情檢視面板 (ItemDetailSheet)
    ├── tag_management_sheet.dart     # 標籤拖曳排序、合併/繼承刪除與批量分類面板
    ├── trash_bin_sheet.dart          # 垃圾桶管理面板（還原、立即刪除、30 天自動清除）
    └── square_image_cropper.dart     # 互動式正方形圖片裁切器
```

---

## 技術棧

- **Framework**: Flutter (Material 3) / Dart（含 `flutter_localizations` 繁體中文本地化）
- **Local Storage**: SQLite (`sqflite`)、`path_provider`
- **Camera & Media**: `camera`、`image_picker`、`dart:ui` 影像編解碼與矩陣變換裁切
- **Backup & File I/O**: `archive`、`file_picker`

---

## 快速開始

### 環境需求
- Flutter SDK `>= 3.0.0`
- VS Code 或 Android Studio 與 Android 實體機或模擬器（支援 Android API 21+）

### 安裝與執行

1. **複製專案並安裝依賴套件**
   ```bash
   git clone [https://github.com/shufau/nook.git](https://github.com/shufau/nook.git)
   cd nook
   flutter pub get
   ```

2. **連線 Android 裝置並啟動開發模式**
   ```bash
   flutter run
   ```

3. **打包 Release APK**
   ```bash
   flutter build apk --release
   ```
   編譯完成的安裝檔位於 `build/app/outputs/flutter-apk/app-release.apk`。

---

## 隱私、離線與圖示版權聲明

- **本機離線運作**：NOOK 採用 **Local-First（本機優先）** 設計，所有拍攝與匯入的收藏照片、視覺特徵向量、購買價格、搜尋紀錄與備註皆僅儲存於使用者的行動裝置本機儲存空間中，不會上傳至任何外部伺服器。
- **圖示與版權說明**：本專案所使用的應用程式圖示（`assets/icon/` 與 `assets/splash/`）係由作者參考「YUKIO 天空非公認吉祥物」之實拍照片重新描繪而成，**非官方製作，亦與該品牌或原權利人無任何贊助、授權或隸屬關係**。所有涉及之品牌名稱、商標與角色著作權皆歸原權利人所有；本圖示僅作為個人開發與作品展示用途，非供商業營利使用。