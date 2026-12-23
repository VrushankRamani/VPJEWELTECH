# Backup, Recovery & Cloud Backup Limitations

> **Golden Rule:** **Cloud synchronization (Phase 7) is NOT a backup.** Always keep verified local SQLite backups — ideally at least one copy on an external drive or safe cloud folder you control.

---

## 1. Local Backup Architecture

Every local backup created by [backup_service.dart](file:///D:/VPJEWELTECH/lib/core/services/backup_service.dart) uses:

1. **Consistent Snapshot:** SQLite `VACUUM INTO '<path>'` captures a clean, single-file copy even while WAL journaling is active.
2. **SHA-256 Manifest Sidecar:** Alongside every `<name>.db`, the app writes `<name>.db.manifest.json` storing `kind` (`manual` / `auto` / `safety`), `created_at`, `schema_version`, `business_count`, `file_size_bytes`, and `sha256`.
3. **Full Validation Before Success:** Checks file existence, SQLite magic header bytes (`SQLite format 3\0`), SHA-256 checksum (when manifest is present), `PRAGMA integrity_check`, `schema_migrations` compatibility (`1..v8`), and `PRAGMA foreign_key_check`.

---

## 2. Automatic Daily Local Backup & Retention (`OQ-TECH-08`)

- **Default:** Enabled, **daily (`1` day)** on app startup, retaining the **last `7` successful automatic backups**.
- **Configurable in:** **Settings → Local Backup & Restore** (toggle, frequency: 1 / 3 / 7 days, retention: 3 / 7 / 14 / 30).
- **Strict Retention Guarantee:** Automatic pruning deletes **only** the oldest files matching `auto_vp_silver_backup_*.db` (with manifest `kind == 'auto'`). It **never** deletes:
  - Manual backups (`vp_silver_backup_*.db` or files exported by the user)
  - Pre-restore safety backups (`safety_before_restore_*.db`)
- **Platform Limitation (`OQ-P6-02`):** Automatic checks run on **app startup** (no OS background service / WorkManager / Task Scheduler while the app is closed). Open the app daily to ensure daily snapshots execute.

---

## 3. Default Backup Locations

| Platform | Default Internal Backup Directory |
|---|---|
| **Windows** | `%APPDATA%\com.vpjeweltech\vp_silver_wholesale\backups\` (app support directory) |
| **Android** | App-internal support directory (`<app_files>/support/backups/`) |

Use **Settings → Create Verified Backup** to export a copy outside the app directory (USB drive, external HDD, or user-managed folder).

---

## 4. Safe Restore & Emergency Recovery

When you click **Restore from Backup**:
1. The selected `.db` file is validated (header, SHA-256 manifest checksum if present, SQLite integrity, schema version, foreign keys). Invalid/tampered files are rejected **before** touching active data.
2. A **verified pre-restore safety backup** (`safety_before_restore_*.db`) is created from the current database first.
3. The active SQLite connection closes, stale `-wal`/`-shm` sidecars are removed, and the backup file replaces the active DB.
4. The restored file is re-validated (matching the source SHA-256 checksum).
5. The app reopens SQLite with `PRAGMA foreign_keys = ON` and refreshes all views automatically.
6. **If live reopening fails** (e.g., OS file lock): the safety backup path is preserved intact and clearly displayed. Close and restart the app; if the restored file cannot open, copy `safety_before_restore_*.db` back over `vp_silver_wholesale.db` (removing any `-wal`/`-shm` files).

---

## 5. Why Supabase Cloud Sync Is NOT a Backup

- **Sync copies mistakes too:** Accidental updates or erroneous entries sync to other devices.
- **Free-tier project pausing:** Inactive Supabase free-tier projects pause automatically and require manual reactivation.
- **Limited retention:** Free tiers do not provide commercial point-in-time recovery (PITR) or guaranteed multi-year backup SLAs.
- **Best practice (3-2-1 rule):** Keep your live SQLite DB on the device, keep the **7 rolling auto-backups**, and periodically export a **manual verified backup** onto an external drive or separate storage location.
