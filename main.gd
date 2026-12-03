extends Node3D
# FLICK: 3D scene rendered at 640x360 and scaled up with nearest filtering (3D pixel look).
# Rules live in logic.gd (2D px plane); this file maps them to 3D (10 px = 1 m) and draws.

const Logic = preload("res://logic.gd")
const FONT = preload("res://fonts/Galmuri11.ttf")
const PANO = preload("res://art/panorama.png")  # home -> highway
const COSMOS = preload("res://art/cosmos.png")  # portal -> rift
const RIFT = preload("res://art/rift_tile.png")  # seamless loop after the cosmos painting ends
const PORTAL_SIZE := 3.4
const PORTAL_HOLE := Vector3(0.09, 1.51, 0.05)  # centre of the drawn oval, in portal space
const PORTAL_AXES := Vector2(0.56, 0.93)
const SAVE_PATH := "user://save.json"
# Recorded object sounds (see sfx/): calm close-up clinks, a soda fizz and a cap pop.
const SFX := ["land_a", "land_b", "land_c", "hit", "tap", "flick", "coin", "fizz", "portal", "pop", "record"]
const S := 0.1  # logic px -> 3D metres
const MAX_PULL := 80.0
const HOLD := 0.6  # the fork holds the cap this high above the desk, so the pull can go down too
const COURSE_M := 20000
const BACK := -1.6  # shallow track; the painting behind is the scenery
const FRONT := 1.0
const CHUNK := 20  # metres of props built at a time around the camera

# Per zone: dust colour, sun colour, sun energy, ambient colour. Blended across borders.
const LOOK := [
	[Color("a8693c"), Color("ffd9a0"), 1.25, Color("8a7a90")],
	[Color("5d9c3c"), Color("fff0c8"), 1.35, Color("90a8c0")],
	[Color("55505a"), Color("ff9a5a"), 1.05, Color("a07090")],
	[Color("6e6e7c"), Color("a8bcff"), 0.55, Color("4a5a90")],
	[Color("2e2e38"), Color("8a90ff"), 0.40, Color("342a5a")],
	[Color("7a6aff"), Color("d0d8ff"), 0.90, Color("6a4ab0")],
	[Color("8a7a6a"), Color("ffd0a0"), 1.00, Color("5a6a90")],
	[Color("8a4aa0"), Color("c0ffc0"), 0.90, Color("5a8a6a")],
	[Color("6ac8ff"), Color("ffc0f0"), 1.00, Color("7a5ab0")],
	[Color("e0e0ff"), Color("ffffff"), 1.10, Color("6a6a8a")],
]
const BLEND_M := 6.0
const GROUND := ["0_desk", "1_grass", "2_alley", "3_sidewalk", "4_highway", "5_space", "6_asteroid", "7_alien", "8_crystal", "9_rift"]
const LANE_BACK := -0.9
# Each backdrop is one continuous painting. Anchors map course metres to a fraction of its width.
const PANO_ANCHORS := [[0.0, 0.03], [30.0, 0.22], [130.0, 0.53], [400.0, 0.725], [800.0, 0.80], [1500.0, 0.95]]
const COSMOS_ANCHORS := [[1500.0, 0.0], [2400.0, 0.19], [3100.0, 0.42], [3700.0, 0.71], [4200.0, 0.86], [4900.0, 1.0]]

const DESC := {
	"power": "튕기는 최대 속도가 올라갑니다.",
	"landing": "가파르게 떨어져도 덜 미끄러지고 덜 뒤집힙니다.",
	"deposit": "1m당 받는 보증금이 늘어납니다.",
	"bounce": "착지할 때 더 높이 다시 튀어 오릅니다.",
	"armor": "장애물에 부딪혀도 속도를 덜 잃습니다.",
	"fizz": "비행 중 탭/클릭하면 탄산이 터져 가속합니다. 레벨마다 1회 추가.",
	"collector": "많이 튕길수록 보증금이 더 나옵니다 (최대 40번까지).",
	"sixpack": "한 번에 뚜껑을 여러 개 튕깁니다. 각자 따로 날아가요.",
	"slick": "바닥을 미끄러질 때 마찰이 줄어듭니다.",
	"spin": "깔끔하게 착지할 때 잃는 속도가 줄어듭니다.",
	"fizz_pow": "탄산 분사 한 번의 가속량이 커집니다.",
	"air": "공기 저항이 줄어 빠를 때 덜 느려집니다.",
	"fizz_lift": "탄산 분사가 뚜껑을 더 높이 띄웁니다.",
	"portal_key": "고속도로 끝 포탈을 엽니다. 없으면 뚜껑이 포탈에 막혀요.",
}
# Tech tree layout (graph space): four lanes from the root — precision, fizz, money, bounce.
const TREE_POS := {
	"power": Vector2(30, 104),
	"landing": Vector2(130, 20), "armor": Vector2(230, 20), "spin": Vector2(330, 20),
	"fizz": Vector2(130, 76), "fizz_pow": Vector2(230, 76), "fizz_lift": Vector2(330, 76), "portal_key": Vector2(430, 76),
	"deposit": Vector2(130, 132), "collector": Vector2(230, 132), "sixpack": Vector2(330, 132),
	"bounce": Vector2(130, 188), "slick": Vector2(230, 188), "air": Vector2(330, 188),
}

enum { AIM, FLY, RESULT }

var state := AIM
var money := 0
var best := 0.0
var levels := {}
var caps: Array = []  # logic dicts, plus "node" and "trail" entries
var fizz_left := 0
var fizz_max := 0
var dragging := false
var drag_from := Vector2.ZERO
var drag_to := Vector2.ZERO
var effects: Array = []  # [node, life, max_life, kind, velocity]
var chunks := {}
var mats := {}
var last_zone := 0
var selected := "power"

var cam := Camera3D.new()
var sun := DirectionalLight3D.new()
var env := Environment.new()
var pano := TextureRect.new()
var space_layer := Control.new()
var space_tiles: Array = []  # star layers: [TextureRect, tile width, px scrolled per metre]
var cosmos := TextureRect.new()
var stars := Control.new()
var rift := TextureRect.new()
var portal := Node3D.new()
var portal_crossed := false
var portal_warned := false
var shake := 0.0
var last_aim := Vector2.ZERO  # pull vector of the last throw, reused by a plain tap
var flash := ColorRect.new()
var aim_dots: Array = []
var flag := Node3D.new()
var flag_label := Label3D.new()

var dist_label := Label.new()
var mult_label := Label.new()
var bounce_label := Label.new()
var tip := Label.new()
var banner := Label.new()
var speed_gauge: Gauge
var fizz_gauge: Gauge
var tree_screen := Control.new()
var tree_lines: TreeLines
var tree_buttons := {}
var tree_info := Label.new()
var tree_title := Label.new()
var tree_money := Label.new()
var buy_button := Button.new()
var ui := CanvasLayer.new()
var bg_layer := CanvasLayer.new()
var safe_controls: Array = []  # kept clear of notches / rounded corners on phones
var aim_line: AimLine
var aim_cap: Node3D  # the cap waiting at the launch spot, pulled back like a slingshot stone
var aim_marker: Label3D
var sling: Node3D  # Y-shaped wooden fork at the launch spot
var title_screen := Control.new()
var pause_screen := Control.new()
var reset_button := Button.new()
var result_panel := PanelContainer.new()
var result_label := Label.new()
var result_note := Label.new()
var portal_mat: ShaderMaterial
# Progression outside the run: skin shards, skins, first visits, sound.
var shards := 0
var owned: Array = [0]
var skin := 0
var zones_seen := 0
var muted := false
var sfx := {}
var players: Array = []
var last_land_sfx := 0
var pickup_nodes := {}  # pickup metre -> node
var collected := {}  # pickups taken this run
var rainbow_mats: Array = []
var gacha_screen := Control.new()
var gacha_view := Node3D.new()
var gacha_result := Label.new()
var gacha_shards := Label.new()
var gacha_grid := GridContainer.new()
var gacha_flash := ColorRect.new()
var title_shards := Label.new()
var sound_button := Button.new()
var spin_boost := 0.0
# Rebirth (재활용) and its permanent perks.
var rebirths := 0
var rp := 0
var perks := {}
var cycle_best := 0.0
var hold_fast := false
var fast_badge := Label.new()
var live_money := Label.new()
var live_shown := 0.0
var live_target := 0.0
var hud_coins: Confetti
var throws_total := 0
# Surprise event state for the current throw.
var event_at := -1.0
var flight_time := 0.0
var event_roll := 0.0
var event_nodes: Array = []  # [node, kind, life]
var raining := false
var rain_layer: RainLayer
var rain_tint := ColorRect.new()
var combo_label := Label.new()
var run_lv := {}
var rebirth_screen := Control.new()
var rebirth_info := Label.new()
var rebirth_bar := ProgressBar.new()
var rebirth_go := Button.new()
var rebirth_armed := false
var perk_rows := {}
var rp_label := Label.new()
var reset_armed := false
var hand := TextureRect.new()
var pause_btn: Button
var touch := DisplayServer.is_touchscreen_available()
var bg_scale := 1.0


class Gauge extends Control:
	var value := 0.0
	var segments := 0  # 0 = continuous bar
	var fill := Color("4be04b")

	func _draw() -> void:
		draw_rect(Rect2(Vector2.ZERO, size), Color(0, 0, 0, 0.55))
		draw_rect(Rect2(Vector2.ZERO, size), Color(1, 1, 1, 0.7), false, 1.0)
		var inner := Rect2(Vector2(2, 2), size - Vector2(4, 4))
		if segments > 0:
			var h := inner.size.y / segments
			for i in segments:
				var r := Rect2(inner.position.x, inner.end.y - (i + 1) * h + 1, inner.size.x, h - 2)
				draw_rect(r, fill if i < int(value) else Color(1, 1, 1, 0.12))
		else:
			var hh := inner.size.y * clampf(value, 0.0, 1.0)
			draw_rect(Rect2(inner.position.x, inner.end.y - hh, inner.size.x, hh), fill)


class TreeLines extends Control:
	var links: Array = []  # [from, to, lit]

	func _draw() -> void:
		for y in range(0, int(size.y), 12):  # faint dot grid, like graph paper
			for x in range(0, int(size.x), 12):
				draw_rect(Rect2(x, y, 1, 1), Color(1, 1, 1, 0.05))
		for l in links:
			draw_line(l[0], l[1], Color("f0c860") if l[2] else Color(1, 1, 1, 0.2), 2.0)


# Slingshot band from the fork to the cap; while pulling, also power and launch direction.
class AimLine extends Control:
	var a := Vector2.ZERO
	var b := Vector2.ZERO
	var prong_l := Vector2.ZERO
	var prong_r := Vector2.ZERO
	var pct := 0.0
	var dir := Vector2.ZERO
	var band_on := false

	func _draw() -> void:
		if band_on:
			var band := Color("c8643c")
			draw_line(prong_l, b, band, 3.0)
			draw_line(prong_r, b, band.darkened(0.25), 3.0)
		if pct <= 0.0:
			return
		var tip_pt := a + dir * (30.0 + 60.0 * pct)
		var col := Color("7cf07c").lerp(Color("ff6a4a"), pct)
		draw_line(a, tip_pt, col, 3.0)
		draw_line(tip_pt, tip_pt - dir.rotated(0.5) * 9.0, col, 3.0)
		draw_line(tip_pt, tip_pt - dir.rotated(-0.5) * 9.0, col, 3.0)
		draw_string(get_theme_default_font(), a + Vector2(12, -12), "%d%%  %d°" % [int(round(pct * 100)), int(round(rad_to_deg(-dir.angle())))], HORIZONTAL_ALIGNMENT_LEFT, -1, 12, col)


# Keyboard and Android back keep working while the tree is paused.
class KeyRouter extends Node:
	var handler: Callable

	func _unhandled_input(e: InputEvent) -> void:
		if e is InputEventKey and e.pressed and not e.echo:
			handler.call(e.keycode)


func _build_audio() -> void:
	for id in SFX:
		sfx[id] = load("res://sfx/%s.ogg" % id)
	for i in 12:
		var p := AudioStreamPlayer.new()
		p.process_mode = Node.PROCESS_MODE_ALWAYS
		add_child(p)
		players.append(p)


func play(id: String, db := 0.0, pitch := 1.0) -> void:
	if muted:
		return
	for p in players:
		if not p.playing:
			p.stream = sfx[id]
			p.volume_db = db - 4.0
			p.pitch_scale = pitch
			p.play()
			return


func perk(id: String) -> float:
	return Logic.perk_value(id, perks.get(id, 0))


func up_cost(id: String) -> int:
	return int(Logic.cost(id, levels[id]) * perk("p_cheap"))


func beginner_mult() -> float:
	return 2.0 if throws_total < Logic.BEGINNER_THROWS else 1.0


func cap_money(c: Dictionary) -> float:
	return Logic.money(Logic.meters(c.pos.x), levels.deposit, c.bounces.size(), levels.collector) * Logic.combo_mult(c.best_combo) * perk("p_money") * beginner_mult()


# Coins burst out of the live counter and it jumps; used on perfects and zone changes.
func money_pop(strength := 1.0) -> void:
	live_money.pivot_offset = live_money.size / 2.0
	var tw := create_tween()
	tw.tween_property(live_money, "scale", Vector2.ONE * (1.2 + 0.25 * strength), 0.06)
	tw.tween_property(live_money, "scale", Vector2.ONE, 0.18)
	var at := live_money.get_global_rect().get_center()
	hud_coins.burst(at, int(8 + 14 * strength), [Color("ffd040"), Color("ffe890"), Color("f0a020")], 120.0 + 80.0 * strength)
	live_shown = lerpf(live_shown, live_target, 0.6)  # the number leaps toward the new total


func launch_speed() -> float:
	return Logic.value("power", levels.power) * perk("p_power")


func fizz_cap() -> int:
	return int(Logic.value("fizz", levels.fizz) + perk("p_fizz"))


func _ready() -> void:
	for id in Logic.PERKS:
		perks[id] = 0
	for id in Logic.UPGRADES:
		levels[id] = 0
	load_game()
	hub_move()
	hub_post()
	hub_listen()
	_build_audio()
	_build_world()
	_build_ui()
	start_aim()
	cam.position = cam_target()
	get_viewport().size_changed.connect(_layout)
	_layout()
	var keys := KeyRouter.new()
	keys.handler = _on_key
	keys.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(keys)


# ---------- world ----------

func mat(c: Color, unshaded := false) -> StandardMaterial3D:
	var key := "%s%s" % [c.to_html(), unshaded]
	if not mats.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = c
		m.roughness = 0.85
		if unshaded:
			m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mats[key] = m
	return mats[key]


func add_mesh(parent: Node3D, mesh: Mesh, c: Color, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.material_override = mat(c)
	mi.position = pos
	mi.rotation = rot
	parent.add_child(mi)
	return mi


func box(parent: Node3D, size: Vector3, c: Color, pos: Vector3, rot := Vector3.ZERO) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return add_mesh(parent, m, c, pos, rot)


func cyl(parent: Node3D, r: float, h: float, c: Color, pos: Vector3, rot := Vector3.ZERO, r_bottom := -1.0, seg := 12) -> MeshInstance3D:
	var m := CylinderMesh.new()
	m.top_radius = r
	m.bottom_radius = r if r_bottom < 0.0 else r_bottom
	m.height = h
	m.radial_segments = seg
	m.rings = 1
	return add_mesh(parent, m, c, pos, rot)


func ball(parent: Node3D, r: float, c: Color, pos: Vector3, scl := Vector3.ONE) -> MeshInstance3D:
	var m := SphereMesh.new()
	m.radius = r
	m.height = r * 2.0
	m.radial_segments = 8
	m.rings = 4
	var mi := add_mesh(parent, m, c, pos)
	mi.scale = scl
	return mi


func label3d(parent: Node3D, text: String, pos: Vector3, size := 12, c := Color.WHITE) -> Label3D:
	var l := Label3D.new()
	l.text = text
	l.font = FONT
	l.font_size = size
	l.pixel_size = 0.012
	l.modulate = c
	l.outline_size = 4
	l.outline_modulate = Color(0, 0, 0, 0.8)
	l.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	l.shaded = false
	l.position = pos
	parent.add_child(l)
	return l


func bx(m: float) -> float:  # metres along the course -> 3D x
	return (Logic.START_X + m * Logic.PX_PER_M) * S


func height_at(m: float) -> float:
	return Logic.zone_at(maxf(m, 0.0))[4] * S


# Value of LOOK[zone][field] at metre m, smoothly blended around zone borders.
func look(m: float, field: int):
	var i := Logic.zone_index(maxf(m, 0.0))
	var v = LOOK[i][field]
	if i + 1 < LOOK.size():
		var b: float = Logic.ZONES[i + 1][0]
		if m > b - BLEND_M:
			return lerp(v, LOOK[i + 1][field], smoothstep(b - BLEND_M, b + BLEND_M, m))
	if i > 0:
		var a: float = Logic.ZONES[i][0]
		if m < a + BLEND_M:
			return lerp(LOOK[i - 1][field], v, smoothstep(a - BLEND_M, a + BLEND_M, m))
	return v


func quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, n: Vector3, uv := [Vector2.ZERO, Vector2.ZERO, Vector2.ZERO, Vector2.ZERO]) -> void:
	st.set_color(col)
	st.set_normal(n)
	var vs := [a, b, c, d]
	for k in [0, 1, 2, 0, 2, 3]:
		st.set_uv(uv[k])
		st.add_vertex(vs[k])


