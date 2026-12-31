@icon("icon.svg")
class_name GrapplingHook2D
extends Node2D
## A grappling hook for any 2D character. Add it under a CharacterBody2D, call
## [method fire] towards a point, and pass the velocity through [method swing] just before
## [code]move_and_slide()[/code]. The hook flies, bites the first surface it meets, holds the
## character, and the rope bends around the corners it touches.

## The hook has bitten a surface.
signal hooked(point: Vector2, collider: Object)
## The hook came back empty: nothing in reach, or a surface that cannot be hooked.
signal missed
## The rope is gone: let go by the game, or the surface that held the hook is no longer there.
signal released

@export_group("Hook")
## Longest throw, in pixels.
@export_range(50.0, 2000.0, 1.0, "or_greater") var reach := 520.0
## Speed of the hook in flight, in pixels per second.
@export_range(200.0, 6000.0, 10.0, "or_greater") var throw_speed := 2600.0
## Physics layers the hook bites and the rope bends around.
@export_flags_2d_physics var collision_mask := 1
## When set, only colliders in this group can be hooked. Other surfaces stop the hook.
@export var only_group := &""

@export_group("Rope")
## The rope never gets shorter than this.
@export_range(10.0, 400.0, 1.0) var shortest := 48.0
## Bend around corners. Off: the rope goes straight through them.
@export var wraps := true
## Pull felt when the rope goes tight. 1 stops at the rope's end, lower values stretch a little.
@export_range(0.05, 1.0, 0.01) var stiffness := 0.6

@export_group("Look")
@export_range(1.0, 20.0, 0.5) var width := 5.0
@export var color := Color(0.78, 0.6, 0.38)
@export var shade := Color(0.36, 0.22, 0.13)
@export var metal := Color(0.8, 0.85, 0.93)
## Size of the hook, over the one that fits the rope's width.
@export_range(0.25, 4.0, 0.05) var hook_size := 1.0
## A short spark where the hook bites. Black: none.
@export var spark := Color(1.0, 0.93, 0.62)
## The small holes drawn where the points of the hook have bitten, while it holds.
@export var crack := true
## Height of the rope's waves while the hook flies, in pixels. A wave is never taller than about an
## eighth of its length (16 px on a 300 px rope, 28 px on a 520 px one), so a short rope never zigzags.
@export_range(0.0, 30.0, 0.5) var wobble := 16.0
## Seconds the hook takes to come back to the hand after a miss or when the rope is let go. Only drawn:
## [method fire] can throw again at once. 0: it disappears on the spot.
@export_range(0.0, 1.0, 0.01) var return_time := 0.16
## For pixel art games: no smoothing, and the rope's points sit on whole pixels.
@export var pixel := false
## Draw the rope and the hook. Turn it off to draw your own from [method get_rope_points].
@export var draw_rope := true

enum { IDLE, FLYING, HOOKED }

const SKIN := 2.0          # the rope bends this far outside a corner

var _state := IDLE
var _tip := Vector2.ZERO       # the hook, in the world
var _dir := Vector2.RIGHT      # where the hook points
var _aim := Vector2.RIGHT
var _flown := 0.0
var _length := 0.0             # rope let out, corners included
var _pivots: Array[Dictionary] = []   # holds the hook first, then each corner
var _clear := Vector2.ZERO     # last hand position that saw the last pivot
var _shake := 0.0
var _bite := 0.0               # 1 when the hook bites, then fades: the spark
var _grip := Vector2.ZERO      # the way out of the bitten surface, in the axes of its body
var _grip_side := Vector2.ZERO # along that surface, in the same axes
var _under := PackedFloat32Array([0.0, 0.0])   # the surface under each side point, see _feel()
var _clock := 0.0
var _back := 0.0               # 1 when the hook starts back to the hand, 0 once it is there
var _back_from := Vector2.ZERO # where it was when it was let go, from the hand
var _skip: Array[RID] = []     # bodies the rays never see: the ones the hook sits under, and add_exception()
var _extra: Array[RID] = []
var _holder: CollisionObject2D
# For physics interpolation, see _shown(): the engine draws each node between the place it had
# when the last physics tick began and the one it has now, and no call returns the result. The
# hook keeps both for the few nodes it draws against: the ones from itself up to the canvas,
# and the ones of each surface the rope holds on to.
enum { NODE, SEEN, BEFORE, TICKED, TICKED_BEFORE, ASKED }
# instance id -> [the node, its own transform in the last frame drawn, when the last tick began, in
# the hook's turn of the last tick, in its turn of the tick before, the last frame that asked]
var _places := {}
var _seen_tick := -1       # the physics tick the last frame drawn came after
var _drawn := -1           # the last frame drawn
var _free := 0.0           # rope that hangs loose, at the last tick
var _free_before := 0.0    # and at the tick before


