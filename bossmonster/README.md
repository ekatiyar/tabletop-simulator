# Boss Monster Scripted Enhanced Plus

[Play on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3868074312)

[FastEddy1114’s Boss Monster Scripted Enhanced](https://steamcommunity.com/sharedfiles/filedetails/?id=2806115501) includes a scoreboard and manual counters. Enhanced Plus replaces the twelve counters with automatic scoring and adds treasure totals to each occupied mat.

## Reading your mat

- **Treasure.** The tracker reads your face-up Boss and the top Room in each slot if it’s face up. Turn a Room sideways to exclude it. A gold total means you’re the only player with the most treasure for that Hero class. Ties have no gold highlight.
- **Wounds and Souls.** Put Heroes in the two scoring spaces below the Boss and last Room. Face-up Heroes count as Wounds and face-down Heroes count as Souls. An ordinary Hero counts for one and an Epic Hero counts for two. The scoreboard updates with the mat.
- **Card effects and house rules.** Left-click a displayed treasure total to add one or right-click to subtract one. In chat, use `!treasure mage +1` to add a bonus even if the Mage total is hidden. Use `!treasure mage reset` to clear it. Adjustments persist across saves.

## Credits

Thanks to Eldewin for the scripting foundation, meniscus-, MiniLink and Jenna Juffuffles for the source mods, and Lily for the Kraken table. Boss Monster is a game by Brotherwise Games.

## Build the save

Subscribe to the original Workshop item and load it once to cache the JSON. Run the patcher from this directory with Python 3. Choose a new output path each time.

```sh
python3 patch_save.py --source "/path/to/Mods/Workshop/2806115501.json" --output "Boss Monster Scripted Enhanced Plus.json"
```

Copy the generated JSON into Tabletop Simulator's Saves folder and load it through Games → Save & Load. The patcher reads the three label files and embeds `treasure.lua` in the Global script.
