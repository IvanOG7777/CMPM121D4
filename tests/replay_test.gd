extends "res://tests/test_case.gd"


# Converting to JSON and back must preserve the level, seed, duration, and input order.
func test_round_trip() -> void:
	var replay = Replay.new("res://levels/level3.txt", 121)
	replay.duration_ticks = 12
	# Empty ticks remain; multiple inputs keep their order. Dragon decides what queues.
	var commands := [
		{"tick": 3, "direction": "up"},
		{"tick": 3, "direction": "left"},
		{"tick": 9, "direction": "down"},
	]
	replay.commands.assign(commands)
	var result = Replay.parse(replay.serialize())
	assert_eq(result.error, "")
	assert_true(result.replay != null)
	if result.replay == null:
		return
	assert_eq(result.replay.level_path, "res://levels/level3.txt")
	assert_eq(result.replay.seed_value, 121)
	assert_eq(result.replay.duration_ticks, 12)
	assert_eq(result.replay.commands, commands)
	assert_eq(result.replay.serialize(), replay.serialize())


# Recordings with no inputs must keep their duration, including zero ticks.
func test_empty_recording() -> void:
	for duration in [0, 15]:
		var replay = Replay.new("res://levels/level3.txt", 121)
		replay.duration_ticks = duration
		var result = Replay.parse(replay.serialize())
		assert_eq(result.error, "")
		assert_true(result.replay != null)
		if result.replay == null:
			continue
		assert_eq(result.replay.duration_ticks, duration)
		assert_eq(result.replay.commands, [])


# Broken JSON, unsupported versions, and invalid main fields must return an error.
func test_invalid_data() -> void:
	for text in ["{", "null", "[]", "{}"]:
		_assert_invalid(text)
	for change in [
		{"version": 2},
		{"level": ""},
		{"seed": "121"},
		{"seed": 0.5},
		{"duration_ticks": -1},
		{"duration_ticks": 1.5},
		{"commands": {}},
	]:
		var data = JSON.parse_string(Replay.new("res://levels/level3.txt", 121).serialize())
		data.merge(change, true)
		_assert_invalid(JSON.stringify(data))


# Reject commands with missing fields, invalid directions, or invalid tick timing/order.
func test_invalid_commands() -> void:
	for commands in [
		[{}],
		[null],
		[{"tick": 0, "direction": "diagonal"}],
		[{"tick": -1, "direction": "up"}],
		[{"tick": 0.5, "direction": "up"}],
		[{"tick": 5, "direction": "up"}],
		[{"tick": 2, "direction": "up"}, {"tick": 1, "direction": "left"}],
	]:
		var data = JSON.parse_string(Replay.new("res://levels/level3.txt", 121).serialize())
		data.duration_ticks = 5
		data.commands = commands
		_assert_invalid(JSON.stringify(data))


# Playback must match a normal session every tick, including eating, crashing, and reset.
func test_playback_matches_session() -> void:
	var recording = Replay.new("res://levels/level3.txt", 121)
	recording.duration_ticks = 22
	var names := ["up", "right", "up", "left", "down", "right", "down", "left"]
	for i in names.size():
		recording.commands.append({"tick": i * 2, "direction": names[i]})
	var replay = Replay.parse(recording.serialize()).replay
	assert_eq(replay.start_playback(), "")
	var level := Level.load_level(recording.level_path)
	assert_eq(replay.session.board.tiles, level.board.tiles)
	var original := Session.new(level.board.size, 121, level.board)
	var turns := {
		0: Vector2i.UP,
		2: Vector2i.RIGHT,
		4: Vector2i.UP,
		6: Vector2i.LEFT,
		8: Vector2i.DOWN,
		10: Vector2i.RIGHT,
		12: Vector2i.DOWN,
		14: Vector2i.LEFT,
	}
	for tick in recording.duration_ticks:
		if turns.has(tick):
			original.turn(turns[tick])
		original.tick()
		assert_true(replay.playback_tick())
		_assert_same_state(replay.session, original)
	assert_eq(original.score, 1)
	assert_true(original.game_over)
	assert_true(not replay.playback_tick())
	assert_eq(replay.tick_index, 22)
	_assert_same_state(replay.session, original)
	assert_eq(replay.start_playback(), "")
	assert_eq(replay.tick_index, 0)
	assert_true(not replay.session.started)
	assert_true(not replay.session.game_over)