func _ready() -> void:
	set_physics_process(false)
	set_process(false)


func _enter_tree() -> void:
	# Godot 4.8: duplicate() of a scene stops at the first child with no name, and the copy loses its scripts
	if String(name).begins_with("@"):
		name = &"GrapplingHook2D"
	# the hero himself never stops his own hook, whatever nodes sit between him and it (a hand, a pivot)
	_holder = null
	_places.clear()     # back in the tree, maybe somewhere else: nothing is drawn from the old place
	_skip.assign(_extra)
	var n := get_parent()
	while n:
		if n is CollisionObject2D:
			_skip.append((n as CollisionObject2D).get_rid())
			if _holder == null:
				_holder = n
		n = n.get_parent()


## The hook and the rope go through [param body] from now on: a shield or a weapon the hero carries.
func add_exception(body: CollisionObject2D) -> void:
	_extra.append(body.get_rid())
	_skip.append(body.get_rid())


## Throws the hook towards [param target], a point in the world. Lets go of the last one first.
func fire(target: Vector2) -> void:
	if _state != IDLE:
		release()
	var to := target - global_position
	_aim = to.normalized() if to.length() > 0.01 else Vector2.UP
	_dir = _aim
	_tip = global_position
	_clear = global_position
	_flown = 0.0
	_bite = 0.0
	_shake = 1.0
	_clock = 0.0
	_back = 0.0
	_state = FLYING
	_places.clear()
	_seen_tick = Engine.get_physics_frames()
	_free = 0.0
	_free_before = 0.0
	set_physics_process(true)
	set_process(true)


## Lets go of the rope.
func release() -> void:
	if _state == IDLE:
		return
	_stop()
	released.emit()


# no rope any more for the game; the hook is still drawn on its way back to the hand
func _stop() -> void:
	_state = IDLE
	_pivots.clear()
	_places.clear()
	_shake = 0.0
	_bite = 0.0
	_back_from = _tip - global_position
	_back = 1.0 if return_time > 0.0 and _back_from.length() > 1.0 else 0.0
	set_physics_process(false)
	set_process(_back > 0.0)
	queue_redraw()


## Drops the hook that is on its way back to the hand: call it when the character is teleported.
func hide_return() -> void:
	_back = 0.0
	queue_redraw()


## Shortens the rope (positive) or lets it out (negative), in pixels.
func reel(pixels: float) -> void:
	if _state != HOOKED:
		return
	if not _alive():
		release()
		return
	# never the wrong way: a rope already past a limit stays where it is
	var low := _bent() + shortest
	_length = clampf(_length - pixels, minf(_length, low), maxf(_length, maxf(reach, low)))


func is_hooked() -> bool:
	return _state == HOOKED


func is_flying() -> bool:
	return _state == FLYING


## Where the hook is in the world.
func get_hook_position() -> Vector2:
	return _tip


## The rope in the world, from the hand to the hook, corners included.
func get_rope_points() -> PackedVector2Array:
	var pts := PackedVector2Array([global_position])
	if _state == HOOKED:
		if not _alive():
			return pts
		for i in range(_pivots.size() - 1, -1, -1):
			pts.append(_at(_pivots[i]))
	elif _state == FLYING:
		pts.append(_tip)
	return pts


## The first thing the hook would bite on the way to [param target]:
## [code]{}[/code] when nothing is in reach, else [code]position[/code] and [code]collider[/code].
func look_for(target: Vector2) -> Dictionary:
	var to := (target - global_position).normalized() * reach
	var hit := _ray(global_position, global_position + to)
	if hit.is_empty() or not _bites(hit.collider):
		return {}
	return {"position": hit.position, "collider": hit.collider}


