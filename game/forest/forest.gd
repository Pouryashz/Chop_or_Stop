@tool
extends Node3D
class_name Forest

signal tree_chopped(index: int, position: Vector3, logs: int)
signal regenerated(tree_count: int)

@export_tool_button("Regenerate", "Reload") var _regenerate_button := regenerate
@export_tool_button("New seed", "RandomNumberGenerator") var _new_seed_button := _editor_new_seed

@export_group("Trees")
@export var tree_scene: PackedScene = preload("res://game/assets/working/Tree_1.glb")
@export var tree_scale := 13.0
@export_range(0.0, 0.5) var size_variation := 0.1
@export var random_rotation := true
@export_range(-1, 7) var detail_lod := 5

@export_group("Placement")
@export var cell_size := 0.25
@export var min_spacing := 0.45
@export var rail_network: Node
@export var rail_clearance := 0.6
@export var max_trees := 20000
@export var chunk_size := 8.0

@export_group("Seed")
@export var forest_seed := 1899
@export var new_seed_on_start := true

@export_group("Chopping")
@export var logs_per_tree := 5
@export var dry_chop_time := 4.0
@export var wet_chop_time := 8.0
@export var fall_duration := 1.4
@export var stump_height := 0.011

static var _split_cache := {}
static var _lod_cache := {}

var _chunks := {}
var _chunk_key: Array[Vector2i] = []
var _chunk_slot := PackedInt32Array()
var _stump_mmi: MultiMeshInstance3D
var _stump_count := 0
var _mesh: Mesh
var _mesh_xf := Transform3D.IDENTITY
var _xf: Array[Transform3D] = []
var _pos := PackedVector3Array()
var _alive := PackedByteArray()
var _choppable := PackedByteArray()
var _wet := PackedByteArray()
var _grid := {}
var _dirty := false
var _signature := ""


func _ready() -> void:
	if not Engine.is_editor_hint() and new_seed_on_start:
		new_round()
	else:
		regenerate()
	if not Engine.is_editor_hint():
		_split_mesh()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	if _dirty or _make_signature() != _signature:
		regenerate()


func _make_signature() -> String:
	return str([tree_scene, tree_scale, size_variation, random_rotation, detail_lod, cell_size, min_spacing,
		rail_network, rail_clearance, max_trees, chunk_size, forest_seed])


func queue_regenerate() -> void:
	_dirty = true


func new_round(seed_value := -1) -> int:
	forest_seed = seed_value if seed_value >= 0 else randi() % 2147483647
	regenerate()
	return forest_seed


func _editor_new_seed() -> void:
	new_round()


func regenerate() -> void:
	_dirty = false
	_signature = _make_signature()
	_xf.clear()
	_pos.clear()
	_alive.clear()
	_choppable.clear()
	_wet.clear()
	_grid.clear()
	_chunk_key.clear()
	_chunk_slot.clear()
	for c in _chunks.values():
		c.free()
	_chunks.clear()
	_stump_count = 0
	if _stump_mmi:
		_stump_mmi.multimesh = null

	_mesh = _load_mesh()
	if _mesh == null:
		return

	var zones: Array[ForestZone] = []
	var exclude_polys: Array[PackedVector2Array] = []
	for c in get_children():
		if c is ForestZone:
			if c.exclude:
				exclude_polys.append(c.get_polygon())
			else:
				zones.append(c)
	var rails := _rail_grid()

	var rng := RandomNumberGenerator.new()
	rng.seed = forest_seed
	var inv := global_transform.affine_inverse()
	for zone in zones:
		var poly := zone.get_polygon()
		if poly.size() < 3 or zone.density <= 0.0:
			continue
		var target := roundi(zone.get_area() * zone.density / (100.0 * cell_size * cell_size))
		var box := Rect2(poly[0], Vector2.ZERO)
		for p in poly:
			box = box.expand(p)
		var placed := 0
		var tries := 0
		while placed < target and tries < target * 25 and _pos.size() < max_trees:
			tries += 1
			var p := Vector2(rng.randf_range(box.position.x, box.end.x), rng.randf_range(box.position.y, box.end.y))
			var yaw := rng.randf_range(0.0, TAU)
			var size := 1.0 + rng.randf_range(-size_variation, size_variation)
			if not Geometry2D.is_point_in_polygon(p, poly):
				continue
			if _in_any(p, exclude_polys) or _near_rail(p, rails) or _near_tree(p):
				continue
			var world := Vector3(p.x, global_position.y, p.y)
			var b := Basis(Vector3.UP, yaw if random_rotation else 0.0).scaled(Vector3.ONE * tree_scale * size)
			_add_tree(inv * Transform3D(b, world), world, zone.choppable, zone.wet)
			placed += 1

	_build_chunks()
	regenerated.emit(_xf.size())


