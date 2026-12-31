extends Node2D
# Swing from island to island. Left click throws the hook, Space jumps or lets go.
# With no key pressed the knight plays by himself.

const WORLD := "res://demo/assets/world/"
const GRAVITY := 1150.0
const START := Vector2(220, 392)     # near enough for a first throw at the island above, from the ground
const THROW_AT := 400.0     # the knight alone throws on the way up once the island is this near
const LAND_LEFT := Vector2(323, 392)      # the ledge of the first island: its edge, its top
const LAND_RIGHT := Vector2(1974, 382)    # and of the last one
const LOWEST := 572.0       # where his feet may hang: lower, the islands would leave the view

var _body: CharacterBody2D
var _hook: GrapplingHook2D
var _knight: Node2D
var _back: Sprite2D
var _cam: Camera2D
var _lift: AnimatableBody2D
var _aim: Node2D
var _shadow: Node2D
var _shadow_span := Vector2(-34, 34)     # from where to where there is ground under it
var _help: PanelContainer
var _anchors: Array[Node2D] = []
var _goal_x := 0.0
var _far: Array[Sprite2D] = []
var _clock := 0.0
var _auto := true
var _still := 0.0
var _way := 1.0
var _wait := 0.0
var _hang := 0.0
var _target: Node2D
var _was_down := false
var _was_jump := false
var _was_floor := true
var _look := Vector2.ZERO


func _ready() -> void:
	RenderingServer.set_default_clear_color(Color(0.36, 0.6, 0.9))
	var world: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(WORLD + "world.json"))
	_back = Sprite2D.new()
	_back.texture = load(WORLD + "backdrop.png")
	_back.z_index = -10
	add_child(_back)
	# islands far away that slide slower than the near ones: small, over the mountains and in their
	# blue, with nothing dark left in them, so nobody takes one for a place to hook
	var haze := ShaderMaterial.new()
	haze.shader = Shader.new()
	haze.shader.code = "shader_type canvas_item;\nvoid fragment() { COLOR.rgb = mix(COLOR.rgb, vec3(0.66, 0.78, 0.97), 0.72); }"
	for far: Array in [["b", 260, 262, 0.333], ["d", 620, 226, 0.25], ["c", 1010, 292, 0.25], ["d", 1330, 240, 0.333], ["a", 1660, 256, 0.25]]:
		var s := Sprite2D.new()
		s.texture = load(WORLD + far[0] + ".png")
		s.scale = Vector2.ONE * far[3]
		s.material = haze
		s.z_index = -8
		s.set_meta("at", Vector2(far[1], far[2]))
		_far.append(s)
		add_child(s)
	_solid(world, "start", Vector2(-20, 370))
	_solid(world, "goal", Vector2(1960, 360))
	_goal_x = 2050.0
	_anchors.append(_solid(world, "a", Vector2(420, 20)))
	_anchors.append(_solid(world, "c", Vector2(770, 0)))
	_lift = _solid(world, "beam", Vector2(1170, 110), AnimatableBody2D.new())
	_anchors.append(_lift)
	_anchors.append(_solid(world, "b", Vector2(1500, 30)))
	_anchors.append(_solid(world, "d", Vector2(1770, 20)))
	_shadow = Node2D.new()
	_shadow.draw.connect(func() -> void:
		_shadow.draw_set_transform(Vector2.ZERO, 0.0, Vector2(1.0, 0.16))
		if _shadow_span.y - _shadow_span.x > 4.0:
			_shadow.draw_colored_polygon(_oval(), Color(0.08, 0.06, 0.14, 0.42)))
	add_child(_shadow)
	_body = CharacterBody2D.new()
	_body.floor_snap_length = 6.0
	var shape := CollisionShape2D.new()
	var cap := CapsuleShape2D.new()
	cap.radius = 17.0
	cap.height = 120.0
	shape.shape = cap
	shape.position.y = -60.0
	_body.add_child(shape)
	_knight = preload("res://demo/knight.gd").new()
	_hook = GrapplingHook2D.new()
	_hook.reach = 420.0
	_hook.throw_speed = 1500.0
	_hook.pixel = true
	_hook.width = 6.0
	_hook.hook_size = 1.35
	_hook.position = _knight.hand
	# chips of what it bit: wood from the beam, rock from an island
	_hook.hooked.connect(func(at: Vector2, c: Object) -> void: _chips(at, 12, Color(0.6, 0.4, 0.25) if c == _lift else Color(0.45, 0.43, 0.53)))
	_body.add_child(_hook)
	_body.add_child(_knight)
	_body.position = START
	add_child(_body)
	_aim = Node2D.new()
	_aim.z_index = 5
	_aim.draw.connect(_draw_aim)
	add_child(_aim)
	_cam = Camera2D.new()
	_cam.position = Vector2(480, 270)
	add_child(_cam)
	_make_help()


