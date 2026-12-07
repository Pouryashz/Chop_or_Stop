@tool
extends Node3D
class_name Forest

# Toute la forêt dans un seul MultiMesh : des milliers d'arbres, un seul nœud dans la scène.
# - Les zones (ForestZone) sont les enfants de ce nœud.
# - Les arbres ne poussent jamais trop près des rails (RailNetwork).
# - À chaque manche, une nouvelle graine (seed) replace les arbres au hasard : personne ne peut les apprendre par cœur.
# - Chaque arbre peut être coupé un par un : find_tree() puis chop().

signal tree_chopped(index: int, position: Vector3, logs: int)

@export var tree_scene: PackedScene: # Le modèle d'arbre (.glb)
	set(v):
		tree_scene = v
		request_generate()
@export var network: RailNetwork # Pour garder les rails dégagés
@export var rail_clearance := 1.2: # Distance minimale entre un arbre et un rail
	set(v):
		rail_clearance = v
		request_generate()
@export var min_spacing := 0.9: # Distance minimale entre deux arbres
	set(v):
		min_spacing = v
		request_generate()
@export var tree_scale := 1.0: # Taille des arbres (mettez la même échelle que vos arbres actuels dans la scène)
	set(v):
		tree_scale = v
		request_generate()
@export var random_yaw := true: # Rotation au hasard autour de l'axe vertical
	set(v):
		random_yaw = v
		request_generate()
@export var scale_jitter := 0.1: # Variation de taille (0.1 = ±10 %)
	set(v):
		scale_jitter = v
		request_generate()
@export var forest_seed := 1: # Graine utilisée dans l'éditeur
	set(v):
		forest_seed = v
		request_generate()
@export var new_seed_each_round := true # En jeu : une nouvelle graine au démarrage
@export var logs_per_tree := 5
@export var chop_time := 4.0 # Secondes pour couper un arbre sec
@export var wet_chop_time := 8.0 # Secondes pour couper un arbre mouillé
@export var fall_time := 0.8 # Durée de la chute de l'arbre coupé
@export_tool_button("Régénérer la forêt") var regenerate_button := request_generate

var trees: Array[Dictionary] = [] # {pos, basis, zone, alive, choppable, wet}
var _parts: Array = [] # [mesh, transform local] pour chaque mesh du modèle d'arbre
var _mmis: Array[MultiMeshInstance3D] = []
var _pending := false


func _ready() -> void:
	if not Engine.is_editor_hint() and new_seed_each_round:
		forest_seed = randi()
	generate()


func request_generate() -> void:
	if not is_inside_tree() or _pending:
		return
	_pending = true
	generate.call_deferred()


# ---------------------------------------------------------------------------
# Génération
# ---------------------------------------------------------------------------

func regenerate(new_seed: int) -> void:
	forest_seed = new_seed
	generate()


func generate() -> void:
	_pending = false
	_read_tree_model()
	var rng := RandomNumberGenerator.new()
	rng.seed = forest_seed
	var zones: Array[Node] = []
	var holes: Array[PackedVector2Array] = []
	for c in get_children():
		if c.has_method("polygon") and c.has_method("area"):
			if c.exclude:
				holes.append(c.polygon())
			else:
				zones.append(c)
	var rails := _rail_grid()
	var taken := {} # grille pour l'espacement entre arbres
	trees.clear()
	for z in zones:
		var poly: PackedVector2Array = z.polygon()
		if poly.size() < 3:
			continue
		var target := int(round(float(z.area()) / 100.0 * float(z.density)))
		var box := _bounds(poly)
		var y: float = (z as Node3D).global_position.y
		var tries := 0
		var placed := 0
		while placed < target and tries < target * 30:
			tries += 1
			var p := Vector2(rng.randf_range(box.position.x, box.end.x), rng.randf_range(box.position.y, box.end.y))
			if not Geometry2D.is_point_in_polygon(p, poly):
				continue
			if _in_any(p, holes) or _near_rail(p, rails) or _near_tree(p, taken):
				continue
			var yaw := rng.randf() * TAU if random_yaw else 0.0
			var s := tree_scale * (1.0 + rng.randf_range(-scale_jitter, scale_jitter))
			var b := Basis(Vector3.UP, yaw).scaled(Vector3.ONE * s)
			trees.append({"pos": Vector3(p.x, y, p.y), "basis": b, "zone": z, "alive": true, "choppable": z.choppable, "wet": z.wet})
			_mark_tree(p, taken)
			placed += 1
	_build_multimesh()


func _read_tree_model() -> void:
	_parts.clear()
	if tree_scene == null:
		return
	var inst := tree_scene.instantiate()
	_collect_meshes(inst, Transform3D.IDENTITY)
	inst.free()


func _collect_meshes(n: Node, xf: Transform3D) -> void:
	var here := xf
	if n is Node3D:
		here = xf * (n as Node3D).transform
	if n is MeshInstance3D and (n as MeshInstance3D).mesh != null:
		_parts.append([(n as MeshInstance3D).mesh, here])
	for c in n.get_children():
		_collect_meshes(c, here)


func _build_multimesh() -> void:
	for m in _mmis:
		m.queue_free()
	_mmis.clear()
	for part in _parts:
		var mm := MultiMesh.new()
		mm.transform_format = MultiMesh.TRANSFORM_3D
		mm.mesh = part[0]
		mm.instance_count = trees.size()
		var mmi := MultiMeshInstance3D.new()
		mmi.multimesh = mm
		mmi.top_level = true # positions en coordonnées du monde
		add_child(mmi) # pas de propriétaire : rien n'est ajouté dans la scène sauvegardée
		_mmis.append(mmi)
	for i in trees.size():
		_apply(i)


