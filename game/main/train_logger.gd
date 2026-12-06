extends Node

# Affiche dans Output chaque changement de tronçon du train,
# avec la position du train sur la voie et dans le monde.

@export var train: PathFollow3D # Le nœud Train

var _last: Node = null


func _physics_process(_delta: float) -> void:
	if train == null:
		return
	var section := train.get_parent()
	if section == _last:
		return
	var model := train.get_child(0) as Node3D if train.get_child_count() > 0 else null
	var model_pos := model.global_position if model else Vector3.ZERO
	if _last == null:
		print("[TrainLogger] Start on %s | progress %.2f | train %s | loco %s" % [
			section.name, train.progress, train.global_position.snappedf(0.001), model_pos.snappedf(0.001)])
	else:
		print("[TrainLogger] %s -> %s | progress %.2f | direction %d | train %s | loco %s" % [
			_last.name, section.name, train.progress, train.facing,
			train.global_position.snappedf(0.001), model_pos.snappedf(0.001)])
	_last = section
