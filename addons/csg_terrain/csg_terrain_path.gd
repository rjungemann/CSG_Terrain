## Class responsible for holding the information for the path's mesh and texture.
## Each path will have this attached.
@tool
class_name CSGTerrainPath
extends Path3D

## Number of divisions affected around the path.
## A float so rescaling it when the terrain size or divs change doesn't round it away.
@export_range(0, 64, 0.01, "or_greater") var width: float = 4.0:
	set(value):
		if value < 0: value = 0
		width = value
		curve_changed.emit()

## Amount of curvature around the path. Zero is flat.
@export var smoothness: float = 1.0:
	set(value):
		if value < 0: value = 0
		smoothness = value
		curve_changed.emit()

## Number of pixels around the path that will be painted.
@export_range(0, 64, 0.01, "or_greater") var paint_width: float = 0.0:
	set(value):
		if value < 0: value = 0
		paint_width = value
		curve_changed.emit()

## How strong the texture will merge with the terrain.
@export var paint_smoothness: float = 1.0:
	set(value):
		if value < 0: value = 0
		paint_smoothness = value
		curve_changed.emit()

func _init() -> void:
	# _init also runs when CSGTerrain attaches this script to an existing Path3D.
	set_notify_local_transform(true)


# Check if the path was moved, rotated or scaled relative to the terrain.
func _notification(what: int) -> void:
	if what == NOTIFICATION_LOCAL_TRANSFORM_CHANGED and Engine.is_editor_hint():
		curve_changed.emit()
