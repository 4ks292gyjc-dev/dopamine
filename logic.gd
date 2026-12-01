extends RefCounted
# Pure game rules (no nodes), so tests/test_logic.gd can run them headless.
# Units: px on a 2D side plane, y down. main.gd maps 10 px = 1 m in 3D.

const GRAVITY := 400.0
const GROUND_Y := 150.0
const PX_PER_M := 10.0
const START_X := 40.0

# id: [name, max level, base cost, parent id ("" = root)]
const UPGRADES := {
	"power": ["손가락 근력", 20, 10.0, ""],
	"landing": ["착지 보정", 10, 25.0, "power"],
	"bounce": ["튕김 탄성", 10, 40.0, "power"],
	"fizz": ["탄산 분사", 5, 60.0, "landing"],
	"fizz_pow": ["분사력", 10, 120.0, "fizz"],
	"sixpack": ["식스팩", 1, 400.0, "bounce"],
	"deposit": ["보증금 단가", 20, 80.0, "sixpack"],
}

# One continuous trip: start m, name, friction, money per m, ground height (px, never rises).
const ZONES := [
	[0.0, "방 책상", 0.35, 1.0, 15.0],
	[30.0, "마당", 0.30, 2.0, 0.0],
	[100.0, "골목길", 0.25, 3.0, 0.0],
	[250.0, "편의점 앞", 0.20, 5.0, 0.0],
	[500.0, "고속도로", 0.10, 10.0, 0.0],
	[800.0, "우주", 0.05, 20.0, 0.0],  # entered through the portal at the end of the highway; endless
]
const PORTAL_M := 800.0


static func cost(id: String, level: int) -> int:
	return int(UPGRADES[id][2] * pow(1.15, level))


static func unlocked(id: String, levels: Dictionary) -> bool:
	var parent: String = UPGRADES[id][3]
	return parent == "" or levels[parent] > 0


static func value(id: String, lv: int) -> float:
	match id:
		"power": return 160.0 * (1.0 + 0.12 * lv)  # launch speed (px/s) at full pull
		"landing": return 1.2 + 0.12 * lv  # vy/vx above this slows the cap; above 2x it flips
		"bounce": return 0.40 + 0.03 * lv
		"fizz": return float(lv)  # boosts per throw
		"fizz_pow": return 60.0 * (1.0 + 0.15 * lv)
		"sixpack": return 1.0 + lv  # caps per throw
		"deposit": return 1.0 + 0.10 * lv
	return 0.0


static func describe(id: String, lv: int) -> String:
	var v := value(id, lv)
	match id:
		"power", "fizz_pow": return "x%.2f" % (v / value(id, 0))
		"deposit": return "x%.2f" % v
		"landing": return "%.2f" % v
		"bounce": return "%d%%" % int(round(v * 100))
		"fizz": return "%d회" % int(v)
		"sixpack": return "%d개" % int(v)
	return str(v)


static func zone_index(m: float) -> int:
	var idx := 0
	for i in ZONES.size():
		if m >= ZONES[i][0]:
			idx = i
	return idx


static func zone_at(m: float) -> Array:
	return ZONES[zone_index(m)]


static func meters(x: float) -> float:
	return maxf(0.0, x - START_X) / PX_PER_M


static func ground_y(x: float) -> float:
	return GROUND_Y - zone_at(meters(x))[4]


static func new_cap(vel: Vector2) -> Dictionary:
	return {"pos": Vector2(START_X, ground_y(START_X)), "vel": vel, "state": "fly", "flipped": false, "bounces": []}


# Returns true on the frame the cap touches down (for effects).
static func step(cap: Dictionary, dt: float, lv: Dictionary) -> bool:
	if cap.state == "stop":
		return false
	if cap.state == "fly":
		cap.vel.y += GRAVITY * dt
		cap.pos += cap.vel * dt
		var g := ground_y(cap.pos.x)
		if cap.pos.y >= g and cap.vel.y > 0.0:
			cap.pos.y = g
			land(cap, value("landing", lv.landing), value("bounce", lv.bounce))
			cap.bounces.append(meters(cap.pos.x))
			return true
		return false
	var friction: float = zone_at(meters(cap.pos.x))[2]
	cap.vel.x = maxf(0.0, cap.vel.x - friction * GRAVITY * dt)
	cap.pos.x += cap.vel.x * dt
	if cap.pos.y < ground_y(cap.pos.x):  # slid off a ledge (desk edge): fall
		cap.state = "fly"
	elif cap.vel.x < 1.0:
		cap.vel = Vector2.ZERO
		cap.state = "stop"
	return false


static func land(cap: Dictionary, steep: float, rest: float) -> void:
	var ratio: float = cap.vel.y / maxf(cap.vel.x, 1.0)
	if ratio > steep * 2.0:  # way too steep: flips upside down and stops dead
		cap.vel = Vector2.ZERO
		cap.state = "stop"
		cap.flipped = true
		return
	cap.vel.x *= 0.9 if ratio <= steep else 0.55
	cap.vel.y = -cap.vel.y * rest
	if absf(cap.vel.y) < 40.0:
		cap.vel.y = 0.0
		cap.state = "slide"


static func fizz(cap: Dictionary, power: float) -> bool:
	if cap.state == "stop":
		return false
	cap.vel.x += power
	cap.vel.y = minf(cap.vel.y, -power * 0.5)
	cap.state = "fly"
	return true


# Each metre pays the rate of the zone it lies in, so far zones are worth more.
static func money(dist_m: float, deposit_lv: int) -> int:
	var total := 0.0
	for i in ZONES.size():
		var a: float = ZONES[i][0]
		var b: float = ZONES[i + 1][0] if i + 1 < ZONES.size() else INF
		total += maxf(0.0, minf(dist_m, b) - a) * ZONES[i][3]
	return int(round(total * value("deposit", deposit_lv)))
