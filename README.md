# Grappling Hook 2D (free) - Godot 4

![A knight throws a hook, swings and flies from rock to rock](media/promo.gif)

A grappling hook for any `CharacterBody2D`. Throw it at a point, it bites the first surface it meets,
your character swings from it, and the rope bends around the corners it touches. One node, plain
GDScript, two lines in your movement code.
Made by Dimension Almios, MIT licence.

## Install

Copy `addons/almios_grappling_hook` into your project. There is no plugin to enable:
`GrapplingHook2D` appears in the Add Node dialog. To try it first, open this folder as a project
in Godot 4.3 or later and press F5: click to throw the hook, Space to jump or let go, A and D to
swing, W and S to reel in and out, R to start again.

## Quick start

1. Add a `GrapplingHook2D` node under your `CharacterBody2D`, at the hand that throws.
2. Throw it, and pass your velocity through `swing()` just before `move_and_slide()`:

```gdscript
extends CharacterBody2D

@onready var hook: GrapplingHook2D = $GrapplingHook2D

func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed:
		hook.fire(get_global_mouse_position())
	if event.is_action_pressed(&"ui_accept"):
		hook.release()

func _physics_process(delta: float) -> void:
	velocity += get_gravity() * delta
	var direction := Input.get_axis(&"ui_left", &"ui_right")
	if is_on_floor():
		velocity.x = direction * 230.0                  # walking, as you do it
	else:
		velocity.x += direction * 420.0 * delta         # on the rope and in the air: push, never set
	velocity = hook.swing(velocity, delta)
	move_and_slide()
```

**If your script sets `velocity.x` in the air, change that line.** The script Godot writes for a new
`CharacterBody2D` does it in every frame, also when no key is held, and a character whose speed is set to
zero sixty times a second creeps along instead of swinging. On the floor it can stay as it is. To keep your own
air control when there is no rope, ask `hook.is_hooked()`.

## What it does

- The hook flies at `throw_speed` and stops on the first collider of `collision_mask`. Out of
  `reach` it comes back empty and `missed` is emitted.
- Once it holds, `swing()` keeps the character within the rope's length and leaves the rest of
  the velocity alone: gravity turns into a swing by itself. The swing does not die out: let go at 69
  degrees with nobody pushing, the character still swings 69 degrees two minutes later. For one that slows
  down, take a little speed off while `hook.is_hooked()`: `velocity *= 1.0 - 0.3 * delta`.
- The rope bends around every corner it meets and straightens when the character comes back. A
  bent rope keeps its length. Turn `wraps` off for a rope that goes straight through.
- The hook and every bend follow the body they hold: a moving platform carries the rope with it.
  When the hook's surface is freed, when its tile is erased (on a `TileMapLayer`), or when its layer or its shapes are
  turned off, the rope lets go and `released` is emitted. A crate that goes while the rope is bent
  on it only takes its bend away.
- The rays never see the bodies the hook sits under: your character, whatever nodes are between
  it and the hook. `add_exception(body)` adds one more, a shield or a weapon it carries.
- `reel(pixels)` shortens the rope (a positive number) or lets it out (a negative one).
- `look_for(target)` tells what a throw would bite, without throwing: use it for an aim mark.

```gdscript
extends CharacterBody2D

@onready var hook: GrapplingHook2D = $GrapplingHook2D
@onready var aim_mark: Node2D = $AimMark     # any sprite of yours

func _physics_process(delta: float) -> void:
	hook.reel(Input.get_axis(&"ui_down", &"ui_up") * 200.0 * delta)
	var found := hook.look_for(get_global_mouse_position())
	aim_mark.visible = not found.is_empty()
	if not found.is_empty():
		aim_mark.global_position = found.position
```

## Settings

