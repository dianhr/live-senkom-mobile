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

def patch_gradle():
    candidates = [
        ROOT / "android" / "app" / "build.gradle.kts",
        ROOT / "android" / "app" / "build.gradle",
    ]
    for gradle_file in candidates:
        if not gradle_file.exists():
            continue
        is_kts = gradle_file.name.endswith(".kts")
        text = gradle_file.read_text(encoding="utf-8")

        if is_kts:
            text = re.sub(r"compileSdk\s*=\s*[^\r\n]+", "compileSdk = 36", text)
            text = re.sub(r"minSdk\s*=\s*[^\r\n]+", "minSdk = 23", text)
            text = re.sub(r"targetSdk\s*=\s*[^\r\n]+", "targetSdk = 35", text)
            # Nonaktifkan R8 minification agar kelas JNI org.webrtc.* tidak terhapus di release APK
            if "isMinifyEnabled" not in text:
                text = re.sub(
                    r"(buildTypes\s*\{\s*release\s*\{)",
                    r"\1\n            isMinifyEnabled = false\n            isShrinkResources = false",
                    text,
                    count=1,
                )
        else:
            text = re.sub(r"compileSdk(?:Version)?\s*=?\s*[^\r\n]+", "compileSdk 36", text)
            text = re.sub(r"minSdk(?:Version)?\s*=?\s*[^\r\n]+", "minSdk 23", text)
            text = re.sub(r"targetSdk(?:Version)?\s*=?\s*[^\r\n]+", "targetSdk 35", text)
            if "minifyEnabled" not in text:
                text = re.sub(
                    r"(buildTypes\s*\{\s*release\s*\{)",
                    r"\1\n            minifyEnabled false\n            shrinkResources false",
                    text,
                    count=1,
                )

        gradle_file.write_text(text, encoding="utf-8")
        print(f"Patched {gradle_file} (compileSdk=36, minSdk=23, targetSdk=35, minify=false)")

    # Tambahkan proguard-rules.pro sebagai pengaman tambahan untuk WebRTC JNI
    proguard_file = ROOT / "android" / "app" / "proguard-rules.pro"
    proguard_file.write_text(
        "-keep class org.webrtc.** { *; }\n"
        "-keep class com.cloudwebrtc.webrtc.** { *; }\n"
        "-dontwarn org.webrtc.**\n",
        encoding="utf-8",
    )
    print("Wrote android/app/proguard-rules.pro")

    # Paksa semua plugin subproject (seperti :flutter_webrtc) ikut compileSdk 36
    root_kts = ROOT / "android" / "build.gradle.kts"
    if root_kts.exists():
        txt = root_kts.read_text(encoding="utf-8")
        if "plugins.withId(\"com.android.library\")" not in txt:
            txt += """

subprojects {
    plugins.withId("com.android.library") {
        val androidExt = extensions.findByName("android")
        if (androidExt != null) {
            try {
                androidExt.javaClass.getMethod("setCompileSdk", Int::class.javaObjectType).invoke(androidExt, 36)
            } catch (_: Exception) {
                try {
                    androidExt.javaClass.getMethod("compileSdkVersion", Int::class.javaPrimitiveType).invoke(androidExt, 36)
                } catch (_: Exception) {}
            }
        }
    }
}
"""
            root_kts.write_text(txt, encoding="utf-8")
            print("Patched android/build.gradle.kts for library subprojects compileSdk=36")

    root_groovy = ROOT / "android" / "build.gradle"
    if root_groovy.exists():
        txt = root_groovy.read_text(encoding="utf-8")
        if "com.android.library" not in txt:
            txt += """

subprojects {
    plugins.withId('com.android.library') {
        android {
            compileSdk 36
        }
    }
}
"""
            root_groovy.write_text(txt, encoding="utf-8")
            print("Patched android/build.gradle for library subprojects compileSdk=36")

    # Patch langsung build.gradle plugin flutter_webrtc di pub-cache jika masih pakai compileSdk 31
    pub_cache = Path.home() / ".pub-cache" / "hosted" / "pub.dev"
    if pub_cache.exists():
        for pdir in pub_cache.glob("flutter_webrtc-*"):
            for gname in ("build.gradle", "build.gradle.kts"):
                gfile = pdir / "android" / gname
                if gfile.exists():
                    ptxt = gfile.read_text(encoding="utf-8")
                    new_ptxt = re.sub(r"compileSdkVersion\s+\d+", "compileSdkVersion 36", ptxt)
                    new_ptxt = re.sub(r"compileSdk\s*=\s*\d+", "compileSdk = 36", new_ptxt)
                    new_ptxt = re.sub(r"compileSdk\s+\d+", "compileSdk 36", new_ptxt)
                    if new_ptxt != ptxt:
                        gfile.write_text(new_ptxt, encoding="utf-8")
                        print(f"Patched plugin {gfile} -> compileSdk 36")

if __name__ == "__main__":
    patch_manifest()
    patch_main_activity()
    patch_gradle()
    copy_launcher_icons()
