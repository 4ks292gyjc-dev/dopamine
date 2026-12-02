extends SceneTree
# Run: godot --headless --script res://tests/test_logic.gd

const Logic = preload("res://logic.gd")

var fails := 0


func levels0() -> Dictionary:
	var l := {}
	for id in Logic.UPGRADES:
		l[id] = 0
	return l


func _init() -> void:
	var lv := levels0()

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
	var s := Logic.new_cap(Vector2(80, 0))
	s.pos = Vector2(Logic.px(29.9), Logic.GROUND_Y - 15.0)
	s.state = "slide"
	for i in 600:
		Logic.step(s, 1.0 / 60.0, lv)
	check(s.pos.y == Logic.GROUND_Y, "falls off the desk onto the yard")

	# Near-vertical drop flips the cap and stops it on the spot.
	var steep := Logic.new_cap(Vector2(10, 200))
	steep.pos.y = Logic.GROUND_Y
	Logic.land(steep, Logic.value("landing", 0), 0.4)
	check(steep.flipped and steep.state == "stop", "steep landing flips")

	# Fizz relaunches a sliding cap but not a stopped one.
	var f := Logic.new_cap(Vector2(50, 0))
	f.state = "slide"
	check(Logic.fizz(f, 60.0) and f.state == "fly" and f.thrust > 0.0, "fizz relaunches as a burn")
	f.pos.y = Logic.GROUND_Y - 200.0
	var vx0: float = f.vel.x
	for i in 40:
		Logic.step(f, 1.0 / 60.0, lv)
	check(f.thrust <= 0.0 and f.vel.x > vx0 + 50.0, "the burn adds about its full push over half a second")
	check(not Logic.fizz(steep, 60.0), "fizz ignores stopped cap")

	# Obstacles slow a cap that runs into them, once each.
	var obs: Array = Logic.obstacles_in(40.0, 2000.0)
	check(obs.size() > 10, "course has obstacles")
	var o: Array = obs[0]
	var r := Logic.new_cap(Vector2(300, 0))
	r.pos = Vector2(Logic.px(o[0] - 0.2), Logic.ground_y(Logic.px(o[0])))
	r.state = "slide"
	var hit := false
	for i in 30:
		hit = Logic.step(r, 1.0 / 60.0, lv) == "hit" or hit
	check(hit and r.vel.x < 300.0 * Logic.value("armor", 0) + 1.0, "obstacle slows the cap")
	check(Logic.obstacles_in(25.0, 35.0).is_empty(), "no obstacles at the window")

	# Without the key the portal stops the cap; with it the cap goes through.
	var p := Logic.new_cap(Vector2(400, 0))
	p.pos = Vector2(Logic.px(Logic.PORTAL_M - 0.5), Logic.GROUND_Y - 20.0)
	check(Logic.step(p, 1.0 / 30.0, lv) == "portal" and p.blocked, "closed portal blocks")
	var key := levels0()
	key.portal_key = 1
	var q := Logic.new_cap(Vector2(400, 0))
	q.pos = Vector2(Logic.px(Logic.PORTAL_M - 0.5), Logic.GROUND_Y - 20.0)
	Logic.step(q, 1.0 / 30.0, key)
	check(Logic.meters(q.pos.x) > Logic.PORTAL_M, "key opens the portal")

	# Zones: 0-30m pays x1, 30-150m pays x2; ground never rises (no walls to hit).
	check(Logic.money(10.0, 0) == 10, "desk pays x1")
	check(Logic.money(40.0, 0) == 30 + 20, "yard pays x2")
	check(Logic.money(10.0, 10) == 20, "deposit multiplier")
	check(Logic.money(10.0, 0, 10, 10) == 15, "bounce bonus")
	check(Logic.zone_at(0.0)[1] == "방 책상" and Logic.zone_at(200.0)[1] == "골목길", "zone lookup")
	check(Logic.zone_at(Logic.PORTAL_M + 1.0)[1] == "우주" and Logic.zone_at(99999.0)[1] == "차원의 틈", "space and the endless rift")
	for i in range(1, Logic.ZONES.size()):
		check(Logic.ZONES[i][4] <= Logic.ZONES[i - 1][4], "ground height never rises")

	# Distances read in real units: cm/m on Earth, km past the portal.
	check(Logic.distance_text(10.0) == "50.0 cm", "10 units = 50 cm")
	check(Logic.distance_text(30.0) == "1.50 m", "window at 1.5 m")
	check(Logic.distance_text(Logic.PORTAL_M + 100.0) == "1,000 km", "space in km")
	check(Logic.grouped(1234567) == "1,234,567", "thousands separators")
	check(Logic.distance_text(Logic.PORTAL_M) == "75.00 m", "the portal line reads 75 m")

	# Golden caps exist along the course and are deterministic.
	var pk: Array = Logic.pickups_in(0.0, 1000.0)
	check(pk.size() > 5 and pk == Logic.pickups_in(0.0, 1000.0), "golden caps along the course")
	# Gacha: every roll gives a valid skin of the rolled rarity; low rolls are common, top rolls legendary.
	check(Logic.SKINS[Logic.draw_skin(0.0, 0.0)][1] == 0, "lowest roll is common")
	check(Logic.SKINS[Logic.draw_skin(0.999, 0.5)][1] == 3, "top roll is legendary")
	for roll in [0.0, 0.3, 0.6, 0.99]:
		check(Logic.SKINS[Logic.draw_skin(roll, 0.5, 2)][1] >= 2, "pity draw is 영웅 or better")
	for roll in [0.1, 0.5, 0.7, 0.95, 0.99]:
		var k := Logic.draw_skin(roll, 0.99)
		check(k >= 0 and k < Logic.SKINS.size(), "draw returns a skin index")

	# Perfect bounce: a shallow fast landing keeps speed and builds a combo; a steep one resets it.
	var pc := Logic.new_cap(Vector2(300, 60))
	pc.pos = Vector2(Logic.px(50.0), Logic.GROUND_Y - 1.0)
	check(Logic.step(pc, 1.0 / 60.0, lv) == "perfect" and pc.combo == 1 and pc.vel.x > 300.0 * 0.93, "shallow landing is perfect")
	var sc := Logic.new_cap(Vector2(100, 200))
	sc.pos = Vector2(Logic.px(50.0), Logic.GROUND_Y - 1.0)
	sc.combo = 3
	check(Logic.step(sc, 1.0 / 60.0, lv) == "land" and sc.combo == 0, "steep landing breaks the combo")
	check(is_equal_approx(Logic.combo_mult(10), 1.5) and is_equal_approx(Logic.combo_mult(99), 2.0), "combo multiplier caps at x2")

	# Rebirth lines walk down the course and keep rising; points need the line.
	check(Logic.rebirth_line(0) == 800.0 and Logic.rebirth_line(1) == Logic.PORTAL_M, "first lines: highway, portal")
	check(Logic.rebirth_line(8) > Logic.rebirth_line(7) and Logic.rebirth_line(7) > Logic.rebirth_line(5), "lines keep rising")
	check(Logic.rebirth_points(0, 799.0) == 0 and Logic.rebirth_points(0, 800.0) == 3, "points need the line")
	check(Logic.rebirth_points(1, Logic.PORTAL_M + 300.0) == 7, "points grow past the line")
	check(Logic.perk_cost("p_money", 2) == 3 and is_equal_approx(Logic.perk_value("p_cheap", 8), 0.6), "perk costs and values")

	# Ramps keep speed and launch; walls slow.
	var ramps := Logic.obstacles_in(0.0, 3000.0).filter(func(o): return o[3])
	var walls := Logic.obstacles_in(0.0, 3000.0).filter(func(o): return not o[3])
	check(ramps.size() > 3 and walls.size() > 3, "both ramps and walls exist")
	var rp_cap := Logic.new_cap(Vector2(300, 0))
	rp_cap.pos = Vector2(Logic.px(ramps[0][0] - 0.2), Logic.ground_y(Logic.px(ramps[0][0])))
	rp_cap.state = "slide"
	var ramp_ev := ""
	for i in 30:
		var e := Logic.step(rp_cap, 1.0 / 60.0, lv)
		if e != "":
			ramp_ev = e
	check(ramp_ev == "ramp" and rp_cap.vel.x > 250.0, "ramp launches without slowing")

	# Surprise events are rare, zone-appropriate and do what they say.
	var fired := 0
	for k in 1000:
		if Logic.roll_event(k / 1000.0, 0.5) >= 0.0:
			fired += 1
	check(fired == 40, "events fire 4% of throws")
	check(Logic.event_for_zone(0, 0.5) == "" and Logic.event_for_zone(6, 0.1) == "comet", "zone decides the event")
	var cat := Logic.new_cap(Vector2(100, 0))
	Logic.apply_event(cat, "cat")
	check(cat.vel.x > 300.0 and cat.vel.y < 0.0, "cat bats the cap forward")
	var tr := Logic.new_cap(Vector2(100, 0))
	tr.pos = Vector2(Logic.px(200.0), Logic.GROUND_Y)
	Logic.apply_event(tr, "truck")
	for i in 120:
		Logic.step(tr, 1.0 / 60.0, lv)
	check(Logic.meters(tr.pos.x) > 200.0 + 40.0 and tr.ride > 0.0, "truck carries the cap")
	var wet := Logic.new_cap(Vector2(200, 0))
	wet.pos = Vector2(Logic.px(200.0), Logic.GROUND_Y)
	wet.state = "slide"
	var dry := wet.duplicate(true)
	Logic.apply_event(wet, "rain")
	for i in 30:
		Logic.step(wet, 1.0 / 60.0, lv)
		Logic.step(dry, 1.0 / 60.0, lv)
	check(wet.vel.x > dry.vel.x, "rain makes the floor slippery")

	# Tech tree: children unlock once the parent has a level; every parent exists.
	var levels := levels0()
	check(Logic.unlocked("power", levels) and not Logic.unlocked("landing", levels), "root open, child locked")
	levels.power = 1
	check(Logic.unlocked("landing", levels) and not Logic.unlocked("fizz_pow", levels), "child opens after parent")
	for id in Logic.UPGRADES:
		var parent: String = Logic.UPGRADES[id][3]
		check(parent == "" or Logic.UPGRADES.has(parent), "parent of %s exists" % id)

	print("FAILED: %d" % fails if fails else "ALL TESTS PASSED")
	quit(1 if fails else 0)


func check(ok: bool, what: String) -> void:
	if not ok:
		fails += 1
		printerr("FAIL: " + what)
