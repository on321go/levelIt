class_name Hud
extends CanvasLayer
## Score / chain / meter / weapon picker. Built in code, thumb-sized.

signal weapon_selected(index: int)
signal new_map_requested
signal merge_toggle_requested   # dev: per-building merged mesh on/off, same seed (perf A/B)
signal skip_requested
signal next_map_requested
signal tier_cycle_requested
signal scope_requested
signal daily_requested
signal upgrade_requested(key: String)
signal boost_requested(key: String)
signal pause_requested(on: bool)
signal play_requested
signal title_requested
signal howto_requested(on: bool)
signal name_entered(name: String)
signal boards_requested
signal tutorial_requested

var _score: Label
var _locked: Label
var _mult: Label
var _chain_bar: ProgressBar
var _wreck: Label
var _hvts: Label
var _btn_next: Button
var _seed: Label
var _meter: ProgressBar
var _tokens: Label
var _cool: ProgressBar
var _btn_hellfire: Button
var _btn_tomahawk: Button
var _btn_howitzer: Button
var _btn_gunrun: Button
var _btn_thermite: Button
var _btn_drone: Button
var _btn_recon: Button
var _btn_scope: Button
var _best: Label
var _perf: Label
var _perf_t := 0.0
var _pips: Label
var _pip_bar: ProgressBar
var _toast: Label
var _toast_tw: Tween
var _scope: Control
var _rounds: Label
var _result: PanelContainer
var _result_title: Label
var _result_body: Label
var _cross: Control
var _shop: PanelContainer
var _shop_title: Label
var _shop_info: Label
var _shop_rows: VBoxContainer
var _shop_kind := ""   # "garage" or "boost"
var _pause: PanelContainer
var _btn_pause: Button
var _setting_btns: Dictionary = {}
var _title: Control
var _fade: ColorRect   # travel haze between sectors (under the title, over everything else)
var _title_sub: Label
var _title_bank: Label
var _game_ui: Array[Control] = []
var _howto: PanelContainer
var _rampage: Label
var _hint: Label
var _hint_tw: Tween
var _btn_continue: Button
var _entry: PanelContainer
var _entry_letters: Array[Label] = []
var _entry_idx: Array[int] = [0, 0, 0]
var _entry_info: Label
var _boards: PanelContainer
var _boards_rows: VBoxContainer
var _boards_tabs: HBoxContainer
var _boards_key := "all"
var _board_keys: Array[Array] = []   # [label, key]
var _continue_text := ""
# Dev affordances (TIER picker, NEW MAP) show in debug builds and the editor only.
static var DEV := OS.is_debug_build() or OS.has_feature("editor")

## iOS system colours (light): the HUD's buttons use these so they read like
## native controls (Joey, 2026-11-03). Weapons run cold → hot by cost.
const IOS := {
	"red": Color("FF3B30"), "orange": Color("FF9500"), "yellow": Color("FFCC00"),
	"green": Color("34C759"), "mint": Color("00C7BE"), "teal": Color("30B0C7"),
	"cyan": Color("32ADE6"), "blue": Color("007AFF"), "indigo": Color("5856D6"),
	"purple": Color("AF52DE"), "pink": Color("FF2D55"), "gray": Color("8E8E93"),
}

var _line: Line2D
var _line_cap: Line2D
var _mb := 28.0   # bottom margin incl. the device safe area (home indicator)

const BTN_H := 104.0
const BTN_W := 260.0
const MENU_BTN := 108.0


