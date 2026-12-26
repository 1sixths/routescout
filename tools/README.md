# RouteScout data tools

Python scripts that build the addon's data files (quests, sections, rewards, travel) from the database dumps in
`data/` and `data_full/`.

- `world/export_lua_world.py`: writes the World and Sections data files for the addon.
- `export_lua.py`: writes the older fixed-route step files.
- `export_rewards.py`: writes `RouteScout_Rewards.lua` (quest rewards and boss drops).
- `world/dungeons.py`: dungeon data (level ranges, bosses, faction-less dungeons).
- `world/travel_matrix.py`, `mz/network.py`: travel times, flight paths, boats and zeppelins (`via7`, `via10`,
  `transports`).
- `planner.py`, `common.py`, `turnin_table.py`, `merge_steps.py`: the original offline planner the addon's planner came
  from, plus helpers.
- `experiment.py`, `planner_exp.py`: experiments, kept for reference.

The scripts use fixed paths (`/home/claude/planner`). Link the folder first, as in `tests/README.md`.

`mz/` also caches large `ground_*.pkl` files that are not committed. The scripts rebuild them when they are missing,
which takes a while.
