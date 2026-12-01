extends RefCounted
# Pure game rules (no nodes), so tests/test_logic.gd can run them headless.

const GRAVITY := 400.0
const GROUND_Y := 150.0
const PX_PER_M := 10.0
const START_X := 40.0

# id: [name, branch, max level, base cost]
const UPGRADES := {
	"power": ["근력", "손가락", 20, 10.0],
	"landing": ["착지 보정", "손가락", 10, 25.0],
	"bounce": ["튕김 탄성", "손가락", 10, 40.0],
	"fizz": ["탄산 분사", "탄산", 5, 60.0],
	"fizz_pow": ["분사력", "탄산", 10, 120.0],
	"sixpack": ["식스팩", "식스팩", 1, 400.0],
	"deposit": ["보증금 단가", "식스팩", 20, 80.0],
}

# Course zones by distance: start m, name, friction, money per m, sky, far layer, ground, ground line
const ZONES := [
	[0.0, "책상", 0.35, 1.0, Color("e8c9a0"), Color("c99a6b"), Color("8a5a35"), Color("6b4226")],
	[30.0, "교실 복도", 0.15, 2.0, Color("a8d8d0"), Color("6fa8a0"), Color("c8c8c0"), Color("909088")],
	[100.0, "골목길", 0.25, 3.0, Color("f0a868"), Color("905050"), Color("605860"), Color("403840")],
	[250.0, "편의점 앞", 0.20, 5.0, Color("283060"), Color("50c0a0"), Color("484858"), Color("f0e060")],
	[500.0, "고속도로", 0.10, 10.0, Color("101020"), Color("c040a0"), Color("303038"), Color("ffffff")],
]


static func cost(id: String, level: int) -> int:
	return int(UPGRADES[id][3] * pow(1.15, level))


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


static func zone_at(m: float) -> Array:
	var z: Array = ZONES[0]
	for zz in ZONES:
		if m >= zz[0]:
			z = zz
	return z


static func meters(x: float) -> float:
	return maxf(0.0, x - START_X) / PX_PER_M


static func new_cap(vel: Vector2) -> Dictionary:
	return {"pos": Vector2(START_X, GROUND_Y), "vel": vel, "state": "fly", "flipped": false}


static func step(cap: Dictionary, dt: float, lv: Dictionary) -> void:
	if cap.state == "stop":
		return
	if cap.state == "fly":
		cap.vel.y += GRAVITY * dt
		cap.pos += cap.vel * dt
		if cap.pos.y >= GROUND_Y and cap.vel.y > 0.0:
			cap.pos.y = GROUND_Y
			land(cap, value("landing", lv.landing), value("bounce", lv.bounce))
	else:
		var friction: float = zone_at(meters(cap.pos.x))[2]
		cap.vel.x = maxf(0.0, cap.vel.x - friction * GRAVITY * dt)
		cap.pos.x += cap.vel.x * dt
		if cap.vel.x < 1.0:
			cap.vel = Vector2.ZERO
			cap.state = "stop"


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