func _ready() -> void:
	add_to_group("hud")
	process_mode = Node.PROCESS_MODE_ALWAYS   # the pause panel must work while paused
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	var margin := 28.0
	# Device safe area (notch / home indicator) in canvas units.
	var win := Vector2(DisplayServer.window_get_size())
	var safe := DisplayServer.get_display_safe_area()
	var canvas := get_viewport().get_visible_rect().size
	var k := canvas.y / maxf(win.y, 1.0)
	var safe_top := float(safe.position.y) * k
	var safe_bottom := (win.y - float(safe.position.y + safe.size.y)) * k
	var top := maxf(70.0, safe_top + 12.0)
	_mb = margin + safe_bottom
	var mb := _mb

	# Readability over a bright map: the info clusters sit on translucent cards.
	var tlp := _card(root)
	tlp.position = Vector2(margin, top)
	_game_ui.append(tlp)
	var tl := VBoxContainer.new()
	tl.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tlp.add_child(tl)
	_score = _label(tl, "0", 52, Color.WHITE)
	_locked = _label(tl, "", 22, IOS["yellow"])
	_locked.visible = false
	var row := HBoxContainer.new()
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_theme_constant_override("separation", 12)
	tl.add_child(row)
	_mult = _label(row, "", 34, Color("E8A33A"))
	_chain_bar = _bar(Vector2(150, 12), Color("E8A33A"))
	_chain_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(_chain_bar)

	# One big, obvious control: the menu. Everything that used to be a flat
	# label up here (pause, daily, garage, boost, new map, tier picker) lives
	# in the menu panel now.
	_btn_pause = _button("☰", Color(0.1, 0.1, 0.12, 0.82), MENU_BTN, MENU_BTN)
	_btn_pause.add_theme_font_size_override("font_size", 52)
	_btn_pause.anchor_left = 1.0
	_btn_pause.anchor_right = 1.0
	_btn_pause.offset_left = -(margin + MENU_BTN)
	_btn_pause.offset_right = -margin
	_btn_pause.offset_top = top
	_btn_pause.offset_bottom = top + MENU_BTN
	_btn_pause.pressed.connect(func() -> void: pause_requested.emit(true))
	root.add_child(_btn_pause)
	_game_ui.append(_btn_pause)

	var trp := _card(root)
	trp.anchor_left = 1.0
	trp.anchor_right = 1.0
	trp.offset_left = -margin
	trp.offset_right = -margin
	trp.offset_top = top + MENU_BTN + 10.0
	trp.offset_bottom = top + MENU_BTN + 10.0
	trp.grow_horizontal = Control.GROW_DIRECTION_BEGIN   # grows leftward to fit, never past the edge
	trp.grow_vertical = Control.GROW_DIRECTION_END
	_game_ui.append(trp)
	var tr := VBoxContainer.new()
	tr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	trp.add_child(tr)
	_wreck = _label(tr, "WRECKED 0%", 30, Color.WHITE)
	_wreck.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_hvts = _label(tr, "", 30, Color("FF6A5E"))
	_hvts.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_seed = _label(tr, "", 22, Color.WHITE)
	_seed.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_best = _label(tr, "", 22, Color.WHITE)
	_best.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	# Perf readout: fps · draw calls · k primitives (previous frame). Dev only —
	# a release export (TestFlight) must not show it.
	_perf = _label(tr, "", 22, Color.WHITE)
	_perf.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_perf.visible = DEV

	# After the mission ends and the panel is dismissed, the way out stays on screen.
	_btn_continue = _button("NEXT MAP ▶", IOS["green"], 400, 88)
	_btn_continue.position = Vector2(margin, top + 140)
	_btn_continue.visible = false
	_btn_continue.pressed.connect(func() -> void: next_map_requested.emit())
	root.add_child(_btn_continue)
	_game_ui.append(_btn_continue)
	# Tutorial hint: a backed line under the toast; stays until replaced or timed out.
	_hint = _label(root, "", 30, Color("F2D872"))
	_hint.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_hint.anchor_left = 0.0
	_hint.anchor_right = 1.0
	_hint.offset_left = 40
	_hint.offset_right = -40
	_hint.offset_top = top + 300
	_hint.offset_bottom = top + 420
	_hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_hint.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	var hsb := StyleBoxFlat.new()
	hsb.bg_color = Color(0.1, 0.1, 0.12, 0.8)
	hsb.set_corner_radius_all(16)
	hsb.content_margin_left = 24
	hsb.content_margin_right = 24
	hsb.content_margin_top = 12
	hsb.content_margin_bottom = 12
	_hint.add_theme_stylebox_override("normal", hsb)
	_hint.visible = false
	_rampage = _label(root, "", 40, Color("E8473A"))
	_rampage.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_rampage.anchor_left = 0.0
	_rampage.anchor_right = 1.0
	_rampage.offset_top = top + 240
	_rampage.offset_bottom = top + 300
	_rampage.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_rampage.visible = false
	_toast = _label(root, "", 44, IOS["yellow"])
	_toast.set_anchors_preset(Control.PRESET_CENTER_TOP)
	_toast.anchor_left = 0.0
	_toast.anchor_right = 1.0
	_toast.offset_left = 0
	_toast.offset_right = 0
	_toast.offset_top = top + 160
	_toast.offset_bottom = top + 230
	_toast.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_toast.modulate.a = 0.0

	# Weapon bar: ordnance (paid) over support (pips), four across.
	var bar_h := BTN_H * 2.0 + 12.0 + 12.0 + 6.0 + 30.0 + 6.0   # two rows + cool bar + pip strip
	var bottom := VBoxContainer.new()
	_game_ui.append(bottom)
	bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
	bottom.anchor_top = 1.0
	bottom.anchor_bottom = 1.0
	bottom.anchor_left = 0.0
	bottom.anchor_right = 1.0
	bottom.offset_left = margin
	bottom.offset_right = -margin
	bottom.offset_top = -(mb + bar_h)
	bottom.offset_bottom = -mb
	bottom.alignment = BoxContainer.ALIGNMENT_END
	bottom.add_theme_constant_override("separation", 6)
	root.add_child(bottom)

	_cool = _bar(Vector2(BTN_W * 4.0 + 36.0, 12), Color("7EC3D6"))
	_cool.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	bottom.add_child(_cool)

	var ord := HBoxContainer.new()
	ord.mouse_filter = Control.MOUSE_FILTER_IGNORE
	ord.alignment = BoxContainer.ALIGNMENT_CENTER
	ord.add_theme_constant_override("separation", 12)
	bottom.add_child(ord)
	_btn_hellfire = _button("HELLFIRE ◆1", IOS["blue"])
	_btn_hellfire.pressed.connect(_on_hellfire)
	ord.add_child(_btn_hellfire)
	_btn_howitzer = _button("ROVER ◆2", IOS["indigo"])
	_btn_howitzer.pressed.connect(func() -> void: weapon_selected.emit(4))
	ord.add_child(_btn_howitzer)
	_btn_gunrun = _button("GUN RUN ◆3", IOS["purple"])
	_btn_gunrun.pressed.connect(func() -> void: weapon_selected.emit(5))
	ord.add_child(_btn_gunrun)
	_btn_tomahawk = _button("TOMAHAWK ◆4", IOS["red"])
	_btn_tomahawk.pressed.connect(_on_tomahawk)
	ord.add_child(_btn_tomahawk)

	var pr := HBoxContainer.new()
	pr.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pr.alignment = BoxContainer.ALIGNMENT_CENTER
	pr.add_theme_constant_override("separation", 10)
	bottom.add_child(pr)
	_pips = _label(pr, "● ● ●", 22, Color("7EC3D6"))
	_pip_bar = _bar(Vector2(200, 10), Color("7EC3D6"))
	_pip_bar.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	pr.add_child(_pip_bar)

	var sup := HBoxContainer.new()
	sup.mouse_filter = Control.MOUSE_FILTER_IGNORE
	sup.alignment = BoxContainer.ALIGNMENT_CENTER
	sup.add_theme_constant_override("separation", 12)
	bottom.add_child(sup)
	_btn_drone = _button("DRONE", IOS["cyan"])
	_btn_drone.pressed.connect(_on_drone)
	sup.add_child(_btn_drone)
	_btn_recon = _button("RECON", IOS["mint"])
	_btn_recon.pressed.connect(func() -> void: weapon_selected.emit(3))
	sup.add_child(_btn_recon)
	_btn_thermite = _button("THERMITE", IOS["orange"])
	_btn_thermite.pressed.connect(func() -> void: weapon_selected.emit(6))
	sup.add_child(_btn_thermite)
	_btn_scope = _button("SCOPE ◆1", IOS["pink"])
	_btn_scope.pressed.connect(func() -> void: scope_requested.emit())
	sup.add_child(_btn_scope)

	_line = Line2D.new()
	_line.width = 7.0
	_line.default_color = Color("E8A33A")
	_line.begin_cap_mode = Line2D.LINE_CAP_ROUND
	_line.end_cap_mode = Line2D.LINE_CAP_ROUND
	_line.visible = false
	root.add_child(_line)
	_line_cap = Line2D.new()   # arrow head at the strafe end
	_line_cap.width = 7.0
	_line_cap.default_color = Color("E8A33A")
	_line_cap.visible = false
	root.add_child(_line_cap)

	_build_scope(root)
	_build_result(root)
	_build_title(root)
	_build_shop(root)
	_build_pause(root)
	_build_howto(root)
	_build_boards(root)
	_build_entry(root)
	Game.upgrades_changed.connect(func() -> void:
		if _shop.visible:
			_fill_shop())

	var tokrow := VBoxContainer.new()
	_game_ui.append(tokrow)
	tokrow.mouse_filter = Control.MOUSE_FILTER_IGNORE
	tokrow.anchor_left = 0.0
	tokrow.anchor_right = 1.0
	tokrow.anchor_top = 1.0
	tokrow.anchor_bottom = 1.0
	tokrow.offset_left = margin
	tokrow.offset_right = -margin
	tokrow.offset_top = -(mb + bar_h + 96.0)
	tokrow.offset_bottom = -(mb + bar_h + 8.0)
	tokrow.alignment = BoxContainer.ALIGNMENT_END
	root.add_child(tokrow)
	_tokens = _label(tokrow, "", 30, Color("E8A33A"))
	_tokens.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_meter = _bar(Vector2(320, 10), Color("E8A33A"))
	_meter.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tokrow.add_child(_meter)

	Game.score_changed.connect(_on_score)
	Game.meter_changed.connect(_on_meter)
	_on_meter(Game.meter, Game.tokens)
	Game.chain_event.connect(_on_chain)