# Wait for the first input and stop exactly at the recording's end.
func test_playback_timing() -> void:
	var replay = Replay.new("res://levels/levels1.txt", 121)
	replay.duration_ticks = 3
	replay.commands.append({"tick": 2, "direction": "right"})
	assert_eq(replay.start_playback(), "")
	for tick in 2:
		assert_true(replay.playback_tick())
		assert_true(not replay.session.started)
		assert_eq(replay.session.dragon.body[0], Vector2i(6, 6))
	assert_true(replay.playback_tick())
	assert_true(replay.session.started)
	assert_eq(replay.session.dragon.body[0], Vector2i(7, 6))
	assert_true(not replay.playback_tick())
	assert_eq(replay.session.dragon.body[0], Vector2i(7, 6))
	var empty = Replay.new("res://levels/levels1.txt", 121)
	assert_eq(empty.start_playback(), "")
	assert_true(not empty.playback_tick())


# Quick inputs must keep their order and follow Dragon's existing queue limit.
func test_queued_turns() -> void:
	var replay = Replay.new("res://levels/levels1.txt", 121)
	replay.duration_ticks = 3
	# The third input must reach Dragon too, where the full queue rejects it.
	for direction in ["up", "left", "down"]:
		replay.commands.append({"tick": 0, "direction": direction})
	assert_eq(replay.start_playback(), "")
	for head in [Vector2i(6, 5), Vector2i(5, 5), Vector2i(4, 5)]:
		assert_true(replay.playback_tick())
		assert_eq(replay.session.dragon.body[0], head)
	assert_true(not replay.playback_tick())


# Restore the saved seed; a missing level must report an error and clear playback.
func test_missing_level() -> void:
	var replay = Replay.new("res://levels/levels1.txt", 456)
	assert_true(not replay.playback_tick())
	assert_eq(replay.start_playback(), "")
	assert_eq(replay.session.seed_value, 456)
	replay.level_path = "res://levels/missing.txt"
	assert_true(not replay.start_playback().is_empty())
	assert_eq(replay.session, null)
	assert_true(not replay.playback_tick())


# Captured with the normal recorder: eight turns, one item pickup, then a wall crash.
# Expected values were observed in the original run, not calculated by this test.
func test_golden_replay() -> void:
	var result = Replay.parse(FileAccess.get_file_as_string("res://tests/golden.replay"))
	assert_eq(result.error, "")
	assert_true(result.replay != null)
	if result.replay == null:
		return
	var replay = result.replay
	var error: String = replay.start_playback()
	assert_eq(error, "")
	if not error.is_empty():
		return
	for tick in 22:
		assert_true(replay.playback_tick())
	assert_true(not replay.playback_tick())
	assert_eq(replay.duration_ticks, 22)
	assert_eq(replay.tick_index, 22)
	assert_eq(replay.session.score, 1)
	assert_eq(
		replay.session.dragon.body,
		[
			Vector2i(1, 6),
			Vector2i(2, 6),
			Vector2i(3, 6),
			Vector2i(4, 6),
			Vector2i(5, 6),
		]
	)
	assert_eq(replay.session.dragon.heading, Vector2i.LEFT)
	assert_eq(replay.session.food, Vector2i(1, 5))
	assert_true(replay.session.started)
	assert_true(replay.session.game_over)
	assert_true(not replay.session.won)


# Compare all gameplay state relevant to reproducing a run.
func _assert_same_state(actual: Session, expected: Session) -> void:
	assert_eq(actual.score, expected.score)
	assert_eq(actual.dragon.body, expected.dragon.body)
	assert_eq(actual.dragon.heading, expected.dragon.heading)
	assert_eq(actual.food, expected.food)
	assert_eq(actual.started, expected.started)
	assert_eq(actual.game_over, expected.game_over)
	assert_eq(actual.won, expected.won)


# Invalid recordings must return an explanation instead of a Replay.
func _assert_invalid(text: String) -> void:
	var result = Replay.parse(text)
	assert_eq(result.replay, null)
	assert_true(not result.error.is_empty())
