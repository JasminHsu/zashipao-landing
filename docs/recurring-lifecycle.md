# 重複待辦：循環與單次紀錄

## 行為

- 日期篩選讀取既有紀錄，未來缺少的次數以預覽顯示；查看不寫入資料，安排場次時才建立對應紀錄。選取區間超過 14 天僅顯示總覽。
- 子項目完成影響單筆；母項目完成影響目前整期，包括略過的次數。
- 跨期查詢須全部可見次數都完成或略過才自動收合。
- 完成依每期完成時間編號，場次連結仍使用原始 task id。
- 略過不算完成；取消略過不自動恢復原場次連結。
- 編輯只提供名稱與結束／繼續重複。已結束循環在今天仍可找到，沒有當期待辦時不提供完成操作。
- 名稱透過資料庫 trigger 同步所有既有子項目，保留完成狀態、日期和場次連結。
- 更換場次透過 move_booking_task，在單一交易內檢查權限、開始時間及任務狀態，新增新連結並移除舊連結。其他任務連結不受影響。
- 多筆完成使用一個 owner-scoped UPDATE，不依賴新 completion RPC。
- 舊版已完成的重複封存紀錄取消 archived，回到日期查詢；未完成的略過紀錄保持原狀。

## 部署

依序套用：
1. `supabase/migrations/202612070001_recurring_lifecycle.sql`
2. `supabase/migrations/202612070002_task_consistency.sql`

先套用 migration，再部署前端。第二份會同步舊標題、還原已完成的重複封存紀錄，沒有刪除待辦或預約。

`.env.local` 指向 fzwybliiubkynnjlvsmm；zashipao-staging 是 ihzovljjzimxuxlznjml。2026-12-07 已依使用者指定，透過 SQL Editor 套用上述兩份 migration 到本機連線的 fzwybliiubkynnjlvsmm；未改動 staging。遠端確認 move_ready / lifecycle_ready 為 true、標題不一致與舊重複封存筆數皆為 0。此專案未設置 supabase_migrations.schema_migrations；部署紀錄保存在此，後續 CLI 導入前需先 baseline，勿重跑這兩份 migration。

## 驗證

- `npx tsc --noEmit`
- `node --test tests/*.test.cjs`
- `PGLITE_MODULE=<PGlite 套件路徑> node tests/recurring-lifecycle-database.cjs`

隔離 PostgreSQL 測試涵蓋：讀取未來／過去不產生資料、重複產生冪等性、略過與復原、略過移除未來安排、原子批次完成、跨使用者拒絕、歷史不被改寫、停止、排程規則生效與跨期。


### 2026-12-08 場次期間限制

已在本機連線專案 `fzwybliiubkynnjlvsmm` 透過 SQL Editor 套用 `202612080001_booking_task_period.sql`。未變更 staging。重複待辦的場次開始時間以循環時區換算，必須落在子項目起訖日內；一次性待辦不受此限制。批次安排與更換場次先篩選，資料庫 trigger 防止其他入口繞過；既有連結未修改。

### 2026-12-09 過期待辦補做

`202612090001_allow_overdue_task_booking.sql` 已透過 SQL Editor 套用至本機連線的 fzwybliiubkynnjlvsmm，回傳 Success；未改 staging。前後端均只限制場次不得早於待辦期別開始日，允許期別結束後補做，原期別不變。完成統計仍依實際完成時間計算。前端期間測試 4 項與 TypeScript 檢查通過；新增資料庫回歸案例，本次未執行隔離資料庫測試。
