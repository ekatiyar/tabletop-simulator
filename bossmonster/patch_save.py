import argparse
import collections
import json
import os
import re
from pathlib import Path


TITLE = "Boss Monster Scripted Enhanced - Treasure Tracker"
TTS_HOME = Path(os.environ.get("TTS_HOME", Path.home() / "Documents/My Games/Tabletop Simulator"))
SOURCE = TTS_HOME / "Mods/Workshop/2806115501.json"
ROOT = Path(__file__).resolve().parent
CLASSES = ("Cleric", "Fighter", "Mage", "Thief", "Alien")
SCORE_COUNTERS = {
    "e74128", "4e1432", "efa624", "6cc669", "cb9fc0", "f78ced",
    "3156ef", "fef6a2", "dd96d9", "d45323", "76f9fb", "a1f6ba",
}


def identity(url):
    return re.search(r"/ugc/(\d+/[a-fA-F0-9]+)", url)[1].lower()


def deck_entry(card, inherited):
    key = str(card["CardID"] // 100)
    return card.get("CustomDeck", {}).get(key) or inherited[key]


def face_key(card, deck):
    sheet = identity(deck["FaceURL"])
    return f"{sheet}:{deck['NumWidth']}x{deck['NumHeight']}:{card['CardID'] % 100}"


def iter_cards(objects, inherited=None):
    for obj in objects:
        if "CardID" in obj:
            yield obj, deck_entry(obj, inherited or {})
        children = obj.get("ContainedObjects") or []
        if "DeckIDs" in obj and obj["DeckIDs"] != [card["CardID"] for card in children]:
            raise ValueError(f"Unexpected deck order for {obj['GUID']}")
        yield from iter_cards(children, obj.get("CustomDeck"))


def inventory(save):
    kinds = {}
    for bag in save["ObjectStates"]:
        decks = bag.get("ContainedObjects") or []
        if len(decks) == 5 and all("DeckIDs" in deck for deck in decks) and bag.get("LuaScript"):
            candidates = [(decks[0], "room"), (decks[2], "boss")]
        else:
            candidates = [
                (deck, {"Rooms": "room", "Bosses": "boss"}[deck["Nickname"].title()])
                for deck in decks
                if "DeckIDs" in deck and deck["Nickname"].lower() in {"rooms", "bosses"}
            ]
        for deck, kind in candidates:
            for _, sheet in iter_cards([deck]):
                back = identity(sheet["BackURL"])
                if kinds.setdefault(back, kind) != kind:
                    raise ValueError(f"Conflicting card back types for {back}")

    groups = collections.defaultdict(list)
    for card, deck in iter_cards(save["ObjectStates"]):
        kind = kinds.get(identity(deck["BackURL"]))
        if kind:
            groups[face_key(card, deck)].append((card, kind, deck["FaceURL"]))
    if len(groups) != 279 or sum(map(len, groups.values())) != 1427:
        raise ValueError("The save's Room and Boss inventory differs from Workshop item 2806115501")
    return groups


def manifest(groups):
    return {
        key: {"kind": group[0][1], "url": group[0][2], "copies": len(group)}
        for key, group in sorted(groups.items())
    }


def load_labels():
    labels = {}
    for path in sorted(ROOT.glob("labels-*.json")):
        for key, entry in json.loads(path.read_text()).items():
            if labels.setdefault(key, entry) != entry:
                raise ValueError(f"Conflicting labels for {key}")
    return labels


def stamp(groups, labels):
    unknown = labels.keys() - groups.keys()
    missing = groups.keys() - labels.keys()
    if unknown:
        raise ValueError(f"Unknown card faces: {', '.join(sorted(unknown))}")
    if missing:
        raise ValueError(f"{len(missing)} card faces still need verification")
    for key, entry in labels.items():
        counts = entry["counts"]
        if len(counts) != len(CLASSES) or any(type(n) is not int or n < 0 for n in counts):
            raise ValueError(f"Invalid treasure counts for {key}")
        if entry["kind"] == "miniboss":
            if groups[key][0][1] != "room" or any(counts):
                raise ValueError(f"Invalid Miniboss exclusion for {key}")
            continue
        for card, kind, _ in groups[key]:
            if kind != entry["kind"] or card["GMNotes"]:
                raise ValueError(f"Unexpected card metadata for {key}")
            card["GMNotes"] = json.dumps(
                {"bossMonsterTreasure": 1, "kind": kind, "counts": counts},
                separators=(",", ":"),
            )


def patch(save, groups, labels):
    stamp(groups, labels)
    script = save["LuaScript"]
    if not script.startswith("function onload()"):
        raise ValueError("Unexpected Global load handler")
    script = script.replace("function onload()", "function onLoad(scriptState)\n  loadTreasure(scriptState)", 1)
    script, count = re.subn(
        r"function BuildScoreTable\(\).*?\nend\b",
        "function BuildScoreTable()\n  refreshScoreboard()\nend",
        script,
        count=1,
        flags=re.S,
    )
    if not count:
        raise ValueError("Could not locate scoreboard initializer")
    save["LuaScript"] = script + "\n" + (ROOT / "treasure.lua").read_text()
    save["XmlUI"] = save["XmlUI"].replace('width="450"', 'width="320"', 1)
    save["ObjectStates"] = [obj for obj in save["ObjectStates"] if obj["GUID"] not in SCORE_COUNTERS]
    save["SaveName"] = TITLE


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", type=Path, default=SOURCE)
    parser.add_argument("--inventory", action="store_true")
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    save = json.loads(args.source.read_text(encoding="utf-8-sig"))
    groups = inventory(save)
    if args.inventory:
        print(json.dumps(manifest(groups), indent=2))
    else:
        if args.output is None:
            parser.error("--output is required for a save")
        labels = load_labels()
        patch(save, groups, labels)
        with args.output.open("x", encoding="utf-8") as output:
            json.dump(save, output, ensure_ascii=False, separators=(",", ":"))
            output.write("\n")
        print(f"{args.output} ({len(labels)} verified card faces)")


if __name__ == "__main__":
    main()