func _process(dt: float) -> void:
	_chain_bar.value = Game.chain_fraction()
	_chain_bar.visible = Game.mult > 1
	_perf_t -= dt
	if _perf_t <= 0.0 and DEV:
		_perf_t = 0.5
		var draws := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_DRAW_CALLS_IN_FRAME)
		var prims := RenderingServer.get_rendering_info(RenderingServer.RENDERING_INFO_TOTAL_PRIMITIVES_IN_FRAME)
		_perf.text = "%d fps · %d draws · %dk tris" % [Engine.get_frames_per_second(), draws, prims / 1000]


func set_weapon(i: int) -> void:
	_tint(_btn_hellfire, i == 0)
	_tint(_btn_tomahawk, i == 1)
	_tint(_btn_drone, i == 2)
	_tint(_btn_recon, i == 3)
	_tint(_btn_howitzer, i == 4)
	_tint(_btn_gunrun, i == 5)
	_tint(_btn_thermite, i == 6)


func _tint(b: Button, selected: bool) -> void:
	var a := b.modulate.a
	b.modulate = Color(1, 1, 1, a) if selected else Color(0.62, 0.62, 0.62, a)
	b.scale = Vector2.ONE
	b.pivot_offset = b.size * 0.5


func set_drone_pips(n: int, recharge_frac: float) -> void:
	var s := ""
	for i in 3:
		s += ("● " if i < n else "○ ")
	_pips.text = s.strip_edges()
	_pip_bar.value = recharge_frac
	_pip_bar.visible = n < 3


func _on_drone() -> void:
	weapon_selected.emit(2)


func set_cooldown(frac: float) -> void:
	_cool.value = frac
	_cool.visible = frac > 0.0


func set_wreckage(frac: float) -> void:
	_wreck.text = "WRECKED %d%%" % int(round(frac * 100.0))


func set_hvts(killed: int, escaped: int, total: int) -> void:
	_hvts.text = ("HVT %d/%d" % [killed, total] + ("  (%d fled)" % escaped if escaped > 0 else "")) if total > 0 else ""


## Trench line: how far down the map the attack has got, what's left in the base, operatives lost.
func set_front(frac: float, reserves: int, lost: int) -> void:
	_hvts.text = "FRONT %d%%  ·  RESERVES %d" % [int(round(frac * 100.0)), reserves] + ("  ·  LOST %d/3" % lost if lost > 0 else "")


var _daily_on := false
var _tier_name := ""

func set_seed(s: int, mission := "", tier := 1, daily_date := "", sector := 0) -> void:
	_daily_on = daily_date != ""
	_tier_name = mission
	if _daily_on:
		_seed.text = "DAILY %s · %s" % [daily_date.substr(5), mission]
	elif sector > 0:
		_seed.text = "SECTOR %d · %s · seed %d" % [sector, mission, s]
	elif tier <= 0:
		_seed.text = "%s · seed %d" % [mission, s]
	else:
		_seed.text = ("%s %d · seed %d" % [mission, tier, s]) if mission != "" else "seed %d" % s
	_refresh_settings()


func set_best(b: int) -> void:
	_best.text = ("BEST %s" % _fmt(b)) if b > 0 else ""


func toast(text: String, color := IOS["yellow"]) -> void:
	_toast.text = text
	_toast.add_theme_color_override("font_color", color)
	_toast.modulate.a = 1.0
	_toast.scale = Vector2.ONE
	if _toast_tw and _toast_tw.is_valid():
		_toast_tw.kill()
	_toast_tw = create_tween()
	_toast_tw.tween_interval(0.7)
	_toast_tw.tween_property(_toast, "modulate:a", 0.0, 0.5)


func _on_hellfire() -> void:
	weapon_selected.emit(0)


func _on_tomahawk() -> void:
	weapon_selected.emit(1)


func _on_score(score: int, mult: int) -> void:
	_score.text = _fmt(score)
	_mult.text = "x%d" % mult if mult > 1 else ""


func _on_meter(v: float, tokens: int) -> void:
	_meter.value = v
	var s := ""
	for i in Game.MAX_TOKENS:
		s += ("◆ " if i < tokens else "◇ ")
	_tokens.text = s.strip_edges()
	_btn_hellfire.modulate.a = 1.0 if tokens >= Game.HELLFIRE_COST else 0.45
	_btn_tomahawk.modulate.a = 1.0 if (tokens >= Game.TOMAHAWK_COST or Game.rampage()) else 0.45
	_btn_howitzer.modulate.a = 1.0 if tokens >= Game.ROVER_COST else 0.45
	_btn_gunrun.modulate.a = 1.0 if tokens >= Game.GUNRUN_COST else 0.45
	_btn_scope.modulate.a = 1.0 if tokens >= 1 else 0.45


func _on_chain(mult: int) -> void:
	if mult >= 3:
		toast("x%d CHAIN" % mult)


func _fmt(n: int) -> String:
	var s := str(n)
	var out := ""
	var count := 0
	for i in range(s.length() - 1, -1, -1):
		out = s[i] + out
		count += 1
		if count % 3 == 0 and i > 0:
			out = "," + out
	return out


func _label(parent: Node, text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	l.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.55))
	l.add_theme_constant_override("outline_size", 8)
	l.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(l)
	return l


func _bar(size: Vector2, color: Color) -> ProgressBar:
	var p := ProgressBar.new()
	p.custom_minimum_size = size
	p.max_value = 1.0
	p.value = 0.0
	p.show_percentage = false
	p.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bg := StyleBoxFlat.new()
	bg.bg_color = Color(0, 0, 0, 0.35)
	bg.set_corner_radius_all(6)
	var fg := StyleBoxFlat.new()
	fg.bg_color = color
	fg.set_corner_radius_all(6)
	p.add_theme_stylebox_override("background", bg)
	p.add_theme_stylebox_override("fill", fg)
	return p


func _button(text: String, color: Color, w := BTN_W, h := BTN_H) -> Button:
	var b := Button.new()
	b.text = text
	b.custom_minimum_size = Vector2(w, h)
	b.add_theme_font_size_override("font_size", 28)
	b.add_theme_color_override("font_color", Color.WHITE)
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	b.add_theme_color_override("font_hover_color", Color.WHITE)
	var sb := StyleBoxFlat.new()
	sb.bg_color = color
	sb.set_corner_radius_all(16)
	sb.content_margin_left = 18
	sb.content_margin_right = 18
	sb.content_margin_top = 12
	sb.content_margin_bottom = 12
	b.add_theme_stylebox_override("normal", sb)
	b.add_theme_stylebox_override("hover", sb)
	b.add_theme_stylebox_override("focus", sb)
	var sbp := sb.duplicate() as StyleBoxFlat
	sbp.bg_color = color.darkened(0.25)
	b.add_theme_stylebox_override("pressed", sbp)
	return b