## Give it the character's velocity after gravity and input, use what it returns.
func swing(velocity: Vector2, delta: float) -> Vector2:
	if _state != HOOKED or delta <= 0.0:
		return velocity
	if not _alive():
		release()
		return velocity
	var pivot := _at(_pivots[-1])
	var to := pivot - global_position
	var dist := to.length()
	var room := maxf(_length - _bent(), 1.0)
	if dist < 0.01:
		return velocity
	var next := (global_position + velocity * delta).distance_to(pivot)
	if next <= room:
		return velocity
	var n := to / dist
	# take off the part that runs away from the pivot, then close what is left of the gap
	var out := velocity.dot(-n)
	if out > 0.0:
		velocity += n * out
	var over := maxf((global_position + velocity * delta).distance_to(pivot) - room, 0.0)
	return velocity + n * minf(over * stiffness / delta, 1400.0)


func _physics_process(delta: float) -> void:
	for place: Array in _places.values():
		if is_instance_valid(place[NODE]):
			place[TICKED_BEFORE] = place[TICKED]
			place[TICKED] = (place[NODE] as CanvasItem).get_transform()
	match _state:
		FLYING:
			_fly(delta)
		HOOKED:
			_hold()
	if _state == HOOKED and not _pivots.is_empty():
		_free_before = _free
		_free = maxf(_length - _bent() - global_position.distance_to(_at(_pivots[-1])), 0.0)


func _fly(delta: float) -> void:
	var step := minf(throw_speed * delta, reach - _flown)
	var hit := {}
	if _flown == 0.0 and _holder and _holder.global_position.distance_to(_tip) > 1.0:
		# a hand that pokes into a wall: what stands between the body and the hand stops the hook there
		hit = _ray(_holder.global_position, _tip)
	if hit.is_empty():
		hit = _ray(_tip, _tip + _aim * (step + SKIN))
	if hit.is_empty():
		_tip += _aim * step
		_flown += step
		if _flown >= reach - 0.01:
			_stop()
			missed.emit()
		return
	_tip = hit.position
	if not _bites(hit.collider):
		_stop()
		missed.emit()
		return
	_state = HOOKED
	_bite = 1.0
	var bitten := hit.collider as Node2D
	_grip = bitten.global_transform.affine_inverse().basis_xform(hit.normal) if bitten else (hit.normal as Vector2)
	var along := (hit.normal as Vector2).orthogonal()
	_grip_side = bitten.global_transform.affine_inverse().basis_xform(along) if bitten else along
	_feel(hit.position, hit.normal, along)
	_pivots.assign([_pin(hit.collider, hit.position + hit.normal * SKIN, 0.0, hit.position - hit.normal * SKIN)])
	_length = maxf(global_position.distance_to(_tip), shortest)
	hooked.emit(_tip, hit.collider)


# What each side point of the hook finds under it. A surface is rarely flat: the rock may lie a
# little higher or lower there, and past a corner or beside a narrow post there is nothing at all.
# Kept as a height along the way out of the bite, INF for nothing; the first is the one along `along`.
func _feel(at: Vector2, out: Vector2, along: Vector2) -> void:
	var s := width * 1.25 * hook_size
	for i in 2:
		var from := at + along * s * 1.87 * (1.0 - i * 2.0) + out * s * 0.45
		var q := PhysicsRayQueryParameters2D.create(from, from - out * (s * 0.9 + 1.0), collision_mask, _skip)
		q.hit_from_inside = true
		var found := get_world_2d().direct_space_state.intersect_ray(q)
		if found.is_empty():
			_under[i] = INF
		elif (found.normal as Vector2) == Vector2.ZERO:
			_under[i] = s * 0.45     # the look starts inside the rock: it stands at least this high
		else:
			_under[i] = ((found.position as Vector2) - at).dot(out)


