@tool
extends Node3D
class_name WesternBuilding

# Bâtiment western à fausse façade, construit en code.
# Tous les réglages sont dans l'inspecteur et le bâtiment se met à jour tout de suite dans l'éditeur.
# L'avant du bâtiment regarde vers +Z. L'origine est au centre de l'emprise, au sol.
# Les pièces générées ne sont pas enregistrées dans la scène (elles sont refaites au chargement).

enum Front { NONE, SQUARE, STEPPED, PEAKED }
enum Roof { GABLE, FLAT, SHED }

@export var width := 1.2
@export var depth := 1.0
@export var wall_height := 0.5 # Hauteur des murs (tous les étages)
@export_range(1, 3) var floors := 1
@export var roof := Roof.GABLE
@export var roof_height := 0.22
@export var front := Front.SQUARE # Forme de la fausse façade
@export var front_height := 0.75 # Haut de la fausse façade
@export var sign_text := ""
@export var porch := true
@export var porch_depth := 0.28
@export var balcony := false # Balcon au-dessus du porche (si 2 étages ou plus)
@export var saloon_doors := false
@export var steeple := false # Clocher au-dessus de la façade (église)
@export var door_offset := 0.0 # Position de la porte (-1 = à gauche, 1 = à droite)
@export var windows := 2 # Fenêtres par étage sur la façade
@export var side_windows := 2 # Fenêtres par étage sur chaque côté
@export_range(0.0, 1.0) var wall_tone := 0.55 # Gris des murs (0 = noir, 1 = blanc)
@export_range(0.0, 1.0) var roof_tone := 0.25
@export_range(0.0, 1.0) var trim_tone := 0.85

const DOOR := Vector2(0.13, 0.24)
const WINDOW := Vector2(0.11, 0.15)

static var _materials := {}
var _root: Node3D
var _signature := ""


func _ready() -> void:
	_rebuild()
	set_process(Engine.is_editor_hint())


func _process(_delta: float) -> void:
	if _make_signature() != _signature:
		_rebuild()


func _make_signature() -> String:
	return str([width, depth, wall_height, floors, roof, roof_height, front, front_height, sign_text,
		porch, porch_depth, balcony, saloon_doors, steeple, door_offset, windows, side_windows,
		wall_tone, roof_tone, trim_tone])


# ---------------------------------------------------------------------------
# Construction
# ---------------------------------------------------------------------------