func _build_scope(root: Control) -> void:
	_scope = Control.new()
	_scope.set_anchors_preset(Control.PRESET_FULL_RECT)
	_scope.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_scope.visible = false
	root.add_child(_scope)

	# Crosshair lives in a movable Control: Main drags it with the finger. The
	# scope circle (vignette) is its child, so the eyepiece follows the reticle.
	_cross = Control.new()
	_cross.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.position = get_viewport().get_visible_rect().size * 0.5
	_scope.add_child(_cross)

	var vp := get_viewport().get_visible_rect().size
	var side := maxf(vp.x, vp.y) * 2.6   # big enough to black out the screen wherever the reticle is
	var vignette := TextureRect.new()
	vignette.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vignette.stretch_mode = TextureRect.STRETCH_SCALE
	vignette.size = Vector2(side, side)
	vignette.position = Vector2(-side, -side) * 0.5
	var gt := GradientTexture2D.new()
	gt.width = 512
	gt.height = 512
	gt.fill = GradientTexture2D.FILL_RADIAL
	gt.fill_from = Vector2(0.5, 0.5)
	gt.fill_to = Vector2(0.5, 0.0)
	var g := Gradient.new()
	# Clear eyepiece ≈ 0.19 of the texture half-size → ~620 px radius on a 1170-wide canvas.
	var r := 620.0 / (side * 0.5)
	g.set_color(0, Color(0, 0, 0, 0.0))
	g.set_color(1, Color(0, 0, 0, 0.92))
	g.add_point(r, Color(0, 0, 0, 0.0))
	g.add_point(r + 0.03, Color(0, 0, 0, 0.9))
	gt.gradient = g
	vignette.texture = gt
	_cross.add_child(vignette)
	var cross_h := ColorRect.new()
	cross_h.color = Color(1, 1, 1, 0.8)
	cross_h.set_anchors_preset(Control.PRESET_CENTER)
	cross_h.offset_left = -70
	cross_h.offset_right = 70
	cross_h.offset_top = -1
	cross_h.offset_bottom = 1
	cross_h.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.add_child(cross_h)
	var cross_v := ColorRect.new()
	cross_v.color = Color(1, 1, 1, 0.8)
	cross_v.set_anchors_preset(Control.PRESET_CENTER)
	cross_v.offset_left = -1
	cross_v.offset_right = 1
	cross_v.offset_top = -70
	cross_v.offset_bottom = 70
	cross_v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_cross.add_child(cross_v)
	for sx: float in [-1.0, 1.0]:   # corner ticks, so the crosshair reads as a reticle
		for sy: float in [-1.0, 1.0]:
			var tick := ColorRect.new()
			tick.color = Color(1, 1, 1, 0.5)
			tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
			tick.position = Vector2(sx * 110 - 2, sy * 110 - 2)
			tick.size = Vector2(4, 4) * 5.0
			_cross.add_child(tick)

	_rounds = _label(_scope, "", 34, Color.WHITE)
	_rounds.anchor_left = 0.0
	_rounds.anchor_right = 1.0
	_rounds.anchor_top = 1.0
	_rounds.anchor_bottom = 1.0
	_rounds.offset_top = -(_mb + 290)
	_rounds.offset_bottom = -(_mb + 230)
	_rounds.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	# Leaves the scope but keeps bullet-time: for when a roof is in the way.
	var skip := _button("BOMBS", IOS["orange"], 260, 100)
	skip.anchor_left = 0.5
	skip.anchor_right = 0.5
	skip.anchor_top = 1.0
	skip.anchor_bottom = 1.0
	skip.offset_left = -130
	skip.offset_right = 130
	skip.offset_top = -(_mb + 220)
	skip.offset_bottom = -(_mb + 120)
	skip.pressed.connect(func() -> void: skip_requested.emit())
	_scope.add_child(skip)

	var hint := _label(_scope, "DRAG TO AIM · EDGES SWEEP · RELEASE TO FIRE", 24, Color(1, 1, 1, 0.8))
	hint.anchor_left = 0.0
	hint.anchor_right = 1.0
	hint.anchor_top = 0.0
	hint.anchor_bottom = 0.0
	hint.offset_top = 150
	hint.offset_bottom = 190
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func show_scope(on: bool) -> void:
	_scope.visible = on
	if on:
		_cross.position = get_viewport().get_visible_rect().size * 0.5


## Gun run drag: press → current finger, amber when long enough, grey when not.
func set_strike_line(a: Vector2, b: Vector2, ok: bool) -> void:
	var c := Color("E8A33A") if ok else Color(0.7, 0.7, 0.7, 0.7)
	_line.default_color = c
	_line_cap.default_color = c
	_line.points = PackedVector2Array([a, b])
	var d := (b - a).normalized() if a.distance_to(b) > 1.0 else Vector2.RIGHT
	var n := Vector2(-d.y, d.x)
	_line_cap.points = PackedVector2Array([b - d * 26.0 + n * 18.0, b, b - d * 26.0 - n * 18.0])
	_line.visible = true
	_line_cap.visible = true


func clear_strike_line() -> void:
	_line.visible = false
	_line_cap.visible = false


## Move the reticle (canvas coordinates). Main drives this from the finger.
func set_crosshair(pos: Vector2) -> void:
	_cross.position = pos


func crosshair_pos() -> Vector2:
	return _cross.position


var _rounds_max := 3

func set_rounds(n: int) -> void:
	_rounds_max = maxi(_rounds_max, n)
	var s := ""
	for i in _rounds_max:
		s += ("▮ " if i < n else "▯ ")
	_rounds.text = s.strip_edges()


func _build_result(root: Control) -> void:
	_result = PanelContainer.new()
	_result.visible = false
	_result.anchor_left = 0.5
	_result.anchor_right = 0.5
	_result.anchor_top = 0.5
	_result.anchor_bottom = 0.5
	_result.offset_left = -400
	_result.offset_right = 400
	_result.offset_top = -220
	_result.offset_bottom = 220
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.92)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 32
	sb.content_margin_right = 32
	sb.content_margin_top = 28
	sb.content_margin_bottom = 28
	_result.add_theme_stylebox_override("panel", sb)
	root.add_child(_result)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_result.add_child(v)
	_result_title = _label(v, "", 44, Color.WHITE)
	_result_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_result_body = _label(v, "", 28, Color(1, 1, 1, 0.85))
	_result_body.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	v.add_child(row)
	var again := _button("NEXT MAP", IOS["blue"])
	again.pressed.connect(func() -> void: next_map_requested.emit())
	_btn_next = again
	row.add_child(again)
	var keep := _button("KEEP WRECKING", IOS["gray"])
	keep.custom_minimum_size = Vector2(260, 76)
	keep.pressed.connect(hide_result)
	row.add_child(keep)
	var garage := _button("GARAGE", IOS["blue"])
	garage.custom_minimum_size = Vector2(200, 76)
	garage.pressed.connect(func() -> void: show_shop("garage"))
	row.add_child(garage)