func _hold() -> void:
	if not _alive(true):
		release()
		return
	_tip = _at(_pivots[0])
	if not wraps:
		return
	# a corner is left behind when the rope has turned back past it
	while _pivots.size() > 1:
		var last: Dictionary = _pivots[-1]
		var corner := _at(last)
		var turn := (corner - _at(_pivots[-2])).cross(global_position - corner)
		if signf(turn) == signf(last.side) or absf(turn) < 0.001:
			break
		_pivots.pop_back()
	var pivot := _at(_pivots[-1])
	var hit := _ray(pivot, global_position)
	if hit.is_empty() or not (hit.collider is Node2D):
		_clear = global_position
		return
	# the rope crosses something: the corner is between the last clear line and this one
	var free := _clear
	var blocked := global_position
	for i in 12:
		var mid := free.lerp(blocked, 0.5)
		var h := _ray(pivot, mid)
		if h.is_empty():
			free = mid
		else:
			blocked = mid
			hit = h
	var along := (free - pivot).normalized()
	var at: Vector2 = pivot + along * (hit.position as Vector2 - pivot).dot(along)
	at += (at - (hit.position as Vector2)).normalized() * SKIN if at.distance_to(hit.position) > 0.01 else hit.normal * SKIN
	if at.distance_to(pivot) < SKIN * 2.0 or _pivots.size() > 24:
		return
	var side := (at - pivot).cross(global_position - at)
	if absf(side) < 0.001:
		return
	_pivots.append(_pin(hit.collider, at, side, hit.position - hit.normal * SKIN))
	_clear = free


# length of the rope between the hook and the last corner
func _bent() -> float:
	var sum := 0.0
	for i in _pivots.size() - 1:
		sum += _at(_pivots[i]).distance_to(_at(_pivots[i + 1]))
	return sum


# a point that follows the thing it is stuck to; inside is a point just under its surface
func _pin(body: Object, at: Vector2, side: float, inside: Vector2) -> Dictionary:
	var node := body as Node2D
	var cell := Vector2i.ZERO
	if node is TileMapLayer:
		cell = (node as TileMapLayer).local_to_map(node.to_local(inside))
	return {"body": body, "local": node.global_transform.affine_inverse() * at, "side": side, "cell": cell}


# false when the hook's surface is gone. A corner whose body is gone is forgotten, the rope goes on.
# deep also looks at surfaces that are still there but hold nothing (once a tick is enough).
func _alive(deep := false) -> bool:
	for i in range(_pivots.size() - 1, -1, -1):
		var b = _pivots[i].body
		var here: bool = is_instance_valid(b) and (b as Node).is_inside_tree()
		if here and deep:
			here = not _empty(b, _pivots[i].cell)
		if here:
			continue
		if i == 0:
			return false
		_pivots.remove_at(i)
	return true


# a body with its layer or every shape turned off, an erased tile
func _empty(b: Node, cell: Vector2i) -> bool:
	if b is CollisionObject2D:
		var co := b as CollisionObject2D
		if co.collision_layer & collision_mask == 0:
			return true
		var owners := co.get_shape_owners()
		for id in owners:
			if not co.is_shape_owner_disabled(id):
				return false
		return not owners.is_empty()
	if b is TileMapLayer:
		var t := b as TileMapLayer
		return not t.enabled or not t.collision_enabled or t.get_cell_source_id(cell) == -1
	return false


func _at(p: Dictionary) -> Vector2:
	return (p.body as Node2D).global_transform * (p.local as Vector2)


func _bites(body: Object) -> bool:
	return body is Node2D and (only_group == &"" or (body as Node).is_in_group(only_group))


func _ray(from: Vector2, to: Vector2) -> Dictionary:
	var q := PhysicsRayQueryParameters2D.create(from, to, collision_mask, _skip)
	return get_world_2d().direct_space_state.intersect_ray(q)


# Where the engine draws this node in this frame. With physics interpolation on, a frame that falls
# between two physics ticks shows the node part of the way from its place before the tick to its
# place after it. The rope and the hook are given in the world: set against that same place, the
# rope stays in the hand and the hook stays still in the wall.
# Where the engine draws a node this frame, in the world. With physics interpolation on, that is
# between two physics ticks, worked out node by node up the tree as the engine does it; without
# it, the node's own place. Call _roll() once in the frame first.
func _shown(node: CanvasItem) -> Transform2D:
	if not get_tree().physics_interpolation:
		return node.get_global_transform()
	var out := Transform2D.IDENTITY
	var item := node
	while item:
		out = _shown_local(item) * out
		if item.top_level:
			break
		item = item.get_parent() as CanvasItem
	return out


