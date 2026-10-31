class_name Mission
extends RefCounted
## The mission ladder: one row per tier. WorldGen reads the recipe knobs, Main
## reads hvt_count and the name. Tiers beyond the table clamp to the last one.
## Keep this data-only; behaviour lives in WorldGen recipes keyed by `recipe`.

const TIERS: Array[Dictionary] = [
	{
		"name": "SUBURBS", "recipe": "suburbs",
		"hvt_count": 3, "bases": 3, "depots": 3, "gunship": true,
	},
	{
		"name": "INDUSTRIAL", "recipe": "industrial",
		"hvt_count": 3, "bases": 3, "depots": 4, "gunship": true,
		"tankers": true, "apc": true, "pipelines": 2,
	},
	{
		"name": "DOWNTOWN", "recipe": "downtown",
		"hvt_count": 3, "bases": 3, "depots": 2, "gunship": true, "apc": true,
	},
	{
		"name": "MILITARY BASE", "recipe": "military",
		"hvt_count": 3, "bases": 4, "depots": 3, "gunship": true, "apc": true,
		"hesco": true, "tank": true,
	},
]


static func tier(i: int) -> Dictionary:
	return TIERS[clampi(i, 0, TIERS.size() - 1)]


static func count() -> int:
	return TIERS.size()
