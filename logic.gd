extends RefCounted
# Pure game rules (no nodes), so tests/test_logic.gd can run them headless.
# Units: px on a 2D side plane, y down. main.gd maps 10 px = 1 m in 3D.

const GRAVITY := 400.0
const GROUND_Y := 150.0
const PX_PER_M := 10.0
const START_X := 40.0
const PORTAL_M := 1500.0
const BEGINNER_THROWS := 8  # the first throws pay double so early upgrades come fast
const DRAG := 0.00025  # air drag per px of speed, so speed and distance cannot run away

# id: [name, max level, base cost, parent id ("" = root), cost growth per level]
const UPGRADES := {
	"power": ["손가락 근력", 100, 10.0, "", 1.21],
	"landing": ["착지 보정", 10, 25.0, "power", 1.45],
	"deposit": ["보증금 단가", 100, 30.0, "power", 1.24],
	"bounce": ["튕김 탄성", 12, 35.0, "power", 1.45],
	"armor": ["강철 뚜껑", 10, 300.0, "landing", 1.50],
	"fizz": ["탄산 분사", 10, 150.0, "power", 1.80],
	"collector": ["튕김 보너스", 15, 800.0, "deposit", 1.45],
	"sixpack": ["식스팩", 5, 2000.0, "collector", 3.50],
	"slick": ["왁스 코팅", 12, 200.0, "bounce", 1.45],
	"spin": ["백스핀", 8, 4000.0, "armor", 1.60],
	"fizz_pow": ["분사력", 80, 500.0, "fizz", 1.22],
	"air": ["공기역학", 15, 3000.0, "slick", 1.50],
	"fizz_lift": ["거품 부양", 8, 1500.0, "fizz_pow", 1.50],
	"portal_key": ["차원 열쇠", 1, 400000.0, "fizz_lift", 1.0],
}

# One continuous trip: start m, name, friction, money per m, ground height (px, never rises),
# gravity scale, air drag scale (thin or no air past the portal).
const ZONES := [
	[0.0, "방 책상", 0.30, 1.0, 15.0, 1.0, 1.0],
	[30.0, "마당", 0.30, 2.0, 0.0, 1.0, 1.0],
	[130.0, "골목길", 0.25, 3.0, 0.0, 1.0, 1.0],
	[400.0, "편의점 앞", 0.20, 5.0, 0.0, 1.0, 1.0],
	[800.0, "고속도로", 0.14, 6.0, 0.0, 1.0, 1.0],
	[PORTAL_M, "우주", 0.12, 20.0, 0.0, 0.7, 0.45],
	[2400.0, "소행성대", 0.14, 45.0, 0.0, 0.7, 0.55],
	[3100.0, "외계 행성", 0.20, 100.0, 0.0, 0.8, 0.7],
	[3700.0, "크리스탈 협곡", 0.18, 200.0, 0.0, 0.8, 0.65],
	[4200.0, "차원의 틈", 0.14, 400.0, 0.0, 0.7, 0.5],  # endless
]
const OBSTACLE_BLOCK := 40.0
const QUIET := [[24.0, 36.0], [PORTAL_M - 15.0, PORTAL_M + 10.0]]  # no obstacles at the window or the portal

const RAMP_SHARE := 0.3
static var _obstacle_cache := {}


static func cost(id: String, level: int) -> int:
	return int(UPGRADES[id][2] * pow(UPGRADES[id][4], level))


static func unlocked(id: String, levels: Dictionary) -> bool:
	var parent: String = UPGRADES[id][3]
	return parent == "" or levels[parent] > 0


static func value(id: String, lv: int) -> float:
	match id:
		"power": return 180.0 * (1.0 + 0.1 * lv)  # launch speed (px/s) at full pull
		"landing": return 1.2 + 0.1 * lv  # vy/vx above this slows the cap; above 2x it flips
		"deposit": return 1.0 + 0.1 * lv
		"bounce": return 0.40 + 0.025 * lv
		"armor": return 0.5 + 0.045 * lv  # share of speed kept when hitting an obstacle
		"fizz": return float(lv)  # boosts per throw
		"collector": return 0.005 * lv  # extra money per bounce
		"sixpack": return 1.0 + lv  # caps per throw
		"slick": return 1.0 - 0.06 * lv  # slide friction scale
		"spin": return 0.9 + 0.008 * lv  # speed kept on a clean landing
		"fizz_pow": return 50.0 * (1.0 + 0.12 * lv)
		"air": return 1.0 - 0.04 * lv  # air drag scale
		"fizz_lift": return 0.3 + 0.05 * lv  # upward kick per fizz, relative to its push
		"portal_key": return float(lv)
	return 0.0