func floor_strip(x0: float, x1: float, h: float, tex: Texture2D, raised: bool) -> MeshInstance3D:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var z0 := LANE_BACK
	var z1 := FRONT
	var depth := 0.12 if raised else 0.3
	var t := func(x: float, z: float) -> Vector2: return Vector2(x, z) * 0.5  # 2 m per tile
	quad(st, Vector3(x0, h, z0), Vector3(x1, h, z0), Vector3(x1, h, z1), Vector3(x0, h, z1), Color.WHITE, Vector3.UP,
		[t.call(x0, z0), t.call(x1, z0), t.call(x1, z1), t.call(x0, z1)])
	quad(st, Vector3(x0, h, z1), Vector3(x1, h, z1), Vector3(x1, h - depth, z1), Vector3(x0, h - depth, z1), Color(0.55, 0.55, 0.6), Vector3.BACK,
		[t.call(x0, 0), t.call(x1, 0), t.call(x1, depth), t.call(x0, depth)])
	if raised:  # the desk's end face, where the cap falls off
		quad(st, Vector3(x1, h, z0), Vector3(x1, h, z1), Vector3(x1, h - depth, z1), Vector3(x1, h - depth, z0), Color(0.7, 0.7, 0.7), Vector3.RIGHT,
			[t.call(z0, 0), t.call(z1, 0), t.call(z1, depth), t.call(z0, depth)])
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	var m := StandardMaterial3D.new()
	m.albedo_texture = tex
	m.texture_filter = BaseMaterial3D.TEXTURE_FILTER_NEAREST
	m.vertex_color_use_as_albedo = true
	m.roughness = 0.95
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	mi.material_override = m
	return mi


func _build_world() -> void:
	env.background_mode = Environment.BG_CANVAS
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	sun.rotation_degrees = Vector3(-55, -35, 0)
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 30.0
	add_child(sun)

	cam.fov = 32.0
	cam.rotation_degrees.x = -12.0  # look down a little so the floor strip reads as a surface
	add_child(cam)

	var bg := bg_layer
	bg.layer = -1
	pano.texture = PANO
	pano.mouse_filter = Control.MOUSE_FILTER_IGNORE  # backdrops must not swallow taps meant for aiming
	space_layer.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pano.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	bg.add_child(pano)
	# Past the portal: the cosmos painting, then an endless rift tile; star layers add parallax in space.
	space_layer.modulate.a = 0.0
	bg.add_child(space_layer)
	cosmos.texture = COSMOS
	rift.texture = RIFT
	for tr in [cosmos, rift]:
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		space_layer.add_child(tr)
	rift.stretch_mode = TextureRect.STRETCH_TILE
	rift.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
	stars.mouse_filter = Control.MOUSE_FILTER_IGNORE
	space_layer.add_child(stars)
	for layer in [[star_tile(11, 70, Color(0.7, 0.75, 1.0, 0.7)), 2.5], [star_tile(23, 30, Color.WHITE), 6.0]]:
		var tr := TextureRect.new()
		tr.texture = layer[0]
		tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
		tr.stretch_mode = TextureRect.STRETCH_TILE
		tr.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		stars.add_child(tr)
		space_tiles.append([tr, float(layer[0].get_width()), layer[1]])
	add_child(bg)
	_build_portal()

	# Floor strip under the lane, textured per zone (art/ground, 32 px = 2 m). The desk is raised;
	# the cap drops off it at the window.
	for i in Logic.ZONES.size():
		var a: float = Logic.ZONES[i][0] if i > 0 else -40.0
		var b: float = Logic.ZONES[i + 1][0] if i + 1 < Logic.ZONES.size() else float(COURSE_M)
		add_child(floor_strip(bx(a), bx(b), height_at(a + 0.1), load("res://art/ground/%s.png" % GROUND[i]), i == 0))
	var desk_h := height_at(0)
	for z in [LANE_BACK + 0.05, FRONT - 0.05]:
		box(self, Vector3(0.12, desk_h, 0.12), Color("4a2e1a"), Vector3(bx(30) - 0.2, desk_h / 2.0, z))

	flag_label = label3d(flag, "", Vector3(0.3, 1.55, 0), 12, Color("ffe080"))
	cyl(flag, 0.025, 1.3, Color("e0e0e0"), Vector3(0, 0.65, 0))
	box(flag, Vector3(0.45, 0.28, 0.02), Color("e03030"), Vector3(0.24, 1.15, 0))
	add_child(flag)

	for i in 26:
		var d := ball(self, 0.035, Color.WHITE, Vector3.ZERO)
		d.material_override = mat(Color.WHITE, true)
		d.visible = false
		aim_dots.append(d)


func star_tile(seed_: int, count: int, c: Color) -> ImageTexture:
	var img := Image.create(320, 360, false, Image.FORMAT_RGBA8)
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_
	for i in count:
		var x := rng.randi_range(1, 318)
		var y := rng.randi_range(1, 200)  # sky only, never over the ground
		img.set_pixel(x, y, c)
		if rng.randf() < 0.15:  # a few bigger twinkles
			for d in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
				img.set_pixel(x + d.x, y + d.y, Color(c, c.a * 0.5))
	return ImageTexture.create_from_image(img)


func _build_portal() -> void:
	# Pixel-art gate drawn in a three-quarter view (art/portal_gate.png); portal.gdshader spins the
	# vortex inside its oval hole. The quad faces the camera so the drawn angle reads correctly.
	portal.position = Vector3(bx(Logic.PORTAL_M), 0.0, -0.3)
	add_child(portal)
	var quad := QuadMesh.new()
	quad.size = Vector2(PORTAL_SIZE, PORTAL_SIZE)
	var sm := ShaderMaterial.new()
	sm.shader = preload("res://portal.gdshader")
	sm.set_shader_parameter("gate", preload("res://art/portal_gate.png"))
	sm.set_shader_parameter("vortex", preload("res://art/portal_vortex.png"))
	portal_mat = sm
	var gate := MeshInstance3D.new()
	gate.mesh = quad
	gate.material_override = sm
	gate.position.y = PORTAL_SIZE * 0.42  # the drawn feet sit 8% above the image bottom
	gate.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	portal.add_child(gate)
	for i in 14:  # sparks spiralling into the hole
		var spark := box(portal, Vector3(0.06, 0.06, 0.02), Color.WHITE, Vector3.ZERO)
		spark.material_override = mat([Color("ffffff"), Color("8ae8ff"), Color("ff8af0")][i % 3], true)
		spark.name = "Spark%d" % i
	var glow := OmniLight3D.new()
	glow.name = "Glow"
	glow.light_color = Color("b070ff")
	glow.omni_range = 6.0
	glow.position = PORTAL_HOLE + Vector3(0, 0, 0.8)
	portal.add_child(glow)


func _update_chunks(center_m: float) -> void:
	var c0 := int(floor((center_m - 30.0) / CHUNK))
	var c1 := int(floor((center_m + 50.0) / CHUNK))
	for c in range(c0, c1 + 1):
		if not chunks.has(c) and c >= -2 and c * CHUNK < COURSE_M:
			chunks[c] = _make_chunk(c)
	for c in chunks.keys():
		if c < c0 - 1 or c > c1 + 1:
			chunks[c].queue_free()
			chunks.erase(c)


func _make_chunk(c: int) -> Node3D:
	var n := Node3D.new()
	add_child(n)
	var rng := RandomNumberGenerator.new()
	rng.seed = c * 7919 + 17
	for m in range(c * CHUNK, (c + 1) * CHUNK):
		if m < -10:
			continue
		var h := height_at(m + 0.5)
		var x := bx(m)
		box(n, Vector3(0.03, 0.12 if m % 10 == 0 else 0.06, 0.02), Color(1, 1, 1, 1), Vector3(x, h - 0.06, FRONT + 0.01))
		if m % 10 == 0 and m >= 0:
			label3d(n, Logic.distance_text(m).replace(".0 cm", "cm").replace(".00 m", "m"), Vector3(x + 0.05, h - 0.3, FRONT + 0.02), 12)
	for k in Logic.pickups_in(c * CHUNK, (c + 1) * CHUNK - 0.001):
		if k[0] >= c * CHUNK and k[0] < (c + 1) * CHUNK:
			var gp := Node3D.new()
			gp.position = Vector3(bx(k[0]), height_at(k[0]) + k[1] * S, (FRONT + LANE_BACK) / 2.0)
			var gb := make_cap_body(gp, 6)  # the gold skin
			gb.rotation.x = PI / 2  # stands on its edge and spins, like a coin
			gb.scale = Vector3.ONE * 1.6
			var gl := OmniLight3D.new()
			gl.light_color = Color("ffd060")
			gl.light_energy = 1.2
			gl.omni_range = 1.5
			gp.add_child(gl)
			gp.visible = not collected.has(k[0])
			n.add_child(gp)
			pickup_nodes[k[0]] = gp
	for o in Logic.obstacles_in(c * CHUNK, (c + 1) * CHUNK - 0.001):
		if o[0] >= c * CHUNK and o[0] < (c + 1) * CHUNK:
			_make_obstacle(n, o)
	var m := float(c * CHUNK) + rng.randf_range(0.0, 2.0)
	while m < (c + 1) * CHUNK:
		var zi := Logic.zone_index(maxf(m, 0.0))
		var near := rng.randf() < 0.25
		var z := rng.randf_range(FRONT + 0.15, FRONT + 0.5) if near else rng.randf_range(LANE_BACK - 0.6, LANE_BACK)
		var p := Node3D.new()
		p.position = Vector3(bx(m), height_at(m), z)
		p.rotation.y = rng.randf_range(-0.6, 0.6)
		n.add_child(p)
		_make_prop(p, zi, rng, near)
		m += rng.randf_range(1.5, 4.0) if zi < 4 or zi > 5 else rng.randf_range(4.0, 9.0)
	return n


# Obstacles span the whole lane so every cap meets them; logic.gd decides the hits.
func _make_obstacle(parent: Node3D, o: Array) -> void:
	var zi := Logic.zone_index(o[0])
	var w: float = o[1]
	var h: float = o[2] * S
	var x := bx(o[0]) + w / 2.0
	var y := height_at(o[0])
	var dz := FRONT - LANE_BACK - 0.1
	var zc := (FRONT + LANE_BACK) / 2.0
	var p := Node3D.new()
	p.position = Vector3(x, y, zc)
	parent.add_child(p)
	if o[3]:
		_make_ramp(p, zi, w, h, dz)
		return
	match zi:
		0:  # big eraser lying across the desk
			box(p, Vector3(w, h, dz), Color("f6f0ea"), Vector3(0, h / 2.0, 0))
			box(p, Vector3(w * 1.02, h * 1.02, dz * 0.45), Color("3a6ad0"), Vector3(0, h / 2.0, 0.1))
		1:  # log
			cyl(p, h / 2.0, dz, Color("7a4a2a"), Vector3(0, h / 2.0, 0), Vector3(PI / 2, 0, 0), -1.0, 8)
			cyl(p, h / 2.0 * 0.7, dz + 0.02, Color("c8a070"), Vector3(0, h / 2.0, 0), Vector3(PI / 2, 0, 0), -1.0, 8)
		2:  # loose bricks
			for k in 4:
				box(p, Vector3(w, h, dz / 4.0 - 0.03), Color("b0503a").darkened(k * 0.08), Vector3(0, h / 2.0, -dz / 2.0 + dz / 8.0 + k * dz / 4.0))
		3:  # crate of empty bottles
			box(p, Vector3(w, h, dz), Color("2f6ac0"), Vector3(0, h / 2.0, 0))
			for k in 5:
				cyl(p, 0.05, 0.25, Color("60c070"), Vector3(0, h + 0.1, -dz / 2.0 + 0.2 + k * (dz - 0.4) / 4.0))
		4:  # concrete barrier with warning stripes
			box(p, Vector3(w, h, dz), Color("b8b8c0"), Vector3(0, h / 2.0, 0))
			for k in 4:
				box(p, Vector3(w * 1.02, h * 0.25, 0.15), Color("ffd020"), Vector3(0, h * 0.6, -dz / 2.0 + 0.2 + k * (dz - 0.4) / 3.0))
		5:  # drifting hull plate
			box(p, Vector3(w, h, dz), Color("6a6a80"), Vector3(0, h / 2.0, 0))
			box(p, Vector3(w * 1.02, 0.04, dz), Color("60e0ff"), Vector3(0, h * 0.7, 0)).material_override = mat(Color("60e0ff"), true)
		6:  # asteroid chunk
			ball(p, h * 0.6, Color("8a7a6a"), Vector3(0, h * 0.5, 0), Vector3(w / (h * 1.2), 1.0, dz / (h * 1.2)))
		7:  # glowing mushroom cap
			ball(p, h * 0.6, Color("a050c0"), Vector3(0, h * 0.5, 0), Vector3(w / (h * 1.2), 0.9, dz / (h * 1.2)))
			for k in 3:
				ball(p, 0.06, Color("a0ffe0"), Vector3(0, h * 0.9, -0.5 + k * 0.5)).material_override = mat(Color("a0ffe0"), true)
		8:  # crystal ridge
			for k in 4:
				var cr := box(p, Vector3(w * 0.5, h * 1.3, 0.3), [Color("70e8ff"), Color("ff80e0")][k % 2], Vector3(0, h * 0.55, -dz / 2.0 + 0.2 + k * (dz - 0.4) / 3.0), Vector3(0, 0, 0.25 * (k % 2 * 2 - 1)))
				cr.material_override = mat(cr.material_override.albedo_color, true)
		_:  # reality shard
			for k in 3:
				var sh := box(p, Vector3(w * 0.4, h * 1.4, 0.4), Color.WHITE, Vector3(0, h * 0.6, -dz / 2.0 + 0.3 + k * (dz - 0.6) / 2.0), Vector3(0.3, 0.5 * k, 0.4))
				sh.material_override = mat([Color("ffffff"), Color("c0f0ff"), Color("ffd0ff")][k], true)
	for mi in p.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


# Ramp: a sloped board the cap runs up and launches off, themed per zone.
const RAMP_LOOK := [
	[Color("3a6ad0"), Color("f4f0e8")],  # desk: a leaning book
	[Color("9a6a3a"), Color("b0503a")],  # yard: plank on a brick
	[Color("c8b088"), Color("706860")],  # alley: plywood
	[Color("c89a60"), Color("e0c090")],  # shop: flattened box
	[Color("ffd020"), Color("303030")],  # highway: loading ramp
	[Color("6a6a80"), Color("60e0ff")],  # space: hull plate
	[Color("8a7a6a"), Color("6a5a4a")],  # asteroid slab
	[Color("a050c0"), Color("5a8a5a")],  # alien
	[Color("70e8ff"), Color("ff80e0")],  # crystal
	[Color("ffffff"), Color("c0f0ff")],  # rift
]