func _solid(world: Dictionary, what: String, at: Vector2, body: CollisionObject2D = null) -> CollisionObject2D:
	if body == null:
		body = StaticBody2D.new()
	var s := Sprite2D.new()
	s.texture = load(WORLD + what + ".png")
	s.centered = false
	body.add_child(s)
	var poly := PackedVector2Array()
	for p: Array in world[what].poly:
		poly.append(Vector2(p[0], p[1]))
	var c := CollisionPolygon2D.new()
	c.polygon = poly
	body.add_child(c)
	body.position = at
	body.set_meta("size", Vector2(world[what].size[0], world[what].size[1]))
	add_child(body)
	return body


func _physics_process(delta: float) -> void:
	_clock += delta
	_lift.position.x = 1180.0 + sin(_clock * 0.9) * 70.0
	var steer := 0.0
	var climb := 0.0
	var jump := false
	if _auto:
		var plan := _pilot(delta)
		steer = plan.x
		jump = plan.y > 0.0
		climb = plan.z
	else:
		steer = float(_down(KEY_D, KEY_RIGHT)) - float(_down(KEY_A, KEY_LEFT))
		climb = float(_down(KEY_W, KEY_UP)) - float(_down(KEY_S, KEY_DOWN))

		var j := Input.is_physical_key_pressed(KEY_SPACE)
		jump = j and not _was_jump
		_was_jump = j
		_still += delta
		if steer != 0.0 or climb != 0.0 or jump or _hook.is_hooked():
			_still = 0.0
		if _still > 12.0:
			_auto = true
			_restart()
	var v := _body.velocity
	v.y += GRAVITY * delta
	if _hook.is_hooked() and not _body.is_on_floor():
		# a rope so long that he would hang under the view is taken in by itself
		var held := _hook.get_rope_points()[1]
		var low := held.y + _hook.global_position.distance_to(held) + _body.position.y - _hook.global_position.y - LOWEST
		climb = maxf(climb, clampf(low / 25.0, 0.0, 1.6) if low > 0.0 else clampf(low / 25.0, -1.0, 0.0))
	_hook.reel(climb * 190.0 * delta)
	if _hook.is_hooked() and not _body.is_on_floor():
		v.x += steer * 420.0 * delta
	elif _body.is_on_floor():
		v.x = move_toward(v.x, steer * 230.0, 1500.0 * delta)
	else:
		v.x = move_toward(v.x, steer * 330.0, 700.0 * delta) if steer != 0.0 else v.x
	if jump:
		if _hook.is_hooked():
			_hook.release()
			v = v * 1.06 + Vector2(0, -190)
			if absf(v.x) > 230.0:
				_knight.flip()
		elif _body.is_on_floor():
			v.y = -480.0
	v.x = clampf(v.x, -560.0, 560.0)
	_body.velocity = _hook.swing(v, delta)
	_body.move_and_slide()
	if _body.is_on_floor() and not _was_floor and v.y > 200.0:
		_chips(_body.position, 10, Color(0.6, 0.76, 0.42))
	_was_floor = _body.is_on_floor()
	if _body.position.y > 900.0:
		_restart()
	var rope := _hook.get_rope_points()
	var dir := (rope[1] - rope[0]).normalized() if rope.size() > 1 else Vector2.UP
	if _auto and not _body.is_on_floor():
		_knight.facing = _way     # playing alone he looks where he is going, also on the back swing
	elif _hook.is_flying() or (_hook.is_hooked() and _body.is_on_floor()):
		if absf(dir.x) > 0.15:
			_knight.facing = signf(dir.x)     # he looks where he throws
	elif absf(_body.velocity.x) > 25.0 and not (_hook.is_hooked() and absf(_body.velocity.x) < 140.0):
		_knight.facing = signf(_body.velocity.x)
	elif not _auto and _body.is_on_floor() and absf(_body.velocity.x) <= 25.0 and absf(get_global_mouse_position().x - _body.position.x) > 40.0:
		_knight.facing = signf(get_global_mouse_position().x - _body.position.x)     # standing still he looks at what the player aims at
	# the pose first: the rope then leaves the fist where the arm is drawn this tick
	_knight.pose(delta, _body.is_on_floor(), _hook.is_flying() or _hook.is_hooked(), _hook.is_hooked() and not _body.is_on_floor(), _body.velocity, dir)
	_knight.position = Vector2(_knight.hand.x * _knight.facing, _knight.hand.y)
	_hook.position = _knight.position + _knight.palm()
	_knight.position += _knight.turned()
	_place_shadow()


