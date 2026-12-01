extends Node2D
# FLICK MVP: drag to flick bottle caps, earn deposit money by distance, upgrade, repeat.

const Logic = preload("res://logic.gd")
const FONT = preload("res://fonts/Galmuri9.ttf")
const SAVE_PATH := "user://save.json"
const MAX_PULL := 50.0
# Side view of a crimped bottle cap, 8x4 px.
const CAP := [".WWWWWW.", "RRRRRRRR", "RDRDRDRD", "R.R.R.R."]
const CAP_COLORS := {"R": Color("d03030"), "W": Color("ff9a9a"), "D": Color("801818")}

enum { AIM, FLY, RESULT }

var state := AIM
var money := 0
var best := 0.0
var levels := {}
var caps: Array = []
var fizz_left := 0
var dragging := false
var drag_from := Vector2.ZERO
var drag_to := Vector2.ZERO
var particles: Array = []  # [pos, vel, life]

var cam := Camera2D.new()
var hud := Label.new()
var tip := Label.new()
var shop := PanelContainer.new()
var shop_title := Label.new()
var rows := {}


func _ready() -> void:
	for id in Logic.UPGRADES:
		levels[id] = 0
	load_game()
	add_child(cam)
	_build_ui()
	start_aim()


func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font = FONT
	theme.default_font_size = 10
	theme.set_color("font_shadow_color", "Label", Color(0, 0, 0, 0.8))
	theme.set_constant("shadow_offset_x", "Label", 1)
	theme.set_constant("shadow_offset_y", "Label", 1)
	var panel := StyleBoxFlat.new()
	panel.bg_color = Color("18141c")
	panel.border_color = Color("f0e060")
	panel.set_border_width_all(1)
	panel.set_content_margin_all(4)
	theme.set_stylebox("panel", "PanelContainer", panel)
	for s in [["normal", "2a2030"], ["hover", "4a3858"], ["pressed", "6a5078"], ["disabled", "1e1a22"]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(s[1])
		sb.set_content_margin_all(1)
		sb.content_margin_left = 3
		theme.set_stylebox(s[0], "Button", sb)
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())

	var ui := CanvasLayer.new()
	add_child(ui)
	var root := Control.new()
	root.theme = theme
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(root)
	hud.position = Vector2(4, 2)
	tip.position = Vector2(4, 166)
	root.add_child(hud)
	root.add_child(tip)

	shop.position = Vector2(30, 16)
	root.add_child(shop)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 1)
	shop.add_child(box)
	box.add_child(shop_title)
	for id in Logic.UPGRADES:
		var b := Button.new()
		b.alignment = HORIZONTAL_ALIGNMENT_LEFT
		b.pressed.connect(buy.bind(id))
		box.add_child(b)
		rows[id] = b
	var go := Button.new()
	go.text = "▶ 다시 튕기기"
	go.pressed.connect(start_aim)
	box.add_child(go)


func start_aim() -> void:
	state = AIM
	caps = []
	shop.hide()
	cam.position = Vector2(160, 90)
	tip.text = "뒤로 드래그해서 조준, 놓으면 튕기기"
	update_hud()


func _unhandled_input(e: InputEvent) -> void:
	var click: bool = e is InputEventMouseButton and e.button_index == MOUSE_BUTTON_LEFT
	if state == AIM and click:
		if e.pressed:
			dragging = true
			drag_from = e.position
			drag_to = e.position
		elif dragging:
			dragging = false
			launch()
	elif state == AIM and dragging and e is InputEventMouseMotion:
		drag_to = e.position
	elif state == FLY and click and e.pressed:
		use_fizz()


func aim_velocity() -> Vector2:
	var v := drag_from - drag_to
	var pull := clampf(v.length() / MAX_PULL, 0.0, 1.0)
	var angle := clampf(v.angle(), deg_to_rad(-85), 0.0) if v.length() > 0.0 else 0.0
	return Vector2.from_angle(angle) * Logic.value("power", levels.power) * pull