static func describe(id: String, lv: int) -> String:
	var v := value(id, lv)
	match id:
		"power", "fizz_pow": return "x%.2f" % (v / value(id, 0))
		"deposit": return "x%.2f" % v
		"landing": return "%.2f" % v
		"bounce", "armor", "spin": return "%d%%" % int(round(v * 100))
		"slick", "air": return "%d%%" % int(round((1.0 - v) * 100)) + " 감소"
		"collector": return "+%.1f%%/튕김" % (v * 100)
		"fizz": return "%d회" % int(v)
		"sixpack": return "%d개" % int(v)
		"fizz_lift": return "x%.1f" % v
		"portal_key": return "포탈 열림" if lv > 0 else "포탈 닫힘"
	return str(v)


# Display distance. On Earth one course unit is 5 cm (a bottle cap is about 3 cm wide); past the
# portal space is stretched and one unit is 10 km.
const UNIT_CM := 5.0
const SPACE_UNIT_KM := 10.0


static func distance_text(u: float) -> String:
	if u < PORTAL_M:
		var cm := maxf(u, 0.0) * UNIT_CM
		return "%.1f cm" % cm if cm < 100.0 else "%.2f m" % (cm / 100.0)
	var km := (u - PORTAL_M) * SPACE_UNIT_KM + PORTAL_M * UNIT_CM / 100000.0
	if km < 1.0:  # right at the portal it is still the Earth-side 75 m
		return "%.2f m" % (km * 1000.0)
	return "%s km" % grouped(int(round(km)))


static func grouped(n: int) -> String:
	var t := str(n)
	var out := ""
	for i in t.length():
		if i > 0 and (t.length() - i) % 3 == 0:
			out += ","
		out += t[i]
	return out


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


static func px(m: float) -> float:
	return START_X + m * PX_PER_M


static func ground_y(x: float) -> float:
	return GROUND_Y - zone_at(meters(x))[4]


# Obstacles across the lane: [start m, width m, height px]. Deterministic per 40 m block,
# denser and taller further along.
static func obstacles_in(m0: float, m1: float) -> Array:
	var out := []
	for b in range(int(floor(m0 / OBSTACLE_BLOCK)), int(floor(m1 / OBSTACLE_BLOCK)) + 1):
		if not _obstacle_cache.has(b):
			var list := []
			var rng := RandomNumberGenerator.new()
			rng.seed = b * 9973 + 7
			var zi := zone_index(b * OBSTACLE_BLOCK)
			for i in (1 if rng.randf() < 0.5 + 0.05 * mini(zi, 6) else 0):
				var m := b * OBSTACLE_BLOCK + rng.randf_range(2.0, OBSTACLE_BLOCK - 2.0)
				var quiet := m < 6.0
				for q in QUIET:
					quiet = quiet or (m > q[0] and m < q[1])
				if not quiet:
					list.append([m, rng.randf_range(0.3, 0.8), rng.randf_range(2.0, 3.0 + zi * 0.4), rng.randf() < RAMP_SHARE])
			_obstacle_cache[b] = list
		for o in _obstacle_cache[b]:
			if o[0] + o[1] >= m0 and o[0] <= m1:
				out.append(o)
	return out


# Golden caps floating over the course: [m, height px above the floor]. Flying through one
# gives a skin shard. Deterministic per 25 m block, like obstacles.
const PICKUP_BLOCK := 25.0
const PICKUP_RADIUS := 12.0
static var _pickup_cache := {}


static func pickups_in(m0: float, m1: float) -> Array:
	var out := []
	for b in range(int(floor(m0 / PICKUP_BLOCK)), int(floor(m1 / PICKUP_BLOCK)) + 1):
		if not _pickup_cache.has(b):
			var rng := RandomNumberGenerator.new()
			rng.seed = b * 7727 + 3
			var list := []
			if b > 0 and rng.randf() < 0.4:
				list.append([b * PICKUP_BLOCK + rng.randf_range(3.0, PICKUP_BLOCK - 3.0), rng.randf_range(12.0, 60.0)])
			_pickup_cache[b] = list
		for k in _pickup_cache[b]:
			if k[0] >= m0 and k[0] <= m1:
				out.append(k)
	return out


