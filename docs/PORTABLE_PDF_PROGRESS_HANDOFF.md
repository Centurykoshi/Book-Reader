# Development handoff — portable PDF reading progress

**Not a production release.** This isolated source candidate is based on `05339b55a5ab1b145d38ee568b2e919cbd3b828c` (the verified native device-approval fix). It does not include the separate formatting candidate. Do not merge into main or promote a preview without explicit review and approval.

## Why this exists

Native and web reading copies can use different conversion revisions and EPUB chapter boundaries. A CFI from one generated edition cannot reliably identify text in another. The portable metadata field `pdf-source-page-v1` instead identifies a physical original-PDF page and, when known, its normalized source-page fraction.

- The canonical PDF shelf key is the existing exact-byte fingerprint, independent of filename. A portable page is adopted only for the same PDF source/key and size; genuinely different files do not share the location.
- The web renderer uses actual visible DOM source markers, with the requested page retained only when it lies in the rendered range. A spread can contain several source pages; the existing footer label may still describe its trailing page.
- Existing local exact EPUB CFIs and marks stay local. Historical, same-conversion-revision CFIs retain their existing behavior. A newer local location wins; an incoming update for the same physical page preserves the local within-page CFI. Cross-edition fallback fractions are approximate when no exact source marker exists.
- For a new shared PDF location, the cloud payload contains only metadata (source page, fraction, variant and timestamp), never book bytes, notes, highlights or an EPUB CFI.
- Opening or restoring a saved page does not publish a new timestamp. Only genuine accepted navigation updates shared progress.
- A remote source page outside the committed partial EPUB remains a durable pending target; the available reading copy and prior local location are retained. A valid later generation can satisfy the target. A failed or unavailable target must not overwrite the saved place with page 1; a genuine new navigation may supersede it.
- The native selector and edition-preserving explicit upgrade action are a separate native change. This branch does not regenerate, migrate or delete old editions, and does not change the server schema, authentication route, credentials or database.

## Verified evidence

| Exact changed file | Git blob |
| --- | --- |
| src/store.ts | 2b457331176705c6342f61ad4357a334bb77b46d |
| src/shelf-sync.ts | 80c9fec2ce2ca531dffe4d2e2c05a32221b24cc9 |
| src/reader.ts | bdd561f2e82f951622e1077c96bb7dc5e6e0520b |
| src/main.ts | efc86145dbb74af9f80e369614218f0b5d575dd6 |

The full web client compiled with its existing production Foliate and page-turn transformations. Independent QA reviewed the exact files.

An actual local Chromium run using an original, synthetic PDF and its generated 30/31-page reading copies checked the same-byte renamed-file identity, local timestamp preference, wrong source/edition rejection, and numeric-only portable payload. The actual web app then resumed the synthetic signed-in remote source page 17 with a genuine local CFI, accepted keyboard Next to physical page 21, and sent only numeric source-page/fraction progress with no CFI. The local CFI remained saved. A remote target of page 31 with only 30 pages ready persisted without sending progress or changing the old local location. Reopening after the already-generated full reading copy was placed into the synthetic local store restored page 31 without sending unsolicited progress. No real account or production data was accessed; no external requests occurred. These are managed-browser results, not proof of two physical devices, actual account login, or the user's real books.

## Remaining acceptance gates

Repeat actual same-account Windows/Android/web tests on the user's devices when available, including newer progress on either device, private annotation integrity, and a target beyond the current checkpoint. The same-session automatic target-ready transition is implemented but the whole-app test explicitly simulated later archive arrival and reopened; independently exercise that transition before making broad claims. Review any overlap with the separate formatting work before merging. Deploy only after explicit authorization and independent release verification. The historical exact CFI and the new portable source page are different guarantees; within-page CFI synchronization across revisions is intentionally not promised.

No test books, fixture binaries, account records, or private workspace paths accompany this handoff.