func _shown_local(item: CanvasItem) -> Transform2D:
	var now := item.get_transform()
	if not item.is_physics_interpolated_and_enabled():
		return now
	var id := item.get_instance_id()
	if not _places.has(id):
		_places[id] = [item, now, now, now, now, 0]     # first asked: drawn where it is until the next tick
	var place: Array = _places[id]
	var before: Transform2D = place[BEFORE]
	place[SEEN] = now
	place[ASKED] = Engine.get_process_frames()
	var f := Engine.get_physics_interpolation_fraction()
	if signf(before.determinant()) != signf(now.determinant()):
		# a flip (scale.x = -1 to face the other way): the engine keeps the new axes and moves the origin only
		return Transform2D(now.x, now.y, before.origin.lerp(now.origin, f))
	return before.interpolate_with(now, f)


# Once a frame, before _shown() is asked: where each node was when the last tick began.
func _roll() -> void:
	var frame := Engine.get_process_frames()
	if frame == _drawn:
		return
	var tick := Engine.get_physics_frames()
	for id: int in _places.keys():
		var place: Array = _places[id]
		if not is_instance_valid(place[NODE]) or place[ASKED] < _drawn:
			_places.erase(id)     # gone, or no longer drawn against: it starts again when it is asked
		elif tick != _seen_tick:
			# the first frame after a tick: the frame before it saw the node where that tick found it.
			# When frames are rarer than ticks, the hook's own turn in the tick before stands in for it.
			place[BEFORE] = place[SEEN] if tick == _seen_tick + 1 else place[TICKED_BEFORE]
	_seen_tick = tick
	_drawn = frame


# where a point of the rope held by a surface is drawn: on that surface as the engine shows it
func _at_shown(p: Dictionary) -> Vector2:
	return _shown(p.body as CanvasItem) * (p.local as Vector2)


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESET_PHYSICS_INTERPOLATION:
		# a teleport: reset_physics_interpolation() on the hero reaches every node under him, and
		# the engine then draws them from the place of this moment
		_places.clear()
		if _state != IDLE and is_inside_tree():
			_shown(self)
	elif what == NOTIFICATION_PAUSED or what == NOTIFICATION_DISABLED:
		# no frame is drawn while the hook does not run, and the engine goes on to the place of the
		# last tick: the last drawing is made against that place, not one between two ticks
		_places.clear()
		queue_redraw()


func _process(delta: float) -> void:
	_clock += delta
	if _state == HOOKED:
		_shake = maxf(_shake - delta * 4.0, 0.0)
		_bite = maxf(_bite - delta * 5.0, 0.0)
	elif _state == IDLE:
		_back = maxf(_back - delta / maxf(return_time, 0.001), 0.0)
		if _back <= 0.0:
			set_process(false)
	queue_redraw()


# What a frame draws: the place of the node to draw against, then the points of the rope from the
# hand to the hook. With physics interpolation on, the hand and each surface are where the engine
# shows them this frame; without it, where they are.
func _frame() -> Array:
	_roll()
	var shown := _shown(self)
	var pts := get_rope_points()
	if _state == IDLE and _back > 0.0:
		pts.append(shown.origin + _back_from * _back)     # evenly, as fast as a hand pulls
	if pts.size() >= 2:
		pts[0] = shown.origin
		if _state == HOOKED and get_tree().physics_interpolation:
			# a surface that moves is drawn between two ticks too: each point goes where its surface is shown
			for i in _pivots.size():
				pts[pts.size() - 1 - i] = _at_shown(_pivots[i])
	return [shown, pts]