# Skins: [name, rarity 0-3, body, top, skirt, metallic, glow colour (alpha 0 = none), rainbow]
const RARITY := [["일반", 60.0, Color("c8c8c8")], ["희귀", 28.0, Color("5ab0ff")], ["영웅", 10.0, Color("c070ff")], ["전설", 2.0, Color("ffc040")]]
const SKINS := [
	["클래식 레드", 0, Color("d42a2a"), Color("f04848"), Color("8a1414"), 0.6, Color(0, 0, 0, 0), false],
	["사이다 그린", 0, Color("2aa84a"), Color("5ad070"), Color("146a2a"), 0.6, Color(0, 0, 0, 0), false],
	["콜라 블랙", 0, Color("2a2626"), Color("d42a2a"), Color("141010"), 0.6, Color(0, 0, 0, 0), false],
	["오렌지 소다", 0, Color("f08a24"), Color("ffb050"), Color("a05010"), 0.6, Color(0, 0, 0, 0), false],
	["블루 레몬", 0, Color("2a6ad4"), Color("f0e060"), Color("14388a"), 0.6, Color(0, 0, 0, 0), false],
	["밀키 화이트", 0, Color("eeeae0"), Color("ffffff"), Color("b8b0a0"), 0.4, Color(0, 0, 0, 0), false],
	["골드", 1, Color("e0b040"), Color("ffe080"), Color("a07820"), 1.0, Color(0, 0, 0, 0), false],
	["실버", 1, Color("c0c4cc"), Color("eef0f4"), Color("80848c"), 1.0, Color(0, 0, 0, 0), false],
	["로즈골드", 1, Color("e0a090"), Color("ffd0c0"), Color("a06858"), 1.0, Color(0, 0, 0, 0), false],
	["민트 초코", 1, Color("7ad8c0"), Color("5a3a28"), Color("3a8a78"), 0.5, Color(0, 0, 0, 0), false],
	["복숭아", 1, Color("ffb0a0"), Color("ffe0d0"), Color("d07868"), 0.4, Color(0, 0, 0, 0), false],
	["네온 핑크", 2, Color("ff40b0"), Color("ffa0e0"), Color("a01070"), 0.3, Color("ff40b0"), false],
	["반딧불", 2, Color("304020"), Color("d0ff60"), Color("182010"), 0.3, Color("d0ff60"), false],
	["크리스탈", 2, Color("80e8ff"), Color("e0fbff"), Color("40a0c0"), 0.2, Color("80e8ff"), false],
	["무지개", 3, Color.WHITE, Color.WHITE, Color.WHITE, 0.4, Color(1, 1, 1, 0.6), true],
	["은하수", 3, Color("1a1040"), Color("a080ff"), Color("0a0820"), 0.5, Color("a080ff"), false],
]
const DRAW_COST := 10
const DUPLICATE_REFUND := 3


# Rolls one skin: rarity by weight, then a uniform pick within that rarity.
const MULTI_DRAW := 5
const MULTI_COST := 45  # five draws for the price of four and a half
const PITY := 10  # at least one 영웅 or better within this many draws


# Rolls one skin: rarity by weight (never below min_rarity, for the pity), then a uniform pick.
static func draw_skin(roll_rarity: float, roll_pick: float, min_rarity := 0) -> int:
	var total := 0.0
	for i in range(min_rarity, RARITY.size()):
		total += RARITY[i][1]
	var t := roll_rarity * total
	var rarity := RARITY.size() - 1
	for i in range(min_rarity, RARITY.size()):
		if t < RARITY[i][1]:
			rarity = i
			break
		t -= RARITY[i][1]
	var pool := []
	for i in SKINS.size():
		if SKINS[i][1] == rarity:
			pool.append(i)
	return pool[mini(int(roll_pick * pool.size()), pool.size() - 1)]


# Rebirth (재활용): reach the line for this rebirth in the current cycle to reset upgrades and
# money for points that buy permanent perks. Lines walk down the course, then keep growing.
const REBIRTH_LINES := [800.0, PORTAL_M, 2400.0, 3100.0, 3700.0, 4200.0]


static func rebirth_line(n: int) -> float:
	if n < REBIRTH_LINES.size():
		return REBIRTH_LINES[n]
	return REBIRTH_LINES[-1] + 300.0 * (n - REBIRTH_LINES.size() + 1)


static func rebirth_points(n: int, cycle_best: float) -> int:
	var line := rebirth_line(n)
	if cycle_best < line:
		return 0
	return 3 + 2 * n + int((cycle_best - line) / 150.0)


# id: [name, max level, base cost in points, description]
const PERKS := {
	"p_money": ["영구 보증금", 20, 1, "보증금 +25%"],
	"p_start": ["시작 자금", 8, 2, "시작 보증금"],
	"p_power": ["영구 근력", 10, 2, "속도 +5%"],
	"p_fizz": ["탄산 비축", 3, 4, "탄산 분사 +1회"],
	"p_cheap": ["알뜰 쇼핑", 8, 3, "비용 -5%"],
	"p_perfect": ["물수제비 감각", 5, 3, "퍼펙트 범위 +12%"],
}


