extends SceneTree
# Run: godot --headless --script res://tests/test_logic.gd

const Logic = preload("res://logic.gd")

var fails := 0


func _init() -> void:
	var lv := {"landing": 0, "bounce": 0}

	check(Logic.cost("power", 0) == 10, 'Logic.cost("power", 0) == 10')
	check(Logic.cost("power", 5) > Logic.cost("power", 4), 'Logic.cost("power", 5) > Logic.cost("pow')

	# Flat-ish throw bounces, slides and eventually stops right of the start.
	var cap := Logic.new_cap(Vector2(150, -80))
	for i in 6000:
		Logic.step(cap, 1.0 / 60.0, lv)
	check(cap.state == "stop" and not cap.flipped, 'cap.state == "stop" and not cap.flipped')
	check(Logic.meters(cap.pos.x) > 1.0, 'Logic.meters(cap.pos.x) > 1.0')

	# Near-vertical drop flips the cap and stops it on the spot.
	var steep := {"pos": Vector2(100, Logic.GROUND_Y), "vel": Vector2(10, 200), "state": "fly", "flipped": false}
	Logic.land(steep, Logic.value("landing", 0), 0.4)
	check(steep.flipped and steep.state == "stop", 'steep.flipped and steep.state == "stop"')

	# Fizz relaunches a sliding cap but not a stopped one.
	var s := {"pos": Vector2(100, Logic.GROUND_Y), "vel": Vector2(50, 0), "state": "slide", "flipped": false}
	check(Logic.fizz(s, 60.0) and s.state == "fly" and s.vel.x == 110.0, 'Logic.fizz(s, 60.0) and s.state == "fly"')
	check(not Logic.fizz(steep, 60.0), 'not Logic.fizz(steep, 60.0)')

	# Zones: 0-30m pays x1, 30-100m pays x2.
	check(Logic.money(10.0, 0) == 10, 'Logic.money(10.0, 0) == 10')
	check(Logic.money(40.0, 0) == 30 + 20, 'Logic.money(40.0, 0) == 30 + 20')
	check(Logic.money(10.0, 10) == 20, 'Logic.money(10.0, 10) == 20')
	check(Logic.zone_at(0.0)[1] == "책상" and Logic.zone_at(120.0)[1] == "골목길", 'Logic.zone_at(0.0)[1] == "책상" and Logic.')

	print("FAILED: %d" % fails if fails else "ALL TESTS PASSED")
	quit(1 if fails else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + what)
