## Class responsible to deal with the mesh itself.
## This is what makes the terrain bend with the curves.
class_name CSGTerrainMesh

## UV of the walls and bottom of the closing cube. The shader skips the path mask there.
const SHELL_UV: Vector2 = Vector2(-1, -1)

# Vertex grid in [x][z] plane.
var vertex_grid: Array = []

var uvs: PackedVector2Array = []
var indices: PackedInt32Array = []


## Main mesh manager. This is what external classes should call.
## Shapes are CSGTerrainPath and CSGTerrainPoint nodes, in tree order.
func update_mesh(mesh: ArrayMesh, shape_list: Array[Node3D], divs: int, size: float) -> void:
	# Recrieate all mesh arrays. Seems expensive but is the last of our problems.
	_create_mesh_arrays(divs, size)
	
	# Make the mesh follow each path and point, in tree order. 90% of the time is spent here.
	for shape in shape_list:
		if shape is CSGTerrainPath:
			var path: CSGTerrainPath = shape
			if path.width > 0 and is_instance_valid(path.curve):
				_follow_curve(path, divs, size)
		elif shape is CSGTerrainPoint:
			var point: CSGTerrainPoint = shape
			if point.width > 0:
				_follow_point(point, divs, size)
	
	# Organize all the mesh at once. Again, seems expensive but is not an issue.
	_commit_mesh(size, divs, mesh)


## Create the terrain mesh according the vertex grid.
func _create_mesh_arrays(divs: int, size: float) -> void:
	# Vertex Grid follow the pattern [x][z]. The y axis is what will follow the curves.
	vertex_grid.clear()
	vertex_grid.resize(divs + 1)
	
	# Apply scale.
	var step: float = size / divs
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)
	for x in range(divs + 1):
		var vertices_z: PackedVector3Array = []
		vertices_z.resize(divs + 1)
		for z in range(divs + 1):
			vertices_z[z] = Vector3(x * step, 0, z * step) - center
		vertex_grid[x] = vertices_z
	
	# Make uvs.
	uvs.clear()
	uvs.resize((divs + 1) * (divs + 1))
	var uv_step: float = 1.0 / divs
	var index: int = 0
	for x in range(divs + 1):
		for z in range(divs + 1):
			uvs[index] = Vector2(x * uv_step, z * uv_step)
			index += 1
	
	# Make quads with two triangles.
	indices.clear()
	indices.resize(divs * divs * 6)
	var row: int = 0
	var next_row: int = 0
	index = 0
	for x in range(divs):
		row = next_row
		next_row += divs + 1
		
		# Making the two triangles. Ways to make it more readable are welcomed.
		for z in range(divs):
			# First triangle vertices.
			indices[index] = z + row
			indices[index + 1] = z + next_row + 1
			indices[index + 2] = z + row + 1
			
			# Second triangle vertices.
			indices[index + 3] = z + row
			indices[index + 4] = z + next_row
			indices[index + 5] = z + next_row + 1
			
			index += 6


## Finalize the mesh and apply to the CSGMesh3D node.
func _commit_mesh(size: float, divs: int, mesh: ArrayMesh) -> void:
	# Mesh in ArrayMesh format.
	var surface_array: Array = []
	surface_array.resize(Mesh.ARRAY_MAX)
	surface_array[Mesh.ARRAY_TEX_UV] = uvs
	surface_array[Mesh.ARRAY_TEX_UV2] = uvs
	surface_array[Mesh.ARRAY_INDEX] = indices
	
	# Organize vertex matrix in format PackedVector3Array.
	var vert_list: PackedVector3Array = []
	for array in vertex_grid:
		vert_list.append_array(array)
	
	surface_array[Mesh.ARRAY_VERTEX] = vert_list
	
	# Make normals according Clever Normalization of a Mesh: https://iquilezles.org/articles/normals
	# Making manually because using surfacetool was 3-5 times slower.
	var normals: PackedVector3Array = []
	normals.resize((divs + 1) * (divs + 1))
	
	for index in range(0, indices.size(), 3):
		# Vertices of the triangle.
		var a: Vector3 = vert_list[indices[index]]
		var b: Vector3 = vert_list[indices[index + 1]]
		var c: Vector3 = vert_list[indices[index + 2]]
		
		# Creating normal from edges. Godot front faces are clockwise, so edge2 x edge1 points out.
		var edge1: Vector3 = b - a
		var edge2: Vector3 = c - a
		var normal: Vector3 = edge2.cross(edge1)
		
		# Adding normal to each vertex.
		normals[indices[index]] += normal
		normals[indices[index + 1]] += normal
		normals[indices[index + 2]] += normal
	
	# Normalize and apply.
	for i in range(normals.size()):
		normals[i] = normals[i].normalized()
	
	surface_array[Mesh.ARRAY_NORMAL] = normals
	
	# Closing the shape because Godot 4.4 need this.
	_close_shape(size, divs, surface_array)
	
	# Commit to the main mesh.
	mesh.clear_surfaces()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface_array)


