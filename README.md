# Tabletop Simulator

Two scripted tables for players who like trading resources and building dungeons.

| Table | What changes | Play or build |
| --- | --- | --- |
| <img src="capitalist-catan/workshop-thumbnail.png" width="200" alt="Catan Exchange and Ledger"> | **Capitalist Catan** adds a public market for resource trades. Negotiate bids privately and track future deliveries in the ledger. | [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3849416680) · [Source and tests](capitalist-catan/) |
| <img src="bossmonster/workshop-preview.jpg" width="200" alt="Boss Monster table"> | **Boss Monster Scripted Enhanced Plus** highlights the sole leader for each treasure type and replaces manual score counters with automatic Hero scoring. | [Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3868074312) · [Build the save](bossmonster/) |

## Build from a Workshop item

Subscribe to the original item linked in each project and load it once. The Python builders read the cached Workshop JSON and write a separate save. Keep your own games in separate save slots.

The default game data folder is `Documents/My Games/Tabletop Simulator` under your home directory. Set `TTS_HOME` to your game data folder if you use WSL or a custom location. You can also pass `--source` and `--output` explicitly.

Each project credits its source table and contributors. This repository contains scripts, labels, tests and previews. Game saves and backups stay local.