func _build_chunks() -> void:
	var groups := {}
	for i in _xf.size():
		var k := Vector2i(floori(_pos[i].x / chunk_size), floori(_pos[i].z / chunk_size))
		if not groups.has(k):
			groups[k] = PackedInt32Array()
		_chunk_key.append(k)
		_chunk_slot.append(groups[k].size())
		groups[k].append(i)
	for k in groups:
		var list: PackedInt32Array = groups[k]
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = _mesh
		mm.instance_count = list.size()
		for j in list.size():
			mm.set_instance_transform(j, _xf[list[j]] * _mesh_xf)
		var mmi := MultiMeshInstance3D.new()
		mmi.name = "_Trees_%d_%d" % [k.x, k.y]
		mmi.multimesh = mm
		add_child(mmi, false, Node.INTERNAL_MODE_FRONT)
		_chunks[k] = mmi


func _add_tree(xf: Transform3D, world: Vector3, choppable: bool, wet: bool) -> void:
	var i := _xf.size()
	_xf.append(xf)
	_pos.append(world)
	_alive.append(1)
	_choppable.append(1 if choppable else 0)
	_wet.append(1 if wet else 0)
	var key := _cell(Vector2(world.x, world.z))
	if not _grid.has(key):
		_grid[key] = PackedInt32Array()
	_grid[key].append(i)


func _load_mesh() -> Mesh:
	if tree_scene == null:
		return null
	var model := tree_scene.instantiate()
	var found := model.find_children("*", "MeshInstance3D", true, false)
	var mi: MeshInstance3D = model if model is MeshInstance3D else (found[0] if not found.is_empty() else null)
	var mesh: Mesh = null
	if mi:
		mesh = mi.mesh
		_mesh_xf = Transform3D.IDENTITY
		var n: Node = mi
		while n != model and n is Node3D:
			_mesh_xf = (n as Node3D).transform * _mesh_xf
			n = n.get_parent()
		if mi.material_override and mesh:
			mesh = mesh.duplicate()
			for s in mesh.get_surface_count():
				mesh.surface_set_material(s, mi.material_override)
	model.free()
	if mesh is ArrayMesh and detail_lod >= 0:
		mesh = _reduced_mesh(mesh, detail_lod)
	return mesh