func _draw() -> void:
	if not draw_rope or (_state == IDLE and _back <= 0.0):
		return
	var frame := _frame()
	var shown: Transform2D = frame[0]
	if is_zero_approx(shown.determinant()):
		return     # a hand scaled to nothing: no rope to see, and no space to draw it in
	draw_set_transform_matrix(shown.affine_inverse())
	var pts: PackedVector2Array = frame[1]
	if pts.size() < 2:
		return
	var tip := pts[-1]
	var size := width * 1.25 * hook_size
	var out := _grip_normal()
	if out != Vector2.ZERO:
		# the rope starts at the ring, a little way off the surface: a corner close to the bite may not touch it
		for i in range(1, _pivots.size()):
			var next := pts[-3]
			var ring_at := tip + out.rotated(_turn(out.angle_to(next - tip))) * size * 3.1
			if signf((pts[-2] - ring_at).cross(next - pts[-2])) == signf(_pivots[i].side):
				break
			pts.remove_at(pts.size() - 2)
	var line := PackedVector2Array()
	var last := 0     # where the last stretch of the rope starts in line
	for i in pts.size() - 1:
		last = line.size()
		line.append_array(_stretch(pts[i], pts[i + 1], i == 0, i == pts.size() - 2))
	line.append(pts[-1])
	# the hook: in flight it points the way it flies; once it has bitten it sits square on the
	# surface, its three points inside, and leans a little towards the rope that pulls it. A rope that
	# runs off along the surface turns the ring after it, or it would cross the points
	var pull := tip - line[maxi(line.size() - 3, 0)]
	if out != Vector2.ZERO:
		var lean := -out + (pull.normalized() * 0.25 if pull.length() > 0.5 else Vector2.ZERO)
		var turn := _turn((-out).angle_to(pull)) if pull.length() > 0.5 else 0.0
		_dir = _dir.slerp(lean.normalized().rotated(turn), 0.35).normalized()
		_dir = (-out).rotated(clampf((-out).angle_to(_dir), -0.14 - absf(turn), 0.14 + absf(turn)))     # a rope that hangs down never pulls a point out of the surface
	elif _state == FLYING:
		_dir = _aim     # the way it flies, wherever the hand has gone since the throw
	elif _state == IDLE:
		_dir = _back_from.normalized()     # pulled back by its ring
	elif pull.length() > 0.5:
		_dir = _dir.slerp(pull.normalized(), 0.35).normalized()
	# the end of the rope sits SKIN outside the surface: the hub is placed from the surface itself
	var hub := tip - out * SKIN - _dir * size * 0.7 if out != Vector2.ZERO else tip - _dir * size * 1.15
	var ring := hub - _dir * size * 2.4
	if _state != HOOKED:
		# just thrown or nearly back, the hook is longer than the way it has flown: it leaves the hand ring first
		var lack := maxf(size * 3.55 - (tip - pts[0]).dot(_dir), 0.0)
		hub += _dir * lack
		ring += _dir * lack
	# the rope ends at the ring, not at the point of the hook: its last stretch is drawn towards the ring
	var count := maxf(line.size() - 1 - last, 1.0)
	for k in range(last, line.size()):
		line[k] += (ring - tip) * ((k - last) / count)
		if pixel:
			line[k] = line[k].round()
	line[-1] = ring.round() if pixel else ring
	draw_polyline(line, shade, width + 2.0, not pixel)
	draw_polyline(line, color, width - 0.5, not pixel)
	# the twist of the strands
	var run := 0.0
	for i in line.size() - 1:
		var a := line[i]
		var b := line[i + 1]
		var d := (b - a).normalized()
		var len := a.distance_to(b)
		var s := fposmod(-run, 7.0)
		while s < len:
			var c := a + d * s
			var o := d.orthogonal() * width * 0.36
			draw_line(c - o - d * 1.6, c + o + d * 1.6, shade, 1.2, not pixel)
			s += 7.0
		run += len
	for i in range(1, pts.size() - 1):
		draw_circle(pts[i], width * 0.6, shade)
	_draw_hook(hub, _dir, tip - out * (SKIN + 0.5), out)
	if _bite > 0.0 and spark != Color.BLACK:
		var grow := 1.0 - _bite
		for k in 7:
			var ray := Vector2.from_angle(k * TAU / 7.0 + 0.4)
			var c := Color(spark, _bite)
			draw_line(tip + ray * width * (1.2 + grow * 3.6), tip + ray * width * (2.0 + grow * 6.5), c, maxf(width * 0.4, 1.5), not pixel)


