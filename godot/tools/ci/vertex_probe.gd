extends RefCounted

# Issue 4183: runs the vertex() text of a live shader on the CPU, so a headless check can ask where a picture's vertex is
# really drawn instead of keeping its own copy of the maths. It covers the GLSL the flipbook shaders use: floats, bools,
# vec2 to vec4, mat3 and mat4, swizzles, fixed vec4 arrays, counted loops, shader functions, #define names, if and else, and ?:.
# Anything else lands in `trouble`, which a check must treat as a failure.

const TYPES := ["float", "bool", "vec2", "vec3", "vec4", "mat3", "mat4"]
const LEVELS := [["||"], ["&&"], ["==", "!="], ["<", ">", "<=", ">="], ["+", "-"], ["*", "/"]]

static var _parsed := {}   # not GPU: parsed shader text (code -> token lists)

var trouble := ""
var env := {}         # every name the running code can see
var _defines := {}
var _funcs := {}
var _body := PackedStringArray()
var _t := PackedStringArray()   # the tokens being run, and the place in them
var _i := 0


# `globals` holds the global uniforms (fx_px and friends); `mat` gives the rest, as the GPU would read them.
func _init(mat: ShaderMaterial, globals: Dictionary) -> void:
	var code := mat.shader.code
	if not _parsed.has(code): _parsed[code] = _parse(code)
	var p: Dictionary = _parsed[code]
	_defines = p["defines"]
	_funcs = p["funcs"]
	_body = p["body"]
	if _body.is_empty(): trouble = "no vertex() found"
	for name: String in p["uniforms"]:
		var v = mat.get_shader_parameter(name)
		env[name] = v if v != null else _value(p["uniforms"][name])
	for name: String in p["arrays"]:
		var decl: Dictionary = p["arrays"][name]
		var supplied = mat.get_shader_parameter(name) if decl["uniform"] else null
		var values := PackedVector4Array(supplied) if supplied != null else PackedVector4Array()
		values.resize(decl["size"])
		env[name] = values
	env.merge(globals, true)


static func _tokens(text: String) -> PackedStringArray:
	var re := RegEx.create_from_string("[A-Za-z_]\\w*|\\d*\\.?\\d+(?:e-?\\d+)?|[-+*/]=|[<>=!]=|&&|\\|\\||\\S")
	var out := PackedStringArray()
	for m in re.search_all(text): out.append(m.get_string())
	return out


static func _parse(code: String) -> Dictionary:
	code = RegEx.create_from_string("//[^\\n]*").sub(code, "", true)
	var out := {"defines": {}, "uniforms": {}, "arrays": {}, "funcs": {}, "body": PackedStringArray()}
	for m in RegEx.create_from_string("(?m)^#define (\\w+) (.+)$").search_all(code):
		out["defines"][m.get_string(1)] = _tokens(m.get_string(2))
	for m in RegEx.create_from_string("(?m)^\\s*uniform (?:float|bool|vec[234])\\s+(\\w+)[^=;]*=([^;]+);").search_all(code):
		out["uniforms"][m.get_string(1)] = _tokens(m.get_string(2))
	var arrays := RegEx.create_from_string("(?m)^\\s*(uniform|varying(?:\\s+flat)?)\\s+vec4\\s+(\\w+)\\s*\\[\\s*(\\d+)\\s*\\]\\s*;")
	for m in arrays.search_all(code):
		out["arrays"][m.get_string(2)] = {"uniform": m.get_string(1) == "uniform", "size": int(m.get_string(3))}
	for m in RegEx.create_from_string("(?m)^\\s*(?:void|float|bool|vec[234]) (\\w+)\\(([^)]*)\\)\\s*\\{").search_all(code):
		var depth := 1
		var at := m.get_end()
		while depth > 0 and at < code.length():
			depth += 1 if code[at] == "{" else (-1 if code[at] == "}" else 0)
			at += 1
		var body := _tokens(code.substr(m.get_end(), at - m.get_end() - 1))
		var args := PackedStringArray()
		for a in m.get_string(2).split(",", false): args.append(a.strip_edges().get_slice(" ", a.strip_edges().get_slice_count(" ") - 1))
		if m.get_string(1) == "vertex": out["body"] = body
		else: out["funcs"][m.get_string(1)] = {"args": args, "body": body}
	return out


