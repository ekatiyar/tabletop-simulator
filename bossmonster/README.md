# Boss Monster Scripted Enhanced Plus

[Play on Steam Workshop](https://steamcommunity.com/sharedfiles/filedetails/?id=3868074312)

Track treasure, Souls and Wounds directly on the player mats. The tracker counts treasure for Clerics, Fighters, Mages, Thieves and Aliens. Put face-up Heroes in your scoring area for Wounds and face-down Heroes for Souls.

For card effects or house rules, left-click a treasure count to add one or right-click to subtract one. Type !treasure mage reset in chat to clear your Mage adjustment. Adjustments persist when you save.

Based on Boss Monster Scripted Enhanced by FastEddy1114
https://steamcommunity.com/sharedfiles/filedetails/?id=2806115501

Thanks to Eldewin for the scripting foundation, meniscus-, MiniLink and Jenna Juffuffles for the source mods, and Lily for the Kraken table. Boss Monster is a game by Brotherwise Games.

## Build the save

Subscribe to the original Workshop item and load it once to cache the JSON. Run the patcher from this directory with Python 3. Choose a new output path each time.

```sh
python3 patch_save.py --source "/path/to/Mods/Workshop/2806115501.json" --output "Boss Monster Scripted Enhanced Plus.json"
```

Copy the generated JSON into Tabletop Simulator's Saves folder and load it through Games → Save & Load. The patcher reads the three label files and embeds `treasure.lua` in the Global script.
