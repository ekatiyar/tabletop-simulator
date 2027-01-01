# Capitalist Catan

[Play The Settlers of Catan - Exchange & Ledger on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3849416680)

Trade resources now or promise delivery on a future turn. Open **Exchange** to post an offer or negotiate a bid. The public **Market** shows prices in gold, and the **Ledger** tracks outstanding deliveries.

Based on [Settlers of Catan + Expansions (Scripted)](https://steamcommunity.com/sharedfiles/filedetails/?id=2104528839) by Bmb92 and Chapeleiro_Louco.

## Run the rules tests

Run the Lua 5.2 and Python suites from this directory.

```sh
lua5.2 tests/exchange_test.lua
lua5.2 tests/exchange_regression_test.lua
lua5.2 tests/runtime_test.lua
lua5.2 tests/delivery_runtime_test.lua
lua5.2 tests/component_test.lua
lua5.2 tests/component_runtime_test.lua
lua5.2 tests/contract_model_test.lua
lua5.2 tests/contract_runtime_test.lua
lua5.2 tests/market_test.lua
lua5.2 tests/ui_test.lua
lua5.2 tests/ui_polish_test.lua
lua5.2 tests/ui_revision_test.lua
lua5.2 tests/public_screen_test.lua
LUA52="$(command -v lua5.2)" python3 -m unittest discover -s tests -p 'test_*.py' -v
```

## Engine interface

`dofile('exchange.lua')` returns a module with three operations:

```lua
local candidate, transfers, result = Exchange.propose(state, actor, command, inventory)
local projection = Exchange.view(state, viewer, inventory)
local restored, error = Exchange.restore(savedState)
```

`actor` and `viewer` are seat colors: Orange, Red, White, Purple, Blue, or Green. The runtime must derive the actor from the actual TTS callback player. `inventory` maps each seat to physical resource counts.

A basket contains `immediate` and `future` maps of canonical items (`wood`, `brick`, `sheep`, `wheat`, `ore`) to positive integer quantities. An omitted item means zero. Commands also accept a list of `{item, quantity, timing}` components; duplicate item/timing pairs are summed, with malformed or overflowing quantities rejected. Stored terms and projections always use canonical baskets. Either closed side and bid consideration may be empty, but both closed sides cannot be empty. Open fixed quantities remain nonempty.

`Exchange.restore` copies and validates the current exchange schema, version 3. It returns `nil, 'unsupported_state_version'` for unknown versions or `nil, 'invalid_state'` for corrupt data. The runtime restores cards from a pending journal before reconciling the exchange.

A successful proposal returns a new state, a physical transfer list, and `{ok = true}` with an `id` for newly posted listings, bids, or contracts. Each transfer has `from`, `to`, `item`, and `quantity`. Install the candidate only after every physical transfer succeeds. A rejected proposal returns `nil`, an empty transfer list, and `{ok = false, error = reason}`. State and inventory inputs are never modified.

### Commands

| `type` | Other fields | Authorized actor |
| --- | --- | --- |
| `reset` | None; also initializes nil state | Internal (`nil`) |
| `reconcile` | None; cancels unbacked listings/bids | Internal (`nil`) |
| `roll` | None; records a completed dice roll | Internal (`nil`) |
| `post` (closed) | `kind = 'closed'`, `give`, `receive` baskets | Publisher |
| `post` (open) | `kind = 'open_sell'` or `'open_buy'`, `bundle` basket | Publisher |
| `bid` | `listing`, listing `revision`, `fixed`, `consideration` baskets | Another seat |
| `accept` (closed) | `listing`, listing `revision` | Another seat |
| `accept` (open) | `listing`, listing `revision`, `bid`, `bidRevision` | Publisher |
| `cancel` | `listing`, listing `revision` | Publisher |
| `deny` | `bid`, bid `revision` | Publisher |
| `withdraw` | `bid`, bid `revision` | Bidder |
| `deliver` | `contract`, `leg` (1 or 2), `items` or `available = true` | Leg sender |
| `cancel_future` | `contract`, contract `revision`; request or confirm whole remaining futures cancellation | Either participant; confirmation by the other |
| `withdraw_cancellation` | `contract`, contract `revision` | Cancellation requester |

For an open sell, `fixed` is the publisher's offered subset and `consideration` is the bidder's payment. For an open buy, `fixed` is the requested subset the bidder will deliver and `consideration` is what the publisher will pay. Fixed subsets must fit the listing independently at each timing; consideration can contain either timing. Posting a bid again replaces that seat's active bid on the listing and changes its revision.

The runtime must capture revisions with displayed terms and submit those captured values on acceptance. Refreshing a stale view must not silently approve revised terms.

Contracts contain two legs with original `items` baskets, sender `from`, recipient `to`, and successful `deliveries` with basket allocations. Now components record delivery at acceptance. Future deliveries append independently; manual delivery commands still use flat item quantities and apply only to outstanding future items. Projections add `remaining` baskets, participant-only `readiness` maps by timing/item, and sender-only `canDeliver`. Completed entries are absent from `remaining` and have readiness `complete`; cancelled future items have readiness `cancelled`.

Cancellation requires both participants at the same contract revision. The first request stores `cancellation.by`; a matching request from the other participant records every remaining future amount in each leg's flat `cancelled` map. Original terms, successful deliveries, and earlier transfers stay intact. The requester may withdraw. A successful delivery clears pending consent and changes the revision only when settlement commits; failed settlement retains both. Public contract status is `Pending`, `Paid`, or `Cancelled`; cancellation requests and contract revisions appear only to participants.

State `roll` and contract `acceptedRoll` start/default to0, persist through save/load, and reset with a fresh scenario. Missing historical contract revisions default to0 without consuming existing IDs/revisions. The builder registers a Lua receiver through the mod's existing completed-dice event interface, leaving native dice handling unchanged and ignoring cards-dealt notifications. Rolls during settlement or recovery are retained. An accepted agreement records the current roll when settlement commits.

Public projections include listings and accepted contracts/deliveries. Pending bids are included only for their bidder or publisher. Other seats receive no debt readiness indicators. Projection tables are copies and may be used for UI rendering without changing durable state.

The rules engine reserves nothing. Runtime inventory reconciliation must follow physical changes and committed exchanges. Acceptance rechecks gross outgoing assets from both parties before moving any cards, and readiness always uses the debtor's current holdings.

## Market projection

`dofile('market.lua')` exposes one pure operation:

```lua
local projection = Market.project({contracts = publicContracts, listings = publicListings}, {
    resource = 'all', spot = true, future = true,
    pages = {sells = 1, buys = 1, closed = 1}, historyPage = 1
})
```

Pass committed accepted terms and current public listings. The chart shows up to 40 implied-gold prices per card, grouped by resource and timing and plotted at the roll when the trade was accepted. Gold is a display unit. The barter estimator starts with a reference of 0.25 gold per card for each resource and timing. Accepted barter updates those references in contract order. Gifts display zero and leave references unchanged. History includes matching agreements even when a resource nets to zero, with four agreements per page and links to their details.

The Sells, Buys, and Closed trades sections each have four rows per page. All resources shows closed trades once with both baskets. A resource filter places closed trades on the matching buy or sell side according to the net amount at each timing. Priced sells sort lowest first and priced buys sort highest first. Negotiable orders and zero-net entries follow the priced rows. If a resource nets to zero in a closed trade, the trade appears on both sides for that resource. Selecting a row opens the full terms at the displayed revision.

## Build the separate save

Run the builder from this directory.

```sh
python3 build_save.py
```

The builder reads `Mods/Workshop/2104528839.json` and its thumbnail under the [game data folder](../README.md#build-from-a-workshop-item). It writes a separate save and thumbnail under `Saves`.

You can select both paths explicitly:

```sh
python3 build_save.py --source "/path/to/2104528839.json" --output "/path/to/Catan - Exchange & Ledger.json"
```

Existing save or thumbnail files cause a refusal. Replacing a previously generated save requires `--overwrite` together with an explicit `--output`; the source itself cannot be the output. Keep your in-game progress in a separate save before rebuilding the scenario-selection template.

## Use in Tabletop Simulator

1. Find **Catan - Exchange & Ledger** under Games > Save & Load, then select a scenario as usual.
2. Take one of the original six seats and click **Exchange**. Each seat has its own window and form values.
3. In **New trade**, choose Closed, Open sell, or Open buy. Use **Add** on either side, select a resource, adjust its amount with +/−, and toggle **Now/Future**. Add more rows for other resources or delivery times. Either closed side may be empty; both cannot. Zero rows are omitted when you click **Post**.
4. **Market** defaults to All resources, showing the chart, open **Buys/Sells**, and a separate **Closed trades** section. Selecting a resource shows fixed and negotiable trades in its buy and sell lists. Accept a complete closed trade or **Bid** on a subset of an open listing. Fixed bid rows lock their resource and timing; you can change amounts and compose the consideration separately. Publishers accept or deny bids in **My activity**. Bidders can withdraw there. Its update dot clears for entries as you view their pages.
5. The chart shows implied gold per card from accepted trades. The **Spot** and **Future** filters work independently. **≈** marks estimates and **F** marks futures. Closed rows show both baskets with resource pictograms. My activity consistently shows what you give with a red outward arrow on the left and what you receive with a green inward arrow on the right, including incoming bids. A book row opens its full terms before any acceptance. Each side of the editor scrolls; more than twelve draft rows use additional pages without limiting the trade.
6. **Ledger** defaults to outstanding futures, five agreements per page. **Completed** shows paid and cancelled agreements; **Details** retains original terms and deliveries. The tab badge counts agreements with resources you can deliver. Use **Deliver** for selected amounts or **Available** to deliver available outstanding quantities. Manually passing cards does not update the ledger.

Posted trades reserve nothing and are canceled if their required immediate resources leave the submitting seat's primary hand. Pending bids are visible only to their bidder and the publisher. Future promises remain binding in the ledger while their owners may continue spending resources.

## Settlement and recovery

`runtime.lua` uses the actual TTS object, player, UI, timer, and JSON functions. Tests provide those same functions through `tests/fake_tts.lua`. It reads resource cards and mixed deck contents from primary hands, serializes mutations, stages selected card GUIDs, verifies stable receipt, then commits the engine's candidate state.

Player-hand deals keep cards interactive because TTS will not register a card entering a hand with interaction disabled. A composed `onPlayerAction` guard blocks access to journal cards and their source containers while settlement/recovery is pending. Source ownership is checked for all selected cards before staging changes hand registration. Receipt checks read the expected hand, physical hand bounds, resource identity, and stable position without freezing the arriving card. Original lock/interaction flags are restored after commit or successful rollback.

A save made during settlement includes the previously committed state and an internal pending-transfer journal. Reload rolls that operation back before enabling actions. Failed transfers return surviving cards to their original owners. If an original object is missing or changed, affected players see a recovery error and can use **Retry recovery** after restoring the original objects; loading a prior save is the other recovery path. The exchange never creates replacement cards.

Ordinary save/load preserves the ledger. Selecting a fresh scenario clears exchange state with the original game's reset. Delayed script callbacks from the old generation cannot initiate new transfers.

## Verification still required in the live game

Automated checks cover the real workshop template's structure and composed Global syntax. The original mod contains a MoonSharp `!=` operator: the syntax test translates it to `~=` only in a temporary check; the builder preserves the original source text.

Checkpoint 3 must verify actual UI layout and two-seat privacy, physical transfers, interrupted-operation recovery, save/reload, save-menu discovery, scenario reset, and the original production/scoring/dice behavior. Base, Seafarers, and Explorers & Pirates need live reset smoke checks. These checks are **unverified** until actually performed.

## Lifecycle checks

The reset path invalidates old settlement callbacks and removes the obsolete card if native deck extraction finishes after scenario cleanup. This cleanup applies to the old card reference, without replaying the transfer or changing a new contract. An ordinary reload or recovery timeout does not trigger scenario cleanup.

Initial reconciliation uses the native [Global onLoad lifecycle](https://api.tabletopsimulator.com/events/#onload), then checks spawning/loading resource objects and compares physical primary-hand placement with registered hand objects. It waits while those disagree, preserving saved offers and disabling exchange actions. It does not persist inventory or infer restoration from two unchanged snapshots. Rotated hand bounds and mixed decks are covered by regression tests using [native hand transforms](https://api.tabletopsimulator.com/player/instance/#gethandtransform).

Slow hand-registration and delayed-extraction cases are simulated regressions, not observations from a live TTS session. Actual game behavior remains part of checkpoint 3.

[Development history](DEVELOPMENT.md)
