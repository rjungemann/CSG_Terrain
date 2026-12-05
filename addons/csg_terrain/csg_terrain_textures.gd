## Class responsible to make the mask that show the path texture (when they are enabled).
class_name CSGTerrainTextures

var mask: Image = Image.new()


# Main texture manager. This is what external classes should call.
func apply_textures(material: Material, path_list: Array[CSGTerrainPath], point_list: Array[CSGTerrainPoint],
		mask_size: int, size: float) -> void:
	if material is not ShaderMaterial:
		return

	# Don't set a mask if paths and points have no paint. This also clears it after the last one is removed.
	var painted_paths: Array[CSGTerrainPath] = []
	for path in path_list:
		if path.paint_width > 0 and is_instance_valid(path.curve):
			painted_paths.append(path)

	var painted_points: Array[CSGTerrainPoint] = []
	for point in point_list:
		if point.paint_width > 0:
			painted_points.append(point)

	if painted_paths.is_empty() and painted_points.is_empty():
		material.set_shader_parameter("path_mask", null)
		return

	# Making the mask
	mask = Image.create_empty(mask_size, mask_size, false, Image.FORMAT_R8)
	var data: PackedByteArray = mask.get_data()

	for path in painted_paths:
		_apply_path_mask(data, path, mask_size, size, material)

	for point in painted_points:
		_apply_point_mask(data, point, mask_size, size)
	
	mask.set_data(mask_size, mask_size, false, Image.FORMAT_R8, data)
	material.set_shader_parameter("path_mask", ImageTexture.create_from_image(mask))


func _apply_path_mask(data: PackedByteArray, path: CSGTerrainPath, mask_size: int, size: float,  material: Material) -> void:
	var texture_width: float = path.paint_width
	var reach: int = ceili(texture_width)
	var texture_smoothness: float = path.paint_smoothness
	var path_transform: Transform3D = path.transform
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)

	# Recriate the 3D curve in xz plane.
	var curve: Curve3D = path.curve
	var curve2D: Curve2D = Curve2D.new()
	curve2D.bake_interval = 2 * texture_width
	for idx in path.curve.point_count:
		var point3D = path.curve.get_point_position(idx)
		# From path space to local space, including the path's rotation and scale.
		var localPoint: Vector3 = path_transform * point3D + center
		# From local space to UV space.
		localPoint = localPoint / size
		# From UV space to pixel space.
		localPoint *= mask_size
		# Curve on xz plane.
		var point2D: Vector2 = Vector2(localPoint.x, localPoint.z)
		curve2D.add_point(point2D)
		
		# Curve "point in" and "point out" are offsets, so only rotation and scale apply.
		var pointIn: Vector3 = path_transform.basis * curve.get_point_in(idx)
		pointIn = pointIn * mask_size / size
		curve2D.set_point_in(idx, Vector2(pointIn.x, pointIn.z))

		var pointOut: Vector3 = path_transform.basis * curve.get_point_out(idx)
		pointOut = pointOut * mask_size / size
		curve2D.set_point_out(idx, Vector2(pointOut.x, pointOut.z))
	
	# Godot 4.4 has support for closed (cyclic) 3D curves, but not in 2D. 
	# Workaround is to place the last point in the place of the first one.
	if path.curve.closed == true:
		curve2D.add_point(curve2D.get_point_position(0))
		curve2D.set_point_in(curve2D.point_count - 1, -curve2D.get_point_out(0))
	
	# Dictionary conaining the pixels positions around the curve.
	var pixel_grid = {}
	
	# Get pixels around the curve.
	for textel in curve2D.get_baked_points():
		var pixel: Vector2i = Vector2i(textel)
		
		# Verify the correct range before the nested "for".
		var range_min_x: int = -reach + pixel.x
		range_min_x = clampi(range_min_x, 0, mask_size)
		var range_max_x: int = reach + 1 + pixel.x
		range_max_x = clampi(range_max_x, 0, mask_size)
		var range_min_y: int = -reach + pixel.y
		range_min_y = clampi(range_min_y, 0, mask_size)
		var range_max_y: int = reach + 1 + pixel.y
		range_max_y = clampi(range_max_y, 0, mask_size)
		
		for i in range(range_min_x, range_max_x):
			for j in range(range_min_y, range_max_y):
				pixel_grid[Vector2i(i, j)] = true
	
	# Set values to pixels.
	for pixel_index in pixel_grid:
		# Pixel position in the data array.
		var array_index: int = pixel_index.x + pixel_index.y * mask_size
		var value: int = data[array_index]
		
		var closest: Vector2 = curve2D.get_closest_point(Vector2(pixel_index))
		var dist: float = closest.distance_to(Vector2(pixel_index))
		var dist_relative: float = dist / texture_width
		
		# Quadratic smooth.
		var lerp_weight: float = dist_relative * dist_relative * texture_smoothness
		lerp_weight = clampf(lerp_weight, 0, 1)
		value = int(lerp(255, value, lerp_weight))
		
		# Finally, the correct value of the pixel.
		data[array_index] = value


func _apply_point_mask(data: PackedByteArray, point: CSGTerrainPoint, mask_size: int, size: float) -> void:
	var texture_width: float = point.paint_width
	var reach: Vector2i = Vector2i(point.extent(texture_width).ceil())
	var texture_smoothness: float = point.paint_smoothness
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)

	# From local space to pixel space, on the xz plane.
	var local_point: Vector3 = (point.position + center) * mask_size / size
	var point2D: Vector2 = Vector2(local_point.x, local_point.z)
	var pixel: Vector2i = Vector2i(point2D)

	# Verify the correct range before the nested "for".
	var range_min_x: int = clampi(-reach.x + pixel.x, 0, mask_size)
	var range_max_x: int = clampi(reach.x + 1 + pixel.x, 0, mask_size)
	var range_min_y: int = clampi(-reach.y + pixel.y, 0, mask_size)
	var range_max_y: int = clampi(reach.y + 1 + pixel.y, 0, mask_size)

	for i in range(range_min_x, range_max_x):
		for j in range(range_min_y, range_max_y):
			var array_index: int = i + j * mask_size
			var value: int = data[array_index]

			# Only the point's shape, the same as on the terrain.
			var dist_relative: float = point.relative_distance(Vector2(i, j) - point2D, texture_width)
			if dist_relative > 1:
				continue

			# Quadratic smooth, the same as paths.
			var lerp_weight: float = dist_relative * dist_relative * texture_smoothness
			lerp_weight = clampf(lerp_weight, 0, 1)
			data[array_index] = int(lerp(255, value, lerp_weight))