## Bend the terrain height to follow the curve.
func _follow_curve(path: CSGTerrainPath, divs: int, size: float) -> void:
	var width: float = path.width
	var smoothness: float = path.smoothness
	var step: float = size / divs
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)
	
	# Curve points in terrain space, about one division apart.
	var baked3D: PackedVector3Array = _sample_curve(path, step)
	
	if baked3D.size() < 2: return
	
	# Project the curve points in the [x][z] plane.
	var baked2D: PackedVector2Array = []
	baked2D.resize(baked3D.size())
	for i in range(baked3D.size()):
		var point: Vector3 = baked3D[i]
		baked2D[i] = Vector2(point.x, point.z)
	
	# Native closest point queries on the projected curve. A huge bake interval adds no points between ours.
	var curve2D: Curve2D = Curve2D.new()
	curve2D.bake_interval = size
	for point in baked2D:
		curve2D.add_point(point)
	
	# Distance along the projected curve at each point, to find the segment of a closest point.
	var lengths: PackedFloat32Array = []
	lengths.resize(baked2D.size())
	lengths[0] = 0
	for i in range(1, baked2D.size()):
		lengths[i] = lengths[i - 1] + baked2D[i - 1].distance_to(baked2D[i])
	
	# Dictionary with all vertices at "width" distance from the curve.
	var reach: int = ceili(width)
	var curve_vertices = {}
	for point in baked3D:
		var local_point: Vector3 = point + center
		
		# Point in the vertex_grid.
		var grid_point: Vector3 = local_point * divs / size
		var grid_index: Vector2i = Vector2i(floori(grid_point.x), floori(grid_point.z))
		
		# Explore the region around the point. Cut out points outside the grid.
		var range_min_x: int = -reach + 1 + grid_index.x
		range_min_x = clampi(range_min_x, 0, divs + 1)
		var range_max_x: int = reach + 2 + grid_index.x
		range_max_x = clampi(range_max_x, 0, divs + 1)
		var range_min_y: int = -reach + 1 + grid_index.y
		range_min_y = clampi(range_min_y, 0, divs + 1)
		var range_max_y: int = reach + 2 + grid_index.y
		range_max_y = clampi(range_max_y, 0, divs + 1)
		
		for i in range(range_min_x, range_max_x):
			for j in range(range_min_y, range_max_y):
				curve_vertices[Vector2i(i, j)] = true
	
	# Interpolate the height of the vertices.
	for grid_idx in curve_vertices:
		var vertex: Vector3 = vertex_grid[grid_idx.x][grid_idx.y]
		var old_vertex: Vector3 = vertex
		
		# Get the closest point on the 3D curve without considering the height.
		var closest: Vector3 = _get_closest_point_in_xz_plane(curve2D, lengths, baked3D, vertex)
		
		# Distance relative to path width.
		vertex.y = closest.y
		var dist = vertex.distance_to(closest)
		var dist_relative: float = dist / (width * step)
		
		# Quadratic smooth.
		var lerp_weight: float = dist_relative * dist_relative * smoothness
		lerp_weight = clampf(lerp_weight, 0, 1)
		var height: float = lerpf(closest.y, old_vertex.y, lerp_weight)
		vertex.y = height
		
		vertex_grid[grid_idx.x][grid_idx.y] = vertex
	
	# Update indices on affected vertices.
	for grid_idx in curve_vertices:
		_update_quad_indices(grid_idx, divs)


