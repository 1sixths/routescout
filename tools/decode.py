"""Decode QuestieDB's baked TOC metadata store into plain JSON.

Usage: python3 decode.py <QuestieDB_Forever.toc> <out_dir>
Base data only (QuestieDB's Lua correction layers are not applied here).
"""
import base64, json, struct, sys, zlib, os

FIELDS = {
    "Quest": ["name", "startedBy", "finishedBy", "requiredLevel", "questLevel", "requiredRaces",
              "requiredClasses", "objectivesText", "triggerEnd", "objectives", "sourceItemId",
              "preQuestGroup", "preQuestSingle", "childQuests", "inGroupWith", "exclusiveTo",
              "zoneOrSort", "requiredSkill", "requiredMinRep", "requiredMaxRep",
              "requiredSourceItems", "nextQuestInChain", "questFlags", "specialFlags",
              "parentQuest", "reputationReward", "breadcrumbForQuestId", "breadcrumbs",
              "extraObjectives", "requiredSpell", "requiredSpecialization", "requiredMaxLevel",
              "availableUntilCompleted", "availableStartingWith", "requiredRanks", "disabledByQuest"],
    "Npc": ["name", "minLevelHealth", "maxLevelHealth", "minLevel", "maxLevel", "rank", "spawns",
            "waypoints", "zoneID", "questStarts", "questEnds", "factionID", "friendlyToFaction",
            "subName", "npcFlags"],
    "Object": ["name", "questStarts", "questEnds", "spawns", "zoneID", "factionID", "waypoints"],
    "Item": ["name", "npcDrops", "objectDrops", "itemDrops", "startQuest", "questRewards", "flags",
             "foodType", "itemLevel", "requiredLevel", "ammoType", "class", "subClass", "vendors",
             "relatedQuests", "teachesSpell"],
}
SKIP_FIELDS = {"Npc": {"waypoints"}, "Object": {"waypoints"}}


class CBOR:
    def __init__(self, b):
        self.b, self.i = b, 0

    def byte(self):
        v = self.b[self.i]; self.i += 1; return v

    def arg(self, info):
        if info < 24: return info
        n = {24: 1, 25: 2, 26: 4, 27: 8}[info]
        v = int.from_bytes(self.b[self.i:self.i + n], "big"); self.i += n; return v

    def read(self):
        ib = self.byte(); major, info = ib >> 5, ib & 31
        if major == 0: return self.arg(info)
        if major == 1: return -1 - self.arg(info)
        if major in (2, 3):
            n = self.arg(info); raw = self.b[self.i:self.i + n]; self.i += n
            return raw.decode("utf-8", "replace")
        if major == 4: return [self.read() for _ in range(self.arg(info))]
        if major == 5:
            out = {}
            for _ in range(self.arg(info)):
                k = self.read(); out[k] = self.read()
            return out
        if major == 6: self.arg(info); return self.read()
        if info == 20: return False
        if info == 21: return True
        if info in (22, 23): return None
        if info == 25:
            h = int.from_bytes(self.b[self.i:self.i + 2], "big"); self.i += 2
            return struct.unpack(">e", h.to_bytes(2, "big"))[0]
        if info == 26:
            v = struct.unpack(">f", self.b[self.i:self.i + 4])[0]; self.i += 4; return v
        if info == 27:
            v = struct.unpack(">d", self.b[self.i:self.i + 8])[0]; self.i += 8; return v
        raise ValueError(f"unsupported CBOR byte {ib:#x} at {self.i}")


def cbor(b):
    return CBOR(b).read()


def lua_list(v):
    """CBOR maps with 1..n integer keys -> lists; recurse."""
    if isinstance(v, dict):
        v = {k: lua_list(x) for k, x in v.items()}
        if v and all(isinstance(k, int) for k in v) and set(v) == set(range(1, len(v) + 1)):
            return [v[k] for k in range(1, len(v) + 1)]
        return v
    if isinstance(v, list):
        return [lua_list(x) for x in v]
    return v


def main(toc, out):
    meta = {}
    with open(toc, encoding="utf-8") as f:
        for line in f:
            if line.startswith("## X-") and ": " in line:
                k, v = line[3:].rstrip("\n").split(": ", 1)
                meta[k] = v

    def stored(key):
        v = meta.get(key)
        if v and v.startswith("~") and v.endswith("~"):
            return "".join(meta[f"{key}-{i}"] for i in range(1, int(v[1:-1]) + 1))
        return v

    os.makedirs(out, exist_ok=True)
    for ent, names in FIELDS.items():
        ids = lua_list(cbor(zlib.decompress(base64.b64decode(stored(f"X-{ent}-IDS")))))
        rows = {}
        for eid in ids:
            s = stored(f"X-{ent}-{eid}-S")
            if s is None: continue
            row = lua_list(cbor(base64.b64decode(s)))
            if isinstance(row, list):  # dense row came back as list
                row = {i + 1: v for i, v in enumerate(row)}
            mask = row.get("p", 0) or 0
            rec = {}
            for idx, name in enumerate(names, start=1):
                if name in SKIP_FIELDS.get(ent, ()): continue
                if (mask >> (idx - 1)) & 1:
                    t = stored(f"X-{ent}-{eid}-{idx}")
                    if t is not None:
                        rec[name] = lua_list(cbor(base64.b64decode(t)))
                elif idx in row:
                    rec[name] = row[idx]
            rows[eid] = rec
        with open(os.path.join(out, f"{ent.lower()}s.json"), "w") as f:
            json.dump(rows, f, separators=(",", ":"))
        print(ent, len(rows))


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