func _make_ramp(p: Node3D, zi: int, w: float, h: float, dz: float) -> void:
	var length := maxf(w * 2.6, h * 2.2)
	var ang := atan2(h * 1.6, length)
	var look: Array = RAMP_LOOK[mini(zi, RAMP_LOOK.size() - 1)]
	var board := box(p, Vector3(length, 0.06, dz), look[0], Vector3(0, h * 0.8, 0), Vector3(0, 0, ang))
	if zi >= 5:
		board.material_override = mat(look[0].lightened(0.1), true)
	box(p, Vector3(0.18, h * 1.6, dz * 0.9), look[1], Vector3(length * 0.45, h * 0.8, 0))  # what props the high end up
	for k in 3:  # arrow chevrons painted on the board
		var t := -0.25 + 0.25 * k
		box(p, Vector3(0.06, 0.02, dz * 0.5), Color("fff060"), Vector3(t * length, h * 0.8 + t * length * tan(ang) + 0.04, 0), Vector3(0, 0, ang))


func _make_prop(p: Node3D, zone: int, rng: RandomNumberGenerator, small: bool) -> void:
	var k := rng.randi_range(0, 3)
	match zone:
		0:  # desk top
			match k:
				0:
					cyl(p, 0.07, 1.4, Color("f0c030"), Vector3(0, 0.07, 0), Vector3(0, 0, PI / 2), -1.0, 6)
					cyl(p, 0.07, 0.15, Color("f090a0"), Vector3(0.75, 0.07, 0), Vector3(0, 0, PI / 2), -1.0, 6)
					cyl(p, 0.0, 0.2, Color("e8c8a0"), Vector3(-0.8, 0.07, 0), Vector3(0, 0, PI / 2), 0.07, 6)
				1:
					box(p, Vector3(0.5, 0.22, 0.28), Color("f4f4f4"), Vector3(0, 0.11, 0))
					box(p, Vector3(0.3, 0.24, 0.3), Color("3a6ad0"), Vector3(0.1, 0.12, 0))
				2: cyl(p, 0.2, 0.04, Color("e8c050"), Vector3(0, 0.02, 0), Vector3.ZERO, -1.0, 16)
				3: box(p, Vector3(0.6, 0.01, 0.6), Color("fff27a"), Vector3(0, 0.01, 0))
		1:  # yard
			match k:
				0, 1:
					for i in rng.randi_range(3, 6):
						box(p, Vector3(0.04, rng.randf_range(0.2, 0.5), 0.04), Color("3f8a2c").lightened(rng.randf() * 0.2), Vector3(rng.randf_range(-0.2, 0.2), 0.15, rng.randf_range(-0.2, 0.2)), Vector3(rng.randf_range(-0.3, 0.3), 0, rng.randf_range(-0.3, 0.3)))
				2: ball(p, 0.13, Color("f08a24"), Vector3(0, 0.12, 0))  # fallen persimmon
				3: ball(p, 0.18, Color("9a948a"), Vector3(0, 0.08, 0), Vector3(1.4, 0.6, 1.0))
			if not small and k == 3:
				for i in 3:
					ball(p, 0.06, [Color("ffffff"), Color("ffd040"), Color("ff7aa0")][i], Vector3(i * 0.2 - 0.2, 0.35, 0.1))
		2:  # alley
			match k:
				0: ball(p, 0.15, Color("7a7470"), Vector3(0, 0.07, 0), Vector3(1.3, 0.6, 1.0))
				1: cyl(p, 0.09, 0.3, Color("d03a3a"), Vector3(0, 0.09, 0), Vector3(PI / 2, 0, 0.3))
				2: box(p, Vector3(0.25, 0.01, 0.15), Color("e0a040"), Vector3(0, 0.01, 0))
				3:
					if small:
						box(p, Vector3(0.2, 0.01, 0.12), Color("c06a30"), Vector3(0, 0.01, 0))
					else:
						cyl(p, 0.35, 0.3, Color("d84040"), Vector3(0, 0.15, 0), Vector3.ZERO, 0.28)  # red rubber basin
		3:  # shop front
			match k:
				0: cyl(p, 0.09, 0.3, [Color("40a0e0"), Color("e0e040"), Color("40c060")][rng.randi_range(0, 2)], Vector3(0, 0.15, 0))
				1: cyl(p, 0.12, 0.35, Color("f4f4f4"), Vector3(0, 0.17, 0), Vector3.ZERO, 0.09)
				2: box(p, Vector3(0.4, 0.01, 0.18), Color("ffffff"), Vector3(0, 0.01, 0))
				3:
					cyl(p, 0.015, 0.6, Color("ff5080"), Vector3(0, 0.02, 0), Vector3(0, 0, PI / 2))  # straw
		5:  # space
			match k:
				0, 1:
					var a := ball(p, rng.randf_range(0.12, 0.3), Color("8a7a70").darkened(rng.randf() * 0.4), Vector3(0, rng.randf_range(0.2, 1.5), 0), Vector3(1.2, 0.8, 1.0))
					a.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, 0)
				2:
					var cr := box(p, Vector3(0.12, 0.4, 0.12), Color("c080ff"), Vector3(0, 0.2, 0), Vector3(0, 0, 0.4))
					cr.material_override = mat(Color("c890ff"), true)
				3:
					box(p, Vector3(0.1, 0.1, 0.1), Color("d0d0e0"), Vector3(0, 0.8, 0))
					box(p, Vector3(0.5, 0.02, 0.15), Color("4060c0"), Vector3(0, 0.8, 0))  # tiny satellite
		6:  # asteroid belt: pebbles and rocks drifting above the lane
			var a := ball(p, rng.randf_range(0.08, 0.25), Color("8a7a6a").darkened(rng.randf() * 0.3), Vector3(0, rng.randf_range(0.1, 2.0), 0), Vector3(1.3, 0.8, 1.0))
			a.rotation = Vector3(rng.randf() * TAU, rng.randf() * TAU, 0)
		7:  # alien planet: glow bulbs and small mushrooms
			if k < 2:
				cyl(p, 0.03, 0.35, Color("5a8a5a"), Vector3(0, 0.17, 0))
				ball(p, 0.1, Color("a0ffe0"), Vector3(0, 0.4, 0)).material_override = mat(Color("a0ffe0"), true)
			else:
				cyl(p, 0.04, 0.3, Color("d8c8b0"), Vector3(0, 0.15, 0))
				ball(p, 0.18, Color("8a4aa0"), Vector3(0, 0.32, 0), Vector3(1.0, 0.5, 1.0))
		8:  # crystal canyon: shards
			var cr := box(p, Vector3(0.1, rng.randf_range(0.2, 0.6), 0.1), Color.WHITE, Vector3(0, 0.15, 0), Vector3(0, 0, rng.randf_range(-0.4, 0.4)))
			cr.material_override = mat([Color("70e8ff"), Color("ff80e0")][k % 2], true)
		9:  # rift: floating prismatic fragments
			var fr := box(p, Vector3(0.12, 0.12, 0.02), Color.WHITE, Vector3(0, rng.randf_range(0.2, 2.2), 0), Vector3(rng.randf() * TAU, rng.randf() * TAU, 0))
			fr.material_override = mat([Color("ffffff"), Color("c0f0ff"), Color("ffd0ff"), Color("fff0a0")][k], true)
		_:  # highway
			if small or k < 2:
				box(p, Vector3(0.16, 0.08, 0.1), Color("ffd020"), Vector3(0, 0.04, 0))
			else:
				cyl(p, 0.0, 0.7, Color("ff7020"), Vector3(0, 0.35, 0), Vector3.ZERO, 0.22)
				cyl(p, 0.11, 0.12, Color("ffffff"), Vector3(0, 0.42, 0), Vector3.ZERO, 0.13)
				box(p, Vector3(0.55, 0.05, 0.55), Color("ff7020"), Vector3(0, 0.025, 0))
	for mi in p.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


# Builds a cap body with the given skin (Logic.SKINS) under parent; returns the body node.
func make_cap_body(parent: Node3D, skin_i: int) -> Node3D:
	var sk: Array = Logic.SKINS[skin_i]
	var body := Node3D.new()
	body.name = "Body"
	parent.add_child(body)
	var glow: Color = sk[6]
	var parts := [[0.12, 0.06, sk[2], 0.13, Vector3.ZERO], [0.095, 0.064, sk[3], -1.0, Vector3(0, 0.002, 0)]]
	for part in parts:
		var mi := cyl(body, part[0], part[1], part[2], part[4], Vector3.ZERO, part[3], 20)
		var m := StandardMaterial3D.new()
		m.albedo_color = part[2]
		m.metallic = sk[5]
		m.roughness = 0.3
		if glow.a > 0.0:
			m.emission_enabled = true
			m.emission = glow
			m.emission_energy_multiplier = 0.6 if part == parts[0] else 1.4
		if sk[7]:
			rainbow_mats.append(m)
		mi.material_override = m
	for i in 18:  # crimped skirt
		var a := TAU * i / 18.0
		var t := box(body, Vector3(0.035, 0.05, 0.03), sk[4], Vector3(cos(a) * 0.13, -0.008, sin(a) * 0.13), Vector3(0, -a, 0))
		if sk[7]:
			var m2 := StandardMaterial3D.new()
			rainbow_mats.append(m2)
			t.material_override = m2
	return body


func make_cap_node() -> Node3D:
	var n := Node3D.new()
	var body := make_cap_body(n, skin)
	# Foam exhaust shown while a fizz burn is running: narrow at the cap, wide at the tail.
	var plume := MeshInstance3D.new()
	plume.name = "Plume"
	var cone := CylinderMesh.new()
	cone.top_radius = 0.24
	cone.bottom_radius = 0.07
	cone.height = 1.0
	cone.radial_segments = 10
	cone.rings = 1
	plume.mesh = cone
	var pm := StandardMaterial3D.new()
	pm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	pm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	pm.albedo_color = Color(0.85, 0.97, 1.0, 0.75)
	pm.cull_mode = BaseMaterial3D.CULL_DISABLED
	plume.material_override = pm
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	plume.visible = false
	n.add_child(plume)
	body.scale = Vector3.ONE * 1.5  # readable at a glance even when the camera pulls back
	var shadow := MeshInstance3D.new()
	shadow.name = "Shadow"
	var disc := CylinderMesh.new()
	disc.top_radius = 0.2
	disc.bottom_radius = 0.2
	disc.height = 0.005
	disc.radial_segments = 12
	shadow.mesh = disc
	var sm := StandardMaterial3D.new()
	sm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	sm.albedo_color = Color(0, 0, 0, 0.35)
	shadow.material_override = sm
	shadow.top_level = true
	n.add_child(shadow)
	add_child(n)
	return n


func make_trail() -> MeshInstance3D:
	var t := MeshInstance3D.new()
	t.mesh = ImmediateMesh.new()
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.vertex_color_use_as_albedo = true
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	t.material_override = m
	t.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(t)
	return t


func cap_pos3(c: Dictionary) -> Vector3:
	return Vector3(c.pos.x * S, (Logic.GROUND_Y - c.pos.y) * S + 0.05, c.lane)


# ---------- UI ----------

func anchor(c: Control, l: float, t: float, r: float, b: float, ol := 0.0, ot := 0.0, or_ := 0.0, ob := 0.0) -> Control:
	c.anchor_left = l
	c.anchor_top = t
	c.anchor_right = r
	c.anchor_bottom = b
	c.offset_left = ol
	c.offset_top = ot
	c.offset_right = or_
	c.offset_bottom = ob
	return c


func full(c: Control) -> Control:
	return anchor(c, 0, 0, 1, 1)


func safe_area(parent: Control) -> Control:
	var c := full(Control.new())
	c.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(c)
	safe_controls.append(c)
	return c


func panel_style(border: Color, alpha := 0.92) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.05, 0.07, 0.16, alpha)
	sb.border_color = border
	sb.set_border_width_all(1)
	sb.set_content_margin_all(8)
	return sb


func button(text: String, cb: Callable, min_size := Vector2(150, 34)) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = min_size
	b.pressed.connect(func(): play("tap"))
	b.pressed.connect(cb)
	return b


func _build_ui() -> void:
	var theme := Theme.new()
	theme.default_font = FONT
	theme.default_font_size = 12
	theme.set_color("font_outline_color", "Label", Color(0, 0, 0, 0.85))
	theme.set_constant("outline_size", "Label", 4)
	for s in [["normal", "2b3566"], ["hover", "3c4a8a"], ["pressed", "56649e"], ["disabled", "232a4a"]]:
		var sb := StyleBoxFlat.new()
		sb.bg_color = Color(s[1])
		sb.border_color = Color("8fa0e0")
		sb.set_border_width_all(1)
		sb.set_content_margin_all(4)
		sb.content_margin_left = 8
		sb.content_margin_right = 8
		theme.set_stylebox(s[0], "Button", sb)
	theme.set_stylebox("focus", "Button", StyleBoxEmpty.new())

	ui.layer = 1
	ui.process_mode = Node.PROCESS_MODE_ALWAYS
	add_child(ui)
	var root := full(Control.new())
	root.theme = theme
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(root)

	aim_line = AimLine.new()
	full(aim_line).mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(aim_line)

	var hud := safe_area(root)
	anchor(dist_label, 0, 0, 0, 0, 26, 4)
	dist_label.add_theme_font_size_override("font_size", 24)
	anchor(mult_label, 0, 0, 0, 0, 26, 34)
	mult_label.add_theme_color_override("font_color", Color("ffe080"))
	anchor(combo_label, 0, 0, 0, 0, 26, 52)
	combo_label.add_theme_color_override("font_color", Color("ffe060"))
	combo_label.add_theme_font_size_override("font_size", 16)
	combo_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(combo_label)
	anchor(bounce_label, 0, 0, 0, 0, 26, 74)
	bounce_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	anchor(tip, 0, 1, 0, 1, 26, -30, 26, -8)
	var tip_bg := StyleBoxFlat.new()
	tip_bg.bg_color = Color(0, 0, 0, 0.5)
	tip_bg.set_corner_radius_all(4)
	tip_bg.content_margin_left = 6
	tip_bg.content_margin_right = 6
	tip_bg.content_margin_top = 2
	tip_bg.content_margin_bottom = 2
	tip.add_theme_stylebox_override("normal", tip_bg)
	anchor(banner, 0, 0, 1, 0, 0, 70, 0, 100)
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_font_size_override("font_size", 24)
	banner.modulate.a = 0.0
	for l in [dist_label, mult_label, bounce_label, tip, banner]:
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		hud.add_child(l)

	speed_gauge = Gauge.new()
	anchor(speed_gauge, 0, 0.17, 0, 0.83, 8, 0, 18, 0)
	hud.add_child(speed_gauge)
	fizz_gauge = Gauge.new()
	anchor(fizz_gauge, 1, 0.17, 1, 0.83, -18, 0, -8, 0)
	fizz_gauge.fill = Color("8ae8ff")
	hud.add_child(fizz_gauge)

	pause_btn = button("II", toggle_pause, Vector2(34, 30))
	anchor(pause_btn, 1, 0, 1, 0, -46, 8, -12, 38)
	pause_btn.tooltip_text = "일시정지 (Esc)"
	hud.add_child(pause_btn)
	# Hold the right edge of the screen during a throw for 2x, like shorts/reels.
	anchor(fast_badge, 1, 0.5, 1, 0.5, -96, -14, -24, 14)
	fast_badge.text = "2배속 ▶▶"
	fast_badge.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	fast_badge.add_theme_font_size_override("font_size", 16)
	fast_badge.mouse_filter = Control.MOUSE_FILTER_IGNORE
	fast_badge.visible = false
	hud.add_child(fast_badge)
	anchor(live_money, 0.5, 0, 0.5, 0, -160, 6, 160, 36)
	live_money.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	live_money.add_theme_font_size_override("font_size", 24)
	live_money.add_theme_color_override("font_color", Color("ffd860"))
	live_money.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(live_money)
	rain_tint.color = Color(0.35, 0.45, 0.7, 0.18)
	full(rain_tint).mouse_filter = Control.MOUSE_FILTER_IGNORE
	rain_tint.visible = false
	root.add_child(rain_tint)
	root.move_child(rain_tint, 0)
	rain_layer = RainLayer.new()
	full(rain_layer).mouse_filter = Control.MOUSE_FILTER_IGNORE
	rain_layer.visible = false
	root.add_child(rain_layer)
	root.move_child(rain_layer, 1)
	hud_coins = Confetti.new()
	full(hud_coins).mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(hud_coins)

	hand.texture = preload("res://art/icon_power.png")
	hand.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hand.scale = Vector2(2, 2)
	hand.visible = false
	root.add_child(hand)

	flash.color = Color(1, 1, 1, 0)
	full(flash).mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(flash)
	_build_result(root)
	_build_tree(root)
	_build_pause(root)
	_build_title(root)
	_build_gacha(root)
	_build_rebirth(root)


