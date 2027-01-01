# Development history

The checkpoints below describe earlier builds and their verification.

## UI and market fixes

The launcher starts below the player list and can be dragged. The smaller exchange window is also draggable and uses parchment/brown colors drawn from Catan's cards. UI updates modify existing controls, retaining dragged positions through tab changes and inventory refreshes. Positions can reset on a full game reload. Closed trade terms, partial bids, deliveries, original contract quantities, privacy, and digital gold remain supported.

The reported one-brick open-buy failure was reproduced using the installed TTS `MoonSharp.Interpreter.dll`. Unlike stock Lua, that interpreter reused register contents for uninitialized loop locals. Explicit nil initialization fixes reconciliation, and failed reconciliation now retains the last committed state. Regression cases cover the reported post/navigation flow and stale bid callbacks.

Run the Lua suites under the actual installed interpreter from WSL with Windows .NET 8 and the .NET Framework C# compiler available:

```sh
python3 tests/run_moonsharp.py
```

The runner uses the local TTS interpreter DLL and builds its test executable under `$TMPDIR`. TTS object/UI behavior is supplied by the same test adapter; this validates language compatibility without altering a running table. Final native Lua results: 17 rules + 11 regressions + 28 runtime/UI tests pass. Python builder/update tests add 11 cases.

The market UI revision is installed in both the freshly saved progressed game and the clean-start template. The market uses aligned Trader / Offers / Wants / Action columns, five trades per page, per-seat buy/sell/fixed filters, alternating parchment rows, and resource colors for single-item bundles. Navigation, close controls, and action buttons have fixed compact dimensions. All 28 runtime cases pass under Lua 5.2 and have been validated with the installed TTS MoonSharp DLL. Live font wrapping still needs checking after loading the updated save.

Resource, bid, delivery, and gold amounts now use compact minus/count/plus buttons. Zero amounts are muted and minus is disabled at zero; there are no text input fields or input callbacks. Stable quantity callbacks handle repeated clicks, while trade callbacks retain stale-revision protection. The taller-field experiment was discarded after the user preferred button controls. All 28 runtime cases pass under Lua 5.2 and were validated against the installed TTS MoonSharp DLL. Two test-only XML searches exceeded MoonSharp’s pattern-complexity limit; simpler per-button searches passed the focused rerun. The other 26 cases passed the full native run. Actual counter appearance and pointer interaction still await the user loading the new save.


### Requests and gifts

Closed trades now accept an empty offered or requested leg. Open bids accept empty consideration, including partial gifts. At least one closed leg must contain items, and fixed open quantities and manual deliveries still require items. Empty legs display “Nothing,” have nothing to deliver, and create no artificial delivery history. The usual backing, approval, settlement, and future delivery checks apply to the populated leg.

The reported screen was captured without focus changes or game input: a closed request offered zero and asked for one sheep later. Six new regressions cover that flow, save/reload and delivery, the reverse gift, partial open buy/sell gifts, and invalid inputs. All 73 automated cases pass; the 21 primary rules cases and both new UI flows also pass using the actual TTS MoonSharp DLL. Both the clean-start template and Catan - Slot 7 - Updated Exchange are updated. The user confirmed no changes since the existing snapshot; all 323 native objects, one listing, exact global/ledger state, and thumbnail were preserved. Backups are in backups/before-unilateral-trades-20261114T013327/. No table reload occurred.


## Delivery checkpoint — 2026-11-15

Confirmed in native TTS: an otherwise identical cloned card dealt with interaction disabled never registered in the recipient hand; interaction enabled registered normally. The shared adapter now preserves native hand entry and protects transaction objects through the player-action guard. A second live failure exposed source-hand checks occurring after our own staging mutations; all selected sources are now validated before those mutations.

In a disposable copy of the latest331-object game, Orange→White sheep contract15 recorded one delivery of original card `f5ee48`, with no pending recovery and a usable, unlocked card. A two-sided Now wood/sheep trade also committed both legs, and the actual journal-card action guard returned false while pending. These test trades were discarded by reloading the named progressed save. The two named JSON/PNG pairs remain unchanged; latest preservation backup is `backups/before-delivery-checkpoint-20261115T055621Z/`.

All135 automated checks pass under Lua5.2/Python. The final eight delivery regressions pass under installed TTS MoonSharp; an earlier run also passed the30 runtime,5 component-runtime and14 UI cases before the final staging-order correction. The broader final native rerun was terminated (exit143) after the eight delivery cases passed; it is not reported as a complete rerun. Independent focused review found no remaining findings. Native rollback/retry, mixed-deck and multi-client pointer checks remain covered by automated regressions rather than claimed as live passes here.

Checkpoint1 is complete. Next: mutual future-cancellation consent and roll/resource-history model. UI polish and updates to both named saves remain later checkpoints.

## Contract model checkpoint — 2026-11-15