## After the mission ends the HUD score keeps counting (it banks); this line
## shows the number that went to BEST and the boards.
func set_mission_score(n: int) -> void:
	_locked.visible = n > 0
	_locked.text = "MISSION  %s" % _fmt(n)


## `journey`: "" (daily / tutorial), "next" (sector cleared, more to come),
## "done" (last sector cleared) or "over" (a target got away — the run ends).
## On a journey `score` is the run total and `sector_score` this sector's share.
func show_result(success: bool, score: int, wreck: float, killed := 1, total := 1, next_name := "", best := 0, new_best := false, levelled := false, total_score := 0, journey := "", sector := 0, sector_score := -1, title := "") -> void:
	_btn_next.text = ("NEXT: %s" % next_name) if (success and next_name != "") else ("NEXT MAP" if success else "RETRY")
	if journey == "next":
		_btn_next.text = "MOVE OUT: %s" % next_name
	elif journey != "":
		_btn_next.text = "NEW JOURNEY"
	_btn_continue.visible = false
	if levelled:
		_result_title.text = "MAP LEVELLED"
	elif title != "":
		_result_title.text = title if journey == "" else "%s  ·  SECTOR %d" % [title, sector]
	elif journey == "next":
		_result_title.text = "SECTOR %d CLEARED" % sector
	elif journey == "done":
		_result_title.text = "JOURNEY COMPLETE"
	elif journey == "over":
		_result_title.text = "JOURNEY OVER" if killed == 0 else "JOURNEY OVER  ·  %d/%d" % [killed, total]
	elif success:
		_result_title.text = "TARGET ELIMINATED" if total == 1 else "ALL TARGETS ELIMINATED"
	elif killed == 0:
		_result_title.text = "HVT ESCAPED" if total == 1 else "ALL TARGETS ESCAPED"
	else:
		_result_title.text = "TARGETS %d/%d" % [killed, total]
	_result_title.add_theme_color_override("font_color", IOS["yellow"] if levelled else (IOS["green"] if success else (Color("E8A33A") if killed > 0 else Color("E8473A"))))
	if journey != "":
		_result_body.text = "SECTOR SCORE  %s\nRUN TOTAL  %s\nWRECKED  %d%%" % [_fmt(sector_score), _fmt(score), int(round(wreck * 100.0))]
	else:
		_result_body.text = "MISSION SCORE  %s\nWRECKED  %d%%" % [_fmt(score), int(round(wreck * 100.0))]
	if total_score > score:
		_result_body.text += "\nTOTAL BANKED  %s" % _fmt(total_score)
	if total > 1:
		_result_body.text += "\nTARGETS  %d / %d" % [killed, total]
	if new_best:
		_result_body.text += "\n★ NEW BEST ★"
	elif best > 0:
		_result_body.text += "\nBEST  %s" % _fmt(best)
	_result.visible = true


func hide_result() -> void:
	_result.visible = false
	_btn_continue.visible = _continue_text != "" and not _title.visible


## Label for the persistent exit button; "" hides it (new map).
func set_continue(text: String) -> void:
	_continue_text = text
	_btn_continue.text = text
	_btn_continue.visible = text != "" and not _result.visible and not _title.visible


## Translucent rounded backing for HUD text clusters.
func _card(parent: Node) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.55)
	sb.set_corner_radius_all(14)
	sb.content_margin_left = 16
	sb.content_margin_right = 16
	sb.content_margin_top = 8
	sb.content_margin_bottom = 8
	pc.add_theme_stylebox_override("panel", sb)
	parent.add_child(pc)
	return pc


func _flat_button(parent: Node, text: String, color: Color) -> Button:
	var b := Button.new()
	b.text = text
	b.flat = true
	b.focus_mode = Control.FOCUS_NONE
	b.custom_minimum_size = Vector2(0, 44)
	b.alignment = HORIZONTAL_ALIGNMENT_RIGHT
	b.add_theme_font_size_override("font_size", 20)
	b.add_theme_color_override("font_color", color)
	b.add_theme_color_override("font_hover_color", color.lightened(0.2))
	b.add_theme_color_override("font_pressed_color", Color.WHITE)
	parent.add_child(b)
	return b


# ---------------------------------------------------------------- shop (garage / boosts)

func _build_shop(root: Control) -> void:
	_shop = PanelContainer.new()
	_shop.visible = false
	_shop.anchor_left = 0.5
	_shop.anchor_right = 0.5
	_shop.anchor_top = 0.5
	_shop.anchor_bottom = 0.5
	_shop.offset_left = -480
	_shop.offset_right = 480
	_shop.offset_top = -380
	_shop.offset_bottom = 380
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.94)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 32
	sb.content_margin_right = 32
	sb.content_margin_top = 28
	sb.content_margin_bottom = 28
	_shop.add_theme_stylebox_override("panel", sb)
	root.add_child(_shop)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	_shop.add_child(v)
	_shop_title = _label(v, "", 44, Color.WHITE)
	_shop_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_shop_info = _label(v, "", 24, Color(1, 1, 1, 0.75))
	_shop_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_shop_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_shop_rows = VBoxContainer.new()
	_shop_rows.add_theme_constant_override("separation", 14)
	_shop_rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_shop_rows)
	var close := _button("CLOSE", IOS["gray"])
	close.custom_minimum_size = Vector2(220, 76)
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(close_shop)
	v.add_child(close)


func close_shop() -> void:
	_shop.visible = false


func show_shop(kind: String) -> void:
	_shop_kind = kind
	_fill_shop()
	_shop.move_to_front()   # above whichever panel opened it (menu, title, result)
	_shop.visible = true


