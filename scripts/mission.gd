class_name Mission
extends RefCounted
## The mission ladder: one row per tier. WorldGen reads the recipe knobs, Main
## reads hvt_count and the name. Tiers beyond the table clamp to the last one.
## Keep this data-only; behaviour lives in WorldGen recipes keyed by `recipe`.

const TIERS: Array[Dictionary] = [
	# Tutorials (Joey, 2026-11-01): tiny suburbs that teach one thing each.
	# `hints` are shown by Main on the named event, once per map.
	{
		"name": "TRAINING 1", "recipe": "suburbs", "tutorial": true,
		"hvt_count": 1, "houses": 3, "bases": 0, "depots": 0, "gunship": false,
		"compound_aa": false, "escort": false, "weapon": "DRONE",
		"hints": {
			"start": "TAP A HOUSE. DRONES ARE FREE — THREE PIPS THAT RECHARGE.",
			"blast": "ORDNANCE COSTS ◆ TOKENS. WRECKING EARNS THEM. TRY HELLFIRE ON THE NEXT HOUSE.",
			"exposed": "HE'S RUNNING FOR THE HELICOPTER. DRAG TO AIM, LET GO TO FIRE.",
			"killed": "TARGET DOWN. TAP NEXT ▶ WHEN YOU'RE DONE WRECKING.",
		},
	},
	{
		"name": "TRAINING 2", "recipe": "suburbs", "tutorial": true,
		"hvt_count": 1, "houses": 4, "bases": 0, "depots": 1, "gunship": false,
		"compound_aa": true, "escort": false, "weapon": "HELLFIRE",
		"hints": {
			"start": "THE RED DOME IS AA — DRONES DIE INSIDE IT. HIT THE TURRET WITH A HELLFIRE FIRST.",
			"aa_down": "DOME'S GONE. NOW THE DRONES CAN REACH THAT HOUSE. RED BARRELS PAY A ◆ TOKEN EACH.",
			"exposed": "SCOPE'S UP. DRAG TO AIM, LET GO TO FIRE.",
			"killed": "TARGET DOWN. NEXT ▶ WHEN YOU'RE READY.",
		},
	},
	{
		"name": "TRAINING 3", "recipe": "suburbs", "tutorial": true,
		"hvt_count": 1, "houses": 6, "bases": 0, "depots": 1, "gunship": false,
		"compound_aa": true, "escort": true, "weapon": "RECON",
		"hints": {
			"start": "HE'S IN ONE OF THESE HOUSES. SEND A RECON DRONE — IT MARKS WHAT'S UNDER THE ROOFS.",
			"recon": "RED DIAMOND = TARGET. CLEAR THE AA, THEN HIT THE HOUSE.",
			"exposed": "BODYGUARDS BLOCK THE SHOT. DROP THEM FIRST, OR TAP BOMBS AND USE ORDNANCE.",
			"killed": "THAT'S THE GAME. NEXT ▶ TAKES YOU TO THE SUBURBS.",
		},
	},
	{
		# Journey difficulty (Joey, 2026-11-02): 2 targets for the first two sectors, 3 from Downtown on.
		"name": "SUBURBS", "recipe": "suburbs",
		"hvt_count": 2, "bases": 3, "depots": 3, "gunship": true,
	},
	{
		"name": "INDUSTRIAL", "recipe": "industrial",
		"hvt_count": 2, "bases": 3, "depots": 4, "gunship": true,
		"tankers": true, "apc": true, "pipelines": 2,
	},
	{
		"name": "DOWNTOWN", "recipe": "downtown",
		"hvt_count": 3, "bases": 3, "depots": 2, "gunship": true, "apc": true,
	},
	{
		# The walled 80 m base (Joey, 2026-11-03: keep the small base as its own
		# sector; the 160 m approaches come after the airport as a second visit).
		"name": "MILITARY BASE", "recipe": "military",
		"hvt_count": 3, "bases": 3, "depots": 4, "gunship": true, "apc": true,
		"hesco": true, "tank": true,
	},
	{
		# Oil field (Joey, 2026-11-02): 160 m, four leases split by a road cross,
		# each with its own pipeline to its own tank battery so one race takes a
		# quadrant, not the map. Work camps are the bases, site offices the compounds.
		"name": "OIL FIELD", "recipe": "oilfield", "size": 2,
		"hvt_count": 3, "bases": 4, "depots": 4, "gunship": true, "apc": true, "tankers": true,
	},
	{
		# Airport: runway + apron airside, terminal / hangars / fuel farm / ATC
		# landside; airliners as fuel targets, traffic overhead, bowsers on the
		# service road. `planes` = airliners parked at the start.
		# `size` 2 = a 160 m map (Joey, 2026-11-02: open recipes can be big; the
		# core stays one airport, the rest is fringe). Unit caps are per map.
		"name": "AIRPORT", "recipe": "airport", "size": 2,
		"hvt_count": 3, "bases": 3, "depots": 3, "gunship": true, "apc": true,
		"tankers": true, "planes": 5,
	},
	{
		# `size` 2 (Joey, 2026-11-02): the walled base is the 80 m core; the
		# approaches are long roads out to a ring road with checkpoints and mini
		# sites. Second visit to the base, after the airport, before the finale.
		"name": "MILITARY APPROACHES", "recipe": "military", "size": 2,
		"hvt_count": 3, "bases": 3, "depots": 4, "gunship": true, "apc": true,
		"hesco": true, "tank": true,
	},
	{
		# Trench line (Joey, 2026-11-02/03): the journey's finale. An attack pours
		# out of the far edges and works the trench lines toward your three
		# operatives in the near corner; the captain is the one HVT. Hold until
		# the reserves are spent; lose the last operative and the journey is over.
		# `mode` tells Main how the sector ends.
		"name": "TRENCH LINE", "recipe": "trench", "mode": "trench", "size": 1.5,
		"hvt_count": 1, "bases": 0, "depots": 0, "gunship": false, "pool": 170, "escort": true,
		"hints": {
			"start": "PROTECT YOUR THREE OPERATIVES (BLUE RING, YOUR CORNER). HOLD UNTIL THE ENEMY RESERVES RUN OUT.",
			"blast": "A BLAST NEAR A SQUAD SENDS IT BACK A TRENCH. RED DISCS = TROOPS CLOSE ENOUGH TO SHOOT YOUR BERM.",
			"exposed": "THE CAPTAIN'S RUNNING. DROP HIM AND THE ATTACK FALTERS.",
			"officer": "EVERY SQUAD HAS AN OFFICER (RED CAP). A SCOPE ROUND ON HIM PAYS THE TOKEN BACK.",
		},
	},
]


## Index of the first non-tutorial tier (where PLAY starts).
static func first_real() -> int:
	for i in TIERS.size():
		if not bool(TIERS[i].get("tutorial", false)):
			return i
	return 0


static func is_tutorial(i: int) -> bool:
	return bool(tier(i).get("tutorial", false))


static func tier(i: int) -> Dictionary:
	return TIERS[clampi(i, 0, TIERS.size() - 1)]


static func count() -> int:
	return TIERS.size()