func launch() -> void:
	var vel := aim_velocity()
	if vel.length() < 20.0:
		return
	for i in int(Logic.value("sixpack", levels.sixpack)):
		caps.append(Logic.new_cap(vel.rotated(-0.08 * i) * (1.0 - 0.06 * i)))
	fizz_left = int(Logic.value("fizz", levels.fizz))
	state = FLY
	tip.text = "클릭: 탄산 분사 (%d회)" % fizz_left if fizz_left > 0 else ""


func use_fizz() -> void:
	if fizz_left <= 0:
		return
	var used := false
	for c in caps:
		if Logic.fizz(c, Logic.value("fizz_pow", levels.fizz_pow)):
			used = true
			for i in 6:
				particles.append([c.pos, Vector2(randf_range(-60, -10), randf_range(-30, 10)), 0.5])
	if used:
		fizz_left -= 1
		tip.text = "클릭: 탄산 분사 (%d회)" % fizz_left if fizz_left > 0 else ""


func lead_cap() -> Dictionary:
	var lead: Dictionary = caps[0]
	for c in caps:
		if c.pos.x > lead.pos.x:
			lead = c
	return lead


func _physics_process(dt: float) -> void:
	for p in particles:
		p[0] += p[1] * dt
		p[2] -= dt
	particles = particles.filter(func(p): return p[2] > 0.0)
	if state == FLY:
		for c in caps:
			Logic.step(c, dt, levels)
		cam.position.x = maxf(160.0, lead_cap().pos.x + 80.0)
		update_hud()
		if caps.all(func(c): return c.state == "stop"):
			finish()
	queue_redraw()


func finish() -> void:
	var earned := 0
	var far := 0.0
	for c in caps:
		var m := Logic.meters(c.pos.x)
		earned += Logic.money(m, levels.deposit)
		far = maxf(far, m)
	money += earned
	var record := far > best
	best = maxf(best, far)
	save_game()
	state = RESULT
	shop_title.text = "%.1fm  +₩%d%s" % [far, earned, "  최고 기록!" if record else ""]
	tip.text = ""
	refresh_shop()
	shop.show()
	update_hud()


func refresh_shop() -> void:
	for id in rows:
		var d: Array = Logic.UPGRADES[id]
		var lv: int = levels[id]
		var b: Button = rows[id]
		b.text = "%s Lv%d/%d  %s" % [d[0], lv, d[2], Logic.describe(id, lv)]
		if lv >= d[2]:
			b.text += "  (MAX)"
			b.disabled = true
		else:
			var c := Logic.cost(id, lv)
			b.text += " → %s   ₩%d" % [Logic.describe(id, lv + 1), c]
			b.disabled = money < c


func buy(id: String) -> void:
	var c := Logic.cost(id, levels[id])
	if money < c or levels[id] >= Logic.UPGRADES[id][2]:
		return
	money -= c
	levels[id] += 1
	save_game()
	refresh_shop()
	update_hud()


func update_hud() -> void:
	if state == FLY:
		var m := Logic.meters(lead_cap().pos.x)
		var z: Array = Logic.zone_at(m)
		hud.text = "%.1fm   %s  보증금 x%d" % [m, z[1], z[3]]
	else:
		hud.text = "₩%d   최고 %.1fm" % [money, best]


