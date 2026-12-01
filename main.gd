extends Node3D
# FLICK: 3D scene rendered at 640x360 and scaled up with nearest filtering (3D pixel look).
# Rules live in logic.gd (2D px plane); this file maps them to 3D (10 px = 1 m) and draws.

const Logic = preload("res://logic.gd")
const FONT = preload("res://fonts/Galmuri11.ttf")
const PANO = preload("res://art/panorama.png")
const SPACE = preload("res://art/space.png")  # seamless 440 px tile
const PORTAL_SIZE := 3.4
const PORTAL_HOLE := Vector3(0.09, 1.51, 0.05)  # centre of the drawn oval, in portal space
const PORTAL_AXES := Vector2(0.56, 0.93)
const SAVE_PATH := "user://save.json"
const S := 0.1  # logic px -> 3D metres
const MAX_PULL := 80.0
const COURSE_M := 3000
const BACK := -1.6  # shallow track; the painting behind is the scenery
const FRONT := 1.0
const CHUNK := 20  # metres of props built at a time around the camera

# Per zone: ground colour, sun colour, sun energy, ambient colour. Blended across borders.
const LOOK := [
	[Color("a8693c"), Color("ffd9a0"), 1.25, Color("8a7a90")],
	[Color("5d9c3c"), Color("fff0c8"), 1.35, Color("90a8c0")],
	[Color("55505a"), Color("ff9a5a"), 1.05, Color("a07090")],
	[Color("6e6e7c"), Color("a8bcff"), 0.55, Color("4a5a90")],
	[Color("2e2e38"), Color("8a90ff"), 0.40, Color("342a5a")],
	[Color("9a80ff"), Color("d0d8ff"), 0.90, Color("6a4ab0")],
]
const BLEND_M := 6.0
# art/panorama.png is one continuous painting of the whole trip. Anchors: course metre -> fraction
# of the painting (desk, window, fence, shop, highway); past its end the backdrop holds still.
const PANO_ANCHORS := [[0.0, 0.03], [30.0, 0.22], [100.0, 0.53], [250.0, 0.725], [500.0, 0.86]]
const PANO_W := 2995.0

