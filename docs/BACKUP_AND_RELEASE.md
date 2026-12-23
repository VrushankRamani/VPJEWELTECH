# Local Backup, Restore & Production Release Guide (Phase 8)

## 1. Local Backup Locations

All backups are stored as self-contained `.ssbak` JSON envelopes containing:
- Backup manifest (`format`, `format_version`, `schema_version`, `app_version`, `created_at`, `business_count`, `device_series_code`, `db_size_bytes`, `sha256`).
- Base64-encoded SQLite database bytes captured **after** `PRAGMA wal_checkpoint(TRUNCATE);` (and `VACUUM INTO` when supported) so uncommitted WAL data is never lost (`BK-01`).

### Default App Backups Directory
- **Windows:** `%APPDATA%\<company>\<app>\backups\` (exact path returned by `getApplicationSupportDirectory()` + `\backups\`, displayed live inside **Settings → Backup & Restore**).
- **Android:** App-private internal storage `<appSupportDir>/backups/` (accessible inside the app; use **Export Backup** to save a copy to Downloads, Drive, or external storage via the system file picker).

### Pre-Restore Safety Backups
Whenever you restore a backup file, the app **automatically creates a safety backup** (`pre_restore_<timestamp>.ssbak`) of the current database before replacing any bytes (`BK-04`).

### Automatic Local Backup
Enable **Automatic Local Backup** in **Settings → Backup & Restore** and configure:
- Interval (in days, default `1` day)
- Retention count (keeps the newest `N` auto backups, default `7`)

On app startup, if enabled and due, the app runs a silent local backup without needing internet or Supabase.

---

## 2. Cloud Sync Is NOT a Guaranteed Backup

- Supabase free-tier projects pause after ~7 days of inactivity and do **not** guarantee commercial point-in-time backup retention.
- Cloud sync propagates edits and deletions; it is not a replacement for verified offline local backups.
- Local backup & restore work **100% offline** with cloud sync disabled (`BK-05`).
- Keep periodic exported `.ssbak` copies on an external USB drive or trusted private storage.

---

## 3. Multi-Device `device_series_code` Warning

Every `.ssbak` manifest records the source device's `device_series_code` (e.g., `D1`).
- If you **restore onto a second device**, immediately update **Settings → Device Series Code** (e.g., change `D1` → `D2`) before issuing new invoices or orders so two offline devices never generate colliding document numbers (`BILL-08`).

---

## 4. Restore Validation Checks (`BK-02`–`BK-04`)

Before touching the live database, restore verifies:
1. Valid JSON container with `format == "silvershop_backup"`.
2. Required manifest fields present.
3. `schema_version <= AppDatabase.latestVersion` (rejects newer unsupported schemas cleanly).
4. Exact SHA-256 checksum match of decoded SQLite bytes (rejects tampered or truncated files — `BK-03`).
5. Valid SQLite file header (`SQLite format 3\0`).
6. `PRAGMA integrity_check;` returns `ok` on a temporary copy.
7. Explicit user confirmation warning that existing local data will be replaced.

---

## 5. Android `applicationId` & Release Signing (`TQ-04`)

The project currently keeps `applicationId = "com.example.silvershop_management"` in `android/app/build.gradle.kts` during development. **Do not publish to the Play Store with `com.example.*`.**

Before a production/Play Store release:
1. Pick a unique reverse-domain package ID (e.g., `in.yourbusiness.silvershop`).
2. Update `namespace` and `applicationId` in `android/app/build.gradle.kts` (and matching package path in `android/app/src/main/kotlin/...`).
3. Create your own private upload keystore **outside Git** (never commit `*.jks`, `*.keystore`, or `android/key.properties` — all are already excluded in `.gitignore`).
4. Configure release signing in `android/app/build.gradle.kts` reading `android/key.properties`.
5. Run:
   ```bash
   flutter build appbundle --release
   # or, if using optional Supabase sync:
   flutter build appbundle --release \
     --dart-define=SUPABASE_URL=https://<project-ref>.supabase.co \
     --dart-define=SUPABASE_ANON_KEY=<your-public-anon-key>
   ```

---

## 6. GST / Tax Compliance Notice

Sales totals, GST splits (CGST/SGST/IGST), HSN fields, and invoice PDFs are configurable templates. Have your business accountant confirm tax rates, rounding, invoice numbering, and statutory requirements before production use.