## Bend the terrain height to meet the point, like a path with a single point.
func _follow_point(point: CSGTerrainPoint, divs: int, size: float) -> void:
	var width: float = point.width
	var smoothness: float = point.smoothness
	var step: float = size / divs
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)
	var radius: float = width * step
	
	# Point in terrain space, and in the vertex_grid.
	var peak: Vector3 = point.position
	var grid_point: Vector3 = (peak + center) / step
	
	# Explore the rectangle around the point's shape. Cut out points outside the grid.
	var reach: Vector2 = point.extent(radius) / step
	var range_min_x: int = clampi(floori(grid_point.x - reach.x), 0, divs + 1)
	var range_max_x: int = clampi(ceili(grid_point.x + reach.x) + 1, 0, divs + 1)
	var range_min_z: int = clampi(floori(grid_point.z - reach.y), 0, divs + 1)
	var range_max_z: int = clampi(ceili(grid_point.z + reach.y) + 1, 0, divs + 1)
	
	# Quads touching the moved vertices: each vertex is a corner of up to four.
	var point_quads = {}
	for i in range(range_min_x, range_max_x):
		for j in range(range_min_z, range_max_z):
			var vertex: Vector3 = vertex_grid[i][j]
			
			# Only the point's shape, given by its ratio, roundness and rotation.
			var offset: Vector2 = Vector2(vertex.x - peak.x, vertex.z - peak.z)
			var dist_relative: float = point.relative_distance(offset, radius)
			if dist_relative > 1:
				continue
			
			# Quadratic smooth, the same as paths.
			var lerp_weight: float = dist_relative * dist_relative * smoothness
			lerp_weight = clampf(lerp_weight, 0, 1)
			vertex.y = lerpf(peak.y, vertex.y, lerp_weight)
			
			vertex_grid[i][j] = vertex
			for quad in [Vector2i(i, j), Vector2i(i - 1, j), Vector2i(i, j - 1), Vector2i(i - 1, j - 1)]:
				if quad.x >= 0 and quad.y >= 0:
					point_quads[quad] = true
	
	# Update indices on affected quads.
	for grid_idx in point_quads:
		_update_quad_indices(grid_idx, divs)


## Sample the curve about every "step" units, in the terrain's local space.
## Using the path transform makes moved, rotated and scaled paths match their gizmo.
## Sampling here keeps the user's bake interval on the curve untouched.
func _sample_curve(path: CSGTerrainPath, step: float) -> PackedVector3Array:
	var points: PackedVector3Array = []
	var curve: Curve3D = path.curve
	var length: float = curve.get_baked_length()
	if length <= 0: return points
	
	var scale: Vector3 = path.transform.basis.get_scale()
	var max_scale: float = maxf(scale.x, maxf(scale.y, scale.z))
	var count: int = maxi(2, ceili(length * max_scale / step) + 1)
	points.resize(count)
	for i in range(count):
		var offset: float = length * i / (count - 1)
		points[i] = path.transform * curve.sample_baked(offset, true)
	
	return points


## Get the closest point on the 2D curve and project on the 3D curve.
## Projecting is a lerp along the segment, since the 2D curve is the 3D one seen from above.
func _get_closest_point_in_xz_plane(
		curve_2D: Curve2D,
		lengths: PackedFloat32Array,
		baked_3D: PackedVector3Array,
		vertex3D: Vector3) -> Vector3:
	
	var offset: float = curve_2D.get_closest_offset(Vector2(vertex3D.x, vertex3D.z))
	
	# Segment containing the offset, and how far along it.
	var idx: int = clampi(lengths.bsearch(offset) - 1, 0, lengths.size() - 2)
	var segment_length: float = lengths[idx + 1] - lengths[idx]
	var weight: float = 0
	if segment_length > 0:
		weight = clampf((offset - lengths[idx]) / segment_length, 0, 1)
	
	return baked_3D[idx].lerp(baked_3D[idx + 1], weight)


