## A single point the terrain rises (or sinks) to, like a path with one point.
## Place it as a child of CSGTerrain and move it: its height is the height of the peak.
@tool
@icon("csg_terrain_point.svg")
class_name CSGTerrainPoint
extends Marker3D

## Emitted when the point is moved or its parameters change.
signal point_changed

## Number of divisions affected around the point.
## A float so rescaling it when the terrain size or divs change doesn't round it away.
@export_range(0, 64, 0.01, "or_greater") var width: float = 8.0:
	set(value):
		if value < 0: value = 0
		width = value
		point_changed.emit()

## Amount of curvature around the point. Zero is a flat top with steep sides.
@export var smoothness: float = 1.0:
	set(value):
		if value < 0: value = 0
		smoothness = value
		point_changed.emit()

## Stretches the shape along the point's X axis (red) or Z axis (blue). 0.5 is even. Above it the shape is as long
## as Width along X and narrower along Z; 1.0 is a ridge one vertex wide. Below it, the other way round.
## Rotate the point to turn the shape.
@export_range(0, 1, 0.01) var ratio: float = 0.5:
	set(value):
		ratio = clampf(value, 0, 1)
		point_changed.emit()

## Shape seen from above. 1.0 is round (an ellipse), 0.0 is a rectangle, and in between a rounded rectangle.
@export_range(0, 1, 0.01) var roundness: float = 1.0:
	set(value):
		roundness = clampf(value, 0, 1)
		point_changed.emit()

## Number of pixels around the point that will be painted.
@export_range(0, 64, 0.01, "or_greater") var paint_width: float = 0.0:
	set(value):
		if value < 0: value = 0
		paint_width = value
		point_changed.emit()

## How strong the texture will merge with the terrain.
@export var paint_smoothness: float = 1.0:
	set(value):
		if value < 0: value = 0
		paint_smoothness = value
		point_changed.emit()

func _init() -> void:
	set_notify_local_transform(true)


# Check if the point was moved relative to the terrain.
func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and Engine.is_editor_hint():
		point_changed.emit()


## Half the size of the shape along the point's X and Z axes, for a Width of "radius".
## Width is the longer one. Neither is zero, so distances can be divided by them.
func half_axes(radius: float) -> Vector2:
	var minimum: float = radius * 0.001
	return Vector2(
		maxf(radius * minf(1, 2 * ratio), minimum),
		maxf(radius * minf(1, 2 * (1 - ratio)), minimum))


## How far the shape reaches from the point along the terrain's x and z, for a Width of "radius".
func extent(radius: float) -> Vector2:
	var axes: Vector2 = half_axes(radius)
	var direction: Vector2 = _direction()
	# The corners of the rectangle around the shape are the point plus or minus these two.
	var along_x: Vector2 = direction * axes.x
	var along_z: Vector2 = Vector2(-direction.y, direction.x) * axes.y
	return along_x.abs() + along_z.abs()


## Distance of an offset from the point on the terrain's xz plane, relative to the shape:
## 0 at the point and 1 on its edge, for a Width of "radius".
func relative_distance(offset: Vector2, radius: float) -> float:
	var axes: Vector2 = half_axes(radius)
	var direction: Vector2 = _direction()
	# The offset along the point's X and Z axes, relative to the half axes.
	var u: float = absf(offset.dot(direction)) / axes.x
	var v: float = absf(offset.dot(Vector2(-direction.y, direction.x))) / axes.y
	var largest: float = maxf(u, v)
	if roundness <= 0 or largest == 0:
		return largest

	# Superellipse: exponent 2 is an ellipse, and it becomes a rectangle as the exponent grows.
	# Dividing by the largest first keeps big exponents from overflowing.
	var exponent: float = 2.0 / roundness
	return largest * pow(pow(u / largest, exponent) + pow(v / largest, exponent), 1.0 / exponent)


# The point's X axis seen from above, in terrain space.
func _direction() -> Vector2:
	var x_axis: Vector3 = transform.basis.x
	var direction: Vector2 = Vector2(x_axis.x, x_axis.z)
	if direction.length_squared() < 0.000001:
		return Vector2.RIGHT
	return direction.normalized()