# How far the hook turns about its tip after a rope that leaves at the angle `off` from the way out of
# the surface: not at all up to 70 degrees, 60 at most.
func _turn(off: float) -> float:
	return signf(off) * clampf(absf(off) - 1.2, 0.0, 1.05)


# One stretch of the rope, from a up to b (b left out): the bend of a slack rope on the first
# stretch, and the wave that runs along it after a throw. A long stretch carries about two waves
# and a half; a short one keeps waves 110 px long instead of packing them in, and the wave never
# leans more than about 40 degrees, so a short rope ripples where it used to zigzag.
func _stretch(a: Vector2, b: Vector2, first: bool, final: bool) -> PackedVector2Array:
	var line := PackedVector2Array()
	var span := a.distance_to(b)
	var n := (b - a).orthogonal().normalized()
	var sag := _slack(span) if first else 0.0
	var steps := maxi(int((span + sag * 2.0) / 6.0), 1)     # by the length of the curve: a short slack rope keeps its bend
	var room := maxf(span - (width * 1.25 * hook_size * 3.55 if final else 0.0), 0.0)     # the last stretch loses the length of the hook
	var wave_length := maxf(span * TAU / 15.0, 110.0)
	var wave := minf(wobble * _shake * clampf(room / 120.0, 0.0, 1.0), 0.13 * minf(wave_length, room))
	for k in steps:
		var t := float(k) / steps
		var arc := sin(t * PI)
		var p := a.lerp(b, t)
		p += n * sin(t * span / wave_length * TAU - _clock * 38.0) * wave * arc
		p.y += sag * arc
		if pixel:
			p = p.round()
		line.append(p)
	return line


# the way out of the surface the hook has bitten, in the world; zero while it flies
func _grip_normal() -> Vector2:
	if _state != HOOKED or _pivots.is_empty():
		return Vector2.ZERO
	var held: Variant = _pivots[0]["body"]
	if not is_instance_valid(held) or not held is Node2D:
		return Vector2.ZERO
	return _shown(held as Node2D).basis_xform(_grip).normalized()     # the surface as it is drawn (only asked while drawing)


# the height of the surface under the side point that lies along `way`, from _feel()
func _under_side(way: Vector2) -> float:
	if _state != HOOKED or _pivots.is_empty():
		return 0.0
	var held: Variant = _pivots[0]["body"]
	var first := _grip_side
	if is_instance_valid(held) and held is Node2D:
		first = _shown(held as Node2D).basis_xform(_grip_side)
	return _under[0] if way.dot(first) > 0.0 else _under[1]


# how far the free part hangs when the rope is longer than the way it covers; span is the way
# from the hand to the first point the rope holds, as it is drawn
func _slack(span: float) -> float:
	if _state != HOOKED:
		return 0.0
	var free := maxf(_length - _bent() - global_position.distance_to(_at(_pivots[-1])), 0.0)
	if get_tree().physics_interpolation:
		# between two ticks the loose rope goes from the tick before to this one, as the hand does
		# (also under a hand set to Off: the hero above it still moves between two ticks)
		free = lerpf(_free_before, _free, Engine.get_physics_interpolation_fraction())
	return sqrt(free * span * 0.375) if free > 0.5 else 0.0


# the part of a line that is outside the bitten surface (through o, out pointing away from it)
func _outside(points: PackedVector2Array, o: Vector2, out: Vector2) -> PackedVector2Array:
	if out == Vector2.ZERO:
		return points
	var kept := PackedVector2Array()
	for i in points.size():
		var here := (points[i] - o).dot(out)
		if i > 0:
			var before := (points[i - 1] - o).dot(out)
			if (here < 0.0) != (before < 0.0):
				kept.append(points[i - 1].lerp(points[i], before / (before - here)))
		if here >= 0.0:
			kept.append(points[i])
	return kept