func _fill_shop() -> void:
	for c in _shop_rows.get_children():
		c.queue_free()
	var garage := _shop_kind == "garage"
	_shop_title.text = "GARAGE" if garage else "BOOST"
	if garage:
		_shop_info.text = "BANK  %s\nKept score banks at every mission end. Tiers are permanent." % _fmt(Game.bank())
	else:
		_shop_info.text = "SCORE  %s\nPaid from your live score — what you keep is what posts as BEST and banks." % _fmt(Game.score)
	var table: Dictionary = Game.UPGRADES if garage else Game.BOOSTS
	for key: String in table.keys():
		var d: Dictionary = table[key]
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 18)
		_shop_rows.add_child(row)
		var col := VBoxContainer.new()
		col.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		row.add_child(col)
		var name_l := _label(col, String(d["name"]), 30, Color.WHITE)
		var sub := ""
		var btn_text := ""
		var can := false
		if garage:
			var lvl := Game.level(key)
			var mx := Game.max_level(key)
			var dots := ""
			for i in mx:
				dots += "● " if i < lvl else "○ "
			name_l.text = "%s  %s" % [String(d["name"]), dots.strip_edges()]
			sub = String(d["per"])
			var cost := Game.upgrade_cost(key)
			btn_text = "MAXED" if cost < 0 else ("BUY  %s" % _fmt(cost))
			can = cost >= 0 and Game.bank() >= cost
		else:
			sub = String(d["desc"])
			var cost := int(d["cost"])
			var owned := Game.boosts.has(key) or (key == "rampage" and Game.rampage())
			btn_text = ("ACTIVE" if key == "rampage" else "OWNED") if owned else ("BUY  %s" % _fmt(cost))
			can = not owned and Game.score >= cost
		_label(col, sub, 22, Color(1, 1, 1, 0.65))
		var b := _button(btn_text, IOS["blue"] if garage else IOS["orange"], 300, 88)
		b.disabled = not can
		b.modulate.a = 1.0 if can else 0.45
		var k := key
		b.pressed.connect(func() -> void:
			if garage:
				upgrade_requested.emit(k)
			else:
				boost_requested.emit(k))
		row.add_child(b)


# ---------------------------------------------------------------- pause / settings

func _build_pause(root: Control) -> void:
	_pause = PanelContainer.new()
	_pause.visible = false
	_pause.anchor_left = 0.5
	_pause.anchor_right = 0.5
	_pause.anchor_top = 0.5
	_pause.anchor_bottom = 0.5
	_pause.offset_left = -400
	_pause.offset_right = 400
	_pause.offset_top = -560
	_pause.offset_bottom = 560
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.94)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 32
	sb.content_margin_right = 32
	sb.content_margin_top = 28
	sb.content_margin_bottom = 28
	_pause.add_theme_stylebox_override("panel", sb)
	root.add_child(_pause)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 16)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_pause.add_child(v)
	var title := _label(v, "PAUSED", 44, Color.WHITE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER

	var resume := _button("RESUME", IOS["green"], 560, 104)
	resume.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	resume.pressed.connect(func() -> void: pause_requested.emit(false))
	v.add_child(resume)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	v.add_child(row)
	var garage := _button("GARAGE", IOS["blue"], 272, 96)
	garage.pressed.connect(func() -> void: show_shop("garage"))
	row.add_child(garage)
	var boost := _button("BOOST", IOS["orange"], 272, 96)
	boost.pressed.connect(func() -> void: show_shop("boost"))
	row.add_child(boost)

	var daily := _button("", IOS["teal"], 560, 88)
	daily.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	daily.pressed.connect(func() -> void:
		pause_requested.emit(false)
		daily_requested.emit())
	v.add_child(daily)
	_setting_btns["_daily"] = [daily, "DAILY MAP"]

	var row2 := HBoxContainer.new()
	row2.alignment = BoxContainer.ALIGNMENT_CENTER
	row2.add_theme_constant_override("separation", 16)
	v.add_child(row2)
	row2.visible = DEV
	var newmap := _button("NEW MAP", IOS["gray"], 176, 88)
	newmap.add_theme_font_size_override("font_size", 22)
	newmap.pressed.connect(func() -> void:
		pause_requested.emit(false)
		new_map_requested.emit())
	row2.add_child(newmap)
	var tierb := _button("", IOS["gray"], 200, 88)
	tierb.add_theme_font_size_override("font_size", 22)
	tierb.pressed.connect(func() -> void:
		pause_requested.emit(false)
		tier_cycle_requested.emit())
	row2.add_child(tierb)
	_setting_btns["_tier"] = [tierb, "TIER"]
	var mergeb := _button("", IOS["gray"], 168, 88)   # perf A/B: rebuilds the same seed
	mergeb.add_theme_font_size_override("font_size", 22)
	mergeb.pressed.connect(func() -> void:
		pause_requested.emit(false)
		merge_toggle_requested.emit())
	row2.add_child(mergeb)
	_setting_btns["_merge"] = [mergeb, "MERGE"]
	var howto := _button("HOW TO PLAY", IOS["gray"], 560, 76)
	howto.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	howto.pressed.connect(func() -> void:
		pause_requested.emit(false)
		show_howto(true))
	v.add_child(howto)
	var boards := _button("LEADERBOARDS", IOS["indigo"], 560, 76)
	boards.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	boards.pressed.connect(func() -> void: show_boards())
	v.add_child(boards)
	var tut := _button("TUTORIAL", IOS["gray"], 560, 76)
	tut.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tut.pressed.connect(func() -> void:
		pause_requested.emit(false)
		tutorial_requested.emit())
	v.add_child(tut)
	var mainmenu := _button("MAIN MENU", IOS["gray"], 560, 76)
	mainmenu.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	mainmenu.pressed.connect(func() -> void:
		pause_requested.emit(false)
		title_requested.emit())
	v.add_child(mainmenu)

	var sep := _label(v, "SETTINGS", 24, Color(1, 1, 1, 0.55))
	sep.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var row3 := HBoxContainer.new()
	row3.alignment = BoxContainer.ALIGNMENT_CENTER
	row3.add_theme_constant_override("separation", 12)
	v.add_child(row3)
	for pair: Array in [["sound", "SOUND"], ["music", "MUSIC"], ["haptics", "HAPTICS"]]:
		var key: String = pair[0]
		var b := _button("", IOS["gray"], 176, 96)
		b.add_theme_font_size_override("font_size", 22)
		b.pressed.connect(func() -> void:
			Game.set_setting(key, not Game.setting(key))
			_refresh_settings())
		row3.add_child(b)
		_setting_btns[key] = [b, String(pair[1])]
	_refresh_settings()


func _refresh_settings() -> void:
	if _setting_btns.is_empty():
		return
	for key: String in _setting_btns.keys():
		var e: Array = _setting_btns[key]
		var b: Button = e[0]
		if key == "_daily":
			b.text = "DAILY MAP   %s" % ("ON — BACK TO LADDER" if _daily_on else "OFF")
			b.modulate.a = 1.0
		elif key == "_tier":
			b.text = "TIER ▸  %s" % _tier_name
			b.modulate.a = 1.0
		elif key == "_merge":
			b.text = "MERGE\n%s" % ("ON" if Building.merge_enabled else "OFF")
			b.modulate.a = 1.0 if Building.merge_enabled else 0.55
		else:
			var on := Game.setting(key)
			b.text = "%s\n%s" % [String(e[1]), "ON" if on else "OFF"]
			b.modulate.a = 1.0 if on else 0.55


func show_pause(on: bool) -> void:
	if on:
		_pause.move_to_front()
	_pause.visible = on
	_btn_pause.visible = not on and not _title.visible


# ---------------------------------------------------------------- title

## Full-screen haze for the journey's travel beat: fade_to(1) hides the map
## swap, fade_to(0) reveals the new sector. Returns the tween to await.
func fade_to(a: float, t: float) -> Tween:
	var tw := create_tween()
	tw.tween_property(_fade, "color:a", a, t)
	return tw


func _build_title(root: Control) -> void:
	_fade = ColorRect.new()
	_fade.color = Color(Palette.LAND.lightened(0.25), 0.0)
	_fade.set_anchors_preset(Control.PRESET_FULL_RECT)
	_fade.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(_fade)
	_title = Control.new()
	_title.set_anchors_preset(Control.PRESET_FULL_RECT)
	_title.mouse_filter = Control.MOUSE_FILTER_STOP   # swallow taps: no weapons from the title
	_title.visible = false
	root.add_child(_title)
	var dim := ColorRect.new()
	dim.color = Color(0.08, 0.08, 0.1, 0.38)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_child(dim)
	var v := VBoxContainer.new()
	v.set_anchors_preset(Control.PRESET_CENTER)
	v.anchor_left = 0.5
	v.anchor_right = 0.5
	v.anchor_top = 0.5
	v.anchor_bottom = 0.5
	v.offset_left = -420
	v.offset_right = 420
	v.offset_top = -520
	v.offset_bottom = 520
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	v.add_theme_constant_override("separation", 22)
	v.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_title.add_child(v)
	var t1 := _label(v, "BLOW", 190, Color("F2EEE4"))
	t1.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t1.add_theme_color_override("font_outline_color", Color("3A3633"))
	t1.add_theme_constant_override("outline_size", 22)
	var t2 := _label(v, "IT UP", 190, Color("FF8A2A"))
	t2.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	t2.add_theme_color_override("font_outline_color", Color("3A3633"))
	t2.add_theme_constant_override("outline_size", 22)
	var tag := _label(v, "OPERATION: DESTROY BAD GUYS", 28, Color(1, 1, 1, 0.8))
	tag.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var gap := Control.new()
	gap.custom_minimum_size = Vector2(0, 30)
	v.add_child(gap)
	_title_sub = _label(v, "", 26, Color(1, 1, 1, 0.75))
	_title_sub.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var play := _button("PLAY", IOS["green"], 560, 120)
	play.add_theme_font_size_override("font_size", 44)
	play.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	play.pressed.connect(func() -> void: play_requested.emit())
	v.add_child(play)
	var tut := _button("TUTORIAL", IOS["gray"], 560, 88)
	tut.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	tut.pressed.connect(func() -> void:
		tutorial_requested.emit()
		play_requested.emit())
	v.add_child(tut)
	var daily := _button("DAILY MAP  ☀", IOS["teal"], 560, 96)
	daily.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	daily.pressed.connect(func() -> void:
		if not _daily_on:
			daily_requested.emit()
		play_requested.emit())
	v.add_child(daily)
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 16)
	v.add_child(row)
	var garage := _button("GARAGE", IOS["blue"], 272, 96)
	garage.pressed.connect(func() -> void: show_shop("garage"))
	row.add_child(garage)
	var settings := _button("SETTINGS", IOS["gray"], 272, 96)
	settings.pressed.connect(func() -> void: pause_requested.emit(true))
	row.add_child(settings)
	var lb := _button("LEADERBOARDS", IOS["indigo"], 560, 88)
	lb.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	lb.pressed.connect(func() -> void: show_boards())
	v.add_child(lb)
	_title_bank = _label(v, "", 24, Color("9FD0E0"))
	_title_bank.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER


func show_title(on: bool) -> void:
	_title.visible = on
	for c in _game_ui:
		c.visible = not on
	if on:
		set_hint("")
	_btn_continue.visible = not on and _continue_text != "" and not _result.visible
	if on:
		_title_sub.text = "%s   ·   BEST %s" % [_seed.text.to_upper(), _fmt(Game.best_for_label)] if Game.best_for_label > 0 else _seed.text.to_upper()
		_title_bank.text = "BANK  %s" % _fmt(Game.bank())
	_btn_pause.visible = not on


# ---------------------------------------------------------------- how to play

const HOWTO := [
	["TAP", "to drop a strike where your finger is. Drag to pan, pinch to zoom."],
	["DRONES ARE FREE", "three pips that recharge. Ordnance costs ◆ tokens — earn them by wrecking things and blowing fuel."],
	["AA DOMES", "shoot drones down. Level the turret with ordnance first."],
	["GUN RUN", "drag a line; the jet strafes along it."],
	["THE TARGET", "hides in a compound. Damage it and he runs for a helicopter — the scope opens: drag to aim, let go to fire."],
	["RECON", "a drone that marks what's under the roofs nearby. Find him first."],
]

func _build_howto(root: Control) -> void:
	_howto = PanelContainer.new()
	_howto.visible = false
	_howto.anchor_left = 0.5
	_howto.anchor_right = 0.5
	_howto.anchor_top = 0.5
	_howto.anchor_bottom = 0.5
	_howto.offset_left = -460
	_howto.offset_right = 460
	_howto.offset_top = -600
	_howto.offset_bottom = 600
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.94)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 36
	sb.content_margin_right = 36
	sb.content_margin_top = 28
	sb.content_margin_bottom = 28
	_howto.add_theme_stylebox_override("panel", sb)
	root.add_child(_howto)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_howto.add_child(v)
	var title := _label(v, "HOW TO PLAY", 44, Color.WHITE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	for row: Array in HOWTO:
		var h := _label(v, String(row[0]), 28, Color("E8A33A"))
		h.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		var b := _label(v, String(row[1]), 24, Color(1, 1, 1, 0.8))
		b.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		b.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		b.custom_minimum_size = Vector2(840, 0)
	var ok := _button("GOT IT", IOS["green"], 420, 104)
	ok.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ok.pressed.connect(func() -> void: show_howto(false))
	v.add_child(ok)


func show_howto(on: bool) -> void:
	if on:
		_howto.move_to_front()
	_howto.visible = on
	howto_requested.emit(on)
	if not on:
		Game.set_setting("howto_seen", true)


func set_rampage(t: float) -> void:
	_rampage.visible = t > 0.0
	_rampage.text = "RAMPAGE  %d" % int(ceil(t))
	_btn_tomahawk.text = "TOMAHAWK  FREE" if t > 0.0 else "TOMAHAWK ◆4"
	if t > 0.0:
		_btn_tomahawk.modulate.a = 1.0


# ---------------------------------------------------------------- leaderboards

func _panel(root: Control, w: float, h: float) -> PanelContainer:
	var pc := PanelContainer.new()
	pc.visible = false
	pc.anchor_left = 0.5
	pc.anchor_right = 0.5
	pc.anchor_top = 0.5
	pc.anchor_bottom = 0.5
	pc.offset_left = -w * 0.5
	pc.offset_right = w * 0.5
	pc.offset_top = -h * 0.5
	pc.offset_bottom = h * 0.5
	var sb := StyleBoxFlat.new()
	sb.bg_color = Color(0.1, 0.1, 0.12, 0.94)
	sb.set_corner_radius_all(24)
	sb.content_margin_left = 32
	sb.content_margin_right = 32
	sb.content_margin_top = 28
	sb.content_margin_bottom = 28
	pc.add_theme_stylebox_override("panel", sb)
	root.add_child(pc)
	return pc


func _build_boards(root: Control) -> void:
	_boards = _panel(root, 960, 1240)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 14)
	_boards.add_child(v)
	var title := _label(v, "LEADERBOARDS", 44, Color.WHITE)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_boards_tabs = HBoxContainer.new()
	_boards_tabs.alignment = BoxContainer.ALIGNMENT_CENTER
	_boards_tabs.add_theme_constant_override("separation", 8)
	v.add_child(_boards_tabs)
	_board_keys = [["ALL-TIME", "all"]]
	for i in Mission.count():
		if not Mission.is_tutorial(i):
			_board_keys.append([String(Mission.tier(i)["name"]), "tier:%d" % i])
	_board_keys.append(["TODAY", "daily:" + Game.daily_date()])
	for pair in _board_keys:
		var b := _button(String(pair[0]), IOS["gray"], 0, 64)
		b.add_theme_font_size_override("font_size", 18)
		var k: String = pair[1]
		b.pressed.connect(func() -> void:
			_boards_key = k
			_fill_boards())
		_boards_tabs.add_child(b)
	_boards_rows = VBoxContainer.new()
	_boards_rows.add_theme_constant_override("separation", 6)
	_boards_rows.size_flags_vertical = Control.SIZE_EXPAND_FILL
	v.add_child(_boards_rows)
	var close := _button("CLOSE", IOS["gray"], 220, 76)
	close.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	close.pressed.connect(func() -> void: _boards.visible = false)
	v.add_child(close)