# Shown when every cap has stopped: throw again right away, or go spend the money.
func _build_result(root: Control) -> void:
	result_panel.add_theme_stylebox_override("panel", panel_style(Color("f0c860")))
	anchor(result_panel, 0.5, 0.5, 0.5, 0.5, -180, -62, 180, 62)
	result_panel.visible = false
	root.add_child(result_panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	result_panel.add_child(box)
	result_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_label.add_theme_font_size_override("font_size", 24)
	result_note.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	result_note.add_theme_color_override("font_color", Color("ffe080"))
	result_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(result_label)
	box.add_child(result_note)
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	box.add_child(row)
	var again := button("다시 던지기 ▶", start_aim, Vector2(136, 36))
	again.tooltip_text = "Enter"
	var up := button("업그레이드 ▲", open_tree, Vector2(136, 36))
	up.tooltip_text = "U"
	row.add_child(again)
	row.add_child(up)


func open_tree() -> void:
	result_panel.hide()
	refresh_tree()
	tree_screen.show()


func show_banner(text: String) -> void:
	banner.text = text
	var tw := create_tween()
	tw.tween_property(banner, "modulate:a", 1.0, 0.25)
	tw.tween_interval(1.4)
	tw.tween_property(banner, "modulate:a", 0.0, 0.6)


func _build_tree(root: Control) -> void:
	full(tree_screen)
	root.add_child(tree_screen)
	var bg := ColorRect.new()
	bg.color = Color("1b2246")
	tree_screen.add_child(full(bg))
	var area := safe_area(tree_screen)
	area.mouse_filter = Control.MOUSE_FILTER_PASS

	anchor(tree_money, 0, 0, 0, 0, 16, 8)
	tree_money.add_theme_font_size_override("font_size", 24)
	tree_money.add_theme_color_override("font_color", Color("ffe080"))
	anchor(tree_title, 0, 0, 1, 0, 190, 16, -60, 32)
	for l in [tree_money, tree_title]:
		area.add_child(l)

	# The graph keeps its own coordinates (TREE_POS) and is centred in whatever space is left.
	var graph := anchor(Control.new(), 0.5, 0, 0.5, 0, -240, 44, 240, 270)
	graph.mouse_filter = Control.MOUSE_FILTER_IGNORE
	area.add_child(graph)
	tree_lines = TreeLines.new()
	full(tree_lines).mouse_filter = Control.MOUSE_FILTER_IGNORE
	graph.add_child(tree_lines)
	for id in Logic.UPGRADES:
		var b := Button.new()
		b.custom_minimum_size = Vector2(40, 40)
		b.size = Vector2(40, 40)
		b.position = TREE_POS[id] - Vector2(20, 20)
		b.icon = load("res://art/icon_%s.png" % id)
		b.expand_icon = false
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.add_theme_constant_override("icon_max_width", 32)
		b.pressed.connect(_on_node_pressed.bind(id))
		graph.add_child(b)
		var lv := Label.new()
		lv.position = TREE_POS[id] + Vector2(-30, 19)
		lv.size = Vector2(60, 14)
		lv.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		graph.add_child(lv)
		tree_buttons[id] = [b, lv]

	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", panel_style(Color("f0c860")))
	anchor(panel, 0, 1, 1, 1, 16, -88, -178, -12)
	tree_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(tree_info)
	area.add_child(panel)

	var rb := button("♻ 재활용", open_rebirth, Vector2(96, 28))
	anchor(rb, 1, 0, 1, 0, -112, 10, -16, 38)
	area.add_child(rb)
	anchor(buy_button, 1, 1, 1, 1, -166, -88, -16, -54)
	buy_button.pressed.connect(func(): buy(selected))
	area.add_child(buy_button)
	var go := button("다시 던지기 ▶", start_aim)
	anchor(go, 1, 1, 1, 1, -166, -46, -16, -12)
	go.tooltip_text = "Enter"
	area.add_child(go)


func _build_pause(root: Control) -> void:
	full(pause_screen).visible = false
	root.add_child(pause_screen)
	var dim := ColorRect.new()
	dim.color = Color(0, 0, 0, 0.6)
	pause_screen.add_child(full(dim))
	var panel := PanelContainer.new()
	panel.add_theme_stylebox_override("panel", panel_style(Color("8fa0e0")))
	anchor(panel, 0.5, 0.5, 0.5, 0.5, -110, -130, 110, 130)
	pause_screen.add_child(panel)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	box.alignment = BoxContainer.ALIGNMENT_CENTER
	panel.add_child(box)
	var title := Label.new()
	title.text = "일시정지"
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 24)
	box.add_child(title)
	box.add_child(button("계속하기", toggle_pause))
	box.add_child(button("홈으로", go_home))
	box.add_child(button("소리 켜기/끄기", toggle_sound))
	if not OS.has_feature("mobile"):
		box.add_child(button("전체화면 (F11)", toggle_fullscreen))
	reset_button.custom_minimum_size = Vector2(150, 34)
	reset_button.pressed.connect(_on_reset)
	box.add_child(reset_button)
	if OS.has_feature("pc") and not OS.has_feature("web"):
		box.add_child(button("게임 종료", func(): get_tree().quit()))


func _build_title(root: Control) -> void:
	full(title_screen)
	title_screen.mouse_filter = Control.MOUSE_FILTER_STOP
	title_screen.gui_input.connect(func(e): if e is InputEventMouseButton and e.pressed: close_title())
	root.add_child(title_screen)
	var dim := ColorRect.new()
	dim.color = Color(0.03, 0.03, 0.1, 0.55)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	title_screen.add_child(full(dim))
	var logo := Label.new()
	logo.text = "FLICK"
	logo.add_theme_font_size_override("font_size", 72)
	logo.add_theme_color_override("font_color", Color("ffe080"))
	logo.add_theme_constant_override("outline_size", 12)
	var sub := Label.new()
	sub.text = "병뚜껑 튕기기"
	sub.add_theme_font_size_override("font_size", 24)
	var start := Label.new()
	start.name = "Start"
	start.text = "화면을 탭해서 시작" if touch else "클릭하거나 Enter로 시작"
	for i in 3:
		var l: Label = [logo, sub, start][i]
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		anchor(l, 0, 0.5, 1, 0.5, 0, [-90, -6, 60][i], 0, [-10, 24, 80][i])
		title_screen.add_child(l)
	var corner := safe_area(title_screen)
	var gacha_btn := button("스킨 뽑기", open_gacha, Vector2(150, 40))
	gacha_btn.add_theme_font_size_override("font_size", 16)
	anchor(gacha_btn, 1, 1, 1, 1, -170, -60, -16, -18)
	corner.add_child(gacha_btn)
	anchor(title_shards, 1, 1, 1, 1, -170, -82, -16, -64)
	title_shards.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	title_shards.add_theme_color_override("font_color", Color("ffd060"))
	corner.add_child(title_shards)
	anchor(sound_button, 1, 0, 1, 0, -96, 10, -16, 40)
	sound_button.pressed.connect(toggle_sound)
	corner.add_child(sound_button)
	_refresh_sound_button()


func _refresh_sound_button() -> void:
	sound_button.text = "소리 끔" if muted else "소리 켬"
	title_shards.text = "황금 조각 %d개" % shards


func toggle_sound() -> void:
	muted = not muted
	_refresh_sound_button()
	play("tap")
	save_game()


func go_home() -> void:
	if get_tree().paused:
		toggle_pause()
	start_aim()
	title_screen.show()
	_refresh_sound_button()
	update_hud()


# ---------- rebirth (재활용) ----------

func _build_rebirth(root: Control) -> void:
	full(rebirth_screen).visible = false
	root.add_child(rebirth_screen)
	var bg := ColorRect.new()
	bg.color = Color("10241e")
	rebirth_screen.add_child(full(bg))
	var area := safe_area(rebirth_screen)
	area.mouse_filter = Control.MOUSE_FILTER_PASS
	var title := Label.new()
	title.text = "♻ 재활용"
	title.add_theme_font_size_override("font_size", 24)
	anchor(title, 0, 0, 0, 0, 16, 8)
	area.add_child(title)
	rp_label.add_theme_color_override("font_color", Color("7cf0b0"))
	rp_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	anchor(rp_label, 1, 0, 1, 0, -300, 14, -16, 32)
	area.add_child(rp_label)

	var left := PanelContainer.new()
	left.add_theme_stylebox_override("panel", panel_style(Color("7cf0b0")))
	anchor(left, 0, 0, 0, 0, 16, 44, 286, 300)
	area.add_child(left)
	var lb := VBoxContainer.new()
	lb.add_theme_constant_override("separation", 8)
	left.add_child(lb)
	rebirth_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	rebirth_info.custom_minimum_size = Vector2(250, 120)
	lb.add_child(rebirth_info)
	rebirth_bar.custom_minimum_size = Vector2(250, 14)
	rebirth_bar.show_percentage = false
	var fill := StyleBoxFlat.new()
	fill.bg_color = Color("7cf0b0")
	var back := StyleBoxFlat.new()
	back.bg_color = Color(1, 1, 1, 0.12)
	rebirth_bar.add_theme_stylebox_override("fill", fill)
	rebirth_bar.add_theme_stylebox_override("background", back)
	lb.add_child(rebirth_bar)
	rebirth_go.custom_minimum_size = Vector2(250, 40)
	rebirth_go.add_theme_font_size_override("font_size", 16)
	rebirth_go.pressed.connect(do_rebirth)
	lb.add_child(rebirth_go)
	var keep := Label.new()
	keep.text = "초기화: 보증금, 업그레이드, 이번 회차 기록\n유지: 스킨, 황금 조각, 역대 최고 기록, 영구 강화"
	keep.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	keep.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	keep.custom_minimum_size = Vector2(250, 0)
	lb.add_child(keep)

	var list := VBoxContainer.new()
	list.add_theme_constant_override("separation", 4)
	anchor(list, 0, 0, 1, 0, 298, 44, -16, 300)
	area.add_child(list)
	var head := Label.new()
	head.text = "영구 강화 (재활용 포인트로 구매, 재활용해도 유지)"
	head.add_theme_color_override("font_color", Color("7cf0b0"))
	list.add_child(head)
	for id in Logic.PERKS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)
		var info := Label.new()
		info.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		info.clip_text = true
		var b := Button.new()
		b.custom_minimum_size = Vector2(92, 30)
		b.pressed.connect(buy_perk.bind(id))
		row.add_child(info)
		row.add_child(b)
		list.add_child(row)
		perk_rows[id] = [info, b]
	var close := button("닫기", close_rebirth, Vector2(110, 34))
	anchor(close, 1, 1, 1, 1, -126, -48, -16, -12)
	area.add_child(close)


func open_rebirth() -> void:
	rebirth_armed = false
	refresh_rebirth()
	rebirth_screen.show()


func close_rebirth() -> void:
	rebirth_screen.hide()
	refresh_tree()


func refresh_rebirth() -> void:
	var line := Logic.rebirth_line(rebirths)
	var zi := Logic.zone_index(line)
	var gain := Logic.rebirth_points(rebirths, cycle_best)
	rp_label.text = "재활용 포인트 %d  ·  %d회 재활용" % [rp, rebirths]
	var where: String = Logic.ZONES[zi][1] if Logic.ZONES[zi][0] == line else Logic.distance_text(line)
	rebirth_info.text = "%d회차 재활용 조건\n「%s」(%s)까지 가기\n\n이번 회차 최고: %s" % [rebirths + 1, where, Logic.distance_text(line), Logic.distance_text(cycle_best)]
	if gain > 0:
		rebirth_info.text += "\n얻을 포인트: %d (더 멀리 갈수록 늘어요)" % gain
	rebirth_bar.max_value = line
	rebirth_bar.value = minf(cycle_best, line)
	rebirth_go.disabled = gain <= 0
	rebirth_go.text = ("정말 재활용? 한 번 더 누르기" if rebirth_armed else "재활용하기  +%d 포인트" % gain) if gain > 0 else "아직 기준선에 못 갔어요"
	for id in Logic.PERKS:
		var d: Array = Logic.PERKS[id]
		var lv: int = perks[id]
		var info: Label = perk_rows[id][0]
		var b: Button = perk_rows[id][1]
		info.text = "%s  Lv %d/%d  ·  %s" % [d[0], lv, d[1], d[3]]
		if lv >= d[1]:
			b.text = "MAX"
			b.disabled = true
		else:
			var c := Logic.perk_cost(id, lv)
			b.text = "강화 %dP" % c
			b.disabled = rp < c


func buy_perk(id: String) -> void:
	var c := Logic.perk_cost(id, perks[id])
	if rp < c or perks[id] >= Logic.PERKS[id][1]:
		play("tap", -4.0, 0.6)
		return
	rp -= c
	perks[id] += 1
	play("pop", -2.0, 1.1)
	save_game()
	refresh_rebirth()


func do_rebirth() -> void:
	var gain := Logic.rebirth_points(rebirths, cycle_best)
	if gain <= 0:
		return
	if not rebirth_armed:  # two presses, it wipes upgrades
		rebirth_armed = true
		play("tap")
		refresh_rebirth()
		return
	rebirth_armed = false
	rp += gain
	rebirths += 1
	money = int(perk("p_start"))
	for id in levels:
		levels[id] = 0
	cycle_best = 0.0
	save_game()
	play("record", 0.0, 1.1)
	play("pop", 0.0, 0.9)
	var tw := create_tween()
	tw.tween_property(flash, "color", Color(0.5, 1.0, 0.75, 0.8), 0.08)
	tw.tween_property(flash, "color", Color(0.5, 1.0, 0.75, 0.0), 0.6)
	refresh_rebirth()
	show_banner("♻ %d회 재활용! 포인트 +%d" % [rebirths, gain])


# ---------- skin gacha ----------

# Falling rain streaks over the scene during a shower event.
class RainLayer extends Control:
	var drops: Array = []

	func _process(dt: float) -> void:
		if not visible:
			return
		while drops.size() < 140:
			drops.append(Vector2(randf() * (size.x + 80), randf() * size.y))
		for i in drops.size():
			drops[i] += Vector2(-90, 520) * dt
			if drops[i].y > size.y:
				drops[i] = Vector2(randf() * (size.x + 80), -10)
		queue_redraw()

	func _draw() -> void:
		for d in drops:
			draw_line(d, d + Vector2(-4, 14), Color(0.75, 0.85, 1.0, 0.45), 1.0)


# Light rays spinning behind a reveal; rainbow for legendaries.
class Rays extends Control:
	var col := Color.WHITE
	var rainbow := false
	var count := 14
	var spin := 0.0
	var power := 0.0

	func _process(dt: float) -> void:
		spin += dt * 0.6
		queue_redraw()

	func _draw() -> void:
		if power <= 0.01:
			return
		var c := size / 2.0
		var r := size.length()
		for i in count:
			var a := spin + TAU * i / count
			var w := PI / count * 0.5
			var cc := Color.from_hsv(fposmod(float(i) / count + spin * 0.15, 1.0), 0.6, 1.0) if rainbow else col
			cc.a = 0.32 * power
			draw_colored_polygon(PackedVector2Array([c, c + Vector2.from_angle(a - w) * r, c + Vector2.from_angle(a + w) * r]), cc)
		for k in 4:  # soft glow disc
			draw_circle(c, (40.0 + k * 22.0) * power, Color(col if not rainbow else Color.WHITE, 0.12 * power))


# Confetti and coins: simple 2D bits with gravity and spin.
class Confetti extends Control:
	var bits: Array = []  # [pos, vel, colour, size, angle, spin, life]

	func burst(at: Vector2, n: int, colors: Array, speed: float) -> void:
		for i in n:
			var a := randf() * TAU
			bits.append([at, Vector2.from_angle(a) * randf_range(0.3, 1.0) * speed + Vector2(0, -speed * 0.35), colors.pick_random(), Vector2(randf_range(3, 6), randf_range(2, 4)), randf() * TAU, randf_range(-12, 12), randf_range(1.2, 2.2)])

	func rain(n: int, color: Color) -> void:
		for i in n:
			bits.append([Vector2(randf() * size.x, randf_range(-160, -10)), Vector2(randf_range(-20, 20), randf_range(60, 160)), color, Vector2(6, 6), 0.0, randf_range(-6, 6), randf_range(2.0, 3.0)])

	func _process(dt: float) -> void:
		for b in bits:
			b[1].y += 260.0 * dt
			b[1].x *= 1.0 - 0.8 * dt
			b[0] += b[1] * dt
			b[4] += b[5] * dt
			b[6] -= dt
		bits = bits.filter(func(b): return b[6] > 0.0 and b[0].y < size.y + 20)
		queue_redraw()

	func _draw() -> void:
		for b in bits:
			draw_set_transform(b[0], b[4], Vector2(1.0, absf(cos(b[4] * 2.0)) + 0.2))
			draw_rect(Rect2(-b[3] / 2.0, b[3]), Color(b[2], clampf(b[6], 0.0, 1.0)))
		draw_set_transform(Vector2.ZERO)


