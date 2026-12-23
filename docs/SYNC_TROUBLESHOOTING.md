# Sync Troubleshooting Guide

| Symptom | Likely Cause | Safe Resolution |
| --- | --- | --- |
| Status shows **Local-Only Mode** | App built without `SUPABASE_URL` / `SUPABASE_ANON_KEY` | Expected when working offline. Pass `--dart-define` flags to enable cloud sync. |
| Pending uploads stay > 0 while online | Temporary timeout, paused free-tier project, or expired session | Check Supabase Dashboard status, re-login in **Settings → Cloud Account**, then tap **Sync Now**. |
| Event marked **Failed (Permanent)** | Invalid payload, unauthorized role (e.g. Viewer attempting write), or schema mismatch | Open the Sync screen to inspect `last_error`. Fix the underlying permission or record; never delete failed financial events to hide errors. |
| **Conflict** requires review | Two devices edited the same customer or business setting offline | Open **Sync & Conflicts**, compare local vs cloud JSON snapshots, choose Keep Local / Accept Cloud (for mutable records), or leave unresolved. Immutable financial records can only be corrected via reversal/credit note. |
| Duplicate upload after app crash | App closed mid-request before receiving ACK | Safe by design: server deduplicates via `processed_sync_operations.idempotency_key`. Next retry receives ACK without duplicating records. |
| Missing `device_code` collision | Two offline devices were given the same code (e.g. both `W1`) | Assign unique codes per device (`W1`, `A1`, `W2`) in `registered_devices`. |