Checkpoint2 is complete in source: mutual cancellation, persisted completed-roll tracking, and paginated resource history. All156 automated cases pass (139 Lua,17 Python); the40 focused model/runtime/market cases also pass in installed TTS MoonSharp. Independent review found no issues and passed six additional temporary privacy/consent/chronology probes. A read-only restore of the actual331-object progressed save preserves existing ID/revision counters and projects its sheep future as Pending at roll0.

No desktop interaction or save installation occurred. Both named JSON/PNG pairs retain their checkpoint1 hashes. Next is checkpoint3: UI controls and presentation, including forwarding public status/roll metadata through the existing Advanced UI sanitizer. Native dice counting with actual game input remains for checkpoint4.


## UI checkpoint — 2026-11-15

Implemented compact ledger/details, mutual cancellation controls, selected-resource history, Roll charts with28px hover targets, success feedback and form clearing, own-listing filtering, participant chips, and shared scroll/caption styling. All167 automated checks pass. Before the final identity fix, all71 affected UI/runtime cases passed in installed TTS MoonSharp; all23 affected UI cases also pass after that fix.

A reversible native probe confirmed readable Wood text after the caption-overflow fix and hidden empty/one-row scrollbars after explicit AutoHide. The unsubmitted component was removed; no trades or cards changed. Both named save pairs remain byte-identical. Full new-UI pointer checks and deployment are still later work.

The approved review fix now uses shared participant labels with chips and explicit seat tooltips, such as “Alice · Red → Bob · Blue.” History keeps chips in visible terms and plain names/seats in tooltips. A regression covers ledger, contract details, completed deliveries, history and graph terms; independent focused validation found no remaining issues. Checkpoint3 is complete. No desktop actions or save updates occurred while applying this final fix.


## Final UI update installed — 2026-11-15

Updated **Catan - Slot 7 - Updated Exchange** and **Catan - Exchange & Ledger** from their current on-disk snapshots. Exact saved ledger/global strings, all331/239 native objects, original Global prefix/UI, unrelated fields and PNGs are preserved. Only the Global script integration changed. No state repair/reset was used; diagnostic exports are absent from both installed saves.

Original JSON/PNG backups and the verified installation report are in `backups/before-final-ui-20261115T153755Z/` (`manifest.json` before installation, `deployment.json` after). Independent preservation validation and14 builder tests passed. The current ledger restores with contract15 pending, roll0, nextId27 and nextRevision38.

Live checks are on hold as requested. TTS was closed; an initial launch attempt produced no game window. No game was loaded, no console input/card/trade actions occurred, and no temporary save was copied into Windows Saves. No further game interaction followed the hold instruction. Load the updated named progressed save when ready; full new-UI pointer/roll/recovery checks remain unperformed this checkpoint.

## Market, activity, ledger and gold revision — 2026-11-17

Ledger defaults to outstanding futures, with five compact agreements per page. Paid and cancelled contracts move to Completed; original accepted terms and delivery records remain accessible in Details. Activity, ledger and gold share the Market palette, alternating rows, typography and compact controls.

My activity shows a private unread dot for changed offers, bids and participating contracts, including cancellation requests. Only visible entries are acknowledged; updates on other pages remain unread. Ledger shows the number of agreements for which the current seat can deliver at least some outstanding resources. Notifications are session-local and derived from each seat's authorized projection.

Gold accepts any mixture of physical resources in groups of four. The resource table shows holdings, selected quantities and an exact payment summary. Physical payment uses the existing settlement journal: gold commits only after all receipts succeed, and failed payment restores cards while retaining the selection.

Simple Market has an All-resources dropdown and All/Buys/Sells controls covering fixed and negotiable listings. Advanced includes the viewer's own listings. Each order book has only Buys and Sells; negotiable orders follow priced quotes on the appropriate side.

All184 automated checks pass:160 against the installed TTS MoonSharp interpreter, plus14 builder and10 populated XML/layout checks. Regression coverage includes completed history, five-entry paging, private notifications and off-page acknowledgement, revised bids, partial delivery availability, mixed gold payment and rollback, and market filtering/order depth.

Both existing named saves were updated from their on-disk snapshots, preserving exact saved state strings, all331/239 objects, original Global prefix/UI, unrelated fields and thumbnails. Only the Global script changed. The current live test session was discarded at the user's direction. Backups, installation hashes and validation results are in `backups/before-exchange-polish-20261117T055525Z/`.

Native visual review loaded the updated progressed save through Games → Save & Load and inspected Simple/Advanced Market, My activity, Ledger and Gold. The diagonal reported in the empty Advanced chart was a seam from the overlapping brown outer background and parchment inner background. A reversible live isolation probe confirmed that removing the outer background eliminates it while retaining the chart reference line. The final source and both saves use only the parchment background; a new XML regression protects this. The24 Python checks and10 focused MoonSharp UI regressions pass after this visual fix.