var hatch := Control.new()
var hatch_view := SubViewportContainer.new()
var hatch_can := Node3D.new()
var hatch_band: StandardMaterial3D
var hatch_prize := Node3D.new()
var hatch_rays: Rays
var hatch_confetti: Confetti
var hatch_flash := ColorRect.new()
var hatch_rarity := Label.new()
var hatch_name := Label.new()
var hatch_tag := Label.new()
var hatch_hint := Label.new()
var hatch_tapped := false
var hatch_skip := false
var hatch_busy := false
var pity_count := 0
var gacha_info := Label.new()
var gacha_pity := Label.new()


func _build_gacha(root: Control) -> void:
	full(gacha_screen).visible = false
	root.add_child(gacha_screen)
	var bg := ColorRect.new()
	bg.color = Color("161034")
	gacha_screen.add_child(full(bg))
	var area := safe_area(gacha_screen)
	area.mouse_filter = Control.MOUSE_FILTER_PASS
	var title := Label.new()
	title.text = "스킨 뽑기"
	title.add_theme_font_size_override("font_size", 24)
	anchor(title, 0, 0, 0, 0, 16, 8)
	area.add_child(title)
	anchor(gacha_shards, 1, 0, 1, 0, -260, 14, -16, 32)
	gacha_shards.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	gacha_shards.add_theme_color_override("font_color", Color("ffd060"))
	area.add_child(gacha_shards)

	# Equipped cap, live in its own little world.
	var svc := SubViewportContainer.new()
	svc.stretch = true
	anchor(svc, 0, 0, 0, 0, 16, 44, 216, 224)
	area.add_child(svc)
	var sv := _mini_world(svc, Vector3(0, 0.55, 0.9), -32.0)
	sv.add_child(gacha_view)
	gacha_result.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	gacha_result.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	anchor(gacha_result, 0, 0, 0, 0, 8, 226, 224, 262)
	area.add_child(gacha_result)

	var one := button("1회 뽑기 · 조각 %d" % Logic.DRAW_COST, func(): do_draw(1), Vector2(186, 40))
	var five := button("%d회 뽑기 · 조각 %d" % [Logic.MULTI_DRAW, Logic.MULTI_COST], func(): do_draw(Logic.MULTI_DRAW), Vector2(186, 40))
	for b in [one, five]:
		b.add_theme_font_size_override("font_size", 14)
	anchor(one, 0, 0, 0, 0, 236, 44, 422, 84)
	anchor(five, 0, 0, 0, 0, 430, 44, 616, 84)
	area.add_child(one)
	area.add_child(five)
	gacha_pity.add_theme_color_override("font_color", Color("c890ff"))
	anchor(gacha_pity, 0, 0, 0, 0, 236, 88, 620, 104)
	area.add_child(gacha_pity)
	var odds := Label.new()
	odds.text = "일반 60%% · 희귀 28%% · 영웅 10%% · 전설 2%%  ·  중복은 조각 %d개 반환" % Logic.DUPLICATE_REFUND
	odds.add_theme_color_override("font_color", Color(1, 1, 1, 0.6))
	anchor(odds, 0, 0, 0, 0, 236, 104, 620, 120)
	area.add_child(odds)
	gacha_grid.columns = 8
	gacha_grid.add_theme_constant_override("h_separation", 6)
	gacha_grid.add_theme_constant_override("v_separation", 6)
	anchor(gacha_grid, 0, 0, 0, 0, 236, 126, 620, 216)
	area.add_child(gacha_grid)
	for i in Logic.SKINS.size():
		var b := Button.new()
		b.custom_minimum_size = Vector2(38, 38)
		b.pressed.connect(equip_skin.bind(i))
		gacha_grid.add_child(b)
	gacha_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	anchor(gacha_info, 0, 0, 0, 0, 236, 220, 620, 256)
	area.add_child(gacha_info)
	var close := button("닫기", close_gacha, Vector2(110, 34))
	anchor(close, 1, 1, 1, 1, -126, -48, -16, -12)
	area.add_child(close)
	gacha_flash.color = Color(1, 1, 1, 0)
	full(gacha_flash).mouse_filter = Control.MOUSE_FILTER_IGNORE
	gacha_screen.add_child(gacha_flash)
	_build_hatch(gacha_screen)


# A SubViewport with camera, light and soft ambient, for 3D inside the UI.
func _mini_world(container: SubViewportContainer, cam_pos: Vector3, tilt: float) -> SubViewport:
	var sv := SubViewport.new()
	sv.own_world_3d = true
	sv.transparent_bg = true
	container.add_child(sv)
	var c3 := Camera3D.new()
	c3.position = cam_pos
	c3.rotation_degrees.x = tilt
	c3.fov = 40
	sv.add_child(c3)
	var l3 := DirectionalLight3D.new()
	l3.rotation_degrees = Vector3(-50, -30, 0)
	sv.add_child(l3)
	var we := WorldEnvironment.new()
	we.environment = Environment.new()
	we.environment.background_mode = Environment.BG_CLEAR_COLOR
	we.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	we.environment.ambient_light_color = Color("9090c0")
	sv.add_child(we)
	return sv


func _build_hatch(parent: Control) -> void:
	full(hatch).visible = false
	parent.add_child(hatch)
	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.01, 0.06, 0.95)
	dim.gui_input.connect(func(e): if e is InputEventMouseButton and e.pressed: _hatch_tap())
	hatch.add_child(full(dim))
	hatch_rays = Rays.new()
	full(hatch_rays).mouse_filter = Control.MOUSE_FILTER_IGNORE
	hatch.add_child(hatch_rays)
	hatch_view.stretch = true
	anchor(hatch_view, 0.5, 0.5, 0.5, 0.5, -130, -150, 130, 110)
	hatch_view.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hatch.add_child(hatch_view)
	var sv := _mini_world(hatch_view, Vector3(0, 0.9, 3.4), -12.0)
	sv.add_child(hatch_can)
	sv.add_child(hatch_prize)
	# The "egg": a soda can with a coloured band that starts to glow when something good is inside.
	var body := cyl(hatch_can, 0.5, 1.1, Color("c8ccd4"), Vector3(0, 0.55, 0), Vector3.ZERO, -1.0, 24)
	var bm := StandardMaterial3D.new()
	bm.albedo_color = Color("c8ccd4")
	bm.metallic = 0.9
	bm.roughness = 0.25
	body.material_override = bm
	var band := cyl(hatch_can, 0.505, 0.55, Color("2a9a8a"), Vector3(0, 0.55, 0), Vector3.ZERO, -1.0, 24)
	hatch_band = StandardMaterial3D.new()
	hatch_band.albedo_color = Color("2a9a8a")
	hatch_band.emission_enabled = true
	hatch_band.emission = Color.BLACK
	band.material_override = hatch_band
	cyl(hatch_can, 0.44, 0.05, Color("e8eaef"), Vector3(0, 1.12, 0), Vector3.ZERO, -1.0, 24)
	box(hatch_can, Vector3(0.18, 0.03, 0.1), Color("d0d4dc"), Vector3(0.1, 1.16, 0))
	hatch_confetti = Confetti.new()
	full(hatch_confetti).mouse_filter = Control.MOUSE_FILTER_IGNORE
	hatch.add_child(hatch_confetti)
	hatch_flash.color = Color(1, 1, 1, 0)
	full(hatch_flash).mouse_filter = Control.MOUSE_FILTER_IGNORE
	hatch.add_child(hatch_flash)
	for spec in [[hatch_rarity, 40, 0.5, -170, -120], [hatch_name, 20, 0.5, 86, 110], [hatch_tag, 16, 0.5, 112, 132], [hatch_hint, 12, 1.0, -26, -8]]:
		var l: Label = spec[0]
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		l.add_theme_font_size_override("font_size", spec[1])
		l.add_theme_constant_override("outline_size", 8)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		anchor(l, 0, spec[2], 1, spec[2], 0, spec[3], 0, spec[4])
		hatch.add_child(l)


func _hatch_tap() -> void:
	if hatch_hint.visible:
		hatch_tapped = true
	else:
		hatch_skip = true  # tap during the animation fast-forwards it


func _hwait(sec: float) -> void:
	var t := 0.0
	while t < sec and not hatch_skip:
		await get_tree().process_frame
		t += get_process_delta_time()


func _htween() -> Tween:
	var tw := create_tween()
	tw.set_speed_scale(10.0 if hatch_skip else 1.0)
	tw.set_pause_mode(Tween.TWEEN_PAUSE_PROCESS)
	return tw


func _pop_label(l: Label, text: String, c: Color) -> void:
	l.text = text
	l.add_theme_color_override("font_color", c)
	l.pivot_offset = l.size / 2.0
	l.scale = Vector2.ZERO
	l.visible = true
	var tw := _htween()
	tw.tween_property(l, "scale", Vector2.ONE * 1.25, 0.18).set_trans(Tween.TRANS_BACK).set_ease(Tween.EASE_OUT)
	tw.tween_property(l, "scale", Vector2.ONE, 0.12)


# Plays one reveal per result; intensity grows with rarity.
func run_hatch(results: Array) -> void:
	hatch_busy = true
	hatch.show()
	for r in results:
		var i: int = r[0]
		var sk: Array = Logic.SKINS[i]
		var rar: int = sk[1]
		var rc: Color = Logic.RARITY[rar][2]
		hatch_skip = false
		hatch_tapped = false
		for l in [hatch_rarity, hatch_name, hatch_tag, hatch_hint]:
			l.visible = false
		hatch_rays.power = 0.0
		hatch_band.emission = Color.BLACK
		for ch in hatch_prize.get_children():
			ch.queue_free()
		hatch_can.visible = true
		hatch_can.rotation = Vector3.ZERO
		hatch_can.scale = Vector3.ONE
		hatch_can.position = Vector3(0, 4.0, 0)
		var drop := _htween()
		drop.tween_property(hatch_can, "position:y", 0.0, 0.5).set_trans(Tween.TRANS_BOUNCE).set_ease(Tween.EASE_OUT)
		await _hwait(0.15)
		play("land_b", -2.0, 0.8)
		await _hwait(0.45)
		# Shakes: each stronger; the band glows the rarity colour as a tease.
		var view_base := hatch_view.position
		var shakes := 3 + (1 if rar == 3 else 0)
		for k in shakes:
			var amp := 0.14 + 0.09 * k
			var tw := _htween()
			tw.tween_property(hatch_can, "rotation:z", amp, 0.06)
			tw.tween_property(hatch_can, "rotation:z", -amp, 0.12)
			tw.tween_property(hatch_can, "rotation:z", 0.0, 0.07)
			play(["land_a", "land_c"][k % 2], -2.0 + k, 1.0 + 0.12 * k)
			if rar >= 1 and k >= shakes - 1 - rar:
				hatch_band.emission = rc
				hatch_band.emission_energy_multiplier = 0.6 + 0.6 * k
			if rar == 3:
				hatch_view.position += Vector2(randf_range(-4, 4), randf_range(-3, 3))
			await _hwait(0.25 + 0.08 * k)
			hatch_view.position = view_base
		if rar == 3:
			play("portal", 0.0, 1.3)
			await _hwait(0.25)
		# Burst.
		hatch_can.visible = false
		var center := hatch.size / 2.0 + Vector2(0, -20)
		var flash := _htween()
		for f in (3 if rar == 3 else 1):
			flash.tween_property(hatch_flash, "color", Color(Color.WHITE.lerp(rc, 0.3), [0.9, 0.5, 0.35][f]), 0.05)
			flash.tween_property(hatch_flash, "color", Color(rc, 0.0), [0.3, 0.15, 0.15][f])
		play("pop", 0.0, 1.0 - 0.05 * rar)
		if rar >= 1:
			play("record", -2.0 + rar, [1.0, 0.95, 1.0, 1.2][rar])
		hatch_confetti.burst(center, [20, 50, 100, 220][rar], [rc, rc.lightened(0.4), Color.WHITE] if rar < 3 else [Color("ff6a6a"), Color("ffd040"), Color("6aff8a"), Color("6ac8ff"), Color("c06aff")], [260.0, 340.0, 420.0, 520.0][rar])
		if rar == 3:
			hatch_confetti.rain(70, Color("ffd040"))
			shake_ui(hatch, 10.0)
		elif rar == 2:
			shake_ui(hatch, 5.0)
		hatch_rays.col = rc
		hatch_rays.rainbow = rar == 3
		hatch_rays.count = [0, 10, 14, 20][rar]
		_htween().tween_property(hatch_rays, "power", 1.0 if rar > 0 else 0.0, 0.3)
		var prize := make_cap_body(hatch_prize, i)
		prize.position = Vector3(0, 0.6, 0)
		prize.rotation.x = 0.5
		prize.scale = Vector3.ZERO
		var grow := _htween()
		grow.tween_property(prize, "scale", Vector3.ONE * 4.2, 0.45).set_trans(Tween.TRANS_ELASTIC).set_ease(Tween.EASE_OUT)
		spin_boost = 10.0
		_pop_label(hatch_rarity, Logic.RARITY[rar][0] + ("!!" if rar == 3 else "!" if rar >= 1 else ""), rc)
		await _hwait(0.15)
		_pop_label(hatch_name, sk[0], Color.WHITE)
		_pop_label(hatch_tag, "중복 · 조각 +%d" % Logic.DUPLICATE_REFUND if r[1] else "NEW!", Color("a0a0b0") if r[1] else Color("ffe060"))
		await _hwait(0.4)
		hatch_skip = false
		hatch_hint.text = "탭해서 계속" if r != results[-1] else "탭해서 닫기"
		hatch_hint.visible = true
		while not hatch_tapped:
			hatch_prize.rotation.y += get_process_delta_time() * 1.5
			await get_tree().process_frame
		play("tap")
	hatch.hide()
	hatch_rays.power = 0.0
	hatch_busy = false
	_show_preview(skin)
	refresh_gacha()


func shake_ui(c: Control, strength: float) -> void:
	var tw := _htween()
	var base := c.position
	for k in 8:
		tw.tween_property(c, "position", base + Vector2(randf_range(-1, 1), randf_range(-1, 1)) * strength * (1.0 - k / 8.0), 0.03)
	tw.tween_property(c, "position", base, 0.03)


func open_gacha() -> void:
	gacha_result.text = ""
	gacha_info.text = "스킨을 누르면 이름이 보이고, 가진 스킨이면 장착돼요."
	_show_preview(skin)
	refresh_gacha()
	gacha_screen.show()


func close_gacha() -> void:
	if hatch_busy:
		return
	gacha_screen.hide()
	_refresh_sound_button()


func _show_preview(i: int) -> void:
	for ch in gacha_view.get_children():
		ch.queue_free()
	rainbow_mats = rainbow_mats.filter(func(m): return m.get_reference_count() > 1)
	var b := make_cap_body(gacha_view, i)
	b.rotation.x = 0.35
	b.scale = Vector3.ONE * 2.2
	var sk: Array = Logic.SKINS[i]
	gacha_result.add_theme_color_override("font_color", Logic.RARITY[sk[1]][2])
	gacha_result.text = "장착 중: [%s] %s" % [Logic.RARITY[sk[1]][0], sk[0]]


func refresh_gacha() -> void:
	gacha_shards.text = "황금 조각 %d개  ·  보유 %d/%d" % [shards, owned.size(), Logic.SKINS.size()]
	gacha_pity.text = "영웅 이상 확정까지 %d회" % maxi(1, Logic.PITY - pity_count)
	for i in Logic.SKINS.size():
		var sk: Array = Logic.SKINS[i]
		var b: Button = gacha_grid.get_child(i)
		var have := owned.has(i)
		var sb := StyleBoxFlat.new()
		sb.bg_color = sk[2] if have else Color("2a2448")
		if have and sk[7]:
			sb.bg_color = Color.from_hsv(fposmod(i * 0.13, 1.0), 0.5, 1.0)
		sb.set_corner_radius_all(19)
		sb.border_color = Color.WHITE if i == skin else Logic.RARITY[sk[1]][2]
		sb.set_border_width_all(3 if i == skin else 2)
		for st in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(st, sb)
		b.text = "" if have else "?"