func _draw() -> void:
	var cx := cam.position.x
	var left := cx - 160.0
	var right := cx + 160.0
	var zones := Logic.ZONES
	# Each zone paints its own sky / far layer / ground over the slice of view it covers.
	for i in zones.size():
		var z: Array = zones[i]
		var a: float = Logic.START_X + z[0] * Logic.PX_PER_M if i > 0 else -INF
		var b: float = Logic.START_X + zones[i + 1][0] * Logic.PX_PER_M if i + 1 < zones.size() else INF
		var x0 := maxf(a, left)
		var x1 := minf(b, right)
		if x1 <= x0:
			continue
		var slice := Rect2(x0, 0, x1 - x0, Logic.GROUND_Y)
		draw_rect(slice, z[4])
		var shift := cx * 0.5  # far layer scrolls at half speed
		for k in range(int(floor((x0 - shift) / 40.0)) - 1, int(ceil((x1 - shift) / 40.0)) + 1):
			var h := 30.0 + float(posmod(k * 37, 5)) * 12.0
			var r := Rect2(k * 40.0 + shift, Logic.GROUND_Y - h, 24, h).intersection(slice)
			if r.has_area():
				draw_rect(r, z[5])
		draw_rect(Rect2(x0, Logic.GROUND_Y, x1 - x0, 30), z[6])
		draw_rect(Rect2(x0, Logic.GROUND_Y, x1 - x0, 1), z[7])
		if a > left and z[0] > 0.0:
			draw_rect(Rect2(a, Logic.GROUND_Y - 20, 1, 20), Color.WHITE)
			var sign_text := "%s x%d" % [z[1], z[3]]
			draw_string(FONT, Vector2(a + 4, Logic.GROUND_Y - 12), sign_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.BLACK)
			draw_string(FONT, Vector2(a + 3, Logic.GROUND_Y - 13), sign_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color.WHITE)

	for m in range(int(Logic.meters(left)), int(Logic.meters(right)) + 2):
		var x := Logic.START_X + m * Logic.PX_PER_M
		if m % 10 == 0:
			draw_rect(Rect2(x, Logic.GROUND_Y + 1, 1, 4), Color(1, 1, 1, 0.8))
			draw_string(FONT, Vector2(x + 2, Logic.GROUND_Y + 13), "%dm" % m, HORIZONTAL_ALIGNMENT_LEFT, -1, 10, Color(1, 1, 1, 0.8))
		else:
			draw_rect(Rect2(x, Logic.GROUND_Y + 1, 1, 2), Color(1, 1, 1, 0.4))

	if state == AIM:
		var start := Vector2(Logic.START_X, Logic.GROUND_Y)
		draw_cap(start, false)
		if dragging:
			var v := aim_velocity()
			for n in range(1, 40):
				var t := n * 0.04
				var p := start + v * t + Vector2(0, 0.5 * Logic.GRAVITY * t * t)
				if p.y > Logic.GROUND_Y:
					break
				if n % 2 == 0:
					draw_rect(Rect2(p.floor(), Vector2.ONE), Color.WHITE)
	else:
		for c in caps:
			draw_cap(c.pos, c.flipped)
		if state == FLY:
			var lp: Vector2 = lead_cap().pos.floor()
			for i in fizz_left:  # fizz charges sit right above the cap
				draw_rect(Rect2(lp.x - 4 + i * 3, lp.y - 8, 2, 2), Color("a0f0ff"))
	for p in particles:
		draw_rect(Rect2(p[0].floor(), Vector2.ONE), Color(1, 1, 1, p[2] * 2.0))


func draw_cap(pos: Vector2, flipped: bool) -> void:
	var p := pos.floor()
	for j in CAP.size():
		var row: String = CAP[CAP.size() - 1 - j] if flipped else CAP[j]
		for i in row.length():
			if row[i] != ".":
				draw_rect(Rect2(p.x - 4 + i, p.y - 4 + j, 1, 1), CAP_COLORS[row[i]])


func save_game() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"money": money, "best": best, "levels": levels}))


func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not d is Dictionary:
		return  # corrupt save: start fresh rather than crash
	money = int(d.get("money", 0))
	best = float(d.get("best", 0.0))
	var l = d.get("levels", {})
	if l is Dictionary:
		for id in levels:
			levels[id] = clampi(int(l.get(id, 0)), 0, Logic.UPGRADES[id][2])
