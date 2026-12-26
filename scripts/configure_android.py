"""
Skrip otomatis yang dijalankan GitHub Actions setelah `flutter create`:
1. Mengaktifkan FLAG_SECURE (Anti-Screenshot & Anti-Rekam Layar level OS Android) di MainActivity.kt
2. Menambahkan izin Android (INTERNET, RECORD_AUDIO, MODIFY_AUDIO_SETTINGS, WAKE_LOCK, BLUETOOTH) & label "Live Senkom"
3. Mengganti ikon launcher Android dengan assets/senkom.png
"""
import os
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
MANIFEST = ROOT / "android" / "app" / "src" / "main" / "AndroidManifest.xml"
RES_DIR = ROOT / "android" / "app" / "src" / "main" / "res"
LOGO_SRC = ROOT / "assets" / "senkom.png"

PERMISSIONS = [
    "android.permission.INTERNET",
    "android.permission.RECORD_AUDIO",
    "android.permission.MODIFY_AUDIO_SETTINGS",
    "android.permission.WAKE_LOCK",
    "android.permission.BLUETOOTH",
    "android.permission.BLUETOOTH_CONNECT",
]

def patch_manifest():
    text = MANIFEST.read_text(encoding="utf-8")
    perm_lines = []
    for p in PERMISSIONS:
        if p not in text:
            perm_lines.append(f'    <uses-permission android:name="{p}" />')
    if perm_lines:
        text = text.replace("<application", "\n".join(perm_lines) + "\n    <application", 1)
    text = re.sub(r'android:label="[^"]*"', 'android:label="Live Senkom"', text, count=1)
    MANIFEST.write_text(text, encoding="utf-8")
    print("Patched AndroidManifest.xml")

def patch_main_activity():
    kt_files = list((ROOT / "android" / "app" / "src" / "main" / "kotlin").rglob("MainActivity.kt"))
    for kt in kt_files:
        content = kt.read_text(encoding="utf-8")
        if "FLAG_SECURE" in content:
            continue
        pkg_match = re.search(r"package\s+[\w.]+", content)
        pkg_line = pkg_match.group(0) if pkg_match else "package id.senkom.live.live_mobile"
        new_content = f"""{pkg_line}

import android.os.Bundle
import android.view.WindowManager
import io.flutter.embedding.android.FlutterActivity

class MainActivity: FlutterActivity() {{
    override fun onCreate(savedInstanceState: Bundle?) {{
        super.onCreate(savedInstanceState)
        // Anti-Screenshot & Anti-Screen Recording level OS Android
        window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
    }}
}}
"""
        kt.write_text(new_content, encoding="utf-8")
        print(f"Patched {kt} with FLAG_SECURE")

def copy_launcher_icons():
    if not LOGO_SRC.exists():
        return
    for mipmap in RES_DIR.glob("mipmap-*"):
        target = mipmap / "ic_launcher.png"
        if target.exists():
            shutil.copyfile(LOGO_SRC, target)
    print("Updated Android launcher icons with senkom.png")

if __name__ == "__main__":
    patch_manifest()
    patch_main_activity()
    copy_launcher_icons()
