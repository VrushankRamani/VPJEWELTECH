# Release & Packaging Guide (Windows Portable & Android)

> **Security Rule:** Never commit signing keystores (`.jks`, `.keystore`), `key.properties`, `.env` files, or Supabase `service_role` keys to Git.

---

## 1. Windows Desktop — Portable Release Folder (No Third-Party Installer)

This project uses Flutter's official self-contained Windows release folder (no Inno Setup, MSIX, or third-party installer tool required).

### Build Command
```powershell
flutter build windows --release
```

### Output Folder
```text
D:\VPJEWELTECH\build\windows\x64\runner\Release\
```

### How to Package & Run Portably
1. Copy the **entire** `Release\` folder (do **not** copy only the `.exe` — keep `data\`, `flutter_windows.dll`, plugin DLLs, and `sqlite3.dll` together).
2. Rename the folder if desired (e.g., `VP_Silver_Wholesale_v1.0.0_Windows_x64`) and optionally ZIP it for transfer.
3. On the target Windows 10/11 (64-bit) PC:
   - Extract the folder to a writable location (e.g., `C:\Apps\VP_Silver_Wholesale\`).
   - Run `vp_silver_wholesale.exe`.
   - If Windows reports a missing `VCRUNTIME140.dll`, install the free official Microsoft Visual C++ Redistributable (x64).
4. **Data location:** Local SQLite data and backups live under `%APPDATA%\` so upgrading the portable folder preserves business data.

*(Optional cloud build flags — pass ONLY the public `anon`/publishable key, never `service_role`):*
```powershell
flutter build windows --release --dart-define=SUPABASE_URL=https://<project>.supabase.co --dart-define=SUPABASE_ANON_KEY=<publishable_key>
```

---

## 2. Android — Release Build & Signing Setup

### Current Debug Verification State
**Warning:** Until you create a private release keystore and configure `android/key.properties`, `android/app/build.gradle.kts` signs `release` builds with the **debug keystore**. A debug-signed APK is suitable **only for local testing / college demos**, **NOT** for Google Play or commercial distribution.

### Creating a Private Release Keystore (Commercial / Play Store)
1. Generate a keystore **outside** the Git repository (keep a secure offline backup — losing it prevents future Play Store updates):
   ```powershell
   keytool -genkey -v -keystore C:\secure\vp_silver_upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
   ```
2. Create an **untracked** `android/key.properties` file (ensure `key.properties`, `*.jks`, and `*.keystore` are in `.gitignore`):
   ```properties
   storePassword=<YOUR_STORE_PASSWORD>
   keyPassword=<YOUR_KEY_PASSWORD>
   keyAlias=upload
   storeFile=C:\\secure\\vp_silver_upload.jks
   ```
3. Update `android/app/build.gradle.kts` to read `key.properties` in `signingConfigs.create("release")` and assign it to `buildTypes.release` instead of `debug`.
4. Confirm `applicationId` (`com.vpjeweltech.vp_silver_wholesale`) matches your chosen permanent ID before first release.
5. Build signed APK or App Bundle:
   ```powershell
   flutter build apk --release
   flutter build appbundle --release
   ```

### Pre-Commercial Checklist
- [ ] Replace debug signing with private release keystore via untracked `key.properties`.
- [ ] Confirm GST HSN codes, tax rates, place-of-supply, and credit-note rules with a qualified Indian CA (`OQ-P5-03`).
- [ ] Revisit SQLCipher / encrypted local SQLite (`OQ-TECH-05`).
- [ ] Complete real two-user Supabase RLS isolation testing (`OQ-P7-01`) if cloud sync is enabled.
- [ ] Export and test a backup & restore on target hardware before live data entry.
