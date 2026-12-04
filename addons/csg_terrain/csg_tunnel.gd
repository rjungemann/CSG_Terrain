## A tube that follows a path, with its radius roughened by noise.
## Set Operation to Subtraction and place it after a CSGTerrain to cut tunnels and caves.
@tool
@icon("csg_tunnel.svg")
class_name CSGTunnel
extends CSGMesh3D

## Radius of the tube, before noise.
@export_range(0.01, 100, 0.01, "or_greater") var radius: float = 3.0:
	set(value):
		radius = maxf(value, 0.01)
		_queue_rebuild()

## Number of vertices around the tube.
@export_range(3, 128) var sides: int = 16:
	set(value):
		sides = maxi(value, 3)
		_queue_rebuild()

## Distance between rings of vertices along the path. Smaller values follow the path and noise closer.
@export_range(0.05, 20, 0.01, "or_greater") var ring_spacing: float = 1.0:
	set(value):
		ring_spacing = maxf(value, 0.05)
		_queue_rebuild()

## Shape of the tube across. Zero is a circle, one is an arched doorway: a round top with
## vertical walls and a flat floor. Sides in multiples of 8 give sharp floor corners.
@export_range(0, 1, 0.01) var floor_flatness: float = 0.0:
	set(value):
		floor_flatness = clampf(value, 0, 1)
		_queue_rebuild()

## How much the noise moves the walls and ceiling, as a fraction of the radius. Zero is smooth.
@export_range(0, 1, 0.01) var wall_noise_strength: float = 0.3:
	set(value):
		wall_noise_strength = clampf(value, 0, 1)
		_queue_rebuild()

## How much the noise moves the floor, as a fraction of the radius. Zero keeps it smooth.
@export_range(0, 1, 0.01) var floor_noise_strength: float = 0.3:
	set(value):
		floor_noise_strength = clampf(value, 0, 1)
		_queue_rebuild()

## Noise sampled at each vertex, in this node's space. Change its frequency for bigger or smaller bumps.
@export var noise: FastNoiseLite = _default_noise():
	set(value):
		if is_instance_valid(noise) and noise.changed.is_connected(_queue_rebuild):
			noise.changed.disconnect(_queue_rebuild)
		noise = value
		if is_instance_valid(noise):
			noise.changed.connect(_queue_rebuild)
		_queue_rebuild()

var _path: Path3D = null
var _path_transform: Transform3D = Transform3D.IDENTITY
var _rebuild_queued: bool = false


static func _default_noise() -> FastNoiseLite:
	var default_noise: FastNoiseLite = FastNoiseLite.new()
	default_noise.frequency = 0.15
	default_noise.fractal_octaves = 3
	return default_noise


func _ready() -> void:
	# The noise setter doesn't run for the default value.
	if is_instance_valid(noise) and not noise.changed.is_connected(_queue_rebuild):
		noise.changed.connect(_queue_rebuild)

	child_order_changed.connect(_update_path)

	if Engine.is_editor_hint():
		# Instantiate material if it's empty. Cut faces use it, and its triplanar walls suit tunnels.
		if not is_instance_valid(material):
			material = load("res://addons/csg_terrain/csg_terrain_material.tres").duplicate(true)
			material.shader = load("res://addons/csg_terrain/csg_terrain_shader.gdshader")

		if _find_path() == null:
			var path: Path3D = Path3D.new()
			path.name = "Path3D"
			var curve: Curve3D = Curve3D.new()
			curve.add_point(Vector3(0, 0, 0), Vector3.ZERO, Vector3(0, 0, -10))
			curve.add_point(Vector3(10, -5, -30), Vector3(0, 0, 10))
			path.curve = curve
			add_child(path, true)
			path.owner = get_tree().edited_scene_root

	_update_path()

	# Scenes save the mesh, so outside the editor only build when there's none.
	if Engine.is_editor_hint() or not is_instance_valid(mesh):
		_queue_rebuild()


# The editor gizmo moves the path without a signal, so check its transform.
func _process(_delta: float) -> void:
	if Engine.is_editor_hint() and is_instance_valid(_path) and _path.transform != _path_transform:
		_path_transform = _path.transform
		_queue_rebuild()


func _enter_tree() -> void:
	# The warning depends on the order of the shapes in the parent.
	var parent: Node = get_parent()
	if Engine.is_editor_hint() and parent is CSGShape3D:
		parent.child_order_changed.connect(update_configuration_warnings)


func _exit_tree() -> void:
	var parent: Node = get_parent()
	if parent is CSGShape3D and parent.child_order_changed.is_connected(update_configuration_warnings):
		parent.child_order_changed.disconnect(update_configuration_warnings)