func do_draw(n: int) -> void:
	if hatch_busy:
		return
	var price := Logic.DRAW_COST if n == 1 else Logic.MULTI_COST
	if shards < price:
		play("tap", -4.0, 0.6)
		gacha_info.add_theme_color_override("font_color", Color("ff9a8a"))
		gacha_info.text = "조각이 %d개 모자라요. 코스 위 황금 뚜껑을 통과하거나 새 구간에 가 보세요." % (price - shards)
		return
	gacha_info.remove_theme_color_override("font_color")
	gacha_info.text = ""
	shards -= price
	var results := []
	var best_new := -1
	for k in n:
		var min_r := 2 if pity_count >= Logic.PITY - 1 else 0
		var i := Logic.draw_skin(randf(), randf(), min_r)
		var rar: int = Logic.SKINS[i][1]
		pity_count = 0 if rar >= 2 else pity_count + 1
		var dup := owned.has(i)
		if dup:
			shards += Logic.DUPLICATE_REFUND
		else:
			owned.append(i)
			if best_new < 0 or rar >= Logic.SKINS[best_new][1]:
				best_new = i
		results.append([i, dup])
	if best_new >= 0 and Logic.SKINS[best_new][1] >= Logic.SKINS[skin][1]:
		skin = best_new  # wear the best new one right away
	results.sort_custom(func(a, b): return Logic.SKINS[a[0]][1] < Logic.SKINS[b[0]][1])  # save the best for last
	save_game()
	refresh_gacha()
	await run_hatch(results)


func equip_skin(i: int) -> void:
	var sk: Array = Logic.SKINS[i]
	if not owned.has(i):
		play("tap", -4.0, 0.6)
		gacha_info.remove_theme_color_override("font_color")
		gacha_info.text = "??? · %s 등급 스킨 (아직 없음)" % Logic.RARITY[sk[1]][0]
		return
	play("tap")
	skin = i
	save_game()
	_show_preview(i)
	refresh_gacha()
	gacha_info.remove_theme_color_override("font_color")
	gacha_info.text = "[%s] %s 장착!" % [Logic.RARITY[sk[1]][0], sk[0]]


# ---------- screen, input, menus ----------

func _layout() -> void:
	var vs := get_viewport().get_visible_rect().size
	# The painted backdrops are 360 px tall; scale them to fill taller screens (tablets).
	bg_scale = vs.y / 360.0
	bg_layer.scale = Vector2(bg_scale, bg_scale)
	var view_w := vs.x / bg_scale
	for t in space_tiles:
		t[0].size = Vector2(view_w + t[1], 360.0)
	rift.size = Vector2(view_w + RIFT.get_width() * 2.0, 360.0)
	var m := Vector4.ZERO  # left, top, right, bottom in viewport px
	if OS.has_feature("mobile"):
		var safe := DisplayServer.get_display_safe_area()
		var win := Vector2(DisplayServer.window_get_size())
		var k := vs / win
		m = Vector4(safe.position.x * k.x, safe.position.y * k.y, (win.x - safe.end.x) * k.x, (win.y - safe.end.y) * k.y)
	for c in safe_controls:
		c.offset_left = m.x
		c.offset_top = m.y
		c.offset_right = -m.z
		c.offset_bottom = -m.w


func close_title() -> void:
	if title_screen.visible:
		title_screen.hide()
		update_hud()


func toggle_pause() -> void:
	if title_screen.visible:
		return
	get_tree().paused = not get_tree().paused
	pause_screen.visible = get_tree().paused
	reset_armed = false
	reset_button.text = "진행 초기화"
	dragging = false


func toggle_fullscreen() -> void:
	var fs := DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_FULLSCREEN
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED if fs else DisplayServer.WINDOW_MODE_FULLSCREEN)


func _on_reset() -> void:
	if not reset_armed:  # two presses, so a stray tap can't wipe the save
		reset_armed = true
		reset_button.text = "정말 초기화? 한 번 더"
		return
	money = 0
	best = 0.0
	for id in levels:
		levels[id] = 0
	save_game()
	toggle_pause()
	start_aim()


func _on_key(key: int) -> void:
	if rebirth_screen.visible:
		if key == KEY_ESCAPE:
			close_rebirth()
		return
	if gacha_screen.visible:
		if hatch_busy and key in [KEY_SPACE, KEY_ENTER, KEY_KP_ENTER]:
			_hatch_tap()
		elif key == KEY_ESCAPE:
			close_gacha()
		return
	if title_screen.visible:
		if key in [KEY_ENTER, KEY_KP_ENTER, KEY_SPACE]:
			close_title()
		return
	match key:
		KEY_ESCAPE, KEY_P:
			toggle_pause()
		KEY_F11:
			toggle_fullscreen()

		KEY_SPACE:
			if state == FLY and not get_tree().paused:
				use_fizz()
		KEY_ENTER, KEY_KP_ENTER:
			if state == RESULT and not get_tree().paused:
				start_aim()
		KEY_U:
			if state == RESULT and not get_tree().paused:
				open_tree()


func _notification(what: int) -> void:
	if what == NOTIFICATION_WM_GO_BACK_REQUEST:  # Android back button
		if get_tree().paused or not title_screen.visible:
			toggle_pause()
	elif what == NOTIFICATION_APPLICATION_FOCUS_OUT and OS.has_feature("mobile") and not get_tree().paused and not title_screen.visible:
		toggle_pause()


func _on_node_pressed(id: String) -> void:
	play("tap")
	selected = id  # selecting only shows details; the 구매 button buys
	refresh_tree()


func node_style(border: Color, fill: Color) -> StyleBoxFlat:
	var sb := StyleBoxFlat.new()
	sb.bg_color = fill
	sb.border_color = border
	sb.set_border_width_all(2)
	sb.set_corner_radius_all(6)
	return sb


func refresh_tree() -> void:
	tree_money.text = "₩ %d" % money
	var line := Logic.rebirth_line(rebirths)
	tree_title.tooltip_text = "재활용 기준: %s" % Logic.distance_text(line)
	for id in tree_buttons:
		tree_buttons[id][0].tooltip_text = Logic.UPGRADES[id][0]
	tree_lines.links = []
	for id in Logic.UPGRADES:
		var d: Array = Logic.UPGRADES[id]
		var lv: int = levels[id]
		var b: Button = tree_buttons[id][0]
		var open := Logic.unlocked(id, levels)
		var maxed: bool = lv >= d[1]
		b.icon = load("res://art/icon_%s.png" % (id if open else "lock"))
		var border := Color("5a6490")
		if maxed:
			border = Color("ffd040")
		elif open and money >= up_cost(id):
			border = Color("7cf07c")
		elif open:
			border = Color("a0b0f0")
		if id == selected:
			border = Color.WHITE
		var fill := Color("2b3566") if open else Color("1e2442")
		for st in ["normal", "hover", "pressed", "focus"]:
			b.add_theme_stylebox_override(st, node_style(border, fill.lightened(0.1 if st == "hover" else 0.0)))
		tree_buttons[id][1].text = "%d/%d" % [lv, d[1]] if open else "잠김"
		if d[3] != "":
			tree_lines.links.append([TREE_POS[d[3]], TREE_POS[id], open])
	tree_lines.queue_redraw()

	var d: Array = Logic.UPGRADES[selected]
	var lv: int = levels[selected]
	var text := "%s  Lv %d/%d\n%s\n" % [d[0], lv, d[1], DESC[selected]]
	if not Logic.unlocked(selected, levels):
		text += "잠김: 먼저 「%s」를 1레벨 이상 올리세요." % Logic.UPGRADES[d[3]][0]
		buy_button.text = "잠김"
		buy_button.disabled = true
	elif lv >= d[1]:
		text += "현재 %s (최대)" % Logic.describe(selected, lv)
		buy_button.text = "MAX"
		buy_button.disabled = true
	else:
		var c := up_cost(selected)
		text += "%s → %s   (₩%d)" % [Logic.describe(selected, lv), Logic.describe(selected, lv + 1), c]
		buy_button.text = "구매  ₩%d" % c if money >= c else "₩%d 부족" % (c - money)
		buy_button.disabled = money < c
	tree_info.text = text


# ---------- flow ----------

func aim_base() -> Vector3:
	return Vector3(Logic.START_X * S, (Logic.GROUND_Y - Logic.ground_y(Logic.START_X)) * S + 0.05, lerpf(LANE_BACK + 0.25, FRONT - 0.2, 0.5))


func aim_hold() -> Vector3:
	return aim_base() + Vector3(0, HOLD, 0)


func _build_sling() -> void:
	sling = Node3D.new()
	var wood := StandardMaterial3D.new()
	wood.albedo_color = Color("7a4a26")
	for part in [[Vector3(0, 0.27, 0), Vector3(0.08, 0.54, 0.08), 0.0],
			[Vector3(-0.1, 0.64, 0), Vector3(0.07, 0.28, 0.07), 0.45],
			[Vector3(0.1, 0.64, 0), Vector3(0.07, 0.28, 0.07), -0.45]]:
		var m := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = part[1]
		m.mesh = box
		m.material_override = wood
		m.position = part[0]
		m.rotation.z = part[2]
		sling.add_child(m)
	add_child(sling)


func sling_tip(side: float) -> Vector3:
	return sling.position + Vector3(0.16 * side, 0.76, 0)


func start_aim() -> void:
	state = AIM
	if aim_cap:
		aim_cap.queue_free()
	aim_cap = make_cap_node()  # rebuilt each time so it wears the current skin
	aim_cap.position = aim_hold()
	if not aim_marker:
		aim_marker = label3d(self, "▼", Vector3.ZERO, 24, Color("ffe080"))
		aim_marker.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		_build_sling()
	sling.position = aim_base() + Vector3(0, -0.05, -0.35)
	for c in caps:
		c.node.queue_free()
		c.trail.queue_free()
	caps = []
	collected = {}
	for en in event_nodes:
		if is_instance_valid(en[0]):
			en[0].queue_free()
	event_nodes = []
	raining = false
	rain_layer.visible = false
	rain_tint.visible = false
	for k in pickup_nodes:
		if is_instance_valid(pickup_nodes[k]):
			pickup_nodes[k].visible = true
	tree_screen.hide()
	result_panel.hide()
	tip.text = "새총처럼 뒤로 당겼다 놓기" + ("  ·  탭: 지난 조준 그대로" if last_aim != Vector2.ZERO else "")
	_place_flag()
	update_hud()


func _place_flag() -> void:
	flag.visible = best > 0.0
	flag.position = Vector3(bx(best), height_at(best), -0.9)
	flag_label.text = "최고 " + Logic.distance_text(best)


func _unhandled_input(e: InputEvent) -> void:
	if title_screen.visible:
		return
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
	elif state == FLY and click:
		var edge: bool = e.position.x > get_viewport().get_visible_rect().size.x * 0.82
		if e.pressed and edge:
			hold_fast = true
		elif not e.pressed:
			hold_fast = false
		elif e.pressed:
			use_fizz()


# Slingshot: pull back away from where the cap should fly; pull length is power. A plain tap
# repeats the last throw.
func aim_velocity() -> Vector2:
	var v := drag_from - drag_to
	if v.length() < 12.0:
		return last_aim * launch_speed()
	var pull := clampf(v.length() / MAX_PULL, 0.0, 1.0)
	var angle := clampf(v.angle(), deg_to_rad(-85), 0.0)
	return Vector2.from_angle(angle) * launch_speed() * pull


func launch() -> void:
	var vel := aim_velocity()
	aim_line.pct = 0.0
	aim_line.queue_redraw()
	hand.visible = false
	for d in aim_dots:
		d.visible = false
	if vel.length() < 20.0:
		return
	aim_cap.visible = false
	aim_marker.visible = false
	aim_line.band_on = false
	var twang := create_tween()  # the fork shivers after letting go
	twang.tween_property(sling, "rotation:z", 0.12, 0.05)
	twang.tween_property(sling, "rotation:z", -0.08, 0.07)
	twang.tween_property(sling, "rotation:z", 0.0, 0.1)
	last_aim = vel / launch_speed()
	var n := int(Logic.value("sixpack", levels.sixpack))
	var rng := RandomNumberGenerator.new()
	for i in n:
		# Each cap is its own body: slightly different angle and speed, its own lane, launched in turn.
		var v := vel if i == 0 else vel.rotated(rng.randf_range(-0.07, 0.07)) * rng.randf_range(0.88, 1.04)
		var c := Logic.new_cap(v)
		c.pos.y -= HOLD / S  # leaves from the fork, not the desk
		c.lane = lerpf(LANE_BACK + 0.25, FRONT - 0.2, 0.5 if n == 1 else float(i) / (n - 1))
		c.delay = i * 0.12
		c.node = make_cap_node()
		c.trail = make_trail()
		c.points = []
		c.spin = rng.randf() * TAU
		c.node.position = cap_pos3(c)
		caps.append(c)
	play("flick", 0.0, randf_range(0.95, 1.08))
	fizz_max = fizz_cap()
	run_lv = levels.duplicate()
	run_lv.perk_perfect = int(perks.get("p_perfect", 0))
	fizz_left = fizz_max
	last_zone = 0
	portal_crossed = false
	portal_warned = false
	event_at = Logic.roll_event(randf(), randf())
	event_roll = randf()
	flight_time = 0.0
	state = FLY
	tip.text = (("탭" if touch else "클릭/Space") + ": 탄산 분사  ·  " if fizz_left > 0 else "") + "오른쪽 끝 꾹: 2배속"
	hold_fast = false
	live_shown = 0.0
	live_target = 0.0


func use_fizz() -> void:
	if fizz_left <= 0:
		return
	var used := false
	for c in caps:
		if c.delay <= 0.0 and Logic.fizz(c, Logic.value("fizz_pow", levels.fizz_pow), Logic.value("fizz_lift", levels.fizz_lift)):
			used = true
			c.fizz_t = 0.7  # trail turns into a foam jet for a moment
			var p := cap_pos3(c)
			# A big, readable burst: foam spray backwards, a shock ring and a word.
			for i in 12:
				spawn_effect("bigfoam", p, Vector3(randf_range(-4.0, -1.0), randf_range(-0.8, 2.0), randf_range(-1.0, 1.0)))
			spawn_effect("fizzring", p)
	if used:
		fizz_left -= 1
		shake = 0.18
		play("fizz", 0.0, randf_range(0.95, 1.1))
		spawn_effect("text", cap_pos3(lead_cap()) + Vector3(0, 0.5, 0.2))


func spawn_effect(kind: String, pos: Vector3, vel := Vector3.ZERO, text := "치익!") -> void:
	var node: Node3D
	var life := 0.6
	if kind == "text":
		var l := label3d(self, text, pos, 20, Color("c8f4ff"))
		l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		l.no_depth_test = true
		l.outline_size = 8
		effects.append([l, 0.8, 0.8, kind, Vector3(0, 1.2, 0)])
		return
	var mi := MeshInstance3D.new()
	if kind == "ring" or kind == "fizzring":
		var t := TorusMesh.new()
		t.inner_radius = 0.16
		t.outer_radius = 0.2 if kind == "ring" else 0.24
		t.rings = 16
		t.ring_segments = 4
		mi.mesh = t
		life = 0.5
		if kind == "fizzring":
			mi.rotation = Vector3(0, 0, PI / 2)  # faces the direction of travel
	else:
		var s := SphereMesh.new()
		s.radius = 0.04 if kind == "foam" else (randf_range(0.06, 0.12) if kind == "bigfoam" else 0.05)
		s.height = s.radius * 2.0
		s.radial_segments = 6
		s.rings = 3
		mi.mesh = s
		if kind == "bigfoam":
			life = randf_range(0.7, 1.1)
		elif kind == "jet":
			s.radius = randf_range(0.05, 0.09)
			s.height = s.radius * 2.0
			life = randf_range(0.45, 0.8)
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color.WHITE
	if kind == "dust":
		m.albedo_color = look(cam_meters(), 0).lightened(0.3)
	elif kind == "fizzring":
		m.albedo_color = Color("a8f0ff")
	elif kind == "bigfoam" or kind == "jet":
		m.albedo_color = Color(0.92, 0.98, 1.0).lerp(Color("a8f0ff"), randf() * 0.7)
	elif kind == "spark":
		m.albedo_color = Color("ffe070")
	mi.material_override = m
	mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mi.position = pos
	add_child(mi)
	effects.append([mi, life, life, kind, vel])