func _rebuild() -> void:
	_signature = _make_signature()
	if _root:
		_root.free()
	_root = Node3D.new()
	_root.name = "_Generated"
	add_child(_root, false, Node.INTERNAL_MODE_FRONT)

	var wall := _mat(wall_tone)
	var trim := _mat(trim_tone)
	var dark := _mat(0.08)
	var roof_mat := _mat(roof_tone)
	var floor_h := wall_height / float(floors)
	var fz := depth / 2.0

	# Murs + planches d'angle
	_box(Vector3(width, wall_height, depth), Vector3(0, wall_height / 2.0, 0), wall)
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(Vector3(0.03, wall_height, 0.03), Vector3(sx * width / 2.0, wall_height / 2.0, sz * depth / 2.0), trim)
	# Soubassement
	_box(Vector3(width + 0.02, 0.04, depth + 0.02), Vector3(0, 0.02, 0), _mat(wall_tone * 0.6))

	# Toit
	match roof:
		Roof.GABLE:
			var prism := PrismMesh.new()
			prism.size = Vector3(width + 0.1, roof_height, depth + 0.1)
			_mesh(prism, Vector3(0, wall_height + roof_height / 2.0, 0), roof_mat)
		Roof.FLAT:
			_box(Vector3(width + 0.06, 0.04, depth + 0.06), Vector3(0, wall_height + 0.02, 0), roof_mat)
		Roof.SHED:
			var slope := atan2(roof_height, depth)
			var len := sqrt(depth * depth + roof_height * roof_height) + 0.1
			_box(Vector3(width + 0.08, 0.03, len), Vector3(0, wall_height + roof_height / 2.0, 0), roof_mat, Vector3(-slope, 0, 0))

	# Fausse façade (cache le toit vu de face)
	var top := wall_height
	if front != Front.NONE:
		top = maxf(front_height, wall_height)
		var fh := top - wall_height
		if fh > 0.0:
			_box(Vector3(width + 0.04, fh, 0.03), Vector3(0, wall_height + fh / 2.0, fz + 0.015), wall)
		_box(Vector3(width + 0.1, 0.035, 0.07), Vector3(0, top, fz + 0.02), trim) # corniche
		if front == Front.STEPPED:
			_box(Vector3(width * 0.5, 0.1, 0.03), Vector3(0, top + 0.05, fz + 0.015), wall)
			_box(Vector3(width * 0.5 + 0.06, 0.03, 0.06), Vector3(0, top + 0.1, fz + 0.02), trim)
			top += 0.1
		elif front == Front.PEAKED:
			var peak := PrismMesh.new()
			peak.size = Vector3(width * 0.6, 0.14, 0.03)
			_mesh(peak, Vector3(0, top + 0.07, fz + 0.015), wall)
			top += 0.14

	# Clocher
	if steeple:
		var tw := minf(width * 0.35, 0.36)
		var th := 0.45
		var tz := fz - tw / 2.0
		_box(Vector3(tw, th, tw), Vector3(0, top + th / 2.0 - 0.05, tz), wall)
		_box(Vector3(tw * 0.45, th * 0.4, tw + 0.01), Vector3(0, top + th * 0.6, tz), dark) # abat-son
		_box(Vector3(tw + 0.05, 0.03, tw + 0.05), Vector3(0, top + th - 0.05, tz), trim)
		var spire := CylinderMesh.new()
		spire.top_radius = 0.0
		spire.bottom_radius = tw * 0.72
		spire.height = 0.45
		spire.radial_segments = 4
		_mesh(spire, Vector3(0, top + th + 0.175, tz), roof_mat, Vector3(0, PI / 4.0, 0))
		_box(Vector3(0.012, 0.12, 0.012), Vector3(0, top + th + 0.46, tz), dark)
		_box(Vector3(0.07, 0.012, 0.012), Vector3(0, top + th + 0.48, tz), dark)

	# Enseigne
	if sign_text != "":
		var sy := (wall_height + maxf(front_height, wall_height)) / 2.0 if front != Front.NONE else wall_height - 0.08
		if front == Front.NONE or front_height - wall_height < 0.12:
			sy = wall_height - 0.07
		var sw := width * 0.8
		_box(Vector3(sw + 0.03, 0.12, 0.012), Vector3(0, sy, fz + 0.036), dark)
		_box(Vector3(sw, 0.1, 0.015), Vector3(0, sy, fz + 0.04), trim)
		var label := Label3D.new()
		label.text = sign_text
		label.font_size = 48
		label.outline_size = 0
		label.modulate = Color(0.08, 0.08, 0.08)
		label.shaded = false
		label.double_sided = false
		label.pixel_size = minf(0.0016, sw * 0.9 / (float(sign_text.length()) * 0.62 * 48.0))
		label.position = Vector3(0, sy, fz + 0.049)
		_root.add_child(label)

	# Porte et fenêtres de la façade
	var slots := windows + 1
	var door_slot := clampi(roundi((door_offset + 1.0) / 2.0 * float(slots - 1)), 0, slots - 1)
	for f in floors:
		var base := float(f) * floor_h
		for i in slots:
			var x := (float(i) + 0.5) / float(slots) * width - width / 2.0
			if f == 0 and i == door_slot:
				_door(Vector3(x, 0.04, fz))
			elif f > 0 or slots > 1:
				_window(Vector3(x, base + floor_h * 0.55, fz), 0.0)

	# Fenêtres sur les côtés
	for f in floors:
		var base := float(f) * floor_h
		for i in side_windows:
			var z := (float(i) + 0.5) / float(side_windows) * depth - depth / 2.0
			_window(Vector3(-width / 2.0, base + floor_h * 0.55, z), -PI / 2.0)
			_window(Vector3(width / 2.0, base + floor_h * 0.55, z), PI / 2.0)

	# Porche avec auvent
	if porch:
		var pz := fz + porch_depth / 2.0
		var ah := minf(floor_h * 0.95, 0.38)
		_box(Vector3(width + 0.04, 0.03, porch_depth), Vector3(0, 0.03, pz), _mat(wall_tone * 0.75))
		for sx in [-1.0, -0.33, 0.33, 1.0]:
			_box(Vector3(0.025, ah, 0.025), Vector3(sx * (width / 2.0 - 0.02), ah / 2.0 + 0.03, fz + porch_depth - 0.02), trim)
		_box(Vector3(width + 0.08, 0.02, porch_depth + 0.06), Vector3(0, ah + 0.04, pz + 0.01), roof_mat, Vector3(0.12, 0, 0))
		if balcony and floors >= 2:
			var by := ah + 0.06
			_box(Vector3(width + 0.04, 0.015, 0.02), Vector3(0, by + 0.08, fz + porch_depth - 0.02), trim)
			var n := int(width / 0.06)
			for k in n + 1:
				var bx := -width / 2.0 + float(k) * width / float(n)
				_box(Vector3(0.01, 0.08, 0.01), Vector3(bx, by + 0.04, fz + porch_depth - 0.02), trim)


