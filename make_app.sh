#!/bin/bash
# สร้าง Whisper.app bundle ที่ถูกต้อง (มี Info.plist + NSMicrophoneUsageDescription)
#
# ประกอบ + sign ใน Whisper.app.staging ก่อน แล้วสลับเข้า Whisper.app เฉพาะเมื่อ
# `codesign --verify` ผ่าน — ถ้า sign ล้ม (เช่น keychain ล็อกใน agent session)
# Whisper.app ตัวเดิมที่ใช้งานได้จะไม่ถูกแตะ และสิทธิ์ Accessibility ไม่หลุด
set -euo pipefail
cd "$(dirname "$0")"

APP_NAME="WhisperApp"          # SPM executable name (must match Package.swift target)
APP_BUNDLE="Whisper.app"       # name shown in /Applications
STAGE="$APP_BUNDLE.staging"
KEYCHAIN="${HOME}/Library/Keychains/login.keychain-db"

trap 'rm -rf "$STAGE"' EXIT

echo "🔨 Building release..."
swift build -c release

echo "📦 Assembling $APP_BUNDLE..."
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS"
mkdir -p "$STAGE/Contents/Resources"

cp ".build/release/$APP_NAME" "$STAGE/Contents/MacOS/$APP_NAME"
cp "Info.plist" "$STAGE/Contents/Info.plist"

# App icon
if [ -f "assets/Icon.icns" ]; then
    cp "assets/Icon.icns" "$STAGE/Contents/Resources/Icon.icns"
    echo "🎨 เพิ่ม app icon"
fi

# Logo (for the About window)
if [ -f "assets/logo.png" ]; then
    cp "assets/logo.png" "$STAGE/Contents/Resources/logo.png"
fi

# Embed Sparkle.framework (universal) for auto-update
SPARKLE_FW=$(find .build/artifacts -type d -name "Sparkle.framework" -path "*macos-arm64_x86_64*" 2>/dev/null | head -1)
if [ -n "$SPARKLE_FW" ]; then
    mkdir -p "$STAGE/Contents/Frameworks"
    cp -R "$SPARKLE_FW" "$STAGE/Contents/Frameworks/Sparkle.framework"
    # executable must find @rpath/Sparkle.framework → add rpath to ../Frameworks
    install_name_tool -add_rpath @loader_path/../Frameworks "$STAGE/Contents/MacOS/$APP_NAME" 2>/dev/null || true
    echo "🪄 Embed Sparkle.framework"
else
    echo "⚠️  ไม่พบ Sparkle.framework — รัน 'swift build' ก่อน make_app.sh"
fi

# Code signing:
# - "Developer ID Application" → release signing (identity คงที่ สิทธิ์ TCC อยู่ข้าม rebuild)
# - identity อื่นใน keychain (เช่น local self-signed) → dev signing ที่ identity คงที่เหมือนกัน
# - ไม่มี identity เลย → ad-hoc (สิทธิ์จะหายทุกครั้งที่ rebuild)
# WHISPER_SIGN_ID override ได้ (ใช้ทดสอบ หรือบังคับ identity)
IDENTITIES=$(security find-identity -v -p codesigning "$KEYCHAIN" 2>/dev/null || true)
DEV_ID=$(echo "$IDENTITIES" | grep "Developer ID Application" | head -1 | sed -n 's/.*"\(.*\)".*/\1/p' || true)
LOCAL_ID=$(echo "$IDENTITIES" | head -1 | sed -n 's/.*"\(.*\)".*/\1/p' || true)
if [ -n "${WHISPER_SIGN_ID:-}" ]; then
    DEV_ID=""
    LOCAL_ID="$WHISPER_SIGN_ID"
fi

sign_failed() {
    echo "❌ Code signing ล้มเหลว — ไม่ได้แตะ $APP_BUNDLE ตัวเดิม" >&2
    echo "   ถ้าเห็น errSecInternalComponent แปลว่า keychain ใช้ไม่ได้ใน session นี้" >&2
    echo "   ให้รัน ./run.sh จาก Terminal.app (ใส่รหัส keychain ถ้าถาม)" >&2
    exit 1
}

if [ -n "$DEV_ID" ]; then
    # Sign nested Sparkle.framework ก่อน (ลำดับสำคัญ — nested ต้อง sign ก่อน bundle)
    # --deep เพราะ framework มี nested executables (Autoupdate, Updater.app, XPC services)
    # ที่ต้อง sign + hardened runtime + secure timestamp ทุกตัว ไม่งั้น notarization reject
    if [ -d "$STAGE/Contents/Frameworks/Sparkle.framework" ]; then
        codesign --force --deep --sign "$DEV_ID" --options runtime --timestamp \
            "$STAGE/Contents/Frameworks/Sparkle.framework" || sign_failed
    fi
    echo "✍️  Code signing ด้วย Developer ID: $DEV_ID"
    codesign --force --options runtime --timestamp \
        --entitlements WhisperApp.entitlements \
        --sign "$DEV_ID" "$STAGE" || sign_failed
elif [ -n "$LOCAL_ID" ]; then
    # A stable local identity lets macOS preserve TCC permissions across development rebuilds.
    if [ -d "$STAGE/Contents/Frameworks/Sparkle.framework" ]; then
        codesign --force --deep --sign "$LOCAL_ID" --options runtime \
            "$STAGE/Contents/Frameworks/Sparkle.framework" || sign_failed
    fi
    echo "✍️  Code signing ด้วย local identity: $LOCAL_ID"
    codesign --force --options runtime \
        --entitlements WhisperApp.entitlements \
        --sign "$LOCAL_ID" "$STAGE" || sign_failed
else
    echo "✍️  Code signing (ad-hoc) — แนะนำให้ติดตั้ง Developer ID cert เพื่อสิทธิ์คงที่"
    codesign --force --deep --sign - "$STAGE" || sign_failed
fi

codesign --verify --deep --strict "$STAGE" || sign_failed

# สลับเข้าที่จริงเฉพาะเมื่อ bundle ใหม่ sign + verify ผ่านแล้ว
rm -rf "$APP_BUNDLE"
mv "$STAGE" "$APP_BUNDLE"

echo "✅ เสร็จ: $APP_BUNDLE"
echo "   เปิดด้วย: open $APP_BUNDLE"
