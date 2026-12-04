## Class Responsible to create a MeshInstance3D in the scene.
class_name CSGTerrainBake

var fileDialog: FileDialog = null
var csg_mesh: CSGMesh3D = null
var size: float = 0
var divs: int = 0


func create_mesh(csg_mesh: CSGMesh3D, size: float, divs: int) -> MeshInstance3D:
	# Creating a new meshArray.
	var new_array_mesh: ArrayMesh = ArrayMesh.new()
	new_array_mesh.clear_surfaces()
	
	var old_array_mesh: ArrayMesh = csg_mesh.get_meshes()[1]
	var surfaces_count: int = old_array_mesh.get_surface_count()
	
	# Creating each surface of the mesh.
	for count in range(surfaces_count):
		var old_surface: Array = old_array_mesh.surface_get_arrays(count)
		var old_vertices: PackedVector3Array = old_surface[Mesh.ARRAY_VERTEX]
		var old_uvs: PackedVector2Array = old_surface[Mesh.ARRAY_TEX_UV]

		# The vertex output of CSG Mesh is deindexed, made with triangles.
		# Keeping only triangles that don't touch the bottom quad, plus UV2 for Lightmaps.
		# Normals and tangents are left out because SurfaceTool regenerates them.
		var vertices: PackedVector3Array = []
		var uvs: PackedVector2Array = []
		var uv2: PackedVector2Array = []
		for i in range(0, old_vertices.size(), 3):
			var keep: bool = true
			for j in range(3):
				# The bottom quad is the only where y has the value -size.
				if is_equal_approx(old_vertices[i + j].y, -size):
					keep = false

			if keep == true:
				for j in range(3):
					var vertex: Vector3 = old_vertices[i + j]
					vertices.append(vertex)
					uvs.append(old_uvs[i + j])
					uv2.append(Vector2(0.5, 0.5) + Vector2(vertex.x, vertex.z) / size)

		if vertices.is_empty():
			continue

		var surface: Array = []
		surface.resize(Mesh.ARRAY_MAX)
		surface[Mesh.ARRAY_VERTEX] = vertices
		surface[Mesh.ARRAY_TEX_UV] = uvs
		surface[Mesh.ARRAY_TEX_UV2] = uv2

		# Optimizing surface.
		var st = SurfaceTool.new()
		st.create_from_arrays(surface)
		st.index()
		#st.optimize_indices_for_cache()
		st.generate_normals()
		st.generate_tangents()
		st.commit(new_array_mesh)

		# Set material.
		var old_material: Material = old_array_mesh.surface_get_material(count)
		if is_instance_valid(old_material):
			var new_material = old_material.duplicate(true)
			new_array_mesh.surface_set_material(new_array_mesh.get_surface_count() - 1, new_material)
	
	# Creating the new MeshInstance3D.
	var terrain_mesh: MeshInstance3D = MeshInstance3D.new()
	terrain_mesh.name = csg_mesh.name + "-Mesh"
	terrain_mesh.mesh = new_array_mesh
	terrain_mesh.mesh.lightmap_size_hint = Vector2i(divs * 10, divs * 10)
	
	# Copy Mesh parameters.
	terrain_mesh.transform = csg_mesh.transform
	terrain_mesh.gi_mode = csg_mesh.gi_mode
	terrain_mesh.gi_lightmap_scale = csg_mesh.gi_lightmap_scale
	terrain_mesh.visibility_range_begin = csg_mesh.visibility_range_begin
	terrain_mesh.visibility_range_begin_margin = csg_mesh.visibility_range_begin_margin
	terrain_mesh.visibility_range_end = csg_mesh.visibility_range_end
	terrain_mesh.visibility_range_end_margin = csg_mesh.visibility_range_end_margin
	terrain_mesh.visibility_range_fade_mode = csg_mesh.visibility_range_fade_mode
	
	return terrain_mesh


## Create a file dialog, then call _export_gltf when the file path is chosen.
func export_terrain(_csg_mesh: CSGMesh3D, _size: float, _divs: int) -> void:
	csg_mesh = _csg_mesh
	size = _size
	divs = _divs
	
	# Only one dialog at a time.
	if is_instance_valid(fileDialog):
		fileDialog.queue_free()

	var path = "res://" + csg_mesh.name + ".glb"
	var editorViewport = Engine.get_singleton(&"EditorInterface").get_editor_viewport_3d()
	fileDialog = FileDialog.new()
	editorViewport.add_child(fileDialog, true)

	fileDialog.file_selected.connect(_export_gltf)
	# Also emitted when the dialog is closed, so it doesn't linger.
	fileDialog.canceled.connect(fileDialog.queue_free)
	fileDialog.current_path = path
	fileDialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	fileDialog.access = FileDialog.ACCESS_FILESYSTEM
	fileDialog.set_meta("_created_by", csg_mesh)
	fileDialog.popup(Rect2i(100, 100, 600, 400))


## Export the mesh to GLTF file.
func _export_gltf(path: String):
	# Creating the new mesh. It doesn't need to be in the tree to be exported.
	var mesh = create_mesh(csg_mesh, size, divs)

	# Saving GLTF file.
	var gltf_document_save := GLTFDocument.new()
	var gltf_state_save := GLTFState.new()
	gltf_document_save.append_from_scene(mesh, gltf_state_save)
	gltf_document_save.write_to_filesystem(gltf_state_save, path)

	# Cleaning.
	fileDialog.queue_free()
	mesh.free()
	Engine.get_singleton(&"EditorInterface").get_resource_filesystem().scan_sources()