# A claw with three points: a shank from the ring to the hub, its point straight ahead, and an arm
# on each side that swings out and comes back forward. hub is where they meet, d the way it points;
# what lies inside the bitten surface is not drawn. Each side point meets the surface where _feel()
# found it, and stays whole where it found nothing.
func _draw_hook(hub: Vector2, d: Vector2, o: Vector2, out: Vector2) -> void:
	var n := d.orthogonal()
	var s := width * 1.25 * hook_size
	var w := s * 0.62
	var dark := metal.darkened(0.78)
	var lit := metal.lightened(0.6)
	var dim := metal.darkened(0.34)
	var ring := hub - d * s * 2.4
	# the light comes from the upper left: that side of each part gets the pale line
	var sun := n if n.dot(Vector2(-0.6, -0.8)) > 0.0 else -n
	var full: Array[PackedVector2Array] = [PackedVector2Array([ring, hub + d * s * 1.15])]
	var under: Array[float] = [0.0]     # the surface under each part, as a height along out; INF: nothing
	for side: float in [-1.0, 1.0]:
		var arm := PackedVector2Array()
		for k in 11:
			var t := k / 10.0
			arm.append(hub + n * side * s * 1.9 * sin(t * PI * 0.5) + d * s * (1.15 * t * t - 0.55 * sin(t * PI)))
		full.append(arm)
		under.append(_under_side(n * side))
	var parts: Array[PackedVector2Array] = []
	var whole: Array[bool] = []
	for i in full.size():
		var line := full[i]
		if out == Vector2.ZERO or is_inf(under[i]):
			whole.append(true)
			parts.append(line)
		else:
			whole.append((line[-1] - o).dot(out) >= under[i])
			parts.append(_outside(line, o + out * under[i], out))
	# the hole each point has made
	if crack and out != Vector2.ZERO:
		for i in parts.size():
			var part := parts[i]
			if whole[i] or part.size() < 2:
				continue
			var into := (part[-1] - part[-2]).normalized()
			var along := out.orthogonal() * s * 0.42
			draw_colored_polygon(PackedVector2Array([part[-1] - along, part[-1] + into * s * 0.75, part[-1] + along]), Color(0.07, 0.06, 0.1, 0.85))
	# a dark edge under the metal, so the hook reads on a pale sky as well as on rock
	for pass_i in 2:
		var c := dark if pass_i == 0 else metal
		var grow := 3.0 if pass_i == 0 else 0.0
		for i in parts.size():
			var part := parts[i]
			if part.size() < 2:
				continue
			draw_polyline(part, c, w + grow, not pixel)
			var back := part[-1] - part[-2]
			if whole[i] and back.length() > 0.01:
				# in the air each point ends sharp, and stops at the surface when it is near one
				back = back.normalized()
				var sharp := w * 1.3 + grow * 0.6
				if out != Vector2.ZERO and not is_inf(under[i]) and back.dot(out) < -0.001:
					sharp = minf(sharp, maxf((part[-1] - o).dot(out) - under[i], 0.0) / -back.dot(out))
				var half := back.orthogonal() * (w + grow) * 0.5
				if sharp > 0.5:     # a point that ends on the surface itself has no room for one
					draw_colored_polygon(PackedVector2Array([part[-1] - half, part[-1] + back * sharp, part[-1] + half]), c)
		draw_circle(hub, w * 0.8 + grow * 0.5, c)
	# three values of steel: the metal, a pale line on the side of the light, a shaded line on the other
	var thin := maxf(w * 0.24, 1.0)
	for part in parts:
		if part.size() < 2:
			continue
		var pale := PackedVector2Array()
		var low := PackedVector2Array()
		for at in part:
			pale.append(at + sun * w * 0.26)
			low.append(at - sun * w * 0.26)
		draw_polyline(low, dim, thin, not pixel)
		draw_polyline(pale, lit, thin, not pixel)
	draw_circle(ring, w + 1.5, dark)
	draw_circle(ring, w, metal)
	draw_arc(ring, w * 0.72, sun.angle() + PI - 0.9, sun.angle() + PI + 0.9, 8, dim, thin, not pixel)
	draw_arc(ring, w * 0.72, sun.angle() - 0.9, sun.angle() + 0.9, 8, lit, thin, not pixel)
	draw_circle(ring, w * 0.45, dark)
