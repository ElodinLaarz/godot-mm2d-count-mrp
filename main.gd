extends Node2D
## Minimal reproduction for godotengine/godot#121005:
## on PowerVR D-Series DXT (Pixel 10 Pro XL, GL Compatibility), a 2D
## MultiMesh draw is invisible whenever the drawn instance count is
## greater than 256 and not an exact power of two.
##
## One MultiMeshInstance2D (TRANSFORM_2D + colors + custom data + a
## canvas_item ShaderMaterial) is allocated and filled ONCE — a static
## grid of colored quads covering the screen. The sweep then only flips
## `visible_instance_count` through a list of counts, holds each for a
## few frames, reads the viewport back at known instance centers, and
## prints a `[mrp] count N: VISIBLE/BLACK` verdict per step.
##
## Expected (desktop GL / Vulkan, and correct drivers): every count
## VISIBLE. Observed on the affected device: every count that is >256
## and not a power of two is BLACK; 256 and exact powers of two are
## VISIBLE. The buffer is never mutated after startup and a generous
## `custom_aabb` is set, so stale canvas-cull rects (godot#119151)
## cannot explain any of it — only the count changes.
##
## Desktop exits with code 1 if any count went BLACK (0 otherwise);
## on Android the sweep loops forever so the screen can be watched
## directly (read verdicts via `adb logcat -s godot`).

const COUNTS: Array[int] = [
	128, 200, 256, 257, 300, 511, 512, 513, 735, 1023, 1024, 1025,
	1536, 2047, 2048, 2049, 3072, 4095, 4096, 4097, 5120,
]
const POOL := 5120
const COLS := 80                     # 80 x 64 grid = POOL
const SPACING := Vector2(9.0, 19.0)
const ORIGIN := Vector2(4.5, 45.0)
const SETTLE_FRAMES := 25            # frames to hold a count before judging

var _mm: MultiMesh
var _label: Label
var _step := -1
var _frames := 0
var _blacks: Array[int] = []
var _lines: Array[String] = []


@warning_ignore("integer_division")
func _ready() -> void:
	var mat := ShaderMaterial.new()
	mat.shader = load("res://repro.gdshader")

	_mm = MultiMesh.new()
	_mm.transform_format = MultiMesh.TRANSFORM_2D
	_mm.use_colors = true
	_mm.use_custom_data = true
	var quad := QuadMesh.new()
	quad.size = Vector2(6, 6)
	_mm.mesh = quad
	_mm.instance_count = POOL
	# Generous fixed AABB: rules out the stale-cull-rect issue (#119151)
	# as an explanation — nothing about the item rect ever changes here.
	_mm.custom_aabb = AABB(Vector3(-100, -100, -1), Vector3(920, 1480, 2))

	var rng := RandomNumberGenerator.new()
	rng.seed = 42
	for i in POOL:
		_mm.set_instance_transform_2d(i, Transform2D(0.0, _center(i)))
		_mm.set_instance_color(i, Color.from_hsv(float(i % 360) / 360.0, 0.7, 1.0))
		# Small per-instance jitter, applied by the shader via
		# INSTANCE_CUSTOM — exercises the custom-data attribute path.
		_mm.set_instance_custom_data(i, Color(
				rng.randf_range(-1.0, 1.0), rng.randf_range(-1.0, 1.0), 0.0, 0.0))

	var mmi := MultiMeshInstance2D.new()
	mmi.multimesh = _mm
	mmi.material = mat
	add_child(mmi)

	_label = Label.new()
	_label.position = Vector2(10, 1250)
	add_child(_label)


@warning_ignore("integer_division")
func _center(i: int) -> Vector2:
	return ORIGIN + Vector2(i % COLS, i / COLS) * SPACING


func _process(_dt: float) -> void:
	_frames += 1
	if _step < 0:
		if _frames >= 10:   # let the window/present settle once
			_advance()
		return
	if _step < COUNTS.size() and _frames >= SETTLE_FRAMES:
		_judge()
		_advance()


func _advance() -> void:
	_step += 1
	_frames = 0
	if _step >= COUNTS.size():
		_summary()
		return
	_mm.visible_instance_count = COUNTS[_step]
	_label.text = "count %d ..." % COUNTS[_step]


func _judge() -> void:
	var n: int = COUNTS[_step]
	var img := get_viewport().get_texture().get_image()
	if img == null or img.is_empty():
		print("[mrp] count %4d: NO READBACK" % n)
		return
	var clear := ProjectSettings.get_setting(
			"rendering/environment/defaults/default_clear_color") as Color
	var samples := mini(n, 64)
	var stride := maxi(1, n / samples)
	var lit := 0
	var checked := 0
	for s in samples:
		var i := s * stride
		if i >= n:
			break
		var p := _center(i)
		if p.x >= img.get_width() or p.y >= img.get_height():
			continue
		checked += 1
		var c := img.get_pixelv(Vector2i(p))
		if absf(c.r - clear.r) + absf(c.g - clear.g) + absf(c.b - clear.b) > 0.15:
			lit += 1
	var verdict := "PARTIAL"
	if checked > 0 and lit >= checked * 6 / 10:
		verdict = "VISIBLE"
	elif lit <= checked / 10:
		verdict = "BLACK"
	if verdict != "VISIBLE":
		_blacks.append(n)
	var line := "count %4d: %s (%d/%d sampled instance centers lit)" % [n, verdict, lit, checked]
	_lines.append(line)
	print("[mrp] " + line)
	_label.text = line


func _summary() -> void:
	if _blacks.is_empty():
		print("[mrp] summary: all %d counts VISIBLE — bug not present on this driver" % COUNTS.size())
		_label.text = "all counts VISIBLE — bug not present"
	else:
		print("[mrp] summary: %d/%d counts invisible: %s" % [_blacks.size(), COUNTS.size(), _blacks])
		_label.text = "INVISIBLE at counts: %s" % [_blacks]
	if OS.has_feature("android") or OS.has_feature("ios"):
		# Keep the app up and loop the sweep so the device screen can be
		# watched directly.
		_step = -1
		_frames = 0
		_blacks.clear()
		_lines.clear()
	else:
		get_tree().quit(0 if _blacks.is_empty() else 1)
