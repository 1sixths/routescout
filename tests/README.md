# RouteScout tests

Headless tests that run the addon against mock WoW APIs. Run them with `texlua` (Lua 5.3).

## Setup in a new workspace

The scripts use fixed paths from the workspace they were written in. After cloning the repo, link them:

```
ln -s <repo>/RouteScout /home/claude/RouteScout
ln -s <repo>/tools      /home/claude/planner
ln -s <repo>/tests      /home/claude/test
```

## Main tests

| Test | What it checks | Pass looks like |
| --- | --- | --- |
| mock25g.lua | Gear, map, side panel, Alt-pin, dungeon list | "DG ok" and "errors 0", no "map error" |
| mock25modern.lua | The same in the modern look | Same as mock25g |
| mock14m.lua | Alliance character at level 12 | "errors 0" |
| mock22g.lua | Gear and planner together | "errors 0" |
| mock27.lua | Skum (warlock) and Zul'Farrak fitting | "errors 0" |
| mock29.lua | Hully from a saved file: rows, path, WhyNot tooltips | Prints ROWS, PATH, WHY lines |
| simtest.lua, simdata_test.lua | Paladin mini-sim and tooltip coefficients | Prints weights |
| legacy_test.lua, talents_test.lua | Legacy challenges, talent reading and failures | "ALL PASSED" |

## Saved files

Some tests (mock25g, mock26-29 and others) load one of Sam's SavedVariables files from a path such as
`/mnt/user-data/uploads/25099e61-RouteScout.lua`. Those files are not in the repo. Ask Sam for a recent
`WTF/Account/<account>/SavedVariables/RouteScout.lua` and point the test's path at it.

The other files here are older one-off experiments kept for reference.
