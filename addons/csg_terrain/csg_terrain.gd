# Main manager of CSG Terrain. This is what will call the other classes.
@tool
@icon("csg_terrain.svg")
class_name CSGTerrain
extends CSGMesh3D

signal terrain_need_update
signal size_changed
signal divs_changed
signal resolution_changed

## Size of each side of the terrain cube.
@export var size: float = 500:
	set(value):
		if value < 0.001:
			value = 0.001
		if value > 1024:
			value = 1024
		
		var old_value = size
		size = value
		size_changed.emit(old_value)

## Number of subdivisions.
@export_range(1, 128) var divs: int = 50:
	set(value):
		var old_value = divs
		divs = value
		divs_changed.emit(old_value)

## Resolution of the mask applied to paths. Change if the path texture doesn't merge accordingly.
@export_range(8, 1024) var path_mask_resolution: int = 512:
	set(value):
		var old_value = path_mask_resolution
		path_mask_resolution = value
		resolution_changed.emit(old_value)

## Create an optimized MeshInstance3D without the bottom cube.[br][br]
## Good topology is not guaranteed. You may need to edit it manually in 3D software.
@export_tool_button("Bake Terrain Mesh", "MeshInstance3D") var bake_button = _bake_terrain

## Create an GLTF file without the bottom cube.
@export_tool_button("Export Terrain File", "File") var export_button = _export_terrain

# CSG Terrain classes.
var terrain_mesh = CSGTerrainMesh.new()
var textures = CSGTerrainTextures.new()
var bake_export = CSGTerrainBake.new()
var path_list: Array[CSGTerrainPath] = []
var point_list: Array[CSGTerrainPoint] = []

var is_updating: bool = false


func _ready() -> void:
	# Skip if is not in editor.
	if not Engine.is_editor_hint():
		return
	
	# Signals.
	size_changed.connect(_size_changed)
	divs_changed.connect(_divs_changed)
	resolution_changed.connect(_resolution_changed)
	child_exiting_tree.connect(_child_exit)
	child_order_changed.connect(_child_order_changed)
	terrain_need_update.connect(_update_terrain)
	
	# Instantiate material if it's empty.
	if not is_instance_valid(material):
		material = load("res://addons/csg_terrain/csg_terrain_material.tres").duplicate(true)
		material.shader = load("res://addons/csg_terrain/csg_terrain_shader.gdshader")
	
	# Populate path list.
	make_path_list()
	
	# If there's no mesh, make a new one and also the first curve.
	if not is_instance_valid(mesh):
		mesh = ArrayMesh.new()
		
		if path_list.is_empty():
			var path: CSGTerrainPath = CSGTerrainPath.new()
			path.name = "Path3D"
			var curve: Curve3D = Curve3D.new()
			curve.add_point(Vector3(0, 0, 0))
			curve.add_point(Vector3(0, 35, -40))
			curve.set_point_in(1 , Vector3(0, 0, 15))
			curve.set_point_out(1 , Vector3(0, 0, -15))
			path.curve = curve
			add_child(path, true)
			path.set_owner(get_tree().edited_scene_root)
		terrain_need_update.emit()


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
func _set(property: StringName, _value: Variant) -> bool:
	if property == &"operation" or property == &"visible":
		update_configuration_warnings.call_deferred()
	return false


func _get_configuration_warnings() -> PackedStringArray:
	var warnings: PackedStringArray = []
	var warning: String = first_shape_warning(self)
	if not warning.is_empty():
		warnings.append(warning)
	return warnings


## Warning for a shape that is the first visible shape in its CSG parent but doesn't use Union.
## Godot combines the first shape with an empty shape, so Subtraction or Intersection there
## leaves the parent empty, and Godot only reports a generic "empty shape" warning.
static func first_shape_warning(shape: CSGShape3D) -> String:
	if shape.operation == CSGShape3D.OPERATION_UNION:
		return ""

	var parent: CSGShape3D = shape.get_parent() as CSGShape3D
	if parent == null:
		return ""

	# Hidden shapes are skipped by CSG, so the first visible one is the base.
	for child in parent.get_children():
		if child is CSGShape3D and child.visible:
			if child != shape:
				return ""
			break

	var operation_name: String = "Subtraction"
	if shape.operation == CSGShape3D.OPERATION_INTERSECTION:
		operation_name = "Intersection"

	return ("This is the first shape in \"%s\", but its Operation is %s. The first shape is combined " +
		"with an empty shape, so \"%s\" ends up empty. Set Operation to Union here, and use " +
		"Subtraction on the shapes that cut into it.") % [parent.name, operation_name, parent.name]


