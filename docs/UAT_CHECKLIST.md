# User Acceptance Testing (UAT) Checklist — Phase 8

Use this end-to-end sample wholesale scenario to verify the complete offline-first application on both **Windows** and **Android** before college submission or pilot use.

---

## Sample Scenario: Jodhpur Wholesale Ring Order

| Step | Action | Expected Result | Test Ref |
|---|---|---|---|
| 1 | Launch app offline (`Setup` → create `"Shree Silver House"`, owner, device `W1`) | Opens live Dashboard with `₹0.00` sales, zero fake data | `PLAT-01`, `PLAT-02`, `OFF-01` |
| 2 | Add Customer (`"Jodhpur Gems"`, mobile, GSTIN, opening balance `₹15,000 Dr`) | Customer saved; `Ledger` tab shows `₹15,000.00 Dr` | `LED-01` |
| 3 | Add Product (`"Silver Ring 925"`, SKU `RNG-925`, touch `925`, `per_gram`) | Saved with integer touch `92500` and business isolation | `SEC-01` |
| 4 | Enter Silver Rate `₹150,000/kg` (Settings markup = `2%`) | Selling rate shows **`₹1,53,000.00/kg`** (`₹153.00/g`); stale banner clears | `RATE-01`, `RATE-04` |
| 5 | Create & Confirm Order for `5,000 g` (`5 kg`) of Silver Ring 925 | Order `ORD-...-W1-0001` locked at `₹153/g`, total **`₹7,65,000.00`**; shows in **Customer Detail → Orders** | `ORD-01`, `ORD-03` |
| 6 | Change Silver Rate to `₹200,000/kg` | Confirmed order stays locked at `₹153/g` (`₹7,65,000.00`) | `RATE-05` |
| 7 | Record Fine Silver Deposit (`1,000 g`, tested touch `925`, `₹150/g`, `2%` deduction, `Customer-Owned`) | Fine = `925 g`, Gross = `₹138,750`, Deduction = `₹2,775`, Accepted = **`₹135,975.00`**; **Receipt PDF** prints cleanly; cash dues unchanged | `FINE-01`, `FINE-03`, `LED-08` |
| 8 | Add `1,000 g` Raw Silver `925` opening stock → Create Batch → Output `970 g @ 950` finished + `3 g @ 900` scrap | Unexplained fine difference clearly shows **`0.8 g`** (never auto-posted as loss!); complete batch updates Inventory | `MFG-01`–`MFG-03`, `STOCK-01`, `STOCK-02` |
| 9 | Pack `60 pcs` in Packing module | Remaining unpacked = `40 pcs`; stock movements unchanged | `ORD-04` |
| 10 | Create & Finalize GST Invoice (`₹3,000` sample or full order) | Sequential `INV-...-W1-0001`; PDF renders cleanly with `Rs.`; editing customer later does not change invoice snapshot | `BILL-01`, `BILL-04`, `BILL-06` |
| 11 | Record Payment `₹2,000` allocated to that invoice | Customer ledger closing balance = `Opening + Invoice - Payment` (e.g. **`₹16,000.00`**, never double-subtracted!) | `LED-02`, `LED-07` |
| 12 | Click **Statement** PDF button on Customer Detail | Multi-page statement PDF matches Ledger running balance exactly | `LED-07` |
| 13 | Create Sales Return against finalized invoice → Inspect & Restock | Stock increases ONLY after inspection confirmation; physical return stays separate from credit note | `RET-01`–`RET-05`, `STOCK-04` |
| 14 | Open **Reports** → run Sales, Dues, Ageing, Inventory, Fine Silver → Export CSV & PDF | Totals match Dashboard & Ledger; customer-owned metal separate from business stock | Phase 8 |
| 15 | Open **Settings → Local Backup & Restore** → Create Verified Backup → Tamper test → Restore | SHA-256 verified backup created; tampered file rejected; restore creates safety backup & reloads live | `BK-01`–`BK-05` |
| 16 | Close & reopen app offline | All data persists; daily auto-backup check succeeds without internet | `OFF-03`, `OFF-05` |

---

## Release Acceptance Summary
- **Local/Offline College & MVP Use:** Ready once automated tests and Windows/Android builds pass.
- **Commercial Production Use:** Still requires **Live Supabase RLS two-user verification (`OQ-P7-01`)**, **Indian CA GST validation (`OQ-P5-03`)**, **private Android release keystore**, and revisiting **SQLCipher DB encryption (`OQ-TECH-05`)**.
