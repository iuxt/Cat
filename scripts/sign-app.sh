#!/bin/bash
# 本地安装和发布包共用签名顺序与权限。发布只使用临时钥匙串。
set -euo pipefail
ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
KEYCHAIN=""

fail() { printf '错误：%s\n' "$*" >&2; exit 1; }

select_identity() {
    local requested="${MACOS_SIGN_IDENTITY:-}" identities line hash name selected=""
    local pattern='^[[:space:]]*[0-9]+\)[[:space:]]+([[:xdigit:]]{40})[[:space:]]+"(Apple Development: [^"]+)"$'
    if [[ "$requested" == - ]]; then
        printf '%s\n' -
        return
    fi

    identities="$(security find-identity -v -p codesigning ${KEYCHAIN:+"$KEYCHAIN"})" || fail '无法查询钥匙串中的代码签名身份。'
    if [[ "$requested" =~ ^[[:xdigit:]]{40}$ ]]; then
        requested="$(printf '%s' "$requested" | tr '[:lower:]' '[:upper:]')"
    fi
    while IFS= read -r line; do
        [[ "$line" =~ $pattern ]] || continue
        hash="${BASH_REMATCH[1]}"
        name="${BASH_REMATCH[2]}"
        [[ -z "$requested" || "$requested" == "$hash" || "$requested" == "$name" ]] || continue
        [[ -z "$selected" || "$selected" == "$hash" ]] ||
            fail '匹配到多个 Apple Development 身份，请用 MACOS_SIGN_IDENTITY 指定其中一个的完整 SHA-1 指纹。'
        selected="$hash"
    done <<< "$identities"
    if [[ -n "$KEYCHAIN" && -z "$selected" ]]; then
        fail '发布证书无效或与 MACOS_SIGN_IDENTITY 指纹不匹配。'
    fi
    [[ -n "$selected" ]] ||
        fail '未找到匹配的有效 Apple Development 身份。请用 security find-identity -v -p codesigning 检查钥匙串和 MACOS_SIGN_IDENTITY。如需临时签名，请显式设置 MACOS_SIGN_IDENTITY=-。'
    printf '%s\n' "$selected"
}

sign() {
    codesign --force --options runtime --timestamp=none --sign "$IDENTITY" ${KEYCHAIN:+--keychain "$KEYCHAIN"} "$@"
}

if [[ "$1" == --identity ]]; then
    select_identity
    exit
fi

APP_PATH="$1"
WORK_DIR="$2"
EXTENSION_PATH="$APP_PATH/Contents/PlugIns/FinderSyncExt.appex"
if [[ "${3:-}" == --github-release ]]; then
    [[ "${MACOS_SIGN_IDENTITY:-}" =~ ^[[:xdigit:]]{40}$ ]] || fail '发布需要 MACOS_SIGN_IDENTITY 的完整 SHA-1 指纹。'
    [[ -n "${MACOS_CERTIFICATE_P12_BASE64:-}" && -n "${MACOS_CERTIFICATE_PASSWORD:-}" ]] ||
        fail '请配置 MACOS_CERTIFICATE_P12_BASE64 和 MACOS_CERTIFICATE_PASSWORD。'
    KEYCHAIN="$WORK_DIR/release.keychain-db"
    P12="$WORK_DIR/identity.p12"
    PASSWORD="$MACOS_CERTIFICATE_PASSWORD"
    PAYLOAD="$MACOS_CERTIFICATE_P12_BASE64"
    unset MACOS_CERTIFICATE_PASSWORD MACOS_CERTIFICATE_P12_BASE64
    trap 'rm -f "$P12"; security delete-keychain "$KEYCHAIN" >/dev/null 2>&1 || true' EXIT
    (umask 077; printf '%s' "$PAYLOAD" | base64 -D > "$P12")
    unset PAYLOAD
    KEYCHAIN_PASSWORD="$(openssl rand -hex 32)"
    security create-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    security unlock-keychain -p "$KEYCHAIN_PASSWORD" "$KEYCHAIN"
    security import "$P12" -k "$KEYCHAIN" -f pkcs12 -P "$PASSWORD" -x -T /usr/bin/codesign >/dev/null
    rm -f "$P12"
    unset PASSWORD
    security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$KEYCHAIN_PASSWORD" "$KEYCHAIN" >/dev/null
    unset KEYCHAIN_PASSWORD
fi

IDENTITY="$(select_identity)"
if [[ "$IDENTITY" == - ]]; then
    echo 'Ad Hoc 签名（重新构建后可能需要重新授权）'
else
    echo 'Apple Development 签名'
fi
python3 "$ROOT_DIR/scripts/local-entitlements.py" "$ROOT_DIR" "$WORK_DIR/Signing"
rm -f "$APP_PATH/Contents/embedded.provisionprofile" "$EXTENSION_PATH/Contents/embedded.provisionprofile"
# 保留 Sparkle 各组件自己的权限，重新签署外层框架前先签完内部代码。
SPARKLE="$APP_PATH/Contents/Frameworks/Sparkle.framework"
for component in "$SPARKLE"/XPCServices/*.xpc "$SPARKLE/Autoupdate" "$SPARKLE/Updater.app"; do
    sign --preserve-metadata=identifier,entitlements "$component"
done
sign "$SPARKLE"
for framework in Kit CPU RAM Disk Net GPU Sensors; do
    sign "$APP_PATH/Contents/Frameworks/$framework.framework"
done
# Xcode 的 Debug 构建还会在主应用和扩展中生成动态库。
for dylib in "$APP_PATH"/Contents/MacOS/*.dylib "$EXTENSION_PATH"/Contents/MacOS/*.dylib; do
    [[ -f "$dylib" ]] || continue
    sign "$dylib"
done
# 裸可执行文件的默认签名标识符可能含有每次链接时生成的 UUID。
BUNDLE_ID="$(plutil -extract CFBundleIdentifier raw "$APP_PATH/Contents/Info.plist")"
for helper in 7zz pigz cat-pgp; do
    sign --identifier "$BUNDLE_ID.$helper" \
        --entitlements "$ROOT_DIR/Vendor/7zip/7zz.entitlements" "$APP_PATH/Contents/Helpers/$helper"
done
sign --entitlements "$WORK_DIR/Signing/FinderSyncExt.entitlements" "$EXTENSION_PATH"
sign --entitlements "$WORK_DIR/Signing/Cat.entitlements" "$APP_PATH"

if [[ "$IDENTITY" != - ]]; then
    # 在控制台不打印证书持有人的邮箱，直接让系统校验发布证书。
    codesign --verify --strict -R="identifier \"iuxt.cat\" and anchor apple generic and certificate leaf = H\"$IDENTITY\"" "$APP_PATH"
fi
