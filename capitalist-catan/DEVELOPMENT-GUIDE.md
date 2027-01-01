# Exchange implementation and tests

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

State `roll` and contract `acceptedRoll` start/default to 0, persist through save/load, and reset with a fresh scenario. Missing historical contract revisions default to 0 without consuming existing IDs/revisions. The builder registers a Lua receiver through the mod's existing completed-dice event interface, leaving native dice handling unchanged and ignoring cards-dealt notifications. Rolls during settlement or recovery are retained. An accepted agreement records the current roll when settlement commits.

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

Pass committed accepted terms and current public listings. The chart shows the latest 40 matching price observations in gold per card, grouped by resource and timing and plotted at the roll when the trade was accepted. Gold is the price unit for comparing barter offers. The barter estimator starts with a reference of 0.25 gold per card for each resource and timing. Accepted barter updates those references in contract order. Gifts display zero and leave references unchanged. History includes matching agreements even when a resource nets to zero, with four agreements per page and links to their details.

The Sells, Buys, and Closed trades sections each have four rows per page. All resources shows closed trades once with both baskets. A resource filter places closed trades on the matching buy or sell side according to the net amount at each timing. Priced sells sort lowest first and priced buys sort highest first. Negotiable orders and zero-net entries follow the priced rows. If a resource nets to zero in a closed trade, the trade appears on both sides for that resource. Selecting a row opens the full terms at the displayed revision.

## Settlement and recovery

`runtime.lua` uses the actual TTS object, player, UI, timer, and JSON functions. Tests provide those same functions through `tests/fake_tts.lua`. It reads resource cards and mixed deck contents from primary hands, serializes mutations, stages selected card GUIDs, verifies stable receipt, then commits the engine's candidate state.

Player-hand deals keep cards interactive because TTS will not register a card entering a hand with interaction disabled. A composed `onPlayerAction` guard blocks access to journal cards and their source containers while settlement/recovery is pending. Source ownership is checked for all selected cards before staging changes hand registration. Receipt checks read the expected hand, physical hand bounds, resource identity, and stable position without freezing the arriving card. Original lock/interaction flags are restored after commit or successful rollback.

A save made during settlement includes the previously committed state and an internal pending-transfer journal. Reload rolls that operation back before enabling actions. Failed transfers return surviving cards to their original owners. If an original object is missing or changed, affected players see a recovery error and can use **Retry recovery** after restoring the original objects; loading a prior save is the other recovery path. The exchange never creates replacement cards.

Ordinary save/load preserves the ledger. Selecting a fresh scenario clears exchange state with the original game's reset. Delayed script callbacks from the old generation cannot initiate new transfers.

## Lifecycle checks

The reset path invalidates old settlement callbacks and removes the obsolete card if native deck extraction finishes after scenario cleanup. This cleanup applies to the old card reference, without replaying the transfer or changing a new contract. An ordinary reload or recovery timeout does not trigger scenario cleanup.

Initial reconciliation uses the native [Global onLoad lifecycle](https://api.tabletopsimulator.com/events/#onload), then checks spawning/loading resource objects and compares physical primary-hand placement with registered hand objects. It waits while those disagree, preserving saved offers and disabling exchange actions. It does not persist inventory or infer restoration from two unchanged snapshots. Rotated hand bounds and mixed decks are covered by regression tests using [native hand transforms](https://api.tabletopsimulator.com/player/instance/#gethandtransform).

## Live testing

The builder test uses the cached Workshop template when available. It substitutes `~=` for MoonSharp’s `!=` in a temporary copy for the Lua syntax check. The generated save keeps the original script.

The automated tests simulate hand registration, delayed extraction and recovery. Check these in a multiplayer game before relying on them. Also check bid privacy, save and reload during a transfer, and scenario resets in Base, Seafarers and Explorers & Pirates.
