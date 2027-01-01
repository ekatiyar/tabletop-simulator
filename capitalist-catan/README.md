# Capitalist Catan

[Play The Settlers of Catan - Exchange & Ledger on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3849416680)

Trade a brick for wheat now, or agree to deliver the wheat later. The exchange moves cards between hands and keeps a record of what each player still owes.

This project adds a resource market and delivery ledger to [Settlers of Catan + Expansions (Scripted)](https://steamcommunity.com/sharedfiles/filedetails/?id=2104528839) by Bmb92 and Chapeleiro_Louco. It uses the original table’s resource cards, seats and dice rolls.

## Trading

1. Choose a scenario, take a seat and open **Exchange**. Under **New trade**, choose **Closed** to set both sides of a trade or **Open sell** or **Open buy** to invite bids.
2. Add wood, brick, sheep, wheat or ore. Choose **Now** or **Future** for each quantity and click **Post**.
3. Open **Market** to accept a fixed trade or bid on part of an open order. Only the bidder and publisher see a pending bid. Use **My activity** to review incoming bids or withdraw your own.
4. Use **Ledger** to deliver part or all of an outstanding balance. Passing cards by hand won’t update the ledger. Both players must agree to cancel outstanding deliveries.

The table’s public **Market** shows offers and price history. Prices express the estimated value of each resource in gold per card. In your Exchange window, the **Spot** and **Future** filters let you compare immediate and deferred trades.

Posting an offer reserves no cards. If you spend the cards needed for an immediate trade, the exchange can cancel your offer. Future obligations stay in the ledger. Saving and reloading preserves them. Starting a new scenario clears them.

## Build the separate save

Run the builder from this directory.

```sh
python3 build_save.py
```

The builder reads `Mods/Workshop/2104528839.json` and its thumbnail under the [game data folder](../README.md#build-from-a-workshop-item). It writes a separate save and thumbnail under `Saves`.

To set both paths explicitly, run

```sh
python3 build_save.py --source "/path/to/2104528839.json" --output "/path/to/Catan - Exchange & Ledger.json"
```

Existing save or thumbnail files cause a refusal. Replacing a previously generated save requires `--overwrite` together with an explicit `--output`; the source itself cannot be the output. Keep your in-game progress in a separate save before rebuilding the scenario-selection template.

Load the generated save through **Games → Save & Load**.

## Development

- [Run tests and inspect the exchange, market and recovery logic](DEVELOPMENT-GUIDE.md)
- [Development history](DEVELOPMENT.md)