static func perk_cost(id: String, lv: int) -> int:
	return PERKS[id][2] * (lv + 1)


static func perk_value(id: String, lv: int) -> float:
	match id:
		"p_money": return 1.0 + 0.25 * lv
		"p_start": return 0.0 if lv == 0 else 100.0 * pow(4.0, lv - 1)
		"p_power": return 1.0 + 0.05 * lv
		"p_fizz": return float(lv)
		"p_cheap": return 1.0 - 0.05 * lv
		"p_perfect": return float(lv)
	return 0.0


# Surprise events: rare on purpose, at most one per throw. Which one depends on where the
# lead cap is when it fires.
const EVENT_CHANCE := 0.04
const COMET_PULL := 450.0


static func roll_event(r: float, r_time: float) -> float:
	return lerpf(1.2, 4.0, r_time) if r < EVENT_CHANCE else -1.0  # seconds into the flight, or -1


static func event_for_zone(zi: int, r: float) -> String:
	var pool := []
	if zi >= 1 and zi <= 3:
		pool.append("cat")
	if zi >= 2 and zi <= 4:
		pool.append("truck")
	if zi >= 1 and zi <= 4:
		pool.append("rain")
	if zi >= 5:
		pool.append("comet")
	return "" if pool.is_empty() else pool[mini(int(r * pool.size()), pool.size() - 1)]


static func apply_event(cap: Dictionary, kind: String) -> void:
	match kind:
		"cat":  # a passing cat bats the cap along
			cap.vel.x += 220.0 + 0.4 * maxf(cap.vel.x, 0.0)
			cap.vel.y = minf(cap.vel.y, -160.0)
			cap.state = "fly"
		"truck":  # hitches a ride for 10 seconds
			cap.ride = 10.0
			cap.ride_speed = maxf(cap.vel.x, 260.0)
			cap.vel = Vector2.ZERO
			cap.state = "slide"
		"rain":  # wet floor: half the friction for the rest of the throw
			cap.slip = 0.5
		"comet":
			cap.tow = 4.0
			cap.vel.y = minf(cap.vel.y, -80.0)
			cap.state = "fly"


static func new_cap(vel: Vector2) -> Dictionary:
	return {"pos": Vector2(START_X, ground_y(START_X)), "vel": vel, "state": "fly", "flipped": false, "bounces": [], "hit": {}, "blocked": false, "combo": 0, "best_combo": 0}