func _reduced_mesh(mesh: ArrayMesh, level: int) -> Mesh:
	var key := "%d|%d" % [mesh.get_instance_id(), level]
	if _lod_cache.has(key):
		return _lod_cache[key]
	var out := ArrayMesh.new()
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var surf := RenderingServer.mesh_get_surface(mesh.get_rid(), s)
		var lods: Array = surf.get("lods", [])
		var count: int = surf.get("index_count", 0)
		if lods.is_empty() or arrays[Mesh.ARRAY_INDEX] == null or count == 0:
			out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
			continue
		var data: PackedByteArray = lods[mini(level, lods.size() - 1)]["index_data"]
		var full: PackedByteArray = surf["index_data"]
		var idx := PackedInt32Array()
		if full.size() / count == 2:
			idx.resize(data.size() / 2)
			for i in idx.size():
				idx[i] = data.decode_u16(i * 2)
		else:
			idx = data.to_int32_array()
		var vcount: int = (arrays[Mesh.ARRAY_VERTEX] as PackedVector3Array).size()
		var remap := PackedInt32Array()
		remap.resize(vcount)
		remap.fill(-1)
		var used := PackedInt32Array()
		for i in idx.size():
			var v := idx[i]
			if remap[v] == -1:
				remap[v] = used.size()
				used.append(v)
			idx[i] = remap[v]
		var copy := []
		copy.resize(Mesh.ARRAY_MAX)
		for a in Mesh.ARRAY_MAX:
			var src = arrays[a]
			if a == Mesh.ARRAY_INDEX or src == null or a >= Mesh.ARRAY_CUSTOM0 and a <= Mesh.ARRAY_CUSTOM3:
				continue
			var per: int = src.size() / vcount
			if per == 0 or src.size() % vcount != 0:
				continue
			var dst = src.duplicate()
			dst.resize(used.size() * per)
			for j in used.size():
				for k in per:
					dst[j * per + k] = src[used[j] * per + k]
			copy[a] = dst
		copy[Mesh.ARRAY_INDEX] = idx
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, copy)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
	_lod_cache[key] = out
	return out


func _in_any(p: Vector2, polys: Array[PackedVector2Array]) -> bool:
	for poly in polys:
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


func _cell(p: Vector2) -> Vector2i:
	return Vector2i(floori(p.x / min_spacing), floori(p.y / min_spacing))


func _near_tree(p: Vector2) -> bool:
	var c := _cell(p)
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for i in _grid.get(c + Vector2i(dx, dz), PackedInt32Array()):
				if Vector2(_pos[i].x, _pos[i].z).distance_to(p) < min_spacing:
					return true
	return false


func _rail_grid() -> Dictionary:
	var grid := {}
	if rail_network == null or rail_clearance <= 0.0:
		return grid
	for sec in _rail_sections():
		var length := sec.curve.get_baked_length()
		var k := sec.global_basis.get_scale().x
		var n := maxi(int(length * k / 0.1), 1)
		for i in n + 1:
			var w := sec.to_global(sec.curve.sample_baked(length * float(i) / float(n)))
			var p := Vector2(w.x, w.z)
			var key := Vector2i(floori(p.x / rail_clearance), floori(p.y / rail_clearance))
			if not grid.has(key):
				grid[key] = PackedVector2Array()
			grid[key].append(p)
	return grid


func _rail_sections() -> Array[Path3D]:
	var out: Array[Path3D] = []
	var list = rail_network.get("sections")
	if list == null:
		return out
	for s in list:
		var p: Node = s if s is Node else rail_network.get_node_or_null(s) if s is NodePath else null
		if p is Path3D and p.curve:
			out.append(p)
	return out


func _near_rail(p: Vector2, rails: Dictionary) -> bool:
	var c := Vector2i(floori(p.x / rail_clearance), floori(p.y / rail_clearance))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			for q in rails.get(c + Vector2i(dx, dz), PackedVector2Array()):
				if q.distance_to(p) < rail_clearance:
					return true
	return false


func find_tree(click_pos: Vector3, radius: float) -> int:
	var p := Vector2(click_pos.x, click_pos.z)
	var r := ceili(radius / min_spacing)
	var c := _cell(p)
	var best := -1
	var best_d := radius
	for dx in range(-r, r + 1):
		for dz in range(-r, r + 1):
			for i in _grid.get(c + Vector2i(dx, dz), PackedInt32Array()):
				if _alive[i] == 0 or _choppable[i] == 0:
					continue
				var d := Vector2(_pos[i].x, _pos[i].z).distance_to(p)
				if d <= best_d:
					best_d = d
					best = i
	return best


func time_to_chop(index: int) -> float:
	if not _valid(index):
		return 0.0
	return wet_chop_time if _wet[index] == 1 else dry_chop_time