func _apply(i: int) -> void:
	var t: Dictionary = trees[i]
	for k in _parts.size():
		var xf := Transform3D(t.basis, t.pos) * (_parts[k][1] as Transform3D)
		if not t.alive:
			xf = Transform3D(Basis().scaled(Vector3.ONE * 0.0001), Vector3(t.pos.x, t.pos.y - 50.0, t.pos.z))
		_mmis[k].multimesh.set_instance_transform(i, xf)


# ---------------------------------------------------------------------------
# Couper un arbre
# ---------------------------------------------------------------------------

# L'arbre vivant le plus proche de world_pos (dans un rayon), ou -1
func find_tree(world_pos: Vector3, radius := 1.0, only_choppable := true) -> int:
	var best := -1
	var best_d := radius * radius
	for i in trees.size():
		var t: Dictionary = trees[i]
		if not t.alive or (only_choppable and not t.choppable):
			continue
		var d := Vector2(t.pos.x - world_pos.x, t.pos.z - world_pos.z).length_squared()
		if d <= best_d:
			best_d = d
			best = i
	return best


# Temps de coupe de cet arbre (sec ou mouillé)
func time_to_chop(i: int) -> float:
	return wet_chop_time if trees[i].wet else chop_time


# Coupe l'arbre : il disparaît du MultiMesh, tombe, et renvoie le nombre de bûches
func chop(i: int) -> int:
	if i < 0 or i >= trees.size() or not trees[i].alive or not trees[i].choppable:
		return 0
	trees[i].alive = false
	_apply(i)
	_fall(i)
	tree_chopped.emit(i, trees[i].pos, logs_per_tree)
	return logs_per_tree


func tree_position(i: int) -> Vector3:
	return trees[i].pos


func alive_count() -> int:
	var n := 0
	for t in trees:
		if t.alive:
			n += 1
	return n


# Un vrai arbre (nœud temporaire) tombe à la place de l'arbre coupé, puis disparaît
func _fall(i: int) -> void:
	if tree_scene == null or Engine.is_editor_hint():
		return
	var t: Dictionary = trees[i]
	var tree := tree_scene.instantiate() as Node3D
	add_child(tree)
	tree.top_level = true
	tree.global_transform = Transform3D(t.basis, t.pos)
	var side := Vector3(randf_range(-1, 1), 0, randf_range(-1, 1)).normalized()
	if side == Vector3.ZERO:
		side = Vector3.RIGHT
	var axis := side.cross(Vector3.UP).normalized()
	var start := tree.global_transform.basis
	var tw := create_tween()
	tw.tween_method(func(a: float) -> void:
		tree.global_transform.basis = Basis(axis, a) * start, 0.0, PI / 2.0, fall_time).set_ease(Tween.EASE_IN).set_trans(Tween.TRANS_QUAD)
	tw.tween_interval(0.4)
	tw.tween_callback(tree.queue_free)


# ---------------------------------------------------------------------------
# Outils
# ---------------------------------------------------------------------------

func _bounds(poly: PackedVector2Array) -> Rect2:
	var r := Rect2(poly[0], Vector2.ZERO)
	for p in poly:
		r = r.expand(p)
	return r


func _in_any(p: Vector2, polys: Array[PackedVector2Array]) -> bool:
	for poly in polys:
		if poly.size() >= 3 and Geometry2D.is_point_in_polygon(p, poly):
			return true
	return false


# Grille des points des rails, pour tester vite la distance
func _rail_grid() -> Dictionary:
	var g := {}
	if network == null:
		return g
	var cell := maxf(rail_clearance, 0.1)
	for sec in network.sections:
		if sec == null or sec.curve == null:
			continue
		for lp in sec.curve.get_baked_points():
			var wp := sec.to_global(lp)
			var key := Vector2i(floori(wp.x / cell), floori(wp.z / cell))
			if not g.has(key):
				g[key] = PackedVector2Array()
			g[key].append(Vector2(wp.x, wp.z))
	return g


func _near_rail(p: Vector2, g: Dictionary) -> bool:
	if g.is_empty():
		return false
	var cell := maxf(rail_clearance, 0.1)
	var k := Vector2i(floori(p.x / cell), floori(p.y / cell))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var pts: Variant = g.get(k + Vector2i(dx, dz))
			if pts == null:
				continue
			for q in (pts as PackedVector2Array):
				if p.distance_to(q) < rail_clearance:
					return true
	return false


func _mark_tree(p: Vector2, g: Dictionary) -> void:
	var cell := maxf(min_spacing, 0.1)
	var k := Vector2i(floori(p.x / cell), floori(p.y / cell))
	if not g.has(k):
		g[k] = PackedVector2Array()
	g[k].append(p)


func _near_tree(p: Vector2, g: Dictionary) -> bool:
	var cell := maxf(min_spacing, 0.1)
	var k := Vector2i(floori(p.x / cell), floori(p.y / cell))
	for dx in range(-1, 2):
		for dz in range(-1, 2):
			var pts: Variant = g.get(k + Vector2i(dx, dz))
			if pts == null:
				continue
			for q in (pts as PackedVector2Array):
				if p.distance_to(q) < min_spacing:
					return true
	return false