func _process(delta: float) -> void:
	var half := get_viewport_rect().size.x * 0.5
	var want := _body.position.x + clampf(_body.velocity.x * 0.35, -120.0, 120.0)
	want = clampf(want, half - 20.0, maxf(half - 20.0, 2520.0 - half))
	# down a little with him at the low point of a long rope, never so far that the islands leave by the top
	_cam.position.y = lerpf(_cam.position.y, 270.0 + clampf(_body.position.y - 465.0, 0.0, 75.0), 1.0 - exp(-7.0 * delta))
	_cam.position.x = lerpf(_cam.position.x, want, 1.0 - exp(-4.5 * delta))
	_back.scale = Vector2.ONE * maxf(1.0, (half * 2.0 + 260.0) / 1440.0)     # one picture pixel per game pixel, larger only in a very wide window
	_back.position = Vector2(_cam.position.x * 0.9 + 105.0, 300.0)
	for s in _far:
		var at: Vector2 = s.get_meta("at")
		s.position = at + Vector2(_cam.position.x * 0.55 - 200.0, sin(_clock * 0.5 + at.x) * 4.0)
	_aim.queue_redraw()


# by the place of the key, so that A D W S sit where they do on any keyboard layout
func _down(a: Key, b: Key) -> bool:
	return Input.is_physical_key_pressed(a) or Input.is_physical_key_pressed(b)


func _unhandled_input(event: InputEvent) -> void:
	var click := event as InputEventMouseButton
	var key := event as InputEventKey
	if (click and click.pressed) or (key and key.pressed and not key.echo):
		_auto = false
		_still = 0.0
	if event is InputEventMouseMotion and not _auto:
		_still = 0.0     # a player who takes his time to aim keeps the game
	if key and key.pressed and not key.echo and key.physical_keycode == KEY_R:
		_restart()
	if click and click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
		_throw(get_global_mouse_position())
	if click and click.pressed and click.button_index == MOUSE_BUTTON_RIGHT:
		_hook.release()


# he turns first, hand included, so the rope never starts behind his back
func _throw(to: Vector2) -> void:
	var side := signf(to.x - _body.position.x)
	if side != 0.0 and side != _knight.facing:
		_knight.facing = side
		_hook.position.x = -_hook.position.x
	_hook.fire(to)


func _restart() -> void:
	_hook.release()
	_hook.hide_return()
	_knight.facing = 1.0
	_body.position = START
	_body.velocity = Vector2.ZERO
	_way = 1.0
	_target = null
	_wait = 0.6


