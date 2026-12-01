extends SceneTree
# Run: godot --headless --script res://tests/test_logic.gd

const Logic = preload("res://logic.gd")

var fails := 0


func _init() -> void:
	var lv := {"landing": 0, "bounce": 0}

	check(Logic.cost("power", 0) == 10, "first upgrade costs 10")
	check(Logic.cost("power", 5) > Logic.cost("power", 4), "cost grows")

	# Flat-ish throw bounces, slides and eventually stops right of the start, on the desk.
	var cap := Logic.new_cap(Vector2(150, -80))
	check(cap.pos.y == Logic.GROUND_Y - 15.0, "starts on the desk top")
	for i in 6000:
		Logic.step(cap, 1.0 / 60.0, lv)
	check(cap.state == "stop" and not cap.flipped, "flat throw stops upright")
	check(Logic.meters(cap.pos.x) > 1.0 and cap.bounces.size() > 0, "travels and records bounces")

	# Sliding off the desk edge (30 m) drops the cap to the yard below.
	var s := {"pos": Vector2(Logic.START_X + 299, Logic.GROUND_Y - 15.0), "vel": Vector2(80, 0), "state": "slide", "flipped": false, "bounces": []}
	for i in 600:
		Logic.step(s, 1.0 / 60.0, lv)
	check(s.pos.y == Logic.GROUND_Y, "falls off the desk onto the yard")

	# Near-vertical drop flips the cap and stops it on the spot.
	var steep := {"pos": Vector2(100, Logic.GROUND_Y), "vel": Vector2(10, 200), "state": "fly", "flipped": false, "bounces": []}
	Logic.land(steep, Logic.value("landing", 0), 0.4)
	check(steep.flipped and steep.state == "stop", "steep landing flips")

	# Fizz relaunches a sliding cap but not a stopped one.
	var f := {"pos": Vector2(100, Logic.GROUND_Y), "vel": Vector2(50, 0), "state": "slide", "flipped": false, "bounces": []}
	check(Logic.fizz(f, 60.0) and f.state == "fly" and f.vel.x == 110.0, "fizz relaunches")
	check(not Logic.fizz(steep, 60.0), "fizz ignores stopped cap")

	# Zones: 0-30m pays x1, 30-100m pays x2; ground never rises (no walls to hit).
	check(Logic.money(10.0, 0) == 10, "desk pays x1")
	check(Logic.money(40.0, 0) == 30 + 20, "yard pays x2")
	check(Logic.money(10.0, 10) == 20, "deposit multiplier")
	check(Logic.zone_at(0.0)[1] == "방 책상" and Logic.zone_at(120.0)[1] == "골목길", "zone lookup")
	check(Logic.zone_at(Logic.PORTAL_M + 5000.0)[1] == "우주", "space is endless past the portal")
	check(Logic.money(810.0, 0) - Logic.money(800.0, 0) == 200, "space pays x20")
	for i in range(1, Logic.ZONES.size()):
		check(Logic.ZONES[i][4] <= Logic.ZONES[i - 1][4], "ground height never rises")

	# Tech tree: children unlock once the parent has a level.
	var levels := {"power": 0, "landing": 0, "bounce": 0, "fizz": 0, "fizz_pow": 0, "sixpack": 0, "deposit": 0}
	check(Logic.unlocked("power", levels) and not Logic.unlocked("landing", levels), "root open, child locked")
	levels.power = 1
	check(Logic.unlocked("landing", levels) and not Logic.unlocked("fizz", levels), "child opens after parent")

	print("FAILED: %d" % fails if fails else "ALL TESTS PASSED")
	quit(1 if fails else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + what)