const DESC := {
	"power": "튕기는 최대 속도가 올라갑니다.",
	"landing": "가파르게 떨어져도 덜 미끄러지고 덜 뒤집힙니다.",
	"bounce": "착지할 때 더 높이 다시 튀어 오릅니다.",
	"fizz": "비행 중 클릭하면 탄산이 터져 가속합니다.",
	"fizz_pow": "탄산 분사 한 번의 가속량이 커집니다.",
	"sixpack": "한 번에 뚜껑 2개를 튕깁니다.",
	"deposit": "1m당 받는 보증금이 늘어납니다.",
}
const TREE_POS := {
	"power": Vector2(110, 150), "landing": Vector2(220, 90), "bounce": Vector2(220, 210),
	"fizz": Vector2(340, 90), "fizz_pow": Vector2(460, 90), "sixpack": Vector2(340, 210), "deposit": Vector2(460, 210),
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
var space_tiles: Array = []  # [TextureRect, tile width, px scrolled per metre]
var portal := Node3D.new()
var portal_crossed := false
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


func _ready() -> void:
	for id in Logic.UPGRADES:
		levels[id] = 0
	load_game()
	_build_world()
	_build_ui()
	start_aim()
	cam.position = cam_target()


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


func quad(st: SurfaceTool, a: Vector3, b: Vector3, c: Vector3, d: Vector3, col: Color, n: Vector3) -> void:
	st.set_color(col)
	st.set_normal(n)
	for v in [a, b, c, a, c, d]:
		st.add_vertex(v)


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
	cam.rotation_degrees.x = -4.0
	add_child(cam)

	var bg := CanvasLayer.new()
	bg.layer = -1
	pano.texture = PANO
	pano.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
	bg.add_child(pano)
	# Space after the portal: a nebula tile plus two procedural star layers, all wrapping forever.
	space_layer.modulate.a = 0.0
	bg.add_child(space_layer)
	for layer in [[SPACE, 1.0], [star_tile(11, 90, Color(0.7, 0.75, 1.0, 0.7)), 2.5], [star_tile(23, 40, Color.WHITE), 6.0]]:
		var tr := TextureRect.new()
		tr.texture = layer[0]
		tr.stretch_mode = TextureRect.STRETCH_TILE
		tr.texture_repeat = CanvasItem.TEXTURE_REPEAT_ENABLED
		tr.texture_filter = CanvasItem.TEXTURE_FILTER_NEAREST
		var w: float = layer[0].get_width()
		tr.size = Vector2(640.0 + w, 360.0)
		space_layer.add_child(tr)
		space_tiles.append([tr, w, layer[1]])
	add_child(bg)
	_build_portal()

	# The painting is the scenery. In 3D only the desk top is solid: the cap starts on it and drops
	# off at the window; past that the cap runs along the painted floor.
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	var desk_h := height_at(0)
	var x0 := bx(-40)
	var x1 := bx(30)
	var wood := Color("6e4528")
	quad(st, Vector3(x0, desk_h, -1.0), Vector3(x1, desk_h, -1.0), Vector3(x1, desk_h, 1.0), Vector3(x0, desk_h, 1.0), wood, Vector3.UP)
	quad(st, Vector3(x0, desk_h, 1.0), Vector3(x1, desk_h, 1.0), Vector3(x1, desk_h - 0.12, 1.0), Vector3(x0, desk_h - 0.12, 1.0), wood.darkened(0.35), Vector3.BACK)
	quad(st, Vector3(x1, desk_h, -1.0), Vector3(x1, desk_h, 1.0), Vector3(x1, desk_h - 0.12, 1.0), Vector3(x1, desk_h - 0.12, -1.0), wood.darkened(0.2), Vector3.RIGHT)
	var desk := MeshInstance3D.new()
	desk.mesh = st.commit()
	var gm := StandardMaterial3D.new()
	gm.vertex_color_use_as_albedo = true
	gm.roughness = 0.9
	gm.cull_mode = BaseMaterial3D.CULL_DISABLED
	desk.material_override = gm
	add_child(desk)
	for z in [-0.85, 0.85]:
		box(self, Vector3(0.12, desk_h, 0.12), wood.darkened(0.3), Vector3(x1 - 0.2, desk_h / 2.0, z))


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
		var y := rng.randi_range(1, 300)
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
			label3d(n, "%dm" % m, Vector3(x + 0.05, h - 0.3, FRONT + 0.02), 12)
	if float(c * CHUNK) >= Logic.PORTAL_M:
		for z in [-1.0, FRONT]:
			var rail := box(n, Vector3(CHUNK, 0.015, 0.03), Color.WHITE, Vector3(bx(c * CHUNK + CHUNK / 2.0), 0.0, z))
			rail.material_override = mat(Color("60e0ff"), true)
	var m := float(c * CHUNK) + rng.randf_range(0.0, 2.0)
	while m < (c + 1) * CHUNK:
		var zi := Logic.zone_index(maxf(m, 0.0))
		var near := rng.randf() < 0.25
		var z := rng.randf_range(0.5, 0.9) if near else rng.randf_range(BACK + 0.2, -0.6)
		var p := Node3D.new()
		p.position = Vector3(bx(m), height_at(m), z)
		p.rotation.y = rng.randf_range(-0.6, 0.6)
		n.add_child(p)
		_make_prop(p, zi, rng, near)
		m += rng.randf_range(1.5, 4.0) if zi < 4 else rng.randf_range(4.0, 9.0)
	return n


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
					if small or rng.randf() < 0.75:  # planets stay rare
						box(p, Vector3(0.1, 0.1, 0.1), Color("d0d0e0"), Vector3(0, 0.8, 0))
						box(p, Vector3(0.5, 0.02, 0.15), Color("4060c0"), Vector3(0, 0.8, 0))  # tiny satellite
					else:
						var planet := ball(p, rng.randf_range(5.0, 9.0), [Color("e08a50"), Color("50a0e0"), Color("c060c0")][rng.randi_range(0, 2)], Vector3(0, 9.0, -90.0 - p.position.z))
						planet.mesh.radial_segments = 32
						planet.mesh.rings = 16
		_:  # highway
			if small or k < 2:
				box(p, Vector3(0.16, 0.08, 0.1), Color("ffd020"), Vector3(0, 0.04, 0))
			else:
				cyl(p, 0.0, 0.7, Color("ff7020"), Vector3(0, 0.35, 0), Vector3.ZERO, 0.22)
				cyl(p, 0.11, 0.12, Color("ffffff"), Vector3(0, 0.42, 0), Vector3.ZERO, 0.13)
				box(p, Vector3(0.55, 0.05, 0.55), Color("ff7020"), Vector3(0, 0.025, 0))
	for mi in p.find_children("*", "MeshInstance3D", true, false):
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON


func make_cap_node() -> Node3D:
	var n := Node3D.new()
	var body := Node3D.new()
	body.name = "Body"
	n.add_child(body)
	var red := Color("d42a2a")
	var b := cyl(body, 0.12, 0.06, red, Vector3.ZERO, Vector3.ZERO, 0.13, 20)
	var m := mat(red).duplicate()
	m.metallic = 0.6
	m.roughness = 0.35
	b.material_override = m
	cyl(body, 0.095, 0.064, Color("f04848"), Vector3(0, 0.002, 0), Vector3.ZERO, -1.0, 20)
	for i in 18:  # crimped skirt
		var a := TAU * i / 18.0
		box(body, Vector3(0.035, 0.05, 0.03), Color("8a1414"), Vector3(cos(a) * 0.13, -0.008, sin(a) * 0.13), Vector3(0, -a, 0))
	var shadow := MeshInstance3D.new()
	shadow.name = "Shadow"
	var disc := CylinderMesh.new()
	disc.top_radius = 0.14
	disc.bottom_radius = 0.14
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
	return Vector3(c.pos.x * S, (Logic.GROUND_Y - c.pos.y) * S + 0.035, c.lane)


# ---------- UI ----------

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

	var ui := CanvasLayer.new()
	ui.layer = 1
	add_child(ui)
	var root := Control.new()
	root.theme = theme
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ui.add_child(root)

	dist_label.position = Vector2(26, 6)
	dist_label.add_theme_font_size_override("font_size", 24)
	mult_label.position = Vector2(26, 36)
	mult_label.add_theme_color_override("font_color", Color("ffe080"))
	bounce_label.position = Vector2(26, 54)
	bounce_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	tip.position = Vector2(26, 338)
	banner.set_anchors_preset(Control.PRESET_TOP_WIDE)
	banner.position.y = 70
	banner.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	banner.add_theme_font_size_override("font_size", 24)
	banner.modulate.a = 0.0
	for l in [dist_label, mult_label, bounce_label, tip, banner]:
		root.add_child(l)

	speed_gauge = Gauge.new()
	speed_gauge.position = Vector2(8, 60)
	speed_gauge.size = Vector2(10, 240)
	root.add_child(speed_gauge)
	fizz_gauge = Gauge.new()
	fizz_gauge.position = Vector2(622, 60)
	fizz_gauge.size = Vector2(10, 240)
	fizz_gauge.fill = Color("8ae8ff")
	root.add_child(fizz_gauge)

	flash.color = Color(1, 1, 1, 0)
	flash.set_anchors_preset(Control.PRESET_FULL_RECT)
	flash.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(flash)
	_build_tree(root)


func _build_tree(root: Control) -> void:
	tree_screen.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(tree_screen)
	var bg := ColorRect.new()
	bg.color = Color("1b2246")
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	tree_screen.add_child(bg)
	tree_lines = TreeLines.new()
	tree_lines.set_anchors_preset(Control.PRESET_FULL_RECT)
	tree_lines.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tree_screen.add_child(tree_lines)

	tree_money.position = Vector2(16, 10)
	tree_money.add_theme_font_size_override("font_size", 24)
	tree_money.add_theme_color_override("font_color", Color("ffe080"))
	tree_title.position = Vector2(16, 40)
	for l in [tree_money, tree_title]:
		tree_screen.add_child(l)

	for id in Logic.UPGRADES:
		var b := Button.new()
		b.custom_minimum_size = Vector2(44, 44)
		b.size = Vector2(44, 44)
		b.position = TREE_POS[id] - Vector2(22, 22)
		b.icon = load("res://art/icon_%s.png" % id)
		b.expand_icon = false
		b.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.add_theme_constant_override("icon_max_width", 32)
		b.pressed.connect(_on_node_pressed.bind(id))
		tree_screen.add_child(b)
		var lv := Label.new()
		lv.position = TREE_POS[id] + Vector2(-30, 24)
		lv.size = Vector2(60, 14)
		lv.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		tree_screen.add_child(lv)
		tree_buttons[id] = [b, lv]

	var panel := PanelContainer.new()
	var psb := StyleBoxFlat.new()
	psb.bg_color = Color(0.05, 0.07, 0.16, 0.92)
	psb.border_color = Color("f0c860")
	psb.set_border_width_all(1)
	psb.set_content_margin_all(8)
	panel.add_theme_stylebox_override("panel", psb)
	panel.position = Vector2(16, 272)
	panel.size = Vector2(450, 76)
	panel.custom_minimum_size = Vector2(450, 76)
	tree_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	panel.add_child(tree_info)
	tree_screen.add_child(panel)

	buy_button.position = Vector2(480, 272)
	buy_button.custom_minimum_size = Vector2(144, 34)
	buy_button.pressed.connect(func(): buy(selected))
	tree_screen.add_child(buy_button)
	var go := Button.new()
	go.text = "다시 튕기기 ▶"
	go.position = Vector2(480, 314)
	go.custom_minimum_size = Vector2(144, 34)
	go.pressed.connect(start_aim)
	tree_screen.add_child(go)


func _on_node_pressed(id: String) -> void:
	if selected == id:
		buy(id)
	selected = id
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
		elif open and money >= Logic.cost(id, lv):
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
		var c := Logic.cost(selected, lv)
		text += "%s → %s" % [Logic.describe(selected, lv), Logic.describe(selected, lv + 1)]
		buy_button.text = "구매  ₩%d" % c
		buy_button.disabled = money < c
	tree_info.text = text


# ---------- flow ----------

func start_aim() -> void:
	state = AIM
	for c in caps:
		c.node.queue_free()
		c.trail.queue_free()
	caps = []
	tree_screen.hide()
	tip.text = "뒤로 드래그해서 조준, 놓으면 튕기기"
	_place_flag()
	update_hud()


func _place_flag() -> void:
	flag.visible = best > 0.0
	flag.position = Vector3(bx(best), height_at(best), -0.9)
	flag_label.text = "최고 %.1fm" % best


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
	for d in aim_dots:
		d.visible = false
	if vel.length() < 20.0:
		return
	var n := int(Logic.value("sixpack", levels.sixpack))
	for i in n:
		var c := Logic.new_cap(vel.rotated(-0.08 * i) * (1.0 - 0.06 * i))
		c.lane = (i - (n - 1) / 2.0) * 0.45
		c.node = make_cap_node()
		c.trail = make_trail()
		c.points = []
		c.spin = 0.0
		c.node.position = cap_pos3(c)
		caps.append(c)
	fizz_max = int(Logic.value("fizz", levels.fizz))
	fizz_left = fizz_max
	last_zone = 0
	portal_crossed = false
	state = FLY
	tip.text = "클릭: 탄산 분사" if fizz_left > 0 else ""


func use_fizz() -> void:
	if fizz_left <= 0:
		return
	var used := false
	for c in caps:
		if Logic.fizz(c, Logic.value("fizz_pow", levels.fizz_pow)):
			used = true
			for i in 10:
				spawn_effect("foam", cap_pos3(c), Vector3(randf_range(-3, -0.5), randf_range(-0.5, 1.5), randf_range(-0.6, 0.6)))
	if used:
		fizz_left -= 1


func spawn_effect(kind: String, pos: Vector3, vel := Vector3.ZERO) -> void:
	var node: MeshInstance3D
	var life := 0.6
	if kind == "ring":
		var t := TorusMesh.new()
		t.inner_radius = 0.16
		t.outer_radius = 0.2
		t.rings = 16
		t.ring_segments = 4
		node = MeshInstance3D.new()
		node.mesh = t
		life = 0.5
	else:
		node = MeshInstance3D.new()
		var s := SphereMesh.new()
		s.radius = 0.04 if kind == "foam" else 0.05
		s.height = s.radius * 2.0
		s.radial_segments = 6
		s.rings = 3
		node.mesh = s
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	m.albedo_color = Color.WHITE if kind != "dust" else look(cam_meters(), 0).lightened(0.3)
	node.material_override = m
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.position = pos
	add_child(node)
	effects.append([node, life, life, kind, vel])


func lead_cap() -> Dictionary:
	var lead: Dictionary = caps[0]
	for c in caps:
		if c.pos.x > lead.pos.x:
			lead = c
	return lead


func cam_meters() -> float:
	return (cam.position.x - 2.2) / S / Logic.PX_PER_M - Logic.START_X / Logic.PX_PER_M


func cam_target() -> Vector3:
	var p := Vector3(bx(0), height_at(0), 0)
	if state == FLY and not caps.is_empty():
		p = cap_pos3(lead_cap())
	var floor_h := height_at(Logic.meters(p.x / S))
	var back := 7.0 + maxf(0.0, p.y - floor_h - 1.2) * 1.3  # zoom out so a high cap stays in frame
	return Vector3(p.x + 2.2, floor_h + 1.65 * back / 7.0, back)


func _physics_process(dt: float) -> void:
	if state == FLY:
		for c in caps:
			if Logic.step(c, dt, levels):
				var p := cap_pos3(c)
				spawn_effect("ring", Vector3(p.x, p.y - 0.03, p.z))
				for i in 5:
					spawn_effect("dust", p, Vector3(randf_range(-0.8, 0.8), randf_range(0.4, 1.4), randf_range(-0.5, 0.5)))
		if caps.all(func(c): return c.state == "stop"):
			finish()


func _process(dt: float) -> void:
	cam.position = cam.position.lerp(cam_target(), 1.0 - exp(-5.0 * dt))
	var m := cam_meters()
	_update_chunks(m)
	sun.light_color = look(m, 1)
	sun.light_energy = look(m, 2)
	env.ambient_light_color = look(m, 3)
	env.ambient_light_energy = 0.9
	pano.position.x = -round(pano_x(m))
	var space_a := smoothstep(Logic.PORTAL_M - 2.0, Logic.PORTAL_M + 2.0, m)
	space_layer.modulate.a = space_a
	pano.visible = space_a < 1.0
	for t in space_tiles:
		t[0].position.x = -round(fposmod(maxf(0.0, m - Logic.PORTAL_M) * t[2], t[1]))
	var tsec := Time.get_ticks_msec() * 0.001
	for i in 14:
		var k := fposmod(tsec * 0.45 + i / 14.0, 1.0)  # 0 = rim, 1 = swallowed
		var a := i * 2.4 + k * 5.0
		var sp: Node3D = portal.get_node("Spark%d" % i)
		sp.position = PORTAL_HOLE + Vector3(cos(a) * PORTAL_AXES.x * 1.5, sin(a) * PORTAL_AXES.y * 1.3, 0.0) * (1.0 - k)
		sp.scale = Vector3.ONE * (1.0 - k * 0.7)
	portal.get_node("Glow").light_energy = 2.5 + sin(tsec * 3.0)

	for c in caps:
		var p := cap_pos3(c)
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
		_draw_trail(c)

	for e in effects:
		e[1] -= dt
		var t: float = 1.0 - e[1] / e[2]
		var node: MeshInstance3D = e[0]
		if e[3] == "ring":
			node.scale = Vector3.ONE * (1.0 + t * 4.0)
		else:
			e[4].y -= 4.0 * dt
			node.position += e[4] * dt
		node.material_override.albedo_color.a = 1.0 - t
		if e[1] <= 0.0:
			node.queue_free()
	effects = effects.filter(func(e): return e[1] > 0.0)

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
	for i in n:
		var k := float(i) / (n - 1)
		var w := 0.06 * k
		im.surface_set_color(Color(1.0, 0.85 + 0.15 * k, 0.6 + 0.4 * k, 0.75 * k))
		im.surface_add_vertex(c.points[i] + Vector3(0, w, 0))
		im.surface_set_color(Color(1.0, 0.85 + 0.15 * k, 0.6 + 0.4 * k, 0.75 * k))
		im.surface_add_vertex(c.points[i] - Vector3(0, w, 0))
	im.surface_end()


func _update_aim() -> void:
	if not dragging:
		for d in aim_dots:
			d.visible = false
		speed_gauge.value = 0.0
		return
	var v := aim_velocity()
	speed_gauge.value = v.length() / Logic.value("power", levels.power)
	var start := Vector2(Logic.START_X, Logic.ground_y(Logic.START_X))
	for i in aim_dots.size():
		var t := (i + 1) * 0.05
		var p := start + v * t + Vector2(0, 0.5 * Logic.GRAVITY * t * t)
		aim_dots[i].visible = p.y <= Logic.ground_y(p.x) and i % 1 == 0
		aim_dots[i].position = Vector3(p.x * S, (Logic.GROUND_Y - p.y) * S + 0.04, 0)


func pano_x(m: float) -> float:
	m = maxf(m, 0.0)
	var a: Array = PANO_ANCHORS[-1]
	var f: float = a[1] + (m - a[0]) * 1.5 / PANO_W
	for i in PANO_ANCHORS.size() - 1:
		var p0: Array = PANO_ANCHORS[i]
		var p1: Array = PANO_ANCHORS[i + 1]
		if m < p1[0]:
			f = lerpf(p0[1], p1[1], (m - p0[0]) / (p1[0] - p0[0]))
			break
	var x := f * PANO_W - 213.0  # keep the matching spot about a third into the screen
	return clampf(x, 0.0, PANO_W - 640.0)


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
	tip.text = ""
	tree_title.text = "이번 판 %.1fm   +₩%d%s" % [far, earned, "   ★ 최고 기록!" if record else ""]
	await get_tree().create_timer(0.8).timeout
	refresh_tree()
	tree_screen.show()


func update_hud() -> void:
	var flying := state == FLY and not caps.is_empty()
	for l in [dist_label, mult_label, bounce_label, speed_gauge, fizz_gauge]:
		l.visible = state != RESULT
	if flying:
		var lead := lead_cap()
		var m := Logic.meters(lead.pos.x)
		var zi := Logic.zone_index(m)
		var z: Array = Logic.ZONES[zi]
		dist_label.text = "%.1f m" % m
		mult_label.text = "%s · 보증금 x%d" % [z[1], z[3]]
		var lines := []
		for b in lead.bounces.slice(-8):
			lines.append("· %.1f m" % b)
		bounce_label.text = "\n".join(lines)
		speed_gauge.value = lead.vel.length() / (Logic.value("power", levels.power) * 1.6)
		if m >= Logic.PORTAL_M and not portal_crossed:
			portal_crossed = true
			var fl := create_tween()
			fl.tween_property(flash, "color:a", 1.0, 0.08)
			fl.tween_property(flash, "color:a", 0.0, 0.7)
		if zi != last_zone:
			last_zone = zi
			banner.text = "%s  ·  보증금 x%d" % [z[1], z[3]]
			var tw := create_tween()
			tw.tween_property(banner, "modulate:a", 1.0, 0.25)
			tw.tween_interval(1.2)
			tw.tween_property(banner, "modulate:a", 0.0, 0.6)
	elif state == AIM:
		dist_label.text = "₩ %d" % money
		mult_label.text = "최고 기록 %.1f m" % best
		bounce_label.text = ""
	fizz_gauge.segments = maxi(fizz_max, 1)
	fizz_gauge.value = fizz_left if state == FLY else float(int(Logic.value("fizz", levels.fizz)))
	fizz_gauge.visible = fizz_gauge.visible and Logic.value("fizz", levels.fizz) > 0
	speed_gauge.queue_redraw()
	fizz_gauge.queue_redraw()


func buy(id: String) -> void:
	var c := Logic.cost(id, levels[id])
	if money < c or levels[id] >= Logic.UPGRADES[id][1] or not Logic.unlocked(id, levels):
		return
	money -= c
	levels[id] += 1
	save_game()
	refresh_tree()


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
			levels[id] = clampi(int(l.get(id, 0)), 0, Logic.UPGRADES[id][1])