# Refresh the warning when the operation or visibility changes. Returning false lets CSGShape3D set them.
func _set(property: StringName, value: Variant) -> bool:
	if property == &"operation" or property == &"visible":
		update_configuration_warnings.call_deferred()

	# Scenes saved before walls and floor had their own noise strength.
	if property == &"noise_strength":
		wall_noise_strength = value
		floor_noise_strength = value
		return true

	return false


func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []
	if _find_path() == null:
		warnings.append("Add a Path3D as a child. The tunnel follows the first one.")
	var warning: String = CSGTerrain.first_shape_warning(self)
	if not warning.is_empty():
		warnings.append(warning)
	return warnings


## The tunnel follows the first Path3D child.
func _find_path() -> Path3D:
	for child in get_children():
		if child is Path3D:
			return child
	return null


func _update_path() -> void:
	var path: Path3D = _find_path()
	if path == _path:
		return

	if is_instance_valid(_path) and _path.curve_changed.is_connected(_queue_rebuild):
		_path.curve_changed.disconnect(_queue_rebuild)
	_path = path
	if is_instance_valid(_path):
		_path.curve_changed.connect(_queue_rebuild)
		_path_transform = _path.transform

	update_configuration_warnings()
	_queue_rebuild()


## Rebuild once at the end of the frame, however many changes arrive.
func _queue_rebuild() -> void:
	if _rebuild_queued or not is_inside_tree():
		return
	_rebuild_queued = true
	_rebuild.call_deferred()


func _rebuild() -> void:
	_rebuild_queued = false

	var array_mesh: ArrayMesh = mesh as ArrayMesh
	if array_mesh == null:
		array_mesh = ArrayMesh.new()
		mesh = array_mesh
	array_mesh.clear_surfaces()

	var arrays: Array = build_arrays()
	if not arrays.is_empty():
		array_mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)


## Mesh arrays of the tube, in this node's space. Empty when there's no usable path.
func build_arrays() -> Array:
	if not is_instance_valid(_path) or not is_instance_valid(_path.curve):
		return []

	var curve: Curve3D = _path.curve
	var length: float = curve.get_baked_length()
	if curve.point_count < 2 or length <= 0:
		return []

	# Points along the path, evenly spaced, including the path's own transform.
	var count: int = maxi(2, ceili(length / ring_spacing) + 1)
	var points: PackedVector3Array = []
	var distances: PackedFloat32Array = []
	points.resize(count)
	distances.resize(count)
	for i in range(count):
		distances[i] = length * i / (count - 1)
		points[i] = _path.transform * curve.sample_baked(distances[i], true)

	# A closed curve ends where it starts. It needs no caps, and its last ring repeats the first.
	var closed: bool = curve.closed and count > 3
	var unique: int = count - 1 if closed else count
	if closed:
		points[count - 1] = points[0]

	var frames: Array[Basis] = _make_frames(points, unique, closed)
	if closed:
		frames[count - 1] = frames[0]

	var vertices: PackedVector3Array = []
	var normals: PackedVector3Array = []
	var uvs: PackedVector2Array = []
	var indices: PackedInt32Array = []

	# Rings of vertices. The first vertex of each ring is repeated at its end for the UV seam.
	var ring_size: int = sides + 1
	var rings: Array[PackedVector3Array] = []
	for i in range(count):
		var ring: PackedVector3Array = _make_ring(points[i], frames[i]) if i < unique else rings[0]
		rings.append(ring)
		for s in range(ring_size):
			vertices.append(ring[s % sides])
			normals.append(Vector3.ZERO)
			uvs.append(Vector2(float(s) / sides, distances[i] / (TAU * radius)))

	# Tube faces. Godot's front faces are clockwise seen from outside.
	for i in range(count - 1):
		for s in range(sides):
			var a: int = i * ring_size + s
			var b: int = a + 1
			var c: int = a + ring_size
			var d: int = c + 1
			indices.append_array([a, c, b, b, c, d])

	# Smooth normals for the tube.
	for t in range(0, indices.size(), 3):
		var a: Vector3 = vertices[indices[t]]
		var b: Vector3 = vertices[indices[t + 1]]
		var c: Vector3 = vertices[indices[t + 2]]
		var normal: Vector3 = (c - a).cross(b - a)
		for k in range(3):
			normals[indices[t + k]] += normal
	for i in range(normals.size()):
		normals[i] = normals[i].normalized()

	# Caps get their own vertices with one flat normal, so CSG doesn't smooth them into the tube.
	if not closed:
		var start_normal: Vector3 = -frames[0].z
		var end_normal: Vector3 = frames[count - 1].z
		_add_cap(vertices, normals, uvs, indices, points[0], rings[0], start_normal, false)
		_add_cap(vertices, normals, uvs, indices, points[count - 1], rings[count - 1], end_normal, true)

	var arrays: Array = []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = vertices
	arrays[Mesh.ARRAY_NORMAL] = normals
	arrays[Mesh.ARRAY_TEX_UV] = uvs
	arrays[Mesh.ARRAY_INDEX] = indices
	return arrays