The populated Wheat book displayed White's own negotiable listing beside Purple's. A UI-only selection of1 wood,1 brick and2 wheat displayed “4 resources → 1 gold” with Convert enabled; it was cleared without conversion. No card transfers or test trades were performed during this visual review. Unread notifications, full five-contract pages, paid history and failed mixed-payment rollback were exercised by automated regressions rather than newly created live trades.

## Unified Market — 2026-11-17

Removed Simple and the mode switch. The sole Market defaults to All resources, with resource-specific filters and independent Spot/Future toggles. Resource pictograms identify chart observations and book baskets; connecting lines stay within the same resource and timing. The chart keeps original contract tooltips and details navigation. Open buys and sells retain separate sections; each two-sided closed trade appears once in its own independently paginated section with both original baskets. Quantities use F for future delivery.

Activity arrows consistently show the viewer’s outgoing resources on the left and incoming resources on the right. Incoming bids reverse their displayed baskets for the listing owner; this is covered for both open buys and open sells. Own listings retain their explicit Open buy/Open sell type. Sheep now has an ivory wool body, dark head/ear and separate legs.

Both latest named saves were updated in place with only Global LuaScript changed; exact saved state strings,331/239 objects, original Global/UI, unrelated fields and thumbnails are preserved. Backup and deployment records are in `backups/before-unified-market-20261117T062406Z/`.

Native visual review confirmed the unified market, combined resource chart, pictogram baskets and closed section. A later attempt to rebuild all live UI elements for the sheep refinement was followed by a game freeze; the user restarted and reloaded. No further live UI rebuild or game commands were sent. The sheep refinement is in both files and takes effect on their next load; current live state was not replaced for this last refinement.

All190 automated checks pass (165 Lua5.2,25 Python builder/layout). The complete165-case MoonSharp run passed before the final chart-edge/quantity/icon refinements. A final39-case MoonSharp rerun printed all passes, but its process exited143 during the game restart, so it is not counted as a successful process completion. XML regressions cover resource markers at both plot edges and section height/width bounds.

## Per-resource book correction — 2026-11-17

Restored the Nov14 pricing decision. The separate Closed trades section is now exclusive to All resources. Individual resource pages decompose closed listings by net resource quantity/timing into the buy/sell book, using the existing exact-gold and floor-constrained mixed-price estimator. Sells rank ascending, buys descending; negotiable and zero-net entries remain unpriced at the end. Full-precision prices and complete original terms remain in tooltips, and acceptance always uses the original complete trade. The compact resource view hides the closed section and reduces its window height.

Regression coverage includes per-resource barter direction, exact and implied quotes, price ordering against negotiables, independent Now/Future filtering, neutral buckets, return to All resources, and full-basket acceptance from a derived quote. Verification:169 Lua5.2 checks plus26 Python builder/layout checks;43 affected cases also run against the installed TTS MoonSharp interpreter. Both latest named saves are updated with only Global LuaScript changed. No live game commands, reload or UI rebuild occurred for this correction.

## Shared table market — 2026-11-17

Both saves include a Public Market beside the Fishermen of Catan bag, on the left side of the table. The large world-space display is raised and angled toward the play area. It uses the same All-resources renderer, combined price chart, resource drawings, open buys/sells and two-sided closed trades as the private Market. It stays visible while every Exchange menu is closed and updates after committed exchange changes. All players, including spectators, can use its shared independent pagination. Trade actions remain in private Exchange menus; no balances or pending bids reach the display.

The builder adds one locked unit-scale BlockSquare anchor (`ca7ca7`) with a large attached UI plane. Unit scale keeps text and resource drawings undistorted. Subsequent updates retain the object and its transform. Existing objects, exact global saved state, original script prefix and thumbnails remain intact. The object is outside the original scenario cleanup rules; resetting a scenario clears its market data through the ordinary exchange reset. UI XML mounts once per object; later updates change attributes and wait for native UI loading to finish.

Verification covers public/private chart parity, mixed estimated prices, privacy, shared spectator paging, private-filter independence, cancellation page clamping, reset, asynchronous UI mounting, builder idempotence/collision refusal, and generated XML fit. No live game commands, reloads or global UI rebuilds were used for this addition. The screen’s native appearance and placement still need inspection after loading an updated save.

Both latest named saves were installed from their on-disk snapshots, adding exactly one anchor each (332/240 objects). Backup, installed hashes and preservation checks: `backups/before-public-market-20261117T070316Z/`. All205 local checks pass; the7 public-screen cases and27 private UI cases also pass the installed MoonSharp interpreter. The running session was untouched.

Native orientation correction: the user loaded the new screen and reported it upside down. A native screenshot confirmed the whole panel was rotated180 degrees. Set only the live object UI root's `rotation` attribute to `0 0 180`; a second screenshot confirmed the heading/chart/books upright. No XML rebuild, game reload or trade/state mutation occurred. The same root rotation is in source and both named saves, with only Global LuaScript changed. All13 XML/layout checks pass, including the world screen rotation assertion. The new screen's placement has now been observed in the running table; it sits outside the Fishermen bag side and clears the playing area.