# x is the way to go, y above 0 a jump or a letting go, z the reel
func _pilot(delta: float) -> Vector3:
	var at := _body.position
	_wait -= delta
	if _body.is_on_floor() and not _hook.is_hooked():
		_target = null
		if _wait > 0.0:
			return Vector3.ZERO
		if (_way > 0.0 and at.x > _goal_x) or (_way < 0.0 and at.x < 150.0):
			_way = -_way
			_wait = 1.0
			return Vector3.ZERO
		var lip := at.x > 262.0 and at.x < 400.0 if _way > 0.0 else at.x < 2010.0 and at.x > 1900.0
		return Vector3(_way, 1.0 if lip else 0.0, 0.0)
	if _hook.is_hooked():
		var hook := _hook.get_rope_points()[1]   # the last corner, or the hook
		_hang += delta
		var past := (at.x - hook.x) * _way
		var speed := _body.velocity.x * _way
		if _more_after(hook.x):
			var rising := past > 100.0 and speed > 60.0 and _body.velocity.y < 40.0
			var spent := past > 45.0 and speed < 30.0
			return Vector3(_way, 1.0 if rising or spent or _hang > 2.4 else 0.0, 1.0 if at.y > 430.0 else -1.0 if _hook.global_position.distance_to(hook) < 130.0 else 0.0)
		# the last rope before the landing: he swings like a player, pushing the way he moves and never
		# letting rope out (a slack rope that goes tight eats the swing), and lets go the moment the
		# jump clears the ledge
		var go := (speed > 60.0 and _lands(at, _body.velocity * 1.06 + Vector2(0, -190))) or _hang > 9.0
		var push := signf(_body.velocity.x) if absf(_body.velocity.x) > 20.0 else _way
		return Vector3(push, 1.0 if go else 0.0, 1.0 if at.y > 430.0 else 0.0)
	if not _hook.is_flying():
		# throw again as soon as the next island is close enough for a short rope, on the way up too
		var next := _next_anchor()
		if next and next != _target:
			var size: Vector2 = next.get_meta("size")
			var to := next.position + Vector2(size.x * 0.5, size.y * 0.55)
			var found := _hook.look_for(to)
			# (the last island before the landing keeps the late throw: a long rope comes in under the ledge)
			var early := _more_after(to.x) and _hook.global_position.distance_to(to) < THROW_AT
			if not found.is_empty() and (_body.velocity.y > -200.0 or early):
				_target = next
				_hang = 0.0
				_hook.fire(to)
	# nothing left to hook: brake over the far side
	var over := at.x > _goal_x + 40.0 if _way > 0.0 else at.x < 210.0
	return Vector3(-_way if over else _way, 0.0, 0.0)


func _next_anchor() -> Node2D:
	var best: Node2D = null
	var near := INF
	for a in _anchors:
		var size: Vector2 = a.get_meta("size")
		var ahead := (a.position.x + size.x * 0.5 - _body.position.x) * _way
		if ahead > 40.0 and ahead < near and ahead < 380.0:
			near = ahead
			best = a
	return best


# is there another island to hook beyond the one at x, the way he goes
func _more_after(x: float) -> bool:
	for a in _anchors:
		var size: Vector2 = a.get_meta("size")
		if x > a.position.x - 10.0 and x < a.position.x + size.x + 10.0:
			continue
		if (a.position.x + size.x * 0.5 - x) * _way > 0.0:
			return true
	return false


# would a jump from here, at this speed, come down on the island ahead? The same air rules as the game.
func _lands(at: Vector2, v: Vector2) -> bool:
	var edge := LAND_LEFT.x if _way < 0.0 else LAND_RIGHT.x
	var top := LAND_LEFT.y if _way < 0.0 else LAND_RIGHT.y
	var dt := 1.0 / 60.0
	for i in 90:
		v.y += GRAVITY * dt
		v.x = clampf(move_toward(v.x, _way * 330.0, 700.0 * dt), -560.0, 560.0)
		at += v * dt
		var inside := (at.x - edge) * _way
		if inside > -20.0 and at.y > top - 8.0:
			return false
		if inside > 26.0:
			return true
	return false