func show_boards(key := "") -> void:
	if key != "":
		_boards_key = key
	_fill_boards()
	_boards.move_to_front()
	_boards.visible = true


func _fill_boards() -> void:
	for c in _boards_rows.get_children():
		c.queue_free()
	var i := 0
	for b: Button in _boards_tabs.get_children():
		var k: String = _board_keys[i][1]
		b.modulate = Color.WHITE if k == _boards_key else Color(0.6, 0.6, 0.6)
		i += 1
	var entries := Game.board(_boards_key)
	if entries.is_empty():
		var l := _label(_boards_rows, "NO SCORES YET", 28, Color(1, 1, 1, 0.5))
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var rank := 1
	for e: Dictionary in entries:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 20)
		_boards_rows.add_child(row)
		var mine := int(e.get("id", -1)) == Game.run_id
		var col := IOS["yellow"] if mine else (Color.WHITE if rank <= 3 else Color(1, 1, 1, 0.8))
		var r := _label(row, "%2d." % rank, 30, col)
		r.custom_minimum_size = Vector2(64, 0)
		var n := _label(row, String(e["name"]), 30, col)
		n.custom_minimum_size = Vector2(110, 0)
		var sc := _label(row, _fmt(int(e["score"])), 30, col)
		sc.custom_minimum_size = Vector2(230, 0)
		sc.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
		var h := _label(row, "HVT %d/%d" % [int(e["hvt"]), int(e["total"])], 22, col)
		h.custom_minimum_size = Vector2(130, 0)
		var where := String(e.get("tier", "")) if _boards_key == "all" else String(e.get("date", ""))
		_label(row, where, 20, Color(1, 1, 1, 0.55))
		rank += 1


# ---------------------------------------------------------------- name entry

const LETTERS := "ABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789 "

func _build_entry(root: Control) -> void:
	_entry = _panel(root, 760, 720)
	var v := VBoxContainer.new()
	v.add_theme_constant_override("separation", 18)
	v.alignment = BoxContainer.ALIGNMENT_CENTER
	_entry.add_child(v)
	var title := _label(v, "HIGH SCORE", 48, IOS["yellow"])
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_entry_info = _label(v, "", 26, Color(1, 1, 1, 0.75))
	_entry_info.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var hint := _label(v, "ENTER YOUR INITIALS", 22, Color(1, 1, 1, 0.55))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 28)
	v.add_child(row)
	for i in 3:
		var col := VBoxContainer.new()
		col.alignment = BoxContainer.ALIGNMENT_CENTER
		col.add_theme_constant_override("separation", 6)
		row.add_child(col)
		var up := _button("▲", IOS["gray"], 150, 96)
		up.pressed.connect(func() -> void: _spin(i, -1))
		col.add_child(up)
		var l := _label(col, "A", 120, Color.WHITE)
		l.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		l.custom_minimum_size = Vector2(150, 150)
		l.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_entry_letters.append(l)
		var dn := _button("▼", IOS["gray"], 150, 96)
		dn.pressed.connect(func() -> void: _spin(i, 1))
		col.add_child(dn)
	var ok := _button("OK", IOS["green"], 320, 104)
	ok.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	ok.pressed.connect(func() -> void:
		_entry.visible = false
		name_entered.emit(entry_name()))
	v.add_child(ok)


func _spin(i: int, d: int) -> void:
	_entry_idx[i] = posmod(_entry_idx[i] + d, LETTERS.length())
	_entry_letters[i].text = LETTERS[_entry_idx[i]]
	Sfx.play("pop", -16.0, 0.2)


func entry_name() -> String:
	var n := ""
	for i in 3:
		n += LETTERS[_entry_idx[i]]
	return n


func show_entry(info: String) -> void:
	var last := String(Game._save.get_value("settings", "last_name", "AAA"))
	for i in 3:
		var idx := LETTERS.find(last[i]) if i < last.length() else 0
		_entry_idx[i] = maxi(idx, 0)
		_entry_letters[i].text = LETTERS[_entry_idx[i]]
	_entry_info.text = info
	_entry.move_to_front()
	_entry.visible = true


func set_hint(text: String) -> void:
	if _hint_tw:
		_hint_tw.kill()
	_hint.text = text
	_hint.visible = text != ""
	_hint.modulate.a = 1.0
	if text != "":
		_hint_tw = create_tween()
		_hint_tw.tween_interval(10.0)
		_hint_tw.tween_property(_hint, "modulate:a", 0.0, 0.6)
		_hint_tw.tween_callback(func() -> void: _hint.visible = false)
