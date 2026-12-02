class_name Replay
extends RefCounted

const VERSION := 1
# 32-bit range keeps seed and tick numbers exact in JSON.
const MAX_NUMBER := 2147483647
const DIRECTIONS := {
	"up": Vector2i.UP,
	"down": Vector2i.DOWN,
	"left": Vector2i.LEFT,
	"right": Vector2i.RIGHT,
}

var level_path: String
var seed_value: int
## Number of Session.tick() calls, including calls with no new input or before start.
var duration_ticks: int = 0
## Each {tick, direction} is delivered BEFORE that zero-based tick.
## Array order is arrival order, including repeated/rejected commands at the same tick.
## Do not collapse these to one direction: Dragon owns the existing turn queue.
var commands: Array[Dictionary] = []

var session: Session
var tick_index := 0
var _command_index := 0


func _init(selected_level: String = "", initial_seed: int = 121) -> void:
	level_path = selected_level
	seed_value = initial_seed


func serialize() -> String:
	var data := {
		"version": VERSION,
		"level": level_path,
		"seed": seed_value,
		"duration_ticks": duration_ticks,
		"commands": commands,
	}
	return JSON.stringify(data, "\t")


## Returns {replay: Replay, error: ""}, or {replay: null, error: explanation}.
## File persistence and resolving/loading the saved level are separate from parsing.
static func parse(text: String) -> Dictionary:
	var json := JSON.new()
	if json.parse(text) != OK:
		return {"replay": null, "error": "Invalid JSON: " + json.get_error_message()}
	var error := _validate(json.data)
	if not error.is_empty():
		return {"replay": null, "error": error}

	var replay := Replay.new(json.data.level, int(json.data.seed))
	replay.duration_ticks = int(json.data.duration_ticks)
	for command in json.data.commands:
		replay.commands.append({"tick": int(command.tick), "direction": command.direction})
	return {"replay": replay, "error": ""}


## Start fresh using the recorded level and seed. An empty string means success.
func start_playback() -> String:
	session = null
	tick_index = 0
	_command_index = 0
	var level := Level.load_level(level_path)
	if level == null:
		return "Could not load replay level: " + level_path
	session = Session.new(level.board.size, seed_value, level.board)
	return ""


## Deliver all inputs before their tick, in arrival order. Session owns every rule.
## Returns false end of recording (or if playback didn't start).
func playback_tick() -> bool:
	if session == null or tick_index >= duration_ticks:
		return false
	while _command_index < commands.size() and commands[_command_index].tick == tick_index:
		session.turn(DIRECTIONS[commands[_command_index].direction])
		_command_index += 1
	session.tick()
	tick_index += 1
	return true


static func _validate(data: Variant) -> String:
	if (
		not data is Dictionary
		or not data.has_all(["version", "level", "seed", "duration_ticks", "commands"])
	):
		return "Replay requires version, level, seed, duration_ticks, and commands."
	if not _is_integer(data.version) or data.version != VERSION:
		return "Unsupported replay version."
	if (
		not data.level is String
		or data.level.is_empty()
		or not _is_integer(data.seed, -2147483648)
		or not _is_integer(data.duration_ticks)
		or not data.commands is Array
	):
		return "Invalid level, seed, duration_ticks, or commands."
	var previous_tick := -1
	for command in data.commands:
		if not command is Dictionary or not command.has_all(["tick", "direction"]):
			return "Each command requires tick and direction."
		if (
			not _is_integer(command.tick)
			or command.tick >= data.duration_ticks
			or command.tick < previous_tick
			or command.direction not in DIRECTIONS
		):
			return "Command has an invalid tick, direction, or order."
		previous_tick = int(command.tick)
	return ""


static func _is_integer(value: Variant, minimum: int = 0) -> bool:
	if not (value is int or value is float):
		return false
	return value >= minimum and value <= MAX_NUMBER and value == floor(value)
