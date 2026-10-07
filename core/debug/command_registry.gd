class_name CommandRegistry
extends RefCounted

var commands: Dictionary[StringName, Dictionary] = {}

func register_command(name: StringName, callback: Callable, description: String, arguments: Array = []) -> void:
	assert(callback.is_valid())
	commands[name] = {"callback": callback, "description": description, "arguments": arguments}

func unregister_command(name: StringName) -> void:
	commands.erase(name)

func autocomplete(prefix: String) -> String:
	var matches: Array[String] = []
	for name in commands:
		if String(name).begins_with(prefix):
			matches.append(String(name))
	matches.sort()
	if matches.is_empty():
		return prefix
	var common = matches[0]
	for candidate in matches:
		while not candidate.begins_with(common):
			common = common.left(-1)
	return common

func execute_line(line: String) -> Array[Dictionary]:
	var parsed = tokenize(line)
	if parsed.error != OK:
		return [{"error": parsed.error, "message": "Unterminated quote or escape."}]
	var results: Array[Dictionary] = []
	for tokens in parsed.commands:
		var name = StringName(tokens[0])
		if not commands.has(name):
			results.append({"error": ERR_DOES_NOT_EXIST, "message": "Unknown command: " + name})
			continue
		var command: Dictionary = commands[name]
		var args: Array = command.arguments
		var values: Array = []
		var valid = tokens.size() <= args.size() + 1
		for i in range(args.size()):
			if i + 1 >= tokens.size():
				if args[i].size() >= 3:
					values.append(args[i][2])
				else:
					valid = false
			else:
				var converted = parse_argument(tokens[i + 1], args[i][1])
				valid = valid and converted.error == OK
				values.append(converted.get("value"))
		if not valid:
			results.append({"error": ERR_INVALID_PARAMETER, "message": "Invalid arguments. " + usage(name)})
		elif not command.callback.is_valid():
			results.append({"error": ERR_UNAVAILABLE, "message": "Command owner is no longer available."})
		else:
			command.callback.callv(values)
			results.append({"error": OK, "message": ""})
	return results

func usage(name: StringName) -> String:
	if not commands.has(name):
		return "Unknown command: " + name
	var command: Dictionary = commands[name]
	var text = String(name)
	for argument in command.arguments:
		text += " [" + argument[0] + "]" if argument.size() >= 3 else " <" + argument[0] + ">"
	return text + " — " + command.description

static func tokenize(line: String) -> Dictionary:
	var groups: Array = []
	var tokens = PackedStringArray()
	var token = ""
	var quote = ""
	var escaped = false
	var started = false
	for character in line:
		if escaped:
			token += character
			escaped = false
			started = true
		elif character == "\\":
			escaped = true
			started = true
		elif not quote.is_empty():
			if character == quote:
				quote = ""
			else:
				token += character
		elif character in ["'", '"']:
			quote = character
			started = true
		elif character in [" ", "\t", "\n", ";"]:
			if started:
				tokens.append(token)
				token = ""
				started = false
			if character == ";" and not tokens.is_empty():
				groups.append(tokens)
				tokens = PackedStringArray()
		else:
			token += character
			started = true
	if not quote.is_empty() or escaped:
		return {"error": ERR_PARSE_ERROR}
	if started:
		tokens.append(token)
	if not tokens.is_empty():
		groups.append(tokens)
	return {"error": OK, "commands": groups}

static func parse_argument(text: String, type: int) -> Dictionary:
	match type:
		TYPE_STRING:
			return {"error": OK, "value": text}
		TYPE_INT:
			if text.is_valid_int():
				return {"error": OK, "value": text.to_int()}
		TYPE_FLOAT:
			if text.is_valid_float() and is_finite(text.to_float()):
				return {"error": OK, "value": text.to_float()}
		TYPE_BOOL:
			if text.to_lower() in ["true", "false", "1", "0"]:
				return {"error": OK, "value": text.to_lower() in ["true", "1"]}
	return {"error": ERR_INVALID_PARAMETER}