## Frames along the path. Each basis has the tangent as z, "up" across the tube as x, and
## "right" as y. Up follows the world up so the floor stays at the bottom, and where the path
## is close to vertical the previous frame is carried along instead.
func _make_frames(points: PackedVector3Array, unique: int, closed: bool) -> Array[Basis]:
	var tangents: PackedVector3Array = []
	tangents.resize(points.size())
	for i in range(unique):
		var previous: Vector3
		var next: Vector3
		if closed:
			previous = points[(i - 1 + unique) % unique]
			next = points[(i + 1) % unique]
		else:
			previous = points[maxi(i - 1, 0)]
			next = points[mini(i + 1, unique - 1)]
		var tangent: Vector3 = next - previous
		if tangent.is_zero_approx():
			tangent = tangents[i - 1] if i > 0 else Vector3.FORWARD
		tangents[i] = tangent.normalized()

	var normals: PackedVector3Array = []
	normals.resize(points.size())
	for i in range(unique):
		var up: Vector3 = Vector3.UP - tangents[i] * tangents[i].y
		if up.length_squared() > 0.0004:
			normals[i] = up.normalized()
		elif i > 0:
			normals[i] = _transport(normals[i - 1], tangents[i - 1], tangents[i])
		else:
			# A path starting straight up or down has no up across it, so pick a side.
			normals[i] = (Vector3.RIGHT - tangents[i] * tangents[i].x).normalized()

	var frames: Array[Basis] = []
	frames.resize(points.size())
	for i in range(unique):
		frames[i] = Basis(normals[i], tangents[i].cross(normals[i]), tangents[i])
	return frames


## Carry a normal from one tangent to the next with the smallest rotation.
func _transport(normal: Vector3, from: Vector3, to: Vector3) -> Vector3:
	var axis: Vector3 = from.cross(to)
	if axis.length_squared() > 1e-12:
		normal = normal.rotated(axis.normalized(), from.angle_to(to))
	return (normal - to * normal.dot(to)).normalized()


## Vertices around one point of the path, shaped by the floor flatness and pushed by the noise.
## Angle zero is the top of the tube and half a turn is the bottom.
func _make_ring(center: Vector3, frame: Basis) -> PackedVector3Array:
	var ring: PackedVector3Array = []
	ring.resize(sides)
	for s in range(sides):
		var angle: float = TAU * s / sides
		var up: float = cos(angle)
		var across: float = sin(angle)
		var direction: Vector3 = frame.x * up + frame.y * across

		# The arched doorway keeps the top half of the circle, and the bottom half reaches out to
		# the square around it, which makes vertical walls and a flat floor.
		var doorway: float = 1.0
		if up < 0:
			doorway = 1.0 / maxf(absf(up), absf(across))
		var distance: float = radius * lerpf(1.0, doorway, floor_flatness)

		# Floor noise near the bottom, wall noise elsewhere, blended where they meet.
		var floor_weight: float = smoothstep(0.5, 0.85, -up)
		var strength: float = lerpf(wall_noise_strength, floor_noise_strength, floor_weight)
		if is_instance_valid(noise) and strength > 0:
			var sample: float = noise.get_noise_3dv(center + direction * distance)
			# Keep some radius so the tube never folds through its center.
			distance = maxf(distance * (1 + strength * sample), radius * 0.05)
		ring[s] = center + direction * distance
	return ring


## Close one end of the tube with a fan around the path point.
func _add_cap(
		vertices: PackedVector3Array,
		normals: PackedVector3Array,
		uvs: PackedVector2Array,
		indices: PackedInt32Array,
		center: Vector3,
		ring: PackedVector3Array,
		normal: Vector3,
		is_end: bool) -> void:
	var center_index: int = vertices.size()
	vertices.append(center)
	normals.append(normal)
	uvs.append(Vector2(0.5, 0.5))
	for s in range(sides):
		var angle: float = TAU * s / sides
		vertices.append(ring[s])
		normals.append(normal)
		uvs.append(Vector2(0.5 + 0.5 * cos(angle), 0.5 + 0.5 * sin(angle)))

	for s in range(sides):
		var a: int = center_index + 1 + s
		var b: int = center_index + 1 + (s + 1) % sides
		# The end cap faces along the path, the start cap faces back.
		if is_end:
			indices.append_array([center_index, b, a])
		else:
			indices.append_array([center_index, a, b])