# Runs vertex() and returns the names it left behind (POSITION, particle_depth, the varyings).
func run(inputs: Dictionary) -> Dictionary:
	env.merge(inputs, true)
	_t = _body
	_i = 0
	while _i < _t.size() and trouble.is_empty(): _statement(true)
	return env


func _fail(what: String) -> Variant:
	if trouble.is_empty(): trouble = "%s near \"%s\"" % [what, " ".join(_t.slice(maxi(_i - 4, 0), _i + 5))]
	_i = _t.size()
	return 0.0


func _peek() -> String: return _t[_i] if _i < _t.size() else ""


func _next() -> String:
	_i += 1
	return _t[_i - 1] if _i <= _t.size() else ""


func _eat(want: String) -> void:
	if _next() != want: _fail("expected " + want)


func _block(live: bool) -> void:
	if _peek() != "{":
		_statement(live)
		return
	_next()
	while _peek() != "}" and _i < _t.size(): _statement(live)
	if env.has("return"): return   # An early return has already consumed the rest of the function.
	_eat("}")


# Only accept a literal upper bound and a unit increment. Never run an unbounded shader loop.
func _counted_loop(live: bool) -> void:
	_eat("for")
	_eat("(")
	_eat("int")
	var index := _next()
	_eat("=")
	_eat("0")
	_eat(";")
	_eat(index)
	_eat("<")
	var bound := _next()
	_eat(";")
	_eat(index)
	_eat("+")
	_eat("+")
	_eat(")")
	if not trouble.is_empty(): return
	if not bound.is_valid_int() or int(bound) > 256:
		_fail("unsupported loop bound")
		return
	if not live or int(bound) == 0:
		_block(false)
		return
	var start := _i
	var saved = env.get(index)
	for k in int(bound):
		env[index] = k
		_i = start
		_block(true)
		if not trouble.is_empty() or env.has("return"): break
	if saved == null: env.erase(index)
	else: env[index] = saved


func _statement(live: bool) -> void:
	if _peek() == "for":
		_counted_loop(live)
		return
	if _peek() == "if":
		_next()
		_eat("(")
		var yes := bool(_expr()) if live else false
		if not live: _skip(")")
		_eat(")")
		_block(live and yes)
		if _peek() == "else":
			_next()
			_block(live and not yes)
		return
	if not live:
		_skip(";")
		_eat(";")
		return
	if _peek() == "return":
		_next()
		env["return"] = _expr()
		_i = _t.size()
		return
	if _peek() in TYPES: _next()
	var name := _next()
	if _peek() == "[":
		_next()
		var k := int(_expr())
		_eat("]")
		_eat("=")
		var item = _expr()
		_eat(";")
		if not env.get(name) is PackedVector4Array or k < 0 or k >= env[name].size() or not item is Vector4:
			_fail("invalid vec4 array write to " + name)
			return
		env[name][k] = item
		return
	var part := ""
	if _peek() == ".":
		_next()
		part = _next()
	var op := _next()
	if op not in ["=", "+=", "-=", "*=", "/="]:
		_fail("cannot run this statement")
		return
	var value = _expr()
	var old = env.get(name)
	if part != "": old = _swizzle(old, part)
	if op != "=": value = _apply(op[0], old, value)
	if part == "": env[name] = value
	elif part.length() == 1:
		var whole = env[name]
		whole["xyzw".find(part)] = value
		env[name] = whole
	else: _fail("cannot set ." + part)
	_eat(";")


# Moves to the closing token without running anything.
func _skip(end: String) -> void:
	var depth := 0
	while _i < _t.size() and (depth > 0 or _t[_i] != end):
		depth += 1 if _t[_i] == "(" else (-1 if _t[_i] == ")" else 0)
		_i += 1


# The value of a token list on its own (a #define or a uniform's default).
func _value(tokens: PackedStringArray) -> Variant:
	var was := _t
	var at := _i
	_t = tokens
	_i = 0
	var v = _expr()
	_t = was
	_i = at
	return v