func chop(index: int, fall_dir := Vector3.ZERO) -> int:
	if not _valid(index) or _alive[index] == 0 or _choppable[index] == 0:
		return 0
	_alive[index] = 0
	var xf := _xf[index]
	var chunk: MultiMeshInstance3D = _chunks[_chunk_key[index]]
	chunk.multimesh.set_instance_transform(_chunk_slot[index], Transform3D(Basis.from_scale(Vector3.ZERO), xf.origin))

	var parts := _split_mesh()
	if not parts.is_empty():
		_show_stump(index, parts[0])
		if is_inside_tree():
			_spawn_falling(xf, parts[1], fall_dir)
	tree_chopped.emit(index, _pos[index], logs_per_tree)
	return logs_per_tree


func _show_stump(index: int, stump_mesh: Mesh) -> void:
	if _stump_mmi == null:
		_stump_mmi = MultiMeshInstance3D.new()
		_stump_mmi.name = "_Stumps"
		add_child(_stump_mmi, false, Node.INTERNAL_MODE_FRONT)
	if _stump_mmi.multimesh == null:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = stump_mesh
		mm.instance_count = _xf.size()
		mm.visible_instance_count = 0
		_stump_mmi.multimesh = mm
	_stump_mmi.multimesh.set_instance_transform(_stump_count, _xf[index] * _mesh_xf)
	_stump_count += 1
	_stump_mmi.multimesh.visible_instance_count = _stump_count


func _spawn_falling(xf: Transform3D, top_mesh: Mesh, fall_dir: Vector3) -> void:
	var mi := MeshInstance3D.new()
	mi.mesh = top_mesh
	mi.position = Vector3(0, -stump_height, 0)
	var falling := FallingTree.new()
	falling.add_child(mi)
	if fall_dir == Vector3.ZERO:
		var a := randf() * TAU
		fall_dir = Vector3(cos(a), 0, sin(a))
	falling.fall_dir = fall_dir
	falling.duration = fall_duration
	falling.top_level = true
	falling.transform = (global_transform * xf * _mesh_xf).translated_local(Vector3(0, stump_height, 0))
	add_child(falling)


func _split_mesh() -> Array:
	if _mesh == null or not _mesh is ArrayMesh:
		return []
	var key := "%d|%f" % [_mesh.get_instance_id(), stump_height]
	if _split_cache.has(key):
		return _split_cache[key]
	var stump := ArrayMesh.new()
	var top := ArrayMesh.new()
	for s in _mesh.get_surface_count():
		var arrays := _mesh.surface_get_arrays(s)
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var idx = arrays[Mesh.ARRAY_INDEX]
		if idx == null:
			idx = PackedInt32Array(range(verts.size()))
		var low := PackedInt32Array()
		var high := PackedInt32Array()
		var limit := stump_height * 3.0
		for t in range(0, idx.size(), 3):
			var a: int = idx[t]
			var b: int = idx[t + 1]
			var c: int = idx[t + 2]
			if verts[a].y + verts[b].y + verts[c].y < limit:
				low.append_array([a, b, c])
			else:
				high.append_array([a, b, c])
		var mat := _mesh.surface_get_material(s)
		for pair in [[stump, low], [top, high]]:
			if pair[1].is_empty():
				continue
			var copy := arrays.duplicate()
			copy[Mesh.ARRAY_INDEX] = pair[1]
			pair[0].add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, copy)
			pair[0].surface_set_material(pair[0].get_surface_count() - 1, mat)
	_split_cache[key] = [stump, top]
	return _split_cache[key]


func set_wet_in_radius(center: Vector3, radius: float, wet := true) -> int:
	var n := 0
	for i in _pos.size():
		if Vector2(_pos[i].x - center.x, _pos[i].z - center.z).length() <= radius:
			_wet[i] = 1 if wet else 0
			n += 1
	return n


func tree_count() -> int:
	return _pos.size()


func get_tree_position(index: int) -> Vector3:
	return _pos[index] if _valid(index) else Vector3.ZERO


func is_alive(index: int) -> bool:
	return _valid(index) and _alive[index] == 1


func is_choppable(index: int) -> bool:
	return _valid(index) and _choppable[index] == 1


func is_wet(index: int) -> bool:
	return _valid(index) and _wet[index] == 1


func _valid(index: int) -> bool:
	return index >= 0 and index < _pos.size()