## When a Path3D enters, add the script CSGTerrainPath. Also list the CSGTerrainPoint children.
func make_path_list() -> void:
	path_list.clear()
	point_list.clear()
	for child in get_children():
		if child is CSGTerrainPoint:
			if not child.point_changed.is_connected(_update_terrain):
				child.point_changed.connect(_update_terrain)
			point_list.append(child)
		elif child is Path3D:
			child = child as Path3D
			
			if not is_instance_of(child, CSGTerrainPath):
				child.set_script(CSGTerrainPath)

			if not child.curve_changed.is_connected(_update_terrain):
				child.curve_changed.connect(_update_terrain)
			
			path_list.append(child)


func _child_exit(child) -> void:
	if child is Path3D:
		# Check if the current editor tab is the CSG Terrain scene. Fix bug when changing tabs.
		if not Engine.get_singleton(&"EditorInterface").get_edited_scene_root() == get_tree().edited_scene_root:
			return
		
		# remove_at(-1) would remove the last path instead.
		var index: int = path_list.find(child)
		if index >= 0:
			path_list.remove_at(index)
		
		if child.curve_changed.is_connected(_update_terrain):
			child.curve_changed.disconnect(_update_terrain)
	elif child is CSGTerrainPoint:
		if not Engine.get_singleton(&"EditorInterface").get_edited_scene_root() == get_tree().edited_scene_root:
			return

		var index: int = point_list.find(child)
		if index >= 0:
			point_list.remove_at(index)

		if child.point_changed.is_connected(_update_terrain):
			child.point_changed.disconnect(_update_terrain)


func _child_order_changed() -> void:
	if not is_inside_tree():
		return
	
	make_path_list()
	terrain_need_update.emit()


# Widths are floats, so they're rescaled without rounding. Rounding made them shrink on every edit.
func _size_changed(old_size: float) -> void:
	for path in path_list:
		path.width = path.width * old_size / size
		path.paint_width = path.paint_width * old_size / size
	for point in point_list:
		point.width = point.width * old_size / size
		point.paint_width = point.paint_width * old_size / size

	terrain_need_update.emit()


func _divs_changed(old_divs: int) -> void:
	for path in path_list:
		path.width = path.width * float(divs) / old_divs
	for point in point_list:
		point.width = point.width * float(divs) / old_divs

	terrain_need_update.emit()


func _resolution_changed(old_resolution: int) -> void:
	for path in path_list:
		path.paint_width = path.paint_width * float(path_mask_resolution) / old_resolution
	for point in point_list:
		point.paint_width = point.paint_width * float(path_mask_resolution) / old_resolution

	terrain_need_update.emit()


## Never call _update_terrain directly. Emit the signal terrain_need_update instead.
func _update_terrain():
	# Block if alredy received an update request on the current frame.
	if is_updating == true:
		return
	is_updating = true
	
	# Wait until next frame to recieve more update requests.
	await get_tree().process_frame
	is_updating = false

	# The terrain may have left the tree while waiting.
	if not is_inside_tree():
		return

	# Paths and points are applied to the mesh one on top of the other, in tree order.
	var shape_list: Array[Node3D] = []
	for child in get_children():
		if child is CSGTerrainPath or child is CSGTerrainPoint:
			shape_list.append(child)

	# CSG Terrain update methods.
	terrain_mesh.update_mesh(mesh, shape_list, divs, size)
	textures.apply_textures(material, path_list, point_list, path_mask_resolution, size)


## Create an optimized MeshInstance3D without the bottom cube[br][br].
## Good topology is not guaranteed. You may need to edit it manually in 3D software.
func _bake_terrain() -> void:
	await get_tree().process_frame
	if not is_inside_tree():
		return

	var new_mesh: MeshInstance3D = bake_export.create_mesh(self, size, divs)
	var scene_root: Node = get_tree().edited_scene_root

	# A scene root has no sibling inside the scene, so the mesh goes under the terrain instead.
	if self == scene_root:
		add_child(new_mesh, true)
		new_mesh.transform = Transform3D.IDENTITY
	else:
		add_sibling(new_mesh, true)
	new_mesh.owner = scene_root


## Export terrain dialog box
func _export_terrain():
	await get_tree().process_frame
	if not is_inside_tree():
		return

	bake_export.export_terrain(self, size, divs)
