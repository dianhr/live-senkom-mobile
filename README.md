# Live Senkom — Flutter Native Android (Mode Zello + Anti-Screenshot OS)

Aplikasi Android Native (Flutter) untuk terhubung langsung ke server **Live Senkom** Anda.

## Fitur Utama
- **Anti-Screenshot & Anti-Rekam Layar Level OS (`FLAG_SECURE`)** — hasil screenshot/rekam layar otomatis hitam di Android.
- **Mode Zello Native** — tombol PTT bundar besar dengan cincin LED (`TX` merah, `RX` hijau, giliran kuning, siap indigo) + 3 tab (`PTT`, `Anggota`, `Antrean`).
- **Kompatibel 2 Arah dengan Web/PC** — anggota di HP Android Native bisa langsung bicara dengan operator di Browser PC menggunakan Opus 24 kbps + DTX + FEC.
- **Layar Tetap Menyala (`Wakelock`)** saat bertugas di dalam room.
- **Autentikasi Bearer Token** (berlaku 30 hari, terhubung ke 36.000 user MySQL server Anda).

## Cara Build APK Otomatis di Cloud (Gratis via GitHub Actions)
1. Upload dulu 3 file update server ke prod via WinSCP:
   - `.htaccess`
   - `api/db.php`
   - `api/auth.php`
2. Buat repository baru (boleh **Private**) di **GitHub.com**.
3. Upload seluruh isi folder `mobile_flutter/` ini ke repository GitHub tersebut (pastikan folder `.github/workflows/build-apk.yml` ikut ter-upload).
4. Buka tab **Actions** di GitHub → klik workflow **Build Live Senkom Android APK & AAB** → klik **Run workflow** (atau otomatis jalan saat upload).
5. Tunggu ~4 menit sampai centang hijau ✅ → unduh **`live-senkom-apk`** (file `app-release.apk` siap install di HP) atau **`live-senkom-aab`** (untuk Play Store).