func _door(pos: Vector3) -> void:
	var trim := _mat(trim_tone)
	_box(Vector3(DOOR.x + 0.04, DOOR.y + 0.03, 0.012), Vector3(pos.x, pos.y + DOOR.y / 2.0 + 0.005, pos.z + 0.006), trim)
	_box(Vector3(DOOR.x, DOOR.y, 0.016), Vector3(pos.x, pos.y + DOOR.y / 2.0, pos.z + 0.008), _mat(0.06))
	if saloon_doors:
		for s in [-1.0, 1.0]:
			_box(Vector3(DOOR.x / 2.0 - 0.006, DOOR.y * 0.45, 0.012), Vector3(pos.x + s * DOOR.x / 4.0, pos.y + DOOR.y * 0.45, pos.z + 0.02), _mat(wall_tone * 0.8))


func _window(pos: Vector3, yaw: float) -> void:
	var b := Basis(Vector3.UP, yaw)
	var out := b * Vector3(0, 0, 1)
	_box(Vector3(WINDOW.x + 0.03, WINDOW.y + 0.03, 0.012), pos + out * 0.006, _mat(trim_tone), Vector3(0, yaw, 0))
	_box(Vector3(WINDOW.x, WINDOW.y, 0.016), pos + out * 0.008, _mat(0.1), Vector3(0, yaw, 0))
	_box(Vector3(WINDOW.x, 0.012, 0.02), pos + out * 0.01, _mat(trim_tone), Vector3(0, yaw, 0)) # croisillon
	_box(Vector3(WINDOW.x + 0.05, 0.015, 0.03), pos + out * 0.012 - Vector3(0, WINDOW.y / 2.0 + 0.012, 0), _mat(trim_tone), Vector3(0, yaw, 0))


# ---------------------------------------------------------------------------
# Outils
# ---------------------------------------------------------------------------

func _box(size: Vector3, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var m := BoxMesh.new()
	m.size = size
	return _mesh(m, pos, mat, rot)


func _mesh(m: Mesh, pos: Vector3, mat: Material, rot := Vector3.ZERO) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	mi.mesh = m
	mi.material_override = mat
	mi.position = pos
	mi.rotation = rot
	_root.add_child(mi)
	return mi


static func _mat(tone: float) -> StandardMaterial3D:
	var key := snappedf(clampf(tone, 0.0, 1.0), 0.01)
	if not _materials.has(key):
		var m := StandardMaterial3D.new()
		m.albedo_color = Color(key, key, key)
		m.roughness = 0.9
		_materials[key] = m
	return _materials[key]