# Advances one cap. Returns "land", "hit" (obstacle), "portal" (bounced off a closed portal) or "".
static func step(cap: Dictionary, dt: float, lv: Dictionary) -> String:
	if cap.state == "stop":
		return ""
	var m0 := meters(cap.pos.x)
	var zone := zone_at(m0)
	var event := ""
	if cap.get("ride", 0.0) > 0.0:  # on a truck: carried along the floor, over obstacles
		cap.ride -= dt
		cap.pos.x += cap.ride_speed * dt
		cap.pos.y = ground_y(cap.pos.x)
		if cap.ride <= 0.0:
			cap.vel = Vector2(cap.ride_speed, -80.0)
			cap.state = "fly"
		elif meters(cap.pos.x) >= PORTAL_M - 1.0 and lv.portal_key == 0:
			cap.ride = 0.0
		return ""
	if cap.get("tow", 0.0) > 0.0:  # riding a comet: steady pull, gravity mostly cancelled
		cap.tow -= dt
		cap.vel.x += COMET_PULL * dt
		cap.vel.y += (-0.9 * GRAVITY * zone[5] - cap.vel.y * 2.0 - 30.0) * dt
		cap.state = "fly"
	if cap.get("thrust", 0.0) > 0.0:
		var burn := minf(dt, cap.thrust)
		cap.thrust -= burn
		cap.vel.x += cap.thrust_pow * burn / THRUST_TIME
		cap.vel.y -= cap.thrust_pow * cap.thrust_lift * 0.6 * burn / THRUST_TIME
		cap.state = "fly"
	if cap.state == "fly":
		cap.vel.y += GRAVITY * zone[5] * dt
		cap.vel.x -= DRAG * zone[6] * value("air", lv.air) * cap.vel.x * absf(cap.vel.x) * dt
		cap.pos += cap.vel * dt
		var g := ground_y(cap.pos.x)
		if cap.pos.y >= g and cap.vel.y > 0.0:
			cap.pos.y = g
			var perfect := is_perfect(cap, lv.get("perk_perfect", 0))
			land(cap, value("landing", lv.landing), value("bounce", lv.bounce), maxf(value("spin", lv.spin), PERFECT_KEEP) if perfect else value("spin", lv.spin))
			cap.bounces.append(meters(cap.pos.x))
			if perfect and cap.state != "stop":
				cap.combo += 1
				cap.best_combo = maxi(cap.best_combo, cap.combo)
				event = "perfect"
			else:
				cap.combo = 0
				event = "land"
	else:
		var decel: float = zone[2] * cap.get("slip", 1.0) * value("slick", lv.slick) * GRAVITY * zone[5] + DRAG * zone[6] * value("air", lv.air) * cap.vel.x * cap.vel.x
		cap.vel.x = maxf(0.0, cap.vel.x - decel * dt)
		cap.pos.x += cap.vel.x * dt
		if cap.pos.y < ground_y(cap.pos.x):  # slid off a ledge (desk edge): fall
			cap.state = "fly"
		elif cap.vel.x < 1.0:
			cap.vel = Vector2.ZERO
			cap.state = "stop"

	var m1 := meters(cap.pos.x)
	if m0 < PORTAL_M and m1 >= PORTAL_M and lv.portal_key == 0:
		cap.pos.x = px(PORTAL_M) - 4.0
		cap.vel = Vector2.ZERO
		cap.state = "stop"
		cap.blocked = true
		return "portal"
	var height: float = ground_y(cap.pos.x) - cap.pos.y
	for o in obstacles_in(m0, m1):
		if not cap.hit.has(o[0]) and height < o[2] and m1 >= o[0]:
			cap.hit[o[0]] = true
			cap.state = "fly"
			if o[3]:  # ramp: keeps speed and throws the cap up
				cap.vel.y = minf(cap.vel.y, -maxf(cap.vel.x * 0.7, 120.0))
				event = "ramp"
			else:
				cap.combo = 0
				cap.vel.x *= value("armor", lv.armor)
				cap.vel.y = minf(cap.vel.y, -40.0 - cap.vel.x * 0.15)  # knocked up a little
				event = "hit"
	return event


# Perfect bounce: a shallow, fast touchdown, like a well-skipped stone. Each one in a row
# raises that cap's deposit multiplier; a steep landing or an obstacle ends the streak.
const PERFECT_RATIO := 0.35  # max vy/vx
const PERFECT_KEEP := 0.95
const COMBO_STEP := 0.05
const COMBO_MAX := 20


static func is_perfect(cap: Dictionary, perk_lv := 0) -> bool:
	return cap.vel.x > 40.0 and cap.vel.y / cap.vel.x <= PERFECT_RATIO * (1.0 + 0.12 * perk_lv)


static func combo_mult(combo: int) -> float:
	return 1.0 + COMBO_STEP * mini(combo, COMBO_MAX)


static func land(cap: Dictionary, steep: float, rest: float, keep := 0.9) -> void:
	var ratio: float = cap.vel.y / maxf(cap.vel.x, 1.0)
	if ratio > steep * 2.0:  # way too steep: flips upside down and stops dead
		cap.vel = Vector2.ZERO
		cap.state = "stop"
		cap.flipped = true
		return
	cap.vel.x *= keep if ratio <= steep else 0.55
	cap.vel.y = -cap.vel.y * rest
	if absf(cap.vel.y) < 40.0:
		cap.vel.y = 0.0
		cap.state = "slide"


# Fizz is a short rocket burn: the push is spread over THRUST_TIME instead of landing at once.
const THRUST_TIME := 0.5


static func fizz(cap: Dictionary, power: float, lift := 0.5) -> bool:
	if cap.state == "stop":
		return false
	cap.thrust = THRUST_TIME
	cap.thrust_pow = power
	cap.thrust_lift = lift
	cap.vel.y = minf(cap.vel.y, -power * lift * 0.4)  # pop off the floor so the burn has room
	cap.state = "fly"
	return true


# Each metre pays the rate of the zone it lies in; bounces add the collector bonus.
static func money(dist_m: float, deposit_lv: int, bounces := 0, collector_lv := 0) -> int:
	var total := 0.0
	for i in ZONES.size():
		var a: float = ZONES[i][0]
		var b: float = ZONES[i + 1][0] if i + 1 < ZONES.size() else INF
		total += maxf(0.0, minf(dist_m, b) - a) * ZONES[i][3]
	var bonus := 1.0 + value("collector", collector_lv) * mini(bounces, 40)
	return int(round(total * value("deposit", deposit_lv) * bonus))
