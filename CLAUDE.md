# Whisper (WhisperApp)

macOS menu-bar dictation app (Swift) — กด Fn ค้างแล้วพูด → Groq STT → LLM แก้คำ → paste ลงแอปที่ใช้อยู่

## สถานะปัจจุบัน (v1.2 — released 2026-07-05)

- **ชื่อแอป:** "Whisper" — bundle = `Whisper.app` (ใน /Applications ขึ้น "Whisper") ตั้งแต่ v1.2.3; executable ข้างในยังชื่อ `WhisperApp` (ตาม SPM target)
- **อย่า rename:** repo/GitHub URL, SPM target (`WhisperApp`), หรือ bundle ID (`com.game.whisperapp`) — กระทบ git history, SPM build, TCC permissions. เปลี่ยนชื่อ bundle dir (`Whisper.app`) ได้เพราะ TCC bind กับ bundle ID + code signature ไม่ใช่ชื่อไฟล์
- **Hotkey default:** Fn, hold-to-talk · toggle mode = เคาะ 2 ครั้งเริ่ม เคาะ 1 ครั้งหยุด (`HotkeyManager.swift`)
- **Provider:** แยกเลือกได้ระหว่าง STT กับ Polish Text; default local build คือ STT = Groq (`whisper-large-v3-turbo`), Polish = Typhoon (`typhoon-v2.1-12b-instruct`)
- **Logo:** Claude-style cream/clay paper-cut mic — mask ด้วย superellipse (n=5) เขียนด้วย Python/PIL, อย่าใช้ขอบที่ AI gen มาตรงๆ (มันเบี้ยว)
- **About window:** มีแล้ว (`AboutView.swift`) — เครดิต Gamezxz + ลิงก์

## Build & Release

- `./run.sh` — build + เปิดแอป (dev loop)
- `./make_dmg.sh` — build → sign → **notarize + staple อัตโนมัติ** (ต้องมี keychain profile `whisperapp-notary`, มีแล้วในเครื่องนี้)
- ออกเวอร์ชันใหม่: bump `Info.plist` → `./make_dmg.sh` → `gh release create vX.Y *.dmg` → แก้ลิงก์ดาวน์โหลด + badge เวอร์ชันใน `docs/index.html` (ลิงก์ตรงไปไฟล์ DMG ไม่ใช่ releases/latest)

## เว็บโปรโมต (GitHub Pages)

- https://gamezxz.github.io/WhisperApp/ — source ที่ `docs/`, ภาษาอังกฤษ, ธีม cream/clay แบบ cointh.com (Fraunces + Hanken Grotesk, palette `#f4f2ea`/`#cd6f4d` + dark mode)
- SEO ครบแล้ว: OG/Twitter card + `og.png`, JSON-LD SoftwareApplication, canonical, `robots.txt`, `sitemap.xml`
- Pages build fail เป็นครั้งคราว (transient) → retrigger: `gh api repos/Gamezxz/WhisperApp/pages/builds -X POST`

## ค้าง / ทำต่อได้

- Submit sitemap ใน Google Search Console (user ต้องทำเอง)
- JSON-LD `softwareVersion` + `downloadUrl` ใน `docs/index.html` ต้องอัปเดตทุกครั้งที่ออกเวอร์ชันใหม่

## Local patched build notes

เครื่องนี้ใช้ local patched build เพราะ official release อาจถูก Sparkle update ทับกลับมาได้:

- Patch สำคัญ: `Sources/DictationController.swift` ต้องตั้ง `language = "auto"` เพื่อให้พูดไทยปนอังกฤษดีขึ้น
- Default provider สำคัญ: `STTSettings` ควร default เป็น Groq และ `LLMSettings` ควร default เป็น Typhoon
- มี regression test ที่ `Tests/WhisperAppTests/LanguageDefaultsTests.swift`
- `Info.plist` local dev ควรตั้ง version สูงกว่า official ปัจจุบัน และ `SUEnableAutomaticChecks = false` เพื่อไม่ให้ Sparkle ทับ patch
- ก่อนเปิดใหม่หลัง update/rebuild: `rtk swift test` แล้ว `rtk zsh -lc 'pkill -f WhisperApp || true; ./run.sh'`

ถ้า auto-paste ไม่ทำงานหลัง rebuild แม้เปิด Accessibility แล้ว:

1. สาเหตุที่พบบ่อยคือ `./run.sh` sign แบบ ad-hoc ใหม่ ทำให้ macOS TCC มองเป็น binary ใหม่
2. ตรวจจาก process จริงได้ด้วย `lldb -p <PID> -o "expr -- (bool)AXIsProcessTrusted()" -o detach -o quit`
3. reset permission: `tccutil reset Accessibility com.game.whisperapp`
4. เปิด `System Settings → Privacy & Security → Accessibility`
5. ลบ `Whisper` เก่าออก แล้ว add ใหม่จาก `/Users/nattapong/Work/Projects/whisper/Whisper.app`
6. เปิด toggle ให้ `Whisper` แล้ว quit/open app ใหม่

Restart เครื่องเฉยๆ ไม่ต้อง allow ใหม่ ตราบใดที่ไม่ได้ rebuild/sign `Whisper.app` ใหม่

Known issue — build จาก agent session แล้ว sign ไม่ผ่าน:
- อาการ: `./make_app.sh` ขึ้น `errSecInternalComponent` แต่ `Whisper.app` ยังเปิดได้ พูดแล้วถอดความได้แต่ไม่ auto paste
- สาเหตุ: agent session ใช้ login keychain ไม่ได้ (`User interaction is not allowed`) ทำให้ bundle sign ไม่ครบ (`Signature=adhoc`) TCC เลยไม่ให้สิทธิ์ Accessibility
- ตรวจ: `codesign --verify --deep --strict Whisper.app` ต้องผ่าน และ `codesign -dvv Whisper.app` ต้องขึ้น `Authority=Perch Local Signing`
- แก้: build ใหม่ตอนที่ keychain ใช้ได้ (หลัง restart/login หรือรันจาก Terminal.app) แล้วให้สิทธิ์ Accessibility ใหม่ตามขั้นตอนข้างบน
- ป้องกันแล้ว: `make_app.sh` ประกอบ/sign ใน `Whisper.app.staging` แล้วสลับเข้า `Whisper.app` เฉพาะเมื่อ `codesign --verify` ผ่าน — sign ล้มจะ exit 1 และไม่แตะตัวเดิม (ทดสอบได้ด้วย `WHISPER_SIGN_ID="No Such Identity" ./make_app.sh`)
- sign ด้วย identity คงที่ ("Perch Local Signing") → designated requirement ผูกกับ certificate ไม่ใช่ cdhash จึง rebuild ได้โดยไม่ต้อง allow Accessibility ใหม่

เปิดเองตอน login: LaunchAgent `~/Library/LaunchAgents/com.game.whisperapp.login.plist` (`open` repo `Whisper.app`, RunAtLoad) — อยู่นอก repo; ถ้าย้าย repo ต้องแก้ path ในไฟล์นี้