func lead_cap() -> Dictionary:
	var lead: Dictionary = caps[0]
	for c in caps:
		if c.pos.x > lead.pos.x:
			lead = c
	return lead


func cam_meters() -> float:
	return (cam.position.x - 0.12 * cam.position.z) / S / Logic.PX_PER_M - Logic.START_X / Logic.PX_PER_M


func _start_event(kind: String, lead: Dictionary) -> void:
	var p := cap_pos3(lead)
	if kind == "rain":
		for c in caps:
			Logic.apply_event(c, "rain")
	else:
		Logic.apply_event(lead, kind)
	var root3 := Node3D.new()
	root3.position = Vector3(p.x, height_at(Logic.meters(lead.pos.x)), p.z)
	add_child(root3)
	match kind:
		"cat":
			_build_cat(root3)
			play("pop", 0.0, 1.3)
			play("land_a", 0.0, 0.7)
			show_banner("깜짝! 지나가던 고양이가 툭 쳐 줬어요")
			spawn_effect("text", p + Vector3(0, 0.6, 0.2), Vector3.ZERO, "냥!")
			event_nodes.append([root3, kind, 2.5, lead])  # runs alongside for a moment
		"truck":
			_build_truck(root3)
			play("hit", 0.0, 0.6)
			play("portal", -6.0, 0.6)
			show_banner("깜짝! 트럭에 올라탔어요 (10초)")
			event_nodes.append([root3, kind, 12.0, lead])
		"rain":
			raining = true
			rain_layer.visible = true
			rain_tint.visible = true
			play("fizz", -4.0, 0.55)
			show_banner("깜짝! 소나기 · 바닥이 미끄러워요")
			root3.queue_free()
		"comet":
			_build_comet(root3)
			play("portal", 0.0, 1.4)
			show_banner("깜짝! 혜성에 올라탔어요")
			event_nodes.append([root3, kind, 5.0, lead])
	shake = 0.3


func _build_cat(r: Node3D) -> void:
	var cat := Node3D.new()
	cat.position = Vector3(-0.15, 0, LANE_BACK - 0.25 - r.position.z)
	cat.scale = Vector3.ONE * 1.6
	r.add_child(cat)
	var fur := Color("f0a050")
	box(cat, Vector3(0.5, 0.26, 0.24), fur, Vector3(0, 0.2, 0))
	box(cat, Vector3(0.24, 0.22, 0.22), fur, Vector3(0.3, 0.38, 0))
	for z in [-0.07, 0.07]:
		box(cat, Vector3(0.06, 0.08, 0.05), fur.darkened(0.2), Vector3(0.32, 0.52, z), Vector3(0, 0, 0.3))
		box(cat, Vector3(0.03, 0.03, 0.02), Color("202020"), Vector3(0.42, 0.42, z * 0.8))
	cyl(cat, 0.03, 0.4, fur.darkened(0.15), Vector3(-0.32, 0.38, 0), Vector3(0, 0, 0.6))
	for x in [-0.15, 0.12]:
		box(cat, Vector3(0.07, 0.12, 0.07), fur.lightened(0.2), Vector3(x, 0.05, 0.08))
	var paw := box(cat, Vector3(0.07, 0.22, 0.07), fur.lightened(0.25), Vector3(0.36, 0.22, 0.12))
	paw.name = "Paw"
	var tw := create_tween()
	tw.tween_property(paw, "rotation:z", -1.3, 0.12)
	tw.tween_property(paw, "rotation:z", 0.0, 0.3)


func _build_truck(r: Node3D) -> void:
	var t := Node3D.new()
	t.name = "Truck"
	r.add_child(t)
	box(t, Vector3(1.6, 0.25, 1.2), Color("6a6a74"), Vector3(-0.2, 0.42, 0))  # bed the cap rides on
	box(t, Vector3(0.6, 0.7, 1.2), Color("2f6ad0"), Vector3(0.85, 0.6, 0))  # cab
	box(t, Vector3(0.05, 0.35, 1.0), Color("bfe4ff"), Vector3(1.16, 0.75, 0))  # windscreen
	for x in [-0.7, 0.75]:
		for z in [-0.55, 0.55]:
			cyl(t, 0.18, 0.12, Color("202020"), Vector3(x, 0.18, z), Vector3(PI / 2, 0, 0), -1.0, 12)


func _build_comet(r: Node3D) -> void:
	var c := Node3D.new()
	c.name = "Comet"
	r.add_child(c)
	var core := ball(c, 0.3, Color("c8f0ff"), Vector3(0, -0.25, 0))
	core.material_override = mat(Color("e8faff"), true)
	var tail := cyl(c, 0.05, 2.4, Color.WHITE, Vector3(-1.3, -0.25, 0), Vector3(0, 0, PI / 2), 0.32, 12)
	var tm := StandardMaterial3D.new()
	tm.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	tm.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	tm.albedo_color = Color(0.6, 0.85, 1.0, 0.5)
	tail.material_override = tm
	var l := OmniLight3D.new()
	l.light_color = Color("a0e0ff")
	l.light_energy = 2.0
	l.omni_range = 4.0
	c.add_child(l)


func _update_events(dt: float) -> void:
	for en in event_nodes:
		en[2] -= dt
		var n: Node3D = en[0]
		if not is_instance_valid(n):
			continue
		if en.size() > 3:  # truck and comet follow their rider while the ride lasts
			var c: Dictionary = en[3]
			var riding: bool = c.get("ride", 0.0) > 0.0 or c.get("tow", 0.0) > 0.0 or (en[1] == "cat" and en[2] > 1.7)
			if riding:
				var p := cap_pos3(c)
				n.position = Vector3(p.x, p.y if en[1] == "comet" else height_at(Logic.meters(c.pos.x)), p.z)
			elif en[1] != "cat":
				n.position.x += dt * 14.0  # drives / flies off ahead
				if en[1] == "comet":
					n.position.y += dt * 4.0
		if en[2] <= 0.0:
			n.queue_free()
	event_nodes = event_nodes.filter(func(en): return en[2] > 0.0)


func _collect(key: float, at: Vector3) -> void:
	collected[key] = true
	shards += 1
	play("coin", 0.0, randf_range(1.0, 1.15))
	if pickup_nodes.has(key) and is_instance_valid(pickup_nodes[key]):
		pickup_nodes[key].visible = false
	for i in 12:
		spawn_effect("spark", at, Vector3(randf_range(-2, 2), randf_range(0, 3), randf_range(-1, 1)))
	spawn_effect("text", at + Vector3(0, 0.4, 0.2), Vector3.ZERO, "황금 조각 +1")


func cam_target() -> Vector3:
	var p := Vector3(bx(0), height_at(0), 0)
	var speed := 0.0
	if state == FLY and not caps.is_empty():
		var lead := lead_cap()
		p = cap_pos3(lead)
		speed = lead.vel.length() * S
	var floor_h := height_at(Logic.meters(p.x / S))
	# Pull back when the cap is high or fast, so both it and the ground stay in frame.
	var back := minf(7.0 + maxf(0.0, p.y - floor_h - 1.0) * 1.4 + minf(speed * 0.02, 1.5), 14.0)
	# Rise with a high cap so it stays on screen (the camera looks down, leaving little room above).
	return Vector3(p.x + 0.12 * back, maxf(floor_h + 2.5 * back / 7.0, p.y + 0.8), back)


func _physics_process(dt: float) -> void:
	if state != FLY:
		return
	flight_time += dt
	if event_at >= 0.0 and flight_time >= event_at and not caps.is_empty():
		var lead := lead_cap()
		if lead.state != "stop":
			var kind := Logic.event_for_zone(Logic.zone_index(Logic.meters(lead.pos.x)), event_roll)
			# the cat and the truck live on the floor: wait until the cap comes down to them
			var low: bool = Logic.ground_y(lead.pos.x) - lead.pos.y < 40.0
			if kind != "" and (low or kind == "rain" or kind == "comet"):
				event_at = -1.0  # one surprise per throw at most
				_start_event(kind, lead)
	for c in caps:
		if c.delay > 0.0:
			c.delay -= dt
			continue
		var m_before := Logic.meters(c.pos.x)
		if c.get("thrust", 0.0) > 0.0:
			var dir := Vector3(c.vel.x, -c.vel.y, 0.0).normalized()
			var cv := Vector3(c.vel.x, -c.vel.y, 0.0) * S
			for i in 3:  # foam blasting out the back, left behind as a jet trail
				var spread := Vector3(randf_range(-0.5, 0.5), randf_range(-0.5, 0.5), randf_range(-0.5, 0.5))
				spawn_effect("jet", cap_pos3(c) - dir * 0.25, cv * 0.15 - dir * randf_range(2.5, 5.0) + spread)
		var ev := Logic.step(c, dt, run_lv)
		var p := cap_pos3(c)
		var lift: float = Logic.ground_y(c.pos.x) - c.pos.y
		for k in Logic.pickups_in(m_before, Logic.meters(c.pos.x)):
			if not collected.has(k[0]) and absf(lift - k[1]) < Logic.PICKUP_RADIUS:
				_collect(k[0], p)
		match ev:
			"perfect":
				play(["land_a", "land_b", "land_c"].pick_random(), 0.0, 1.25 + 0.03 * mini(c.combo, 10))
				if c.combo >= 2:
					play("coin", -8.0 + mini(c.combo, 8), 1.0 + 0.04 * mini(c.combo, 12))
				spawn_effect("ring", Vector3(p.x, p.y - 0.03, p.z))
				for i in 8:
					spawn_effect("spark", p, Vector3(randf_range(-1.5, 1.5), randf_range(0.5, 2.5), randf_range(-0.6, 0.6)))
				if c == lead_cap():
					spawn_effect("text", p + Vector3(0, 0.45, 0.2), Vector3.ZERO, "퍼펙트!" if c.combo < 2 else "퍼펙트 x%d" % c.combo)
					money_pop(minf(1.0, 0.3 + 0.1 * c.combo))
			"land":
				var now := Time.get_ticks_msec()
				if now - last_land_sfx > 45:  # six caps landing together shouldn't stack into noise
					last_land_sfx = now
					var loud := clampf(c.vel.length() / 500.0, 0.2, 1.0)
					play(["land_a", "land_b", "land_c"].pick_random(), linear_to_db(loud), randf_range(0.9, 1.2))
				spawn_effect("ring", Vector3(p.x, p.y - 0.03, p.z))
				for i in 5:
					spawn_effect("dust", p, Vector3(randf_range(-0.8, 0.8), randf_range(0.4, 1.4), randf_range(-0.5, 0.5)))
			"ramp":
				play("flick", 0.0, 1.35)
				play("land_b", -2.0, 0.8)
				spawn_effect("text", p + Vector3(0, 0.45, 0.2), Vector3.ZERO, "점프!")
				for i in 8:
					spawn_effect("spark", p, Vector3(randf_range(-1.0, 1.0), randf_range(1.0, 3.0), randf_range(-0.5, 0.5)))
			"hit":
				shake = 0.25
				play("hit", 0.0, randf_range(0.9, 1.1))
				for i in 10:
					spawn_effect("dust", p, Vector3(randf_range(-2.0, 0.2), randf_range(0.5, 2.0), randf_range(-0.6, 0.6)))
			"portal":
				shake = 0.4
				play("hit", 2.0, 0.7)
				if not portal_warned:
					portal_warned = true
					show_banner("포탈이 닫혀 있어요 · 「차원 열쇠」 필요")
	if caps.all(func(c): return c.state == "stop"):
		finish()


func _process(dt: float) -> void:
	_update_events(dt)
	var any_burn := caps.any(func(c): return c.get("thrust", 0.0) > 0.0)
	var want_fast := (hold_fast or Input.is_key_pressed(KEY_F)) and state == FLY and not any_burn and not get_tree().paused
	Engine.time_scale = 2.0 if want_fast else 1.0
	fast_badge.visible = want_fast
	var target := cam_target()
	var ease := 1.0 - exp(-6.0 * dt)
	var glided := cam.position.lerp(target, ease)
	# In flight x and height are locked to the lead cap so it can never leave the screen; otherwise glide.
	cam.position = Vector3(target.x, lerpf(cam.position.y, target.y, 1.0 - exp(-25.0 * dt)), glided.z) if state == FLY else glided
	if shake > 0.0:
		shake = maxf(0.0, shake - dt)
		cam.position += Vector3(randf_range(-1, 1), randf_range(-1, 1), 0) * shake * 0.15
	var m := cam_meters()
	_update_chunks(m)
	sun.light_color = look(m, 1)
	sun.light_energy = look(m, 2)
	env.ambient_light_color = look(m, 3)
	env.ambient_light_energy = 0.9
	var view_w := get_viewport().get_visible_rect().size.x / bg_scale
	pano.position.x = -round(clampf(backdrop_x(PANO_ANCHORS, PANO.get_width(), m), 0.0, PANO.get_width() - view_w))
	var space_a := smoothstep(Logic.PORTAL_M - 2.0, Logic.PORTAL_M + 2.0, m)
	space_layer.modulate.a = space_a
	pano.visible = space_a < 1.0
	var cx := maxf(0.0, backdrop_x(COSMOS_ANCHORS, COSMOS.get_width(), m))
	cosmos.position.x = -round(cx)
	var past := cx - COSMOS.get_width()  # how far the view has moved beyond the painting's end
	rift.position.x = -round(fposmod(past, RIFT.get_width())) if past > 0.0 else round(-past)
	stars.modulate.a = 1.0 - smoothstep(2900.0, 3150.0, m)  # stars belong to open space, not planets
	for t in space_tiles:
		t[0].position.x = -round(fposmod(maxf(0.0, m - Logic.PORTAL_M) * t[2], t[1]))
	var tsec := Time.get_ticks_msec() * 0.001
	for i in 14:
		var k := fposmod(tsec * 0.45 + i / 14.0, 1.0)  # 0 = rim, 1 = swallowed
		var a := i * 2.4 + k * 5.0
		var sp: Node3D = portal.get_node("Spark%d" % i)
		sp.position = PORTAL_HOLE + Vector3(cos(a) * PORTAL_AXES.x * 1.5, sin(a) * PORTAL_AXES.y * 1.3, 0.0) * (1.0 - k)
		sp.scale = Vector3.ONE * (1.0 - k * 0.7)
	var key_open := float(levels.portal_key)
	portal_mat.set_shader_parameter("open", key_open)
	portal.get_node("Glow").light_energy = (2.5 + sin(tsec * 3.0)) * (0.2 + 0.8 * key_open)

	for c in caps:
		var p := cap_pos3(c)
		if c.get("ride", 0.0) > 0.0:
			p.y += 0.55  # sitting on the truck bed
		c.node.position = p
		var body: Node3D = c.node.get_node("Body")
		if c.state == "fly":
			c.spin += dt * c.vel.length() * 0.08
			body.rotation = Vector3(0, 0, -c.spin)
		elif c.flipped:
			body.rotation = Vector3(PI, 0, 0)
		else:
			body.rotation.z = lerp_angle(body.rotation.z, 0.0, 1.0 - exp(-12.0 * dt))
			body.rotation.x = 0.0
			body.rotation.y += dt * c.vel.x * 0.05
		var floor_y := (Logic.GROUND_Y - Logic.ground_y(c.pos.x)) * S
		var shadow: MeshInstance3D = c.node.get_node("Shadow")
		shadow.position = Vector3(p.x, floor_y + 0.004, p.z)
		shadow.scale = Vector3.ONE * clampf(1.0 - (p.y - floor_y) * 0.15, 0.3, 1.0)
		if c.state != "stop":
			c.points.append(p)
		while c.points.size() > 2 and (c.points.size() > 36 or c.points[0].distance_to(p) > 4.0):
			c.points.pop_front()
		if c.state == "stop" and not c.points.is_empty():
			c.points.pop_front()
		if c.has("fizz_t"):
			c.fizz_t = maxf(0.0, c.fizz_t - dt)
		var plume: MeshInstance3D = c.node.get_node("Plume")
		var burning: bool = c.get("thrust", 0.0) > 0.0
		plume.visible = burning
		if burning:
			var d := Vector2(c.vel.x, -c.vel.y).normalized()
			var length: float = 0.9 + 0.35 * sin(tsec * 45.0 + c.lane * 7.0) + 0.4 * (c.thrust / Logic.THRUST_TIME)
			plume.scale = Vector3(1.0 + 0.15 * sin(tsec * 60.0), length, 1.0 + 0.15 * sin(tsec * 60.0))
			plume.rotation = Vector3(0, 0, atan2(d.x, -d.y))  # cone axis points out of the back
			plume.position = Vector3(-d.x, -d.y, 0.0) * (0.18 + length * 0.5)
		_draw_trail(c)

	for e in effects:
		e[1] -= dt
		var t: float = 1.0 - e[1] / e[2]
		var node: Node3D = e[0]
		match e[3]:
			"ring":
				node.scale = Vector3.ONE * (1.0 + t * 4.0)
			"fizzring":
				node.scale = Vector3.ONE * (1.0 + t * 7.0)
			"jet":
				e[4] *= 1.0 - 2.5 * dt  # puffs slow down and swell like foam
				node.position += e[4] * dt
				node.scale = Vector3.ONE * (1.0 + t * 2.2)
			"text":
				node.position += e[4] * dt
				node.scale = Vector3.ONE * (1.0 + 0.4 * sin(minf(t * 6.0, PI)))
			_:
				e[4].y -= (1.5 if e[3] == "bigfoam" else 4.0) * dt
				node.position += e[4] * dt
		if node is Label3D:
			node.modulate.a = 1.0 - t * t
		else:
			node.material_override.albedo_color.a = 1.0 - t
		if e[1] <= 0.0:
			node.queue_free()
	effects = effects.filter(func(e): return e[1] > 0.0)

	# Rainbow skins cycle hue; golden pickups spin; gacha preview turns.
	var hue := Color.from_hsv(fposmod(tsec * 0.25, 1.0), 0.65, 1.0)
	for rm in rainbow_mats:
		rm.albedo_color = hue
		rm.emission = hue
	for k in pickup_nodes:
		var gp = pickup_nodes[k]
		if is_instance_valid(gp):
			gp.rotation.y = tsec * 3.0 + k
	spin_boost = maxf(0.0, spin_boost - dt * 6.0)
	gacha_view.rotation.y += dt * (1.2 + spin_boost)

	if state == AIM:
		_update_aim()
	update_hud()