func _expr() -> Variant:
	var v = _binary(0)
	if _peek() != "?": return v
	_next()
	var yes = _expr()
	_eat(":")
	var no = _expr()
	return yes if v else no


func _binary(level: int) -> Variant:
	if level == LEVELS.size(): return _unary()
	var v = _binary(level + 1)
	while _peek() in LEVELS[level]:
		var op := _next()
		v = _apply(op, v, _binary(level + 1))
	return v


func _apply(op: String, a: Variant, b: Variant) -> Variant:
	if a == null or b == null or not trouble.is_empty(): return _fail("no value")
	match op:
		"+": return a + b
		"-": return a - b
		"*": return a * b
		"/": return a / b
		"<": return a < b
		">": return a > b
		"<=": return a <= b
		">=": return a >= b
		"==": return a == b
		"!=": return a != b
		"&&": return a and b
		"||": return a or b
	return _fail("unknown operator")


func _unary() -> Variant:
	if _peek() == "-":
		_next()
		return -_unary()
	if _peek() == "!":
		_next()
		return not _unary()
	var v = _primary()
	while _peek() in [".", "["]:
		if _next() == ".": v = _swizzle(v, _next())
		else:
			var k := int(_expr())
			_eat("]")
			if v is PackedVector4Array and (k < 0 or k >= v.size()): return _fail("vec4 array index out of range")
			v = v[k]
	return v


func _swizzle(v: Variant, part: String) -> Variant:
	var f: Array = []
	for c in part:
		var k := maxi("xyzw".find(c), "rgba".find(c))
		if k < 0 or not (v is Vector2 or v is Vector3 or v is Vector4): return _fail("cannot read ." + part)
		f.append(v[k])
	return f[0] if f.size() == 1 else _vec(f)


func _vec(f: Array) -> Variant:
	match f.size():
		2: return Vector2(f[0], f[1])
		3: return Vector3(f[0], f[1], f[2])
		4: return Vector4(f[0], f[1], f[2], f[3])
	return _fail("bad vector")


func _primary() -> Variant:
	var name := _next()
	if name == "(":
		var v = _expr()
		_eat(")")
		return v
	if name.is_valid_float(): return name.to_float()
	if name in ["true", "false"]: return name == "true"
	if _peek() == "(":
		_next()
		var a: Array = []
		while _peek() != ")" and _i < _t.size():
			a.append(_expr())
			if _peek() == ",": _next()
		_eat(")")
		return _call(name, a) if trouble.is_empty() else 0.0
	if _defines.has(name): return _value(_defines[name])
	return env[name] if env.get(name) != null else _fail("unknown name " + name)


func _call(name: String, a: Array) -> Variant:
	if name.begins_with("vec"):
		var f: Array = []
		for v in a:
			if v is float: f.append(v)
			else:
				for k in (2 if v is Vector2 else (3 if v is Vector3 else 4)): f.append(v[k])
		var n := int(name.right(1))
		if f.size() == 1:
			f.resize(n)
			f.fill(a[0])
		return _vec(f) if f.size() == n else _fail("bad " + name)
	match name:
		"mat3": return Transform3D(a[0] as Projection).basis
		"max": return maxf(a[0], a[1])
		"min": return minf(a[0], a[1])
		"clamp": return clampf(a[0], a[1], a[2])
		"mix": return a[0] * (1.0 - a[2]) + a[1] * a[2]
		"smoothstep": return smoothstep(a[0], a[1], a[2])
		"abs": return absf(a[0])
		"sin": return sin(a[0])
		"cos": return cos(a[0])
		"exp": return exp(a[0])
		"length": return a[0].length()
		"normalize": return a[0].normalized()
	if not _funcs.has(name): return _fail("unknown function " + name)
	var was := [env, _t, _i]
	env = env.duplicate()
	for k in a.size(): env[_funcs[name]["args"][k]] = a[k]
	_t = _funcs[name]["body"]
	_i = 0
	while _i < _t.size(): _statement(true)
	var v = env.get("return")
	env = was[0]
	_t = was[1]
	_i = was[2]
	return v
