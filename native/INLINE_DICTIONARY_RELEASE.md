# Luma Windows inline dictionary and Highlight preview

This is a separate Windows x64 portable prerelease from exact source `6f23065a29f36d56d308bc232726399312e4d9b0`. It brings selected-text lookup and mark interaction closer to the existing website. The global Dictionary remains a separate saved-meanings view.

- Highlight and Note appear immediately after a valid text selection.
- When the same selection remains stable for one second, the existing bundled offline dictionary automatically displays an anchored meaning card, including part of speech, Save, More/Less and Close. No separate dictionary button or modal is needed. Exact phrase lookup and bounded passage-glossary fallback use local data. Offline definitions can differ from the website's provider; no selected passage or book CFI is added to vocabulary synchronization.
- Highlight uses the currently selected H color and toggles the exact existing mark, without recoloring other annotations or changing reading position.
- Scope-aware asynchronous lookup cancels on selection/reading position/book/owner change and dismissal. Valid visible text without a usable CFI can still be looked up, but cannot create a mark.

## Update safely

Close the old Luma window, extract the complete new ZIP to a separate folder, and run the executable there. The Windows app retains the same local data root and account identity; do not uninstall, clear local data, or run both versions concurrently. Previous editions, raw books, reading positions and annotations remain locally preserved. No book files or annotations are uploaded by this change.

## Evidence

- 151 Flutter tests passed, plus 44 focused reader tests and 3 focused hybrid tests. Locked renderer and both converter assets remain byte-pinned.
- Actual hosted Windows native V6: historical source page 17, genuine Next/Previous, staged preview22 without mutation, actual Go22, and final31 rendered with exact saved-CFI reopen. Prior historical data and raw shelf identity unchanged.
- Actual hosted Windows hybrid: selected real word “morning” on page 3; original artwork pixels and text visibly preserved. The native app automatically displayed an actual offline noun definition inline. Real Flutter control hit-tests expanded/collapsed More/Less, saved the exact dictionary meaning once in the guest vocabulary, and saved the selected local mark at the exact CFI in current H Pink (#f5b8ce). Dismissal stayed closed; reading position and previous V6 data remained unchanged.
- Same exact ZIP on a fresh Windows runner: both actual Windows OS-synthesized arrow key events produced genuine chapter paint and persisted CFIs (no Flutter-key fallback). Physical human keyboard, continuous manual drag and real account/device synchronization remain user-device checks.
- The included actual screenshots use self-authored synthetic fixtures and hosted Windows. The selection was a legitimate synthetic DOM Range, not physical dragging. A physical wide-screen capture was unavailable at the runner cap of 1028×749; prior managed-renderer evidence does not establish user-hardware FPS. No real user books or credentials were used.

This release changes only Windows selection/dictionary/mark interaction; no converter source, renderer, web deployment, account wire schema or Android build changed. The separately released Android dual package remains an offline-only, source-tested preview; actual Android runtime/cold restart/sign-in are unverified.

Checksums and machine-readable native proofs are included below.
