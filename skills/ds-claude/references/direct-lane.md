# 附錄：沒有 dcq 時的直跑 lane（`ds-run.sh`）

以下只在 `command -v dcq` 找不到或使用者點名時用。不經 dcq、不走 od。內容原文搬自舊版第 2、3、4、5、6 節與「第二順位」。

## A1. 準備（opencode）

- `command -v opencode` 找不到，或沒有 OpenCode Go 登入：這次由主 session 自己做，回報裡用一句話說明要裝 `opencode` 並登入 OpenCode Go 才能派工。不自動 `npm i -g`，那是全域安裝，使用者說要才裝。
- 認證依環境：
  - **Claude Code（本機）**：`opencode auth list` 要看到 OpenCode Go。沒有就請使用者自己跑 `opencode auth login`。
  - **claude.ai／Cowork（雲端沙箱）**：沒有本機登入，需要環境變數 `OPENCODE_API_KEY`。沒有就向使用者要，只在指令內 `export`。沙箱連不到 opencode 時，回報並由主 session 自己做。
- key 不寫進任何檔案。

## A2. 工單大小檢查
派工前腳本會檢查工單大小：`SPEC.md` 超過 40 行，而且 `scope.txt` 超過 2 個 glob，就拒絕派工（`FAIL setup`）。拆成多張依序派。確定要一張做完才加 `--no-lint`。

## A3. 驗收會先跑一次
- 不用手動先跑：腳本會在派工前跑一次，現在就通過的話會拒絕派工。行為不變的重構才加 `--no-baseline`。

## A4. 派工
### 直跑 lane：ds-run.sh（`command -v dcq` 找不到或使用者點名才用；`--review` 例外，reviewer 第一審照用）

模型：實作挑 Go 訂閱裡 DeepSeek 版本最新的一隻（預設 flash，`--pro` 換 pro），審查預設走 codex；不先試 Zen 免費，所以這條 lane 不等於 od（讀自 ds-run.sh 第 94、256 行，沒實跑）。

```bash
bash <本 skill 目錄>/scripts/ds-run.sh <工作目錄>
```

用背景執行，跑完再看結果。腳本自動選最新的 flash，逾時預設 900 秒（`DS_TIMEOUT` 可改）。

預設加 `--ladder`，一條指令做完派工、重做、審查：

```bash
bash <本 skill 目錄>/scripts/ds-run.sh <工作目錄> --ladder
```

- 驗收失敗或 worker 出錯（exit 1、4）：同級重做一次，再失敗換 pro 重做一次，最多三次。`FAIL scope`、`FAIL setup` 不重做。
- 驗收通過：自動跑 `--review`（見下）。`DS_REVIEW=0` 跳過審查。
- stdout 只有一行。通過是 `PASS: … | attempts <n> | review APPROVE`。

腳本最後一行是結果：

| exit | 結果 | 意思 |
|---|---|---|
| 0 | `PASS` | 驗收通過且未超出範圍 |
| 1 | `FAIL verify` | 驗收失敗，看 `task/verify.log` |
| 2 | `FAIL scope` | 改到範圍外，或 worker 動了 `task/` 的工單檔（已還原） |
| 3 | `FAIL setup` | 派工前的條件不符，worker 沒有啟動 |
| 4 | `FAIL worker` | opencode 報錯或逾時，看 `task/exec.log` |
| 5 | `FAIL review` | 審查 REJECT，理由在同一行，全文在 `task/review.md` |


## A5. 唯讀查詢
```bash
bash <本 skill 目錄>/scripts/ds-run.sh <工作目錄> --ask "問題"
```

不用寫 `task/` 三個檔，工作目錄也不必是 git repo。答案寫在 `task/notes.md`，主 session 只讀這個檔。問題要自含：worker 看不到主對話。

結果只有三種：`PASS`（exit 0）、`FAIL scope`（exit 2，worker 改了檔案）、`FAIL worker`（exit 4，報錯、逾時或答案是空的）。改檔檢查靠 `git status` 前後比對，所以工作目錄不是 git repo 時查不到 worker 改檔。答案沒有驗收腳本把關，要拿來下結論的 `路徑:行號` 由主 session 抽查。

## A6. 裁決
`PASS … review APPROVE`：只看最後一行與 `git diff --stat <base>`（base 在 `task/base`），確認改到的檔案和預期一致就收。不逐檔讀 diff，那是審查模型做過的事。改動碰錢、資安、權限或不可逆操作時，主 session 才自己讀 diff。

`FAIL review`（exit 5）：讀 `task/review.md` 的理由。理由成立就補進 `task/SPEC.md` 與 `task/verify.sh`，再跑 `--retry --ladder`。判斷是審查誤判，主 session 讀 diff 後自己裁決。

`--ladder` 三次都失敗時：

1. **改規格**：失敗來自規格不清。修 `task/` 後跑 `--retry --ladder`，不計次數。
2. **問顧問**：看不出失敗原因、或改規格要做取捨時，有掛顧問（Claude 的 `advisor()`）先呼叫再決定改規格或接手。顧問會讀全對話；自己只整理工單目標、`task/verify.log` 與 `task/exec.log` 尾段、已試過的做法，不貼整份 diff。沒掛顧問就略過這步。
3. **主 session 接手**：保留能用的部分，或先收起 worker 的改動再自己做：`git stash push -u -m ds-claude-rollback`。收起的改動還拿得回來。

不用 `--ladder` 時手動升級：`--retry`（同級重做，改動保留，worker 會讀 `task/verify.log`），再失敗 `--retry --pro`。

`FAIL scope` 不直接重做：先看 `git status`，判斷越界的改動要留還是要還原。

worker 沒有沙箱，可以寫到 repo 外。腳本只看得到 repo 內的改動。

## A7. 紀錄

腳本把每次執行寫進 `task/dispatch-log.tsv`。主 session 接手時自己補一行，第四欄寫 runtime 名（`claude`／`codex`）。某類任務接手率到三分之一以上，下次這類就不派。

### 第二順位

第一順位找不到模型，或日誌出現額度、速率、模型不存在、未授權錯誤時，自動改用 PATH 裡的 `codex exec`。`DS_FALLBACK` 預設 `codex`，設 `0` 關閉；`DS_FALLBACK_MODEL` 指定第二順位模型；`DS_POLL` 預設每 2 秒檢查日誌，發現不可用立即終止第一順位與子行程。一般執行失敗不切換。派工使用 workspace-write，查詢與審查使用 read-only；逾時、範圍檢查與驗收照舊。第二順位做的單再由第二順位審查，等於同一家模型自審，屬降級模式。
