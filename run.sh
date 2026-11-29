#!/bin/bash
# Build + ประกอบ .app bundle แล้วเปิด (วิธีนี้ระบบจะขอสิทธิ์ไมโครโฟนได้ถูกต้อง)
cd "$(dirname "$0")"
./make_app.sh || exit 1
# ปิดตัวเก่าก่อน ไม่งั้น `open` แค่ดึงตัวที่รันอยู่ขึ้นมา (ไม่ได้ใช้ build ใหม่)
pkill -f "$PWD/Whisper.app/Contents/MacOS/WhisperApp" && sleep 1
open Whisper.app
