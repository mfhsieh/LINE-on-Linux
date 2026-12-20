# 在 Linux 上執行 LINE (LINE-on-Linux)

以 Bottles 和 Wine 在 Linux 桌面執行 LINE for Windows 的安裝與設定筆記。

過去在 Linux 桌面上常透過 Chrome 擴充功能使用 LINE，但官方已於 [Chrome 版 LINE 結束服務公告](https://help.line.me/line/smartphone/sp?contentId=200001456) 說明終止該服務；由於 LINE 未提供原生的 Linux 桌面版，因此改以 Bottles 與 Wine 執行 Windows 版 LINE 作為替代方案。

> 此方法仰賴 Bottles、Wine 與 LINE 安裝程式的相容性，LINE 或相關元件更新後可能需要調整。本文不是 LINE 官方支援的安裝方式。

## 需求

- Linux 桌面環境
- Flatpak
- `openssl`、`osslsigncode`（修復特定 Windows DLL 簽章時使用）

## 安裝 Bottles

以下以 Debian / Ubuntu（`apt`）與 Flatpak 版 Bottles 為例：

```bash
sudo apt update
sudo apt install flatpak openssl osslsigncode -y
flatpak remote-add --if-not-exists flathub https://dl.flathub.org/repo/flathub.flatpakrepo
flatpak install flathub com.usebottles.bottles -y
```

## 建立 LINE Bottle

在 Bottles 中建立 Bottle，設定如下：

- 名稱：`LINE`
- 類型：應用程式
- Windows 版本：Windows 11
- 語言：繁體中文
- 相依套件：`cjkfonts`、`vcredist2022`
- 選用：Screen Scaling 設為 120 DPI（預設 96 DPI）

如需調整字型，可在 Wine「配置」工具的「桌面整合」頁籤變更預設字型；LINE 安裝後也可在「設定 → 基本設定」中選擇字型。

## 修復 DLL 簽章

新版的 LINE 安裝程式會因 DLL 簽章驗證失敗而無法安裝及執行。可使用 `osslsigncode` 為 Bottle 中指定的 Windows DLL 簽署，再重新執行安裝程式。

本專案的 [簽章修復腳本](bin/bottle_fix-line-sig.sh) 會建立自簽憑證並簽署白名單中的 DLL。

腳本憑證主體使用 `Microsoft Corporation` 名稱，但它不是 Microsoft 發行或背書的憑證；簽章只用於此 Wine/Bottles 相容性情境。執行前請先確認腳本內容及目標檔案；它會修改 LINE Bottle 內的 DLL。憑證私鑰應妥善保管，切勿用於其他檔案或散布。

腳本預設使用密碼 `1234` 產生 PKCS#12 ；可在執行前以 `PFX_PASSWORD` 環境變數覆寫（或直接在腳本中設定密碼，但**切勿將含密碼的副本 commit 回公開儲存庫**）。本機防護主要仰賴憑證目錄與檔案權限（`700` / `600`），建議仍自行設定密碼。

```bash
chmod u+x ~/bin/bottle_fix-line-sig.sh  # 建議把腳本放到 `$HOME/bin`；首次執行前，設定為可執行模式。
PFX_PASSWORD='自行設定的密碼' ~/bin/bottle_fix-line-sig.sh  # 也可直接在腳本中設定密碼
```

手動執行簽章修復前（特別是更新後），建議先停止 LINE Bottle。若白名單中的 DLL 原本就帶有其他憑證簽章（例如原廠 Microsoft 簽章），腳本會自動略過而不覆蓋。LINE 更新後若新增或替換 DLL，可能需要檢查腳本中的 `TARGET_DLLS` 白名單。簽章修復不代表 LINE 官方支援在 Linux 執行。

## 下載及安裝 LINE

1. 從 [LINE 官方 Windows 安裝程式](https://desktop.line-scdn.net/win/new/LineInst.exe) 下載 `LineInst.exe`。
2. 在 LINE Bottle 中執行安裝程式。
3. 安裝程式第一個畫面的中文可能無法正常顯示。可勾選左下角方框，再按右下角按鈕繼續；跳出新對話框，按「是」後，即開始安裝。
4. 若安裝因相依套件或 DLL 簽章錯誤而失敗，確認已安裝 `vcredist2022` 後，再依前述步驟修復簽章並重試。

## 啟動與停止

啟動 LINE Bottle（`LineLauncher` 為安裝 LINE 後，Bottles 自動登錄的程式名稱）：

```bash
flatpak run --command=bottles-cli com.usebottles.bottles run -b LINE -p LineLauncher
```

停止 LINE Bottle：

```bash
flatpak run --command=bottles-cli com.usebottles.bottles stop -b LINE
```

也可使用本專案的 [啟動腳本](bin/bottle_line.sh) 來啟動 LINE，會在每次啟動前，重新執行 [簽章修復腳本](bin/bottle_fix-line-sig.sh)：

```bash
chmod u+x ~/bin/bottle_line.sh ~/bin/bottle_fix-line-sig.sh  # 建議把腳本放到 `$HOME/bin`；首次執行前，設定為可執行模式。
PFX_PASSWORD='自行設定的密碼' ~/bin/bottle_line.sh  # 也可直接在 `bottle_fix-line-sig.sh` 腳本中設定密碼
```

停止 Bottle 或查看使用方式：

```bash
~/bin/bottle_line.sh --stop
~/bin/bottle_line.sh --help
```

## 建立桌面捷徑（選用）

下載 [LINE 圖示](https://commons.wikimedia.org/wiki/File:Line_logo.png)，存成 `~/.local/share/icons/LINE.png`，再建立 `~/.local/share/applications/LINE.desktop`：

```ini
[Desktop Entry]
Name=LINE
Comment=LINE｜始終陪伴在你身旁
# 也可直接在 `bottle_fix-line-sig.sh` 腳本中設定密碼
Exec=env "PFX_PASSWORD=自行設定的密碼" /home/USERNAME/bin/bottle_line.sh
Icon=LINE
Type=Application
Terminal=false
Categories=Network;
StartupNotify=true
```

將 `USERNAME` 換成自己的 Linux 使用者名稱，並確認 `Exec` 指向 `bottle_line.sh` 的實際位置。

## 設定黑白 Emoji 字型（選用）

1. 定義 `$BOTTLE_DIR`（所以下列步驟要在同一終端機內執行），並先停止 LINE Bottle：

```bash
BOTTLE_DIR="$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles/LINE"
flatpak run --command=bottles-cli com.usebottles.bottles stop -b LINE
```

2. 下載 [Noto Emoji](https://fonts.google.com/noto/specimen/Noto+Emoji) 字型，將 `NotoEmoji-Bold.ttf`（建議使用字重 `Bold` 的字型檔）放入 `$BOTTLE_DIR/drive_c/windows/Fonts` 目錄，並確認該目錄沒有 `seguiemj.ttf`。

3. 建立登錄檔並匯入後再次停止 Bottle：

```bash
cat > "$BOTTLE_DIR/drive_c/link_emoji.reg" <<'EOF'
Windows Registry Editor Version 5.00

[HKEY_CURRENT_USER\Software\Wine\Fonts\Replacements]
"Segoe UI Emoji"="Noto Emoji"
EOF

flatpak run --command=bottles-cli com.usebottles.bottles \
  run -b LINE -e "C:\\windows\\regedit.exe" --args "/s C:\\link_emoji.reg"
rm -f "$BOTTLE_DIR/drive_c/link_emoji.reg"

flatpak run --command=bottles-cli com.usebottles.bottles stop -b LINE
```

> [註] 彩色 Emoji 受 Wine 的 `dwrite.dll` 相容性影響，故以黑白 Emoji 可辨識為目標。另外，若 Linux 本機系統已安裝 `Segoe UI Emoji` 字型，Wine 可能會略過 `Fonts\Replacements` 對應設定。

## 測試

若要修改 `bin/` 內的腳本，可執行 [tests/run-tests.sh](tests/run-tests.sh)（使用暫存目錄與 stub 模擬，不影響本機 Bottle）與 `shellcheck bin/*.sh tests/*.sh` 驗證；GitHub Actions 亦會在 push / PR 時自動執行這兩項檢查。
