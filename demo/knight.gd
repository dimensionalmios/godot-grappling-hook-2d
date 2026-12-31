extends Node2D
# The knight in five parts (cape, arm, two legs, body), posed by code. The origin is his raised
# hand, so he hangs from the rope by it.

const DIR := "res://demo/assets/knight/"
const CAPE := """shader_type canvas_item;
uniform float bend = 0.0;
uniform float lift = 0.0;
uniform float clock = 0.0;
void fragment() {
	vec2 size = 1.0 / TEXTURE_PIXEL_SIZE;
	float down = clamp((UV.y * size.y - 40.0) / 100.0, 0.0, 1.0);
	float push = bend * down * down + sin(clock * 5.0 - down * 4.0) * 2.2 * down;
	vec2 uv = UV;
	uv.y = (UV.y * size.y - 40.0) / max(1.0 - lift * down, 0.4) / size.y + 40.0 / size.y;
	uv.x += round(push) / size.x;
	vec4 c = texture(TEXTURE, uv);
	COLOR = (uv.x < 0.0 || uv.x > 1.0 || uv.y > 1.0) ? vec4(0.0) : c;
}"""

var hand := Vector2(8, -138)     # from the feet, when he faces right
var facing := 1.0
var _parts := {}
var _shoulder := Vector2.ZERO   # from the raised hand
var _mat := ShaderMaterial.new()
var _walk := 0.0
var _tilt := 0.0
var _arm := PI * 0.86
var _legs := 0.0
var _bend := 0.0
var _lift := 0.0
var _clock := 0.0
var _flip := 0.0


func _ready() -> void:
	var info: Dictionary = JSON.parse_string(FileAccess.get_file_as_string(DIR + "parts.json"))
	var arm_info: Dictionary = info.parts.arm
	var shoulder := Vector2(arm_info.at[0] + arm_info.joint[0], arm_info.at[1] + arm_info.joint[1])
	var palm := shoulder + Vector2(info.hand_from_shoulder[0], info.hand_from_shoulder[1])
	_shoulder = shoulder - palm
	for part: String in ["cape", "arm", "leg_far", "leg_near", "body"]:
		var d: Dictionary = info.parts[part]
		var s := Sprite2D.new()
		s.texture = load(DIR + part + ".png")
		s.centered = false
		s.offset = -Vector2(d.joint[0], d.joint[1])
		s.position = Vector2(d.at[0] + d.joint[0], d.at[1] + d.joint[1]) - palm
		_parts[part] = s
		add_child(s)
	# room around the cape for the wind to push it
	var img: Image = (_parts.cape.texture as Texture2D).get_image()
	img.convert(Image.FORMAT_RGBA8)
	var wide := Image.create(img.get_width() + 120, img.get_height() + 60, false, Image.FORMAT_RGBA8)
	wide.blit_rect(img, Rect2i(Vector2i.ZERO, img.get_size()), Vector2i(90, 40))
	_parts.cape.texture = ImageTexture.create_from_image(wide)
	_parts.cape.offset -= Vector2(90, 40)
	var sh := Shader.new()
	sh.code = CAPE
	_mat.shader = sh
	_parts.cape.material = _mat


# where the fist is, in the hero, whatever the arm does
func palm() -> Vector2:
	return ((_shoulder - _shoulder.rotated(_arm)) * Vector2(facing, 1.0)).rotated(_tilt)


# a somersault, once
func flip() -> void:
	_flip = TAU


# the way his hand moves when he turns around his belt
func turned() -> Vector2:
	var belt := Vector2(-8.0 * facing, 72.0)
	return belt - belt.rotated(-_flip * facing)


# on_floor, hanging, the speed, and the way the rope leaves the hand
func pose(delta: float, on_floor: bool, busy: bool, hanging: bool, velocity: Vector2, rope: Vector2) -> void:
	_clock += delta
	var k := 1.0 - exp(-12.0 * delta)
	scale.x = facing
	var speed := velocity.x * facing
	var tilt := 0.0
	if hanging:
		tilt = clampf(rope.angle_to(Vector2.UP) * -0.75, -0.9, 0.9)
	elif not on_floor:
		tilt = clampf(velocity.x * 0.0005, -0.25, 0.25)
	if hanging or on_floor or busy:
		_flip = 0.0
	_flip = maxf(_flip - delta * 11.0, 0.0)
	_tilt = lerp_angle(_tilt, tilt, k)
	rotation = _tilt - _flip * facing
	var arm := 0.0 if hanging else (rope * Vector2(facing, 1.0)).angle() + PI / 2.0 if busy else PI * 0.86
	_arm = lerp_angle(_arm, arm, 1.0 - exp(-22.0 * delta))
	_parts.arm.rotation = _arm
	var near := 0.0
	var far := 0.0
	if on_floor and absf(velocity.x) > 12.0:
		_walk += absf(velocity.x) * delta * 0.045
		near = sin(_walk) * 0.42
		far = -near
		_parts.body.position.y = _parts.body.get_meta("y", _parts.body.position.y) + roundf(absf(cos(_walk)) * 2.0)
	else:
		_walk = 0.0
	if not _parts.body.has_meta("y"):
		_parts.body.set_meta("y", _parts.body.position.y)
	if not on_floor:
		_legs = lerpf(_legs, clampf(speed * 0.0011, -0.5, 0.6), k)
		# the legs open on the way down, tuck in at the end of the swing and in a somersault
		var open := clampf(velocity.length() / 480.0, 0.0, 1.0)
		near = _legs + lerpf(-0.15, 0.42, open)
		far = _legs - lerpf(0.55, 0.2, open)
		if _flip > 0.0:
			near = -0.75
			far = -0.95
	else:
		_legs = 0.0
	_parts.leg_near.rotation = lerp_angle(_parts.leg_near.rotation, near, k * 1.2)
	_parts.leg_far.rotation = lerp_angle(_parts.leg_far.rotation, far, k * 1.2)
	_bend = lerpf(_bend, clampf(speed * 0.13, -14.0, 62.0), 1.0 - exp(-7.0 * delta))
	_lift = lerpf(_lift, clampf(absf(velocity.x) * 0.0007 + maxf(velocity.y, 0.0) * 0.0009, 0.0, 0.45), 1.0 - exp(-7.0 * delta))
	_mat.set_shader_parameter("bend", _bend)
	_mat.set_shader_parameter("lift", _lift)
	_mat.set_shader_parameter("clock", _clock)
