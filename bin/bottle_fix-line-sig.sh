#!/bin/bash
set -euo pipefail

# 檢查必要指令是否存在。
for cmd in openssl osslsigncode; do
    command -v "$cmd" >/dev/null 2>&1 || { echo "Missing required command: $cmd" >&2; exit 1; }
done

# LINE Bottle 的磁碟目錄；後續憑證匯入與 DLL 搜尋都以此路徑為準。
BOTTLE_DIR="$HOME/.var/app/com.usebottles.bottles/data/bottles/bottles/LINE"
if [ ! -d "$BOTTLE_DIR" ]; then
    echo "Bottle directory not found: $BOTTLE_DIR" >&2
    exit 1
fi

# 保存自簽憑證、私鑰與 PKCS 檔案的個人目錄。
SIGN_DIR="$HOME/.local/share/wine-sign"

# PKCS 檔案密碼；可在執行腳本前以環境變數覆寫。
PFX_PASSWORD="${PFX_PASSWORD:-1234}"

# 建立憑證目錄，並限制只有目前使用者可存取。
mkdir -p "$SIGN_DIR" && chmod 700 "$SIGN_DIR"

# 1. 缺少 PKCS 或憑證檔時，新建 DLL 用自簽憑證。
if [ ! -f "$SIGN_DIR/code.pfx" ] || [ ! -f "$SIGN_DIR/code.crt" ]; then

    # 建立有效期 3650 天的 RSA 2048 位元自簽憑證與未加密私鑰。
    openssl req -x509 -newkey rsa:2048 -nodes -keyout "$SIGN_DIR/code.key" -out "$SIGN_DIR/code.crt" -days 3650 \
        -subj "/C=US/ST=Washington/L=Redmond/O=Microsoft Corporation/CN=Microsoft Windows" \
        -addext "extendedKeyUsage=codeSigning" \
        -addext "basicConstraints=critical,CA:TRUE"

    # 將憑證與私鑰打包為 PKCS。
    openssl pkcs12 -export -out "$SIGN_DIR/code.pfx" -inkey "$SIGN_DIR/code.key" -in "$SIGN_DIR/code.crt" -passout "pass:$PFX_PASSWORD"

    # 打包完成後移除未加密私鑰，並限制憑證與 PKCS 檔案僅供目前使用者讀寫。
    rm -f "$SIGN_DIR/code.key"
    chmod 600 "$SIGN_DIR"/*

    # 實測好像不需要將自簽憑證匯入根憑證？
    # # 暫放憑證於 Bottle 的 C 槽根目錄，供 Windows certutil 讀取。
    # cp "$SIGN_DIR/code.crt" "$BOTTLE_DIR/drive_c/code.crt"
    # # 使用 Bottles CLI 在 LINE Bottle 中執行 certutil，將憑證加入受信任根憑證存放區。
    # flatpak run --command=bottles-cli com.usebottles.bottles \
    #     run -b LINE -e "C:\\windows\\system32\\certutil.exe" --args "-addstore -f Root C:\\code.crt"
    # # 移除暫存在 Bottle C 槽根目錄的憑證副本。
    # rm -f "$BOTTLE_DIR/drive_c/code.crt"
fi

# 2. 需要檢查及簽署的 DLL 白名單。
TARGET_DLLS=(
    "gdiplus.dll"
    "dwmapi.dll"
    "msimg32.dll"
    "winhttp.dll"
    "crypt32.dll"
    "version.dll"
    "userenv.dll"
    "mfplat.dll"
    "dxgi.dll"
    "winmm.dll"
    "wtsapi32.dll"
    "bcrypt.dll"
)

found_count=0
has_error=0

# 3. 分別檢查 32 位元與 64 位元系統目錄中的白名單 DLL。
for dir in "$BOTTLE_DIR/drive_c/windows/syswow64" "$BOTTLE_DIR/drive_c/windows/system32"; do
    [ -d "$dir" ] || continue
    for name in "${TARGET_DLLS[@]}"; do

        # 以不區分大小寫方式，在該目錄第一層尋找符合名稱的第一個檔案。
        dll=$(find "$dir" -maxdepth 1 -iname "$name" -print -quit)
        if [ -n "$dll" ]; then
            found_count=$((found_count + 1))

            # 若已通過本自簽憑證驗證則略過；若有其他憑證簽章則保留原檔不覆蓋。
            if verify_out=$(osslsigncode verify -CAfile "$SIGN_DIR/code.crt" "$dll" 2>&1); then
                echo "Already signed: $dll"
                continue
            fi
            if ! grep -q "No signature found" <<<"$verify_out"; then
                echo "Skipped (already signed by another certificate): $dll" >&2
                continue
            fi

            tmp_dir=$(mktemp -d)
            tmp_file="$tmp_dir/$(basename "$dll")"

            # 使用 PKCS 憑證簽署 DLL；成功時覆蓋原檔並輸出成功訊息。
            if sign_err=$(osslsigncode sign -pkcs12 "$SIGN_DIR/code.pfx" -pass "$PFX_PASSWORD" -n "$(basename "$dll")" \
                -in "$dll" -out "$tmp_file" 2>&1 >/dev/null); then
                mv -f "$tmp_file" "$dll"
                rmdir "$tmp_dir"
                echo "Signed: $dll"
            else
                # 簽署失敗時清除暫存目錄，保留原檔並輸出錯誤訊息至 stderr。
                rm -rf "$tmp_dir"
                echo "Failed (kept original): $dll" >&2
                [ -n "$sign_err" ] && echo "$sign_err" >&2

                # 若為 PKCS#12 密碼錯誤或憑證損毀，直接中斷以免重複失敗。
                if ! openssl pkcs12 -in "$SIGN_DIR/code.pfx" -noout -passin "pass:$PFX_PASSWORD" >/dev/null 2>&1; then
                    echo "Cannot open $SIGN_DIR/code.pfx (wrong PFX_PASSWORD?)" >&2
                    exit 1
                fi
                has_error=1
            fi
        fi
    done
done

if [ "$found_count" -eq 0 ]; then
    echo "No target DLLs found under: $BOTTLE_DIR" >&2
    exit 1
fi

exit "$has_error"