func _place_shadow() -> void:
	var q := PhysicsRayQueryParameters2D.create(_body.position + Vector2(0, -20), _body.position + Vector2(0, 260), 1, [_body.get_rid()])
	var hit := get_world_2d().direct_space_state.intersect_ray(q)
	_shadow.visible = not hit.is_empty()
	if hit:
		_shadow.position = hit.position + Vector2(0, 2)
		_shadow.modulate.a = clampf(1.0 - (hit.position.y - _body.position.y) / 70.0, 0.0, 1.0)
		var span := Vector2.ZERO
		for side: float in [-1.0, 1.0]:
			for i in range(1, 18):
				q.from = hit.position + Vector2(side * i * 2.0, -12)
				q.to = q.from + Vector2(0, 26)
				if get_world_2d().direct_space_state.intersect_ray(q).is_empty():
					break
				if side < 0.0:
					span.x = -i * 2.0
				else:
					span.y = i * 2.0
		_shadow_span = span
		_shadow.queue_redraw()


# the shadow on the ground: only the part that has ground under it, an oval cut at the edge of a ledge
func _oval() -> PackedVector2Array:
	var oval := PackedVector2Array()
	for i in 32:
		var p := Vector2.from_angle(i * TAU / 32.0) * 34.0
		p.x = clampf(p.x, _shadow_span.x, _shadow_span.y)
		if oval.is_empty() or not oval[-1].is_equal_approx(p):
			oval.append(p)
	return oval


func _draw_aim() -> void:
	if _auto or _hook.is_hooked() or _hook.is_flying():
		return
	var hit := _hook.look_for(get_global_mouse_position())
	var from := _hook.global_position
	var to := (get_global_mouse_position() - from).normalized()
	var far: float = from.distance_to(hit.position) if hit else _hook.reach
	var d := 18.0
	while d < far - 8.0:
		if not hit:
			_aim.draw_circle(from + to * d, 2.6, Color(0.12, 0.1, 0.2, 0.45))
		_aim.draw_circle(from + to * d, 1.6, Color(1, 1, 1, 0.75))
		d += 14.0
	if not hit and get_global_mouse_position().distance_to(from) > 60.0:
		# nothing to bite within reach: a cross where the rope ends
		var end := from + to * far
		for line: Vector2 in [Vector2(6, 6), Vector2(6, -6)]:
			_aim.draw_line(end - line, end + line, Color(0.12, 0.1, 0.2, 0.7), 6.0)
		for line: Vector2 in [Vector2(6, 6), Vector2(6, -6)]:
			_aim.draw_line(end - line, end + line, Color(1.0, 0.62, 0.5), 3.0)
	if hit:
		_aim.draw_arc(hit.position, 9.0, 0.0, TAU, 24, Color(1.0, 0.86, 0.45), 2.5, true)


func _chips(at: Vector2, amount: int, tint: Color) -> void:
	var p := CPUParticles2D.new()
	p.position = at
	p.amount = amount
	p.one_shot = true
	p.explosiveness = 1.0
	p.lifetime = 0.55
	p.direction = Vector2.DOWN if at.y < 200.0 else Vector2.UP
	p.spread = 70.0
	p.initial_velocity_min = 50.0
	p.initial_velocity_max = 170.0
	p.gravity = Vector2(0, 620)
	p.scale_amount_min = 3.0
	p.scale_amount_max = 5.0
	p.color = tint
	p.emitting = true
	p.finished.connect(p.queue_free)
	add_child(p)


func _make_help() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	_help = PanelContainer.new()
	var box := StyleBoxFlat.new()
	box.bg_color = Color(0.05, 0.05, 0.1, 0.62)
	box.set_corner_radius_all(12)
	box.content_margin_left = 14.0
	box.content_margin_right = 14.0
	box.content_margin_top = 5.0
	box.content_margin_bottom = 6.0
	_help.add_theme_stylebox_override("panel", box)
	_help.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var text := Label.new()
	text.text = "Click: throw the hook    Space: jump, let go    A D: swing    W S: reel    R: restart"
	text.add_theme_font_size_override("font_size", 14)
	_help.add_child(text)
	# a row as wide as the view keeps the pill in the middle and just as wide as its text, whatever the font
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(_help)
	layer.add_child(row)
	row.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	row.grow_vertical = Control.GROW_DIRECTION_BEGIN
	row.offset_top = -12.0
	row.offset_bottom = -12.0