func _draw_trail(c: Dictionary) -> void:
	var im: ImmediateMesh = c.trail.mesh
	im.clear_surfaces()
	var n: int = c.points.size()
	if n < 2:
		return
	im.surface_begin(Mesh.PRIMITIVE_TRIANGLE_STRIP)
	var foam: float = clampf(c.get("fizz_t", 0.0) / 0.7, 0.0, 1.0)
	for i in n:
		var k := float(i) / (n - 1)
		var w := (0.06 + 0.1 * foam) * k
		var col := Color(1.0, 0.85 + 0.15 * k, 0.6 + 0.4 * k, 0.75 * k).lerp(Color(0.75, 0.95, 1.0, 0.9 * k), foam)
		im.surface_set_color(col)
		im.surface_add_vertex(c.points[i] + Vector3(0, w, 0))
		im.surface_set_color(col)
		im.surface_add_vertex(c.points[i] - Vector3(0, w, 0))
	im.surface_end()


func _update_aim() -> void:
	# First-run hint: a ghost finger shows the pull-back gesture until the first throw lands.
	hand.visible = best <= 0.0 and not dragging and not title_screen.visible and not get_tree().paused
	if hand.visible:
		var t := fposmod(Time.get_ticks_msec() * 0.0006, 1.0)
		var from := cam.unproject_position(aim_hold())
		hand.position = from.lerp(from + Vector2(-70, 50), smoothstep(0.15, 0.75, t)) - Vector2(16, 4)
		hand.modulate.a = sin(PI * t)
	var base := aim_hold()
	var pull := clampf((drag_to - drag_from).length() / MAX_PULL, 0.0, 1.0) if dragging else 0.0
	# the cap is drawn back opposite the real launch direction (screen y is down), never into the desk
	var dir2 := aim_velocity().normalized()
	aim_cap.position = base + Vector3(-dir2.x, dir2.y, 0) * pull * 1.4
	aim_cap.position.y = maxf(aim_cap.position.y, aim_base().y)
	var sh: MeshInstance3D = aim_cap.get_node("Shadow")
	sh.position = Vector3(aim_cap.position.x, aim_base().y - 0.046, aim_cap.position.z)
	aim_cap.visible = true
	aim_marker.visible = not dragging
	aim_marker.position = base + Vector3(0, 0.6 + 0.08 * sin(Time.get_ticks_msec() * 0.006), 0)
	aim_line.prong_l = cam.unproject_position(sling_tip(-1.0))
	aim_line.prong_r = cam.unproject_position(sling_tip(1.0))
	aim_line.b = cam.unproject_position(aim_cap.position)
	aim_line.band_on = not title_screen.visible
	aim_line.pct = 0.0
	if not dragging:
		for d in aim_dots:
			d.visible = false
		speed_gauge.value = 0.0
		aim_line.queue_redraw()
		return
	var v := aim_velocity()
	speed_gauge.value = v.length() / launch_speed()
	aim_line.a = cam.unproject_position(base)
	aim_line.pct = speed_gauge.value
	aim_line.dir = v.normalized()
	aim_line.queue_redraw()
	var start := Vector2(Logic.START_X, Logic.ground_y(Logic.START_X) - HOLD / S)
	for i in aim_dots.size():
		var t := (i + 1) * 0.05
		var p := start + v * t + Vector2(0, 0.5 * Logic.GRAVITY * t * t)
		aim_dots[i].visible = p.y <= Logic.ground_y(p.x) and i % 1 == 0
		aim_dots[i].position = Vector3(p.x * S, (Logic.GROUND_Y - p.y) * S + 0.04, 0)


# Left edge (px) of a painting for course metre m; keeps the matching spot a third into the screen.
func backdrop_x(anchors: Array, width: float, m: float) -> float:
	var last: Array = anchors[-1]
	var f: float = last[1] + (m - last[0]) * 1.5 / width
	if m < anchors[0][0]:
		f = anchors[0][1]
	for i in anchors.size() - 1:
		var p0: Array = anchors[i]
		var p1: Array = anchors[i + 1]
		if m >= p0[0] and m < p1[0]:
			f = lerpf(p0[1], p1[1], (m - p0[0]) / (p1[0] - p0[0]))
			break
	return f * width - 213.0


func finish() -> void:
	var earned := 0
	var far := 0.0
	var blocked := false
	for c in caps:
		var m := Logic.meters(c.pos.x)
		earned += int(cap_money(c))
		far = maxf(far, m)
		blocked = blocked or c.blocked
	money += earned
	throws_total += 1
	var record := far > best and far > 1.0
	if record:
		shards += 2
		play("record")
	best = maxf(best, far)
	if record:
		hub_post()
	var line_was := cycle_best >= Logic.rebirth_line(rebirths)
	cycle_best = maxf(cycle_best, far)
	var line_now := cycle_best >= Logic.rebirth_line(rebirths)
	save_game()
	state = RESULT
	tip.text = ""
	raining = false
	rain_layer.visible = false
	rain_tint.visible = false
	hold_fast = false
	var line := "%s   +₩%d" % [Logic.distance_text(far), earned] + ("  (초보 x2)" if throws_total <= Logic.BEGINNER_THROWS else "")
	tree_title.text = "이번 판 " + line + ("   ★ 최고 기록!" if record else "")
	result_label.text = line
	var affordable := 0
	for id in Logic.UPGRADES:
		if Logic.unlocked(id, levels) and levels[id] < Logic.UPGRADES[id][1] and money >= up_cost(id):
			affordable += 1
	if line_now and not line_was:
		result_note.text = "♻ 재활용 가능! 업그레이드 화면 오른쪽 위에서 할 수 있어요."
	elif blocked and levels.portal_key == 0:
		result_note.text = "포탈이 닫혀 있어요. 업그레이드에서 「차원 열쇠」를 찾아보세요."
	elif record:
		result_note.text = "★ 최고 기록! 황금 조각 +2" + ("  ·  업그레이드 %d개 가능" % affordable if affordable > 0 else "")
	else:
		result_note.text = "살 수 있는 업그레이드 %d개" % affordable if affordable > 0 else "₩ %d 보유" % money
	await get_tree().create_timer(0.6).timeout
	if state == RESULT and not tree_screen.visible:
		result_panel.show()


func update_hud() -> void:
	var flying := state == FLY and not caps.is_empty()
	for l in [dist_label, mult_label, bounce_label, speed_gauge, fizz_gauge, tip, pause_btn, combo_label]:
		l.visible = state != RESULT and not title_screen.visible
	combo_label.text = ""
	live_money.visible = state == FLY and not title_screen.visible
	tip.visible = tip.visible and tip.text != ""
	if flying:
		var lead := lead_cap()
		var m := Logic.meters(lead.pos.x)
		var zi := Logic.zone_index(m)
		var z: Array = Logic.ZONES[zi]
		dist_label.text = Logic.distance_text(m)
		live_target = 0.0
		for cc in caps:
			live_target += cap_money(cc)
		live_shown = lerpf(live_shown, live_target, 1.0 - exp(-8.0 * get_process_delta_time()))
		live_money.text = "₩ +" + Logic.grouped(int(live_shown)) + ("  (초보 x2)" if beginner_mult() > 1.0 else "")
		if lead.combo >= 1:
			combo_label.text = "퍼펙트 x%d  ·  보증금 x%.2f" % [lead.combo, Logic.combo_mult(lead.combo)]
		elif lead.best_combo >= 2:
			combo_label.text = "최고 콤보 x%d" % lead.best_combo
		mult_label.text = "%s · 보증금 x%d" % [z[1], z[3]]
		var lines := []
		for b in lead.bounces.slice(-8):
			lines.append("· " + Logic.distance_text(b))
		bounce_label.text = "\n".join(lines)
		speed_gauge.value = lead.vel.length() / (launch_speed() * 1.6)
		if m >= Logic.PORTAL_M and not portal_crossed:
			portal_crossed = true
			play("portal", 2.0)
			var fl := create_tween()
			fl.tween_property(flash, "color:a", 1.0, 0.08)
			fl.tween_property(flash, "color:a", 0.0, 0.7)
		if zi != last_zone:
			last_zone = zi
			money_pop(1.5)
			if zi > zones_seen:  # first time here: a few shards for the gacha
				zones_seen = zi
				shards += 5
				play("coin", 0.0, 0.9)
				show_banner("%s  ·  첫 도착! 황금 조각 +5" % z[1])
			else:
				show_banner("%s  ·  보증금 x%d" % [z[1], z[3]])
	elif state == AIM:
		dist_label.text = "₩ %d" % money
		mult_label.text = "최고 기록 " + Logic.distance_text(best)
		bounce_label.text = ""
	fizz_gauge.segments = maxi(fizz_max, 1)
	fizz_gauge.value = fizz_left if state == FLY else float(fizz_cap())
	fizz_gauge.visible = fizz_gauge.visible and fizz_cap() > 0
	speed_gauge.queue_redraw()
	fizz_gauge.queue_redraw()


func buy(id: String) -> void:
	var c := up_cost(id)
	if money < c or levels[id] >= Logic.UPGRADES[id][1] or not Logic.unlocked(id, levels):
		play("tap", -4.0, 0.6)
		return
	play("pop", -2.0, randf_range(1.0, 1.1))
	money -= c
	levels[id] += 1
	save_game()
	refresh_tree()


func save_game() -> void:
	var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
	if f:
		f.store_string(JSON.stringify({"money": money, "best": best, "levels": levels, "shards": shards, "owned": owned, "skin": skin, "zones_seen": zones_seen, "muted": muted, "pity": pity_count, "rebirths": rebirths, "rp": rp, "perks": perks, "cycle_best": cycle_best, "throws": throws_total}))


const HUB_URL := "https://game-hub-39810a.netlify.app"
var _hub_cb: JavaScriptObject  # kept alive: the browser calls it for messages from the hub page


# One save for everyone: FLICK is always played inside the hub. Opened directly on GitHub Pages
# (top-level, no ?stay), it hands its save to the hub page in the URL fragment and moves there once;
# web/head include then redirects straight away on later visits.
func hub_move() -> void:
	if not OS.has_feature("web"):
		return
	var top = JavaScriptBridge.eval("window.top===window&&location.hostname==='4ks292gyjc-dev.github.io'&&!location.search.includes('stay')", true)
	if not top:
		return
	var text := FileAccess.get_file_as_string(SAVE_PATH) if FileAccess.file_exists(SAVE_PATH) else ""
	JavaScriptBridge.eval("try{localStorage.setItem('flick-moved','1')}catch(e){};var s=%s;location.replace('%s/flick/'+(s?'#import='+encodeURIComponent(s):''))" % [JSON.stringify(text), HUB_URL], true)


# Inside the hub: say we are ready; the hub page answers with a save brought over from GitHub Pages.
func hub_listen() -> void:
	if not OS.has_feature("web"):
		return
	_hub_cb = JavaScriptBridge.create_callback(_on_hub_message)
	JavaScriptBridge.get_interface("window").addEventListener("message", _hub_cb)
	JavaScriptBridge.eval("window.parent!==window&&window.parent.postMessage({flick:'ready'},'%s')" % HUB_URL, true)


func _on_hub_message(args: Array) -> void:
	var e = args[0]
	if str(e.origin) != HUB_URL or e.data == null or str(e.data.flick) != "import":
		return
	var d = JSON.parse_string(str(e.data.save))
	if d is Dictionary and save_ahead(d):
		var f := FileAccess.open(SAVE_PATH, FileAccess.WRITE)
		if f:
			f.store_string(JSON.stringify(d))
			f.close()
			get_tree().reload_current_scene()  # rebuild everything from the adopted save


# Keep whichever save has gone further: rebirths, then best throw, then throws made.
func save_ahead(d: Dictionary) -> bool:
	var theirs := [int(d.get("rebirths", 0)), float(d.get("best", 0.0)), int(d.get("throws", 0))]
	var mine := [rebirths, best, throws_total]
	for i in 3:
		if theirs[i] != mine[i]:
			return theirs[i] > mine[i]
	return false


# Inside the game hub (an iframe on the hub's own site) the page around us files the best throw on
# the hub leaderboard under the player's hub login. Value is tenths of a course unit (0.5 cm).
func hub_post() -> void:
	if OS.has_feature("web") and best >= 1.0:
		JavaScriptBridge.eval("window.parent!==window&&window.parent.postMessage({flick:'best',value:%d},'*')" % int(best * 10.0))


func load_game() -> void:
	if not FileAccess.file_exists(SAVE_PATH):
		return
	var d = JSON.parse_string(FileAccess.get_file_as_string(SAVE_PATH))
	if not d is Dictionary:
		return  # corrupt save: start fresh rather than crash
	money = int(d.get("money", 0))
	best = float(d.get("best", 0.0))
	shards = maxi(0, int(d.get("shards", 0)))
	zones_seen = clampi(int(d.get("zones_seen", 0)), 0, Logic.ZONES.size() - 1)
	muted = bool(d.get("muted", false))
	pity_count = clampi(int(d.get("pity", 0)), 0, Logic.PITY)
	rebirths = maxi(0, int(d.get("rebirths", 0)))
	rp = maxi(0, int(d.get("rp", 0)))
	cycle_best = float(d.get("cycle_best", best))
	throws_total = maxi(0, int(d.get("throws", 0)))
	var pk = d.get("perks", {})
	if pk is Dictionary:
		for id in Logic.PERKS:
			perks[id] = clampi(int(pk.get(id, 0)), 0, Logic.PERKS[id][1])
	var ow = d.get("owned", [0])
	if ow is Array:
		owned = []
		for i in ow:
			if int(i) >= 0 and int(i) < Logic.SKINS.size() and not owned.has(int(i)):
				owned.append(int(i))
	if not owned.has(0):
		owned.append(0)
	skin = int(d.get("skin", 0))
	if not owned.has(skin):
		skin = 0
	var l = d.get("levels", {})
	if l is Dictionary:
		for id in levels:
			levels[id] = clampi(int(l.get(id, 0)), 0, Logic.UPGRADES[id][1])
