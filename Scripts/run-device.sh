#!/bin/zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROJECT="$ROOT/BookFilmJournal-iOS.xcodeproj"
SCHEME="${SCHEME:-BookFilmJournal-iOS}"
CONFIGURATION="${CONFIGURATION:-Debug}"
RENEW_BEFORE_HOURS="${RENEW_BEFORE_HOURS:-24}"
DEVICE="${1:-}"

find_device() {
    xcrun devicectl list devices --json-output - 2>/dev/null | python3 -c '
import json
import sys

data = json.load(sys.stdin)
for device in data.get("result", {}).get("devices", []):
    properties = device.get("properties", {})
    hardware = properties.get("hardware", {})
    connection = properties.get("connection", {})
    if hardware.get("platform") == "iOS" and connection.get("state") == "connected":
        print(hardware.get("udid") or device.get("identifier", ""))
        break
'
}

if [[ -z "$DEVICE" ]]; then
    DEVICE="$(find_device)"
fi
if [[ -z "$DEVICE" ]]; then
    echo "没有找到已连接的真机，请先连接 iPhone 并信任此电脑。" >&2
    exit 1
fi

settings_value() {
    local key="$1"
    xcodebuild \
        -project "$PROJECT" \
        -scheme "$SCHEME" \
        -configuration "$CONFIGURATION" \
        -destination "id=$DEVICE" \
        -showBuildSettings 2>/dev/null \
        | awk -F ' = ' -v key="$key" '$1 ~ "^[[:space:]]*" key "$" { print $2; exit }'
}

profile_expiry_epoch() {
    local profile="$1"
    local raw
    raw="$(security cms -D -i "$profile" 2>/dev/null | plutil -extract ExpirationDate raw -o - - 2>/dev/null || true)"
    [[ -n "$raw" ]] || { echo 0; return; }
    python3 - "$raw" <<'PY'
from datetime import datetime
import sys
try:
    value = datetime.fromisoformat(sys.argv[1].replace("Z", "+00:00"))
    print(int(value.timestamp()))
except Exception:
    print(0)
PY
}

format_epoch() {
    date -r "$1" "+%Y-%m-%d %H:%M:%S"
}

TARGET_BUILD_DIR="$(settings_value TARGET_BUILD_DIR)"
FULL_PRODUCT_NAME="$(settings_value FULL_PRODUCT_NAME)"
APP_PATH="$TARGET_BUILD_DIR/$FULL_PRODUCT_NAME"
PROFILE="$APP_PATH/embedded.mobileprovision"

if [[ -f "$PROFILE" ]]; then
    expiry="$(profile_expiry_epoch "$PROFILE")"
    now="$(date +%s)"
    if [[ "$expiry" -eq 0 ]]; then
        echo "无法读取当前描述文件有效期，将重新构建。"
    elif [[ "$expiry" -le "$now" ]]; then
        echo "描述文件已于 $(format_epoch "$expiry") 过期，将重新签名。"
    else
        remaining=$((expiry - now))
        echo "描述文件有效期至 $(format_epoch "$expiry")。"
        if [[ "$remaining" -le $((RENEW_BEFORE_HOURS * 3600)) ]]; then
            echo "描述文件将在 ${RENEW_BEFORE_HOURS} 小时内到期，构建时交给 Xcode 自动更新。"
        fi
    fi
else
    echo "未找到已安装构建，开始首次真机构建。"
fi

echo "使用设备：$DEVICE"
echo "开始构建 $CONFIGURATION..."
xcodebuild \
    -project "$PROJECT" \
    -scheme "$SCHEME" \
    -configuration "$CONFIGURATION" \
    -destination "id=$DEVICE" \
    -allowProvisioningUpdates \
    -allowProvisioningDeviceRegistration \
    build

TARGET_BUILD_DIR="$(settings_value TARGET_BUILD_DIR)"
FULL_PRODUCT_NAME="$(settings_value FULL_PRODUCT_NAME)"
APP_PATH="$TARGET_BUILD_DIR/$FULL_PRODUCT_NAME"
if [[ ! -d "$APP_PATH" ]]; then
    echo "构建产物不存在：$APP_PATH" >&2
    exit 1
fi

PROFILE="$APP_PATH/embedded.mobileprovision"
if [[ -f "$PROFILE" ]]; then
    expiry="$(profile_expiry_epoch "$PROFILE")"
    [[ "$expiry" -gt 0 ]] && echo "本次签名有效期至 $(format_epoch "$expiry")。"
fi

BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw -o - "$APP_PATH/Info.plist")"
echo "安装到真机..."
xcrun devicectl device install app --device "$DEVICE" "$APP_PATH"

echo "启动 $BUNDLE_ID..."
xcrun devicectl device process launch --device "$DEVICE" --terminate-existing "$BUNDLE_ID"

echo "完成。"