| Setting | What it does |
|---|---|
| `reach` | longest throw, in pixels |
| `throw_speed` | speed of the hook in flight, in pixels per second |
| `collision_mask` | physics layers the hook bites and the rope bends around |
| `only_group` | when set, only colliders in this group can be hooked; other surfaces stop the hook |
| `shortest` | the rope never gets shorter than this |
| `wraps` | bend around corners |
| `stiffness` | pull felt when the rope goes tight: 1 stops at the rope's end, lower values stretch a little |
| `width`, `color`, `shade`, `metal` | the look of the rope and of the hook |
| `hook_size` | size of the hook, over the one that fits the rope's width. The hook is about 3.9 x `width` x `hook_size` long: with a big one, raise `shortest` above that |
| `spark` | colour of the short spark where the hook bites; black for none |
| `crack` | the small holes drawn where the points of the hook have bitten, while it holds |
| `wobble` | height of the rope's waves while the hook flies, in pixels, 0 to 30 (a short rope gets less: a wave is never taller than about an eighth of its length) |
| `return_time` | seconds the hook takes to come back to the hand after a miss or when you let go, 0.16 by default; only drawn, you can throw again at once. 0: it disappears on the spot |
| `pixel` | for pixel art games: no smoothing, and the rope's points sit on whole pixels |
| `draw_rope` | turn it off to draw your own rope from `get_rope_points()` |

Methods: `fire(target)`, `release()`, `reel(pixels)`, `swing(velocity, delta)`,
`look_for(target)`, `add_exception(body)`, `hide_return()` (the hook on its way back is dropped at once), `is_hooked()`, `is_flying()`, `get_hook_position()`,
`get_rope_points()`.

Signals: `hooked(point, collider)`, `missed` (nothing in reach, or a surface that cannot be
hooked), `released` (the rope let go, or `release()` cut a throw short).

## Good to know

- Call `fire()` once per press, not every frame: each call starts a new throw.
- Before you teleport the character, to a checkpoint for example, call `hook.release()` then
  `hook.hide_return()`: a rope that still holds would pull it back at thousands of pixels a second.
- `wraps` turned off while the rope is bent keeps the bends it has; the next throw goes straight.
- The node draws at its own `z_index`. Put it under the character's sprite in the tree, or give
  it a lower `z_index`, to draw the rope behind the hand.
- The hook bites anything on `collision_mask`. Keep the things the rope should pass through,
  such as one-way platforms, on a layer outside the mask.
- The rope keeps the length it had when the hook bit. `reel()` never moves it the wrong way: a
  rope longer than `reach` or shorter than `shortest` stays as it is until you reel towards
  the limit.
- With physics interpolation on (Project Settings, Physics, Common), the node draws the rope
  from where the engine shows the hand between two physics ticks, and the hook on its surface
  as the engine shows it, a moving platform included. A hero who flips with `scale.x = -1`, a
  hand set to Off under a body that interpolates, a pause, and `reset_physics_interpolation()`
  on the hero after a teleport are handled. When a surface the hook holds teleports (a lift
  that loops), call `reset_physics_interpolation()` on it, then on the hook.
  `get_rope_points()` still returns the physics positions.

## Compatibility

Godot 4.3 and later, every renderer, and Web exports. The hook asks the physics for rays only: it
works with tile maps, static bodies, moving platforms and rigid bodies alike.

## The full pack

The rope of this hook is a taut line that bends at corners: it does not hang, sway or get cut.
Rope and Cloth 2D is the simulation, and a grappling hook can be made of its ropes: one with weight
from the hit point to the player, that hangs slack, pulls only when it is taut, reels in and can
stretch like a bungee. The same pack has ropes you can cut, bridges your character walks on, chains,
capes and flags, cloth that folds and tears, and ropes that hold a physics body or lie on each other.
https://dimensionalmios.itch.io/almios-rope-cloth-2d

It is one of the 15 Godot packs of the Almios Complete Collection:
https://dimensionalmios.itch.io/almios-complete-collection

## A rating helps

If this hook helped your game, a rating on its itch.io page helps other developers find it:
https://dimensionalmios.itch.io/almios-free-grappling-hook

## Demo

The `demo` folder of this repository is a playable scene: open `project.godot` and press F5. It also runs in
the browser on the itch.io page: https://dimensionalmios.itch.io/almios-free-grappling-hook

## Licence

MIT, see `LICENSE.txt`. Use it in anything, commercial games included.