## There are two ways to triangularize a quad. To better follow the path, convex in y will be used.
func _update_quad_indices(idx: Vector2i, divs: int) -> void:
	var x: int = idx.x
	if (x + 1) > divs: return
	var z: int = idx.y
	if (z + 1) > divs: return
	# Make faces with two triangles.
	var row: int = x * (divs + 1)
	var next_row: int = row + divs + 1
	var index: int = 6 * (x * divs + z)
	 
	# There are two ways to triangularize a quad. Each one with one diagonal.
	# Getting the middle point of each diagonal.
	var diagonal_1: Vector3 = 0.5 * (vertex_grid[x][z] + vertex_grid[x + 1][z + 1])
	var diagonal_2: Vector3 = 0.5 * (vertex_grid[x + 1][z] + vertex_grid[x][z + 1])
	
	# The diagonal with the upper middle point will be convex in y.
	if diagonal_1.y >= diagonal_2.y:
		# First triangle vertices.
		indices[index] = z + row
		indices[index + 1] = z + next_row + 1
		indices[index + 2] = z + row + 1
		
		# Second triangle vertices.
		indices[index + 3] = z + row
		indices[index + 4] = z + next_row
		indices[index + 5] = z + next_row + 1
	else:
		# First triangle vertices.
		indices[index] = z + next_row
		indices[index + 1] = z + next_row + 1
		indices[index + 2] = z + row + 1
		
		# Second triangle vertices.
		indices[index + 3] = z + next_row
		indices[index + 4] = z + row + 1
		indices[index + 5] = z + row


# CSG meshes must be closed in Godot 4.4, this is the price for fast CSG.
# Making a cube below the terrain.
#
# The walls and bottom get their own vertices with one flat normal per side. CSGMesh3D marks a
# triangle as smooth when its vertex normals differ, and then averages normals of smooth faces
# that share a position. Reusing the terrain edge vertices made every wall triangle "smooth", so
# the box corners blended into the huge fan triangles and broke the shader's triplanar mapping.
func _close_shape(size: float, divs: int, surface_array: Array):
	var vert_list: PackedVector3Array = surface_array[Mesh.ARRAY_VERTEX]
	var normals: PackedVector3Array = surface_array[Mesh.ARRAY_NORMAL]
	
	# Vertices of the bottom quad.
	var center: Vector3 = Vector3(0.5 * size, 0, 0.5 * size)
	var bottom: PackedVector3Array = [
		Vector3(0, -size, 0) - center,
		Vector3(0, -size, size) - center,
		Vector3(size, -size, 0) - center,
		Vector3(size, -size, size) - center,
	]
	
	# Bottom quad.
	_add_shell_triangle(vert_list, normals, Vector3.DOWN, [bottom[0], bottom[1], bottom[3]])
	_add_shell_triangle(vert_list, normals, Vector3.DOWN, [bottom[0], bottom[3], bottom[2]])
	
	# Fill last triangle for each side.
	# Left
	_add_shell_triangle(vert_list, normals, Vector3.LEFT,
		[bottom[1], bottom[0], vert_list[divs]])
	# Right
	_add_shell_triangle(vert_list, normals, Vector3.RIGHT,
		[bottom[2], bottom[3], vert_list[divs * (divs + 1)]])
	# Up
	_add_shell_triangle(vert_list, normals, Vector3.FORWARD,
		[bottom[0], bottom[2], vert_list[0]])
	# Down
	_add_shell_triangle(vert_list, normals, Vector3.BACK,
		[bottom[3], bottom[1], vert_list[divs * (divs + 1) + divs]])
	
	# Connect terrain edges with bottom quad.
	for i in range(divs):
		var left: int = i
		_add_shell_triangle(vert_list, normals, Vector3.LEFT,
			[vert_list[left], vert_list[left + 1], bottom[0]])
		
		var right: int = i + divs * (divs + 1)
		_add_shell_triangle(vert_list, normals, Vector3.RIGHT,
			[vert_list[right + 1], vert_list[right], bottom[3]])
		
		var up: int = divs * i + i
		_add_shell_triangle(vert_list, normals, Vector3.FORWARD,
			[vert_list[up + divs + 1], vert_list[up], bottom[2]])
		
		var down: int = divs + (divs + 1) * i
		_add_shell_triangle(vert_list, normals, Vector3.BACK,
			[vert_list[down], vert_list[down + divs + 1], bottom[1]])


## Append a triangle of the closing cube with unshared vertices and one flat normal.
func _add_shell_triangle(
		vert_list: PackedVector3Array,
		normals: PackedVector3Array,
		normal: Vector3,
		positions: PackedVector3Array) -> void:
	for i in range(3):
		indices.append(vert_list.size())
		vert_list.append(positions[i])
		normals.append(normal)
		uvs.append(SHELL_UV)
