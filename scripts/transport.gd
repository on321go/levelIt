class_name Transport
extends Heli
## Troop helicopter (trench line): flies a squad in from the enemy corner,
## lands by the drop point, the squad jumps out, it leaves. Shootable like the
## extraction bird (hp 2: a clean Hellfire); killed with the squad aboard, the
## squad is thrown out at the crash site.

var squad: Squad = null


static func create_transport(sq: Squad) -> Transport:
	var t := Transport.new()
	t.mass = 6.0
	t.hp = 2.0
	t.kill_score = 900
	t.squad = sq
	t._build()
	for m in t._hull:
		m.material_override = Palette.mat(Palette.ARMY_PANTS)
	return t


func _ready() -> void:
	super()
	remove_from_group("heli")
	add_to_group("transports")


func _on_landed() -> void:
	super()
	if squad and is_instance_valid(squad):
		var h := -global_transform.basis.z
		h.y = 0.0
		squad.deploy_at(global_position, h.normalized() if h.length() > 0.1 else Vector3(0, 0, 1))
		squad.vehicle = null
		squad = null
	get_tree().create_timer(2.5, false, false, true).timeout.connect(lift_off)


func destroy(from: Vector3, power: float) -> void:
	if is_destroyed:
		return
	super.destroy(from, power)
	if squad and is_instance_valid(squad):
		squad.eject(global_position)
		squad = null
