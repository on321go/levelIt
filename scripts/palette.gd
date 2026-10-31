extends Node
## Autoload "Palette". Colours lifted from Meadowvale's renderer plus a shared
## material cache: one StandardMaterial3D per colour keeps state changes low.

const LAND := Color("DACBAE")
const ROAD := Color("ECE3CA")
const SIDEWALK := Color("E4DED2")
const ASPHALT := Color("B9B4A8")
const DASH := Color("D9D4C0")
const DIRT := Color("CDB58A")
const GRASS := Color("BCD39A")
const GRASS_D := Color("AAC487")
const WATER := Color("9DC3D7")

const WALLS: Array[Color] = [
	Color("F4F1EA"), Color("E8E2D6"), Color("D9D4C0"), Color("E2DCC8"),
	Color("D3B4A4"), Color("CFC6B4"), Color("EEECE5"),
]
const ROOFS: Array[Color] = [
	Color("C9503F"), Color("8B6A45"), Color("56656D"), Color("A9A58F"),
	Color("C8443A"), Color("6E7462"), Color("3F6E91"),
]
const TREE_GREEN: Array[Color] = [Color("4F5A4A"), Color("5F8B54"), Color("6E9157"), Color("6E9A4C")]
const TREE_AUTUMN: Array[Color] = [Color("E8742F"), Color("E3B34C"), Color("D9554A")]

const TRUNK := Color("8C6E4E")
const FENCE := Color("FFFFFF")
const HEDGE := Color("6E8A4E")
const GLASS := Color("3A3330")
const DOOR := Color("8C6E4E")
const SANDBAG := Color("A9A58F")

const INFANTRY := Color("4F5A4A")
const SHIRTS: Array[Color] = [
	Color("E8473A"), Color("3F72E0"), Color("E8A33A"), Color("2FAF8E"),
	Color("8E4FC9"), Color("E86FA0"), Color("F2D872"), Color("1FB6D6"),
]
const PANTS: Array[Color] = [Color("33456A"), Color("3A3330"), Color("8C6E4E"), Color("5E5A55")]
const ENGINEER := Color("E8C246")
const ARMY := Color("5E7A3E")        # military uniform
const ARMY_PANTS := Color("46582F")
const HELMET := Color("4A5A36")
const SKIN := Color("D3B4A4")
const BARREL := Color("C9273A")
const BARREL_BAND := Color("E8E2D6")

const FIRE := Color("FF8A2A")
const EMBER := Color("E8473A")
const CHAR := Color("3A3633")
const SCORCH := Color("5E5A55")

var _mats: Dictionary = {}


func mat(c: Color) -> StandardMaterial3D:
	var key := c.to_rgba32()
	if _mats.has(key):
		return _mats[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = c
	m.roughness = 1.0
	m.metallic_specular = 0.0
	_mats[key] = m
	return m


func pick(arr: Array, rng: RandomNumberGenerator) -> Color:
	return arr[rng.randi_range(0, arr.size() - 1)]
