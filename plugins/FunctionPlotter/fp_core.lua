-- fp_core.lua — the math behind the FunctionPlotter plugin for Xournal++.
--
-- Pure Lua (5.3 / 5.4 / 5.5), no GTK and no Xournal++ API, so it can be tested on its own.
-- It turns the dialog settings into the stroke and text tables that app.addStrokes and
-- app.addTexts expect.
--
-- Based on the FunctionPlotter plugin by Roland Lötscher
-- (https://github.com/xournalpp/xournalpp/pull/3811), GPL-2.0-or-later.

local M = {}

local floor, ceil, abs, huge = math.floor, math.ceil, math.abs, math.huge

---------------------------------------------------------------------------
-- Expressions
---------------------------------------------------------------------------

local function sign(v) return v > 0 and 1 or (v < 0 and -1 or 0) end
local function ln(v) return math.log(v) end
local function log10(v) return math.log(v, 10) end
local function log2(v) return math.log(v, 2) end
local function round(v) return floor(v + 0.5) end
local function sinh(v) return (math.exp(v) - math.exp(-v)) / 2 end
local function cosh(v) return (math.exp(v) + math.exp(-v)) / 2 end
local function tanh(v) local a, b = math.exp(v), math.exp(-v); return (a - b) / (a + b) end
local function atan(y, x) if x == nil then return math.atan(y) end return math.atan(y, x) end
local function root(v, n) -- real n-th root, so root(-8, 3) = -2
  if v < 0 and n % 2 == 1 then return -((-v) ^ (1 / n)) end
  return v ^ (1 / n)
end

-- integral(f, a, b): the integral of f from a to b (adaptive Simpson; where f is undefined it counts as 0).
-- f is a function of the formula's variable, e.g. integral(E, 0, x) or integral(-E(x) * 2, 0, x). Results are
-- remembered per function and start, and each new value is found from the nearest one already known, so drawing a
-- whole graph of an integral stays fast.
local integralCache = setmetatable({}, { __mode = "k" })
local function simpsonPart(f, a, b, fa, fm, fb, whole, eps, depth)
  local m = (a + b) / 2
  local lm, rm = (a + m) / 2, (m + b) / 2
  local flm, frm = f(lm), f(rm)
  local left = (m - a) / 6 * (fa + 4 * flm + fm)
  local right = (b - m) / 6 * (fm + 4 * frm + fb)
  if depth <= 0 or abs(left + right - whole) <= 15 * eps then
    return left + right + (left + right - whole) / 15
  end
  return simpsonPart(f, a, m, fa, flm, fm, left, eps / 2, depth - 1)
      + simpsonPart(f, m, b, fm, frm, fb, right, eps / 2, depth - 1)
end
local function integrate(f, a, b)
  if a == b then return 0 end
  local g = function(v)
    local ok, y = pcall(f, v)
    if ok and type(y) == "number" and y == y and y ~= huge and y ~= -huge then return y end
    return 0
  end
  local fa, fm, fb = g(a), g((a + b) / 2), g(b)
  local whole = (b - a) / 6 * (fa + 4 * fm + fb)
  local eps = 1e-10 * math.max(abs(whole), abs(b - a) * (abs(fa) + abs(fb) + abs(fm)) / 3, 1e-300)
  return simpsonPart(g, a, b, fa, fm, fb, whole, eps, 40)
end
local function integral(f, a, b)
  if type(f) ~= "function" or type(a) ~= "number" or type(b) ~= "number" then return nil end
  local byStart = integralCache[f]
  if not byStart then
    byStart = {}
    integralCache[f] = byStart
  end
  local known = byStart[a]
  if not known then
    known = { xs = { a }, vs = { 0 } }
    byStart[a] = known
  end
  -- the nearest point whose integral is known (binary search in the sorted list)
  local xs, vs = known.xs, known.vs
  local lo, hi = 1, #xs
  while hi - lo > 1 do
    local mid = (lo + hi) // 2
    if xs[mid] <= b then lo = mid else hi = mid end
  end
  local nearest = (abs(xs[hi] - b) < abs(xs[lo] - b)) and hi or lo
  if xs[nearest] == b then return vs[nearest] end
  local value = vs[nearest] + integrate(f, xs[nearest], b)
  if #xs < 20000 then
    local at = (b > xs[nearest]) and nearest + 1 or nearest
    table.insert(xs, at, b)
    table.insert(vs, at, value)
  end
  return value
end

-- Everything an expression may use. Nothing else is reachable from inside an expression.
local FUNCTIONS = {
  sin = math.sin, cos = math.cos, tan = math.tan,
  asin = math.asin, acos = math.acos, atan = atan,
  arcsin = math.asin, arccos = math.acos, arctan = atan,
  sinh = sinh, cosh = cosh, tanh = tanh,
  sqrt = math.sqrt, root = root, cbrt = function(v) return root(v, 3) end,
  abs = abs, exp = math.exp, ln = ln, log = log10, log2 = log2,
  floor = floor, ceil = ceil, round = round, sign = sign,
  min = math.min, max = math.max,
  integral = integral, int = integral,
}
-- odesolve(f, x0, y0, x): the solution y of y' = f(x, y) with y(x0) = y0, at x (classic Runge-Kutta). Like
-- integral(), it remembers the values it found and goes on from the nearest one.
local odeCache = setmetatable({}, { __mode = "k" })
local ODE_STEPS = 200
local function odesolve(f, x0, y0, x)
  if type(f) ~= "function" or type(x0) ~= "number" or type(y0) ~= "number" or type(x) ~= "number" then
    return nil
  end
  local key = x0 .. ":" .. y0
  local byStart = odeCache[f]
  if not byStart then
    byStart = {}
    odeCache[f] = byStart
  end
  local known = byStart[key]
  if not known then
    known = { xs = { x0 }, ys = { y0 } }
    byStart[key] = known
  end
  local xs, ys = known.xs, known.ys
  local lo, hi = 1, #xs
  while hi - lo > 1 do
    local mid = (lo + hi) // 2
    if xs[mid] <= x then lo = mid else hi = mid end
  end
  local nearest = (abs(xs[hi] - x) < abs(xs[lo] - x)) and hi or lo
  if xs[nearest] == x then return ys[nearest] end
  local function rate(a, b)
    local ok, v = pcall(f, a, b)
    if ok and type(v) == "number" and v == v and v ~= huge and v ~= -huge then return v end
    return nil
  end
  local t, y = xs[nearest], ys[nearest]
  local h = (x - t) / ODE_STEPS
  for _ = 1, ODE_STEPS do
    local k1 = rate(t, y)
    local k2 = k1 and rate(t + h / 2, y + h / 2 * k1)
    local k3 = k2 and rate(t + h / 2, y + h / 2 * k2)
    local k4 = k3 and rate(t + h, y + h * k3)
    if not k4 then return nil end
    y = y + h / 6 * (k1 + 2 * k2 + 2 * k3 + k4)
    t = t + h
  end
  if y ~= y or y == huge or y == -huge then return nil end
  if #xs < 20000 then
    local at = (x > xs[nearest]) and nearest + 1 or nearest
    table.insert(xs, at, x)
    table.insert(ys, at, y)
  end
  return y
end

-- derivative(<expression>) at the current value of the variable: derivative(x^3) = 3x^2 (filled in below)
local function derivativeAt(f, v) return M.derivative(f)(v) end
FUNCTIONS.derivative = derivativeAt
FUNCTIONS.diff = derivativeAt
FUNCTIONS._odesolve = odesolve

M.FUNCTION_NAMES = {}
for k in pairs(FUNCTIONS) do
  if not k:match("^_") then M.FUNCTION_NAMES[#M.FUNCTION_NAMES + 1] = k end
end
table.sort(M.FUNCTION_NAMES)
local CONSTANTS = { pi = math.pi, e = math.exp(1) }
local VARIABLES = { t = true, x = true }



-- "pix" -> pi x, "ex" -> e x, "tpi" -> t pi: a name glued together from constants and one single-letter
-- variable (as in 2πx). Returns the pieces, or nil when the name isn't such a combination.
local function splitGluedName(id)
  if FUNCTIONS[id] or CONSTANTS[id] or id:match("^%a[%d_]*$") then return nil end
  local pieces, letters, i = {}, 0, 1
  while i <= #id do
    local c = id:match("^pi", i) or id:match("^e", i)
    if c then
      pieces[#pieces + 1] = c
    else
      c = id:match("^%a", i)
      if not c then return nil end
      letters = letters + 1
      pieces[#pieces + 1] = c
    end
    i = i + #c
  end
  if letters > 1 or letters == #pieces then return nil end
  return pieces
end

-- Splits an expression into tokens. Returns a list or nil, error message.
local function tokenize(expr)
  local tokens, i, n = {}, 1, #expr
  while i <= n do
    local c = expr:sub(i, i)
    if c:match("%s") then
      i = i + 1
    else
      local num = expr:match("^%d+%.?%d*[eE][%+%-]?%d+", i) or expr:match("^%.%d+[eE][%+%-]?%d+", i)
          or expr:match("^%d+%.?%d*", i) or expr:match("^%.%d+", i)
      if num then
        tokens[#tokens + 1] = { kind = "num", text = num }
        i = i + #num
      else
        local id = expr:match("^[%a_][%w_]*", i)
        if id then
          local primeText = expr:match("^%s*'+", i + #id) or "" -- E'(x): the derivative of E
          local primes = primeText:gsub("%s", "")
          local glued = primes == "" and splitGluedName(id)
          if glued then
            for _, piece in ipairs(glued) do tokens[#tokens + 1] = { kind = "id", text = piece } end
          else
            tokens[#tokens + 1] = { kind = "id", text = id .. primes }
          end
          i = i + #id + #primeText
        elseif expr:sub(i, i + 1) == "**" then
          tokens[#tokens + 1] = { kind = "op", text = "^" }
          i = i + 2
        elseif c == "|" then
          tokens[#tokens + 1] = { kind = "bar", text = "|" }
          i = i + 1
        elseif c:match("[%+%-%*/%^%%%(%),]") then
          tokens[#tokens + 1] = { kind = c == "(" and "lp" or (c == ")" and "rp" or "op"), text = c }
          i = i + 1
        else
          -- (the whole character, not just its first byte)
          local whole = expr:match("^" .. utf8.charpattern, i) or c
          return nil, string.format("The plotter can't read the character '%s'. Write it with plain letters "
            .. "and digits (ε0 rather than ε₀).", M.display and M.display(whole) or whole)
        end
      end
    end
  end
  return tokens
end

local LUA_KEYWORDS = {}
for kw in ("and break do else elseif end false for function goto if in local nil not or repeat return then true until while global"):gmatch("%a+") do
  LUA_KEYWORDS[kw] = true
end

-- Turns |...| into abs(...). A bar opens when it can't end a value (start, after an operator, "(" or ","),
-- otherwise it closes the innermost open bar; with none open, it opens one (as in 2|x|).
local function resolveBars(tokens)
  local out, open, prev = {}, 0, nil
  for _, tok in ipairs(tokens) do
    if tok.kind == "bar" then
      local endsValue = prev and (prev.kind == "num" or prev.kind == "id" or prev.kind == "rp")
      if endsValue and open > 0 then
        out[#out + 1] = { kind = "rp", text = ")" }
        open = open - 1
        prev = out[#out]
      else
        out[#out + 1] = { kind = "id", text = "abs" }
        out[#out + 1] = { kind = "lp", text = "(" }
        open = open + 1
        prev = out[#out]
      end
    else
      out[#out + 1] = tok
      prev = tok
    end
  end
  if open > 0 then return nil, "A | is missing: absolute values are written like |x - 2|." end
  return out
end

-- The names of the functions defined in the formula being read (E for E(x) = ...), so that other formulas can use
-- them: E(x), E'(x) (its derivative) or integral(E, 0, x). Set while a formula is read.
local knownDefs = {}

-- Whether tokens[i] is a use of a defined function: E( or E'( or E as integral's function (integral(E, ...)).
local function isDefUse(tokens, i, defs)
  local tok = tokens[i]
  if tok.kind ~= "id" then return false end
  local base = tok.text:gsub("'+$", "")
  if not defs[base] then return false end
  local nxt = tokens[i + 1]
  if nxt and nxt.kind == "lp" then return true end
  local p1, p2 = tokens[i - 1], tokens[i - 2]
  if not (p1 and p2 and p1.kind == "lp" and p2.kind == "id") then return false end
  if FUNCTIONS[p2.text] == integral then return nxt ~= nil and nxt.text == "," end
  return FUNCTIONS[p2.text] == FUNCTIONS.derivative and nxt ~= nil and nxt.kind == "rp"
end

--- True if name can be used as the variable of a formula.
function M.validVariable(name)
  return type(name) == "string" and name:match("^[%a_][%w_]*$") ~= nil
      and not FUNCTIONS[name] and not CONSTANTS[name] and not LUA_KEYWORDS[name]
end

--- The first name used like a function (followed by a bracket) that isn't one, e.g. "sec" in "sec(x)", or nil.
--- Single letters such as t in t(t + 1) are variables, multiplied with the bracket.
function M.unknownFunction(expr)
  local tokens = tokenize(expr or "") or {}
  for i, tok in ipairs(tokens) do
    local nxt = tokens[i + 1]
    if tok.kind == "id" and nxt and nxt.kind == "lp" and not FUNCTIONS[tok.text] and not CONSTANTS[tok.text]
        and not tok.text:match("^%a[%d_]*$") and not isDefUse(tokens, i, knownDefs) then
      return tok.text
    end
  end
  return nil
end

--- The variable-like names used in an expression (anything that isn't a function or constant).
function M.names(expr)
  local tokens = tokenize(expr or "")
  local set, list = {}, {}
  for i, tok in ipairs(tokens or {}) do
    if tok.kind == "id" and not FUNCTIONS[tok.text] and not CONSTANTS[tok.text] and not set[tok.text]
        and tok.text ~= "_Y" and not isDefUse(tokens, i, knownDefs) then
      set[tok.text] = true
      list[#list + 1] = tok.text
    end
  end
  return list
end

--- Compiles an expression in one variable.
--- var is the variable's name; when it is nil, both t and x are accepted (as the same variable).
--- defs (optional) are functions defined by other formulas, by name: E(x), E'(x) and integral(E, 0, x) use them.
--- Returns a function f(value) -> number or nil (nil where the expression is undefined),
--- or nil plus an error message meant for the user.
function M.compile(expr, var, defs)
  if type(expr) ~= "string" or expr:match("^%s*$") then
    return nil, "The expression is empty."
  end
  if var ~= nil and not M.validVariable(var) then
    return nil, string.format("'%s' can't be used as a variable name.", tostring(var))
  end
  defs = defs or {}
  local allowed = {}
  for k in pairs(var and { [var] = true } or VARIABLES) do allowed[k] = true end
  local tokens, err = tokenize(expr)
  if not tokens then return nil, err end
  tokens, err = resolveBars(tokens)
  if not tokens then return nil, err end

  -- defined functions become Lua names _d1, _d2 ... (their derivatives too)
  local env, defNames, defCount = {}, {}, 0
  local function defName(text)
    if defNames[text] then return defNames[text] end
    local base, primes = text:match("^(.-)('*)$")
    local fn = defs[base]
    if #primes > 0 then fn = M.derivative(fn, #primes) end
    defCount = defCount + 1
    local nm = "_d" .. defCount
    env[nm] = fn
    defNames[text] = nm
    return nm
  end

  -- The first argument of integral(...) is a function of the variable: it becomes a Lua function _L1, _L2 ...
  -- made once, so that integral() can remember its results.
  local lambdas = {}
  local emit
  local function closingBracket(i)
    local depth = 0
    for k = i, #tokens do
      if tokens[k].kind == "lp" then depth = depth + 1 end
      if tokens[k].kind == "rp" then
        depth = depth - 1
        if depth == 0 then return k end
      end
    end
    return nil
  end
  local function firstComma(i, j)
    local depth = 0
    for k = i, j do
      local t = tokens[k]
      if t.kind == "lp" then depth = depth + 1 elseif t.kind == "rp" then depth = depth - 1 end
      if depth == 0 and t.text == "," then return k end
    end
    return nil
  end
  -- Lua source for tokens[i..j]; nil, error if something's wrong
  emit = function(i, j)
    local out, prev = {}, nil
    local k = i
    while k <= j do
      local tok = tokens[k]
      local text = tok.text
      local isDef = tok.kind == "id" and isDefUse(tokens, k, defs)
      if tok.kind == "id" and not isDef then
        local name = text
        if name:find("'") then
          return nil, string.format("%s: %s isn't defined by another formula (like %s(x) = ...).", name,
            (name:gsub("'+$", "")), (name:gsub("'+$", "")))
        end
        if not (FUNCTIONS[name] or CONSTANTS[name] or allowed[name]) then
          return nil, string.format("Unknown name '%s'. The variable here is %s.", name, var or "t")
        end
        if FUNCTIONS[name] then
          local nxt = tokens[k + 1]
          if not nxt or nxt.kind ~= "lp" then
            return nil, string.format("%s needs brackets, e.g. %s(%s).", name, name, var or "t")
          end
        end
      end
      -- implicit multiplication: 2t, 3(t+1), (t+1)(t-1), 2pi, t sin(t), 2E(x)
      if prev then
        local prevValue = prev.kind == "num" or prev.kind == "rp"
            or (prev.kind == "id" and not FUNCTIONS[prev.text] and not prev.isCall)
        local curValue = tok.kind == "num" or tok.kind == "id" or tok.kind == "lp"
        if prevValue and curValue then
          if prev.kind == "num" and tok.kind == "num" then
            return nil, string.format("Missing operator between %s and %s.", prev.text, tok.text)
          end
          out[#out + 1] = "*"
        end
      end
      if isDef then
        out[#out + 1] = defName(text)
        prev = { kind = "id", text = text, isCall = tokens[k + 1] and tokens[k + 1].kind == "lp" }
        k = k + 1
      elseif tok.kind == "id" and FUNCTIONS[text] == odesolve and tokens[k + 1] and tokens[k + 1].kind == "lp" then
        -- _odesolve(<rate in the variable and _Y>, x0, y0): written by the plugin for dV = ... dx
        local close = closingBracket(k + 1)
        local comma = close and firstComma(k + 2, close - 1)
        if not comma then return nil, "Could not read the differential equation." end
        allowed._Y = true
        local body, e = emit(k + 2, comma - 1)
        allowed._Y = nil
        if not body then return nil, e end
        lambdas[#lambdas + 1] = "function(" .. (var or "t") .. ", _Y) " .. (var and "" or "local x = t; ")
            .. "return (" .. body .. ") end"
        local rest, e2 = emit(comma + 1, close - 1)
        if not rest then return nil, e2 end
        out[#out + 1] = text .. "(_L" .. #lambdas .. ", " .. rest .. ", " .. (var or "t") .. ")"
        prev = { kind = "rp", text = ")" }
        k = close + 1
      elseif tok.kind == "id" and FUNCTIONS[text] == derivativeAt and tokens[k + 1] and tokens[k + 1].kind == "lp" then
        -- derivative(<expression>) -> derivative(<function>, <variable>)
        local close = closingBracket(k + 1)
        if not close or close == k + 2 or firstComma(k + 2, close - 1) then
          return nil, "derivative needs one expression, e.g. derivative(x^3) or d/dx(x^3)."
        end
        local fnSrc
        if close == k + 3 and isDefUse(tokens, k + 2, defs) then
          fnSrc = defName(tokens[k + 2].text)
        else
          local body, e = emit(k + 2, close - 1)
          if not body then return nil, e end
          lambdas[#lambdas + 1] = "function(" .. (var or "t") .. ") " .. (var and "" or "local x = t; ")
              .. "return (" .. body .. ") end"
          fnSrc = "_L" .. #lambdas
        end
        out[#out + 1] = text .. "(" .. fnSrc .. ", " .. (var or "t") .. ")"
        prev = { kind = "rp", text = ")" }
        k = close + 1
      elseif tok.kind == "id" and FUNCTIONS[text] == integral and tokens[k + 1] and tokens[k + 1].kind == "lp" then
        -- integral(<function>, a, b)
        local close = closingBracket(k + 1)
        local comma = close and firstComma(k + 2, close - 1)
        if not comma then
          return nil, "integral needs a function and two limits, e.g. integral(E, 0, x)."
        end
        local fnSrc
        if comma == k + 3 and isDefUse(tokens, k + 2, defs) then
          fnSrc = defName(tokens[k + 2].text)
        else
          local body, e = emit(k + 2, comma - 1)
          if not body then return nil, e end
          lambdas[#lambdas + 1] = "function(" .. (var or "t") .. ") " .. (var and "" or "local x = t; ")
              .. "return (" .. body .. ") end"
          fnSrc = "_L" .. #lambdas
        end
        local rest, e = emit(comma + 1, close - 1)
        if not rest then return nil, e end
        out[#out + 1] = text .. "(" .. fnSrc .. ", " .. rest .. ")"
        prev = { kind = "rp", text = ")" }
        k = close + 1
      else
        if tok.kind == "num" and not text:find("[%.eE]") then
          text = text .. ".0" -- keep all arithmetic in floating point
        end
        out[#out + 1] = text
        prev = tok
        k = k + 1
      end
    end
    return table.concat(out, " ")
  end

  local body, e = emit(1, #tokens)
  if not body then return nil, e end
  for k, v in pairs(FUNCTIONS) do env[k] = v end
  for k, v in pairs(CONSTANTS) do env[k] = v end
  local src = {}
  for k, l in ipairs(lambdas) do src[#src + 1] = "local _L" .. k .. " = " .. l .. "\n" end
  local head = var and ("local " .. var .. " = ...; ") or "local t = ...; local x = t; "
  src[#src + 1] = "return function(...) " .. head .. "return (" .. body .. ") end"
  local chunk = load(table.concat(src), "=expression", "t", env)
  local okMake, fn = false, nil
  if chunk then okMake, fn = pcall(chunk) end
  if not okMake or type(fn) ~= "function" then
    return nil, "Could not read the expression. Check for a missing number, operator or bracket."
  end

  return function(t)
    local ok, v = pcall(fn, t)
    if ok and type(v) == "number" and v == v and v ~= huge and v ~= -huge then
      return v
    end
    return nil
  end
end

--- The n-th derivative of f (a function of one number, nil where undefined; n = 1 when not given), numerically:
--- the central difference  (1/h^n) * sum over k of (-1)^k * C(n, k) * f(v + (n/2 - k) h), with a step h that suits
--- n (larger for higher derivatives, which would otherwise drown in rounding errors). Near the end of where f is
--- defined, one-sided differences are used instead.
function M.derivative(f, n)
  n = n or 1
  local binom = { 1 }
  for k = 1, n do binom[k + 1] = binom[k] * (n - k + 1) / k end
  local function difference(v, h, offset)
    local sum = 0
    for k = 0, n do
      local y = f(v + (offset - k) * h)
      if not y then return nil end
      sum = sum + ((k % 2 == 0) and 1 or -1) * binom[k + 1] * y
    end
    return sum / h ^ n
  end
  return function(v)
    if type(f) ~= "function" or type(v) ~= "number" then return nil end
    local h = 10 ^ (-16 / (n + 2)) * math.max(1, abs(v))
    return difference(v, h, n / 2) or difference(v, h, n) or difference(v, h, 0)
  end
end

--- The functions defined by named curves (E for E(x) = ..., in pieces with their own ranges), by name, for
--- M.compile: defs.E(v) is the value of the first piece whose range holds v.
function M.definitions(curveDefs, var)
  local defs, groups, order = {}, {}, {}
  for _, c in ipairs(curveDefs or {}) do
    local name = c.rawName
    if name and c.exprX == var then
      if not groups[name] then
        groups[name] = {}
        order[#order + 1] = name
      end
      local g = groups[name]
      g[#g + 1] = c
    end
  end
  local depth = 0 -- a function defined through itself would never end
  for _, name in ipairs(order) do
    local pieces, compiled = groups[name], {}
    defs[name] = function(v)
      if depth > 30 then return nil end
      depth = depth + 1
      local result
      for k, c in ipairs(pieces) do
        local lo, hi = c.tMin or -huge, c.tMax or huge
        local tol = 1e-9 * math.max(1, abs(lo) < huge and abs(lo) or 1, abs(hi) < huge and abs(hi) or 1)
        if v >= lo - tol and v <= hi + tol then
          if compiled[k] == nil then compiled[k] = M.compile(c.exprY, var, defs) or false end
          result = compiled[k] and compiled[k](v)
          if result then break end
        end
      end
      depth = depth - 1
      return result
    end
  end
  return defs
end

--- Evaluates a constant expression such as "2pi" or "-3.5". Returns a number or nil.
function M.constant(expr)
  local f = M.compile(expr, "_unused_")
  local v = f and f(0)
  return v
end

---------------------------------------------------------------------------
-- Reading a written formula, e.g. "y = 100 - t^2, 0 <= t <= 64"
---------------------------------------------------------------------------

-- Turns common typed/pasted maths symbols into plain ASCII.
local REPLACEMENTS = {
  { "−", "-" }, { "–", "-" }, { "—", "-" }, { "·", "*" }, { "⋅", "*" }, { "×", "*" }, { "÷", "/" },
  { "²", "^2" }, { "³", "^3" }, { "π", "pi" }, { "≤", "<=" }, { "≥", ">=" }, { "⩽", "<=" }, { "⩾", ">=" },
  { "∈", " in " }, { "\u{00A0}", " " }, { "∫", " integral" }, { "ϵ", "ε" }, { "ɛ", "ε" }, { "ϱ", "ρ" }, { "′", "'" }, { "’", "'" },
  -- subscripts (ε₀ is the name ε0) and a small o after ε (εₒ, εᵒ, and the Greek omicron in εο) mean ε0
  { "₀", "0" }, { "₁", "1" }, { "₂", "2" }, { "₃", "3" }, { "₄", "4" }, { "₅", "5" }, { "₆", "6" }, { "₇", "7" },
  { "₈", "8" }, { "₉", "9" }, { "εₒ", "ε0" }, { "εᵒ", "ε0" }, { "εο", "ε0" }, { "ε°", "ε0" },
}
-- Greek letters that can be variables or function names (ω, θ, α ...). π stays the constant pi, and Δ is
-- kept for steps (Δx = 1). Inside the plugin each becomes a plain name, _g<code point> (ω -> _g969), and
-- M.display turns it back into the letter for axis names and messages.
M.GREEK = {
  alpha = 945, beta = 946, gamma = 947, delta = 948, epsilon = 949, varepsilon = 949, zeta = 950, eta = 951,
  theta = 952, vartheta = 977, iota = 953, kappa = 954, lambda = 955, mu = 956, nu = 957, xi = 958,
  rho = 961, varrho = 1009, sigma = 963, varsigma = 962, tau = 964, upsilon = 965, phi = 966, varphi = 981,
  chi = 967, psi = 968, omega = 969,
  Gamma = 915, Theta = 920, Lambda = 923, Xi = 926, Sigma = 931, Phi = 934, Psi = 936, Omega = 937,
}
local GREEK_CHARS = {}
for _, cp in pairs(M.GREEK) do GREEK_CHARS[utf8.char(cp)] = cp end

--- "_g969" -> "ω": names inside the plugin back to the letters the user wrote.
function M.display(s)
  if type(s) ~= "string" then return s end
  s = s:gsub("_g(%d+)_(%d+)", function(cp, digits) return utf8.char(tonumber(cp)) .. digits end)
  return (s:gsub("_g(%d+)", function(cp) return utf8.char(tonumber(cp)) end))
end

function M.normalize(text)
  for _, r in ipairs(REPLACEMENTS) do
    text = text:gsub(r[1], r[2])
  end
  -- (spaces around it, so 0.92ω and ωt are read as multiplications)
  -- (a Greek letter with digits right after it, like ε0, is one name: ε₀)
  text = text:gsub("(" .. utf8.charpattern .. ")(%d*)", function(ch, digits)
    local cp = GREEK_CHARS[ch]
    if not cp then return ch .. digits end
    return " _g" .. cp .. (digits ~= "" and ("_" .. digits) or "") .. " "
  end)
  -- d/dx(...) is the derivative of what's in the brackets
  text = text:gsub("d%s*/%s*d%s*[%a_][%w_]*%s*(%()", " derivative%1")
  text = text:gsub("√(%b())", "sqrt%1")
  text = text:gsub("√%s*([%w%.]+)", "sqrt(%1)")
  return text
end

local function trim(s) return (s:gsub("^%s+", ""):gsub("%s+$", "")) end

-- Splits on , ; newlines { } and the words for/where/when/with/if, but not inside brackets.
local function splitParts(text)
  local parts, buf, depth = {}, {}, 0
  local i, n = 1, #text
  local function flush()
    local p = trim(table.concat(buf))
    if p ~= "" then parts[#parts + 1] = p end
    buf = {}
  end
  while i <= n do
    local c = text:sub(i, i)
    local word = text:match("^[%a_][%w_]*", i)
    if word then
      local before = i == 1 and " " or text:sub(i - 1, i - 1)
      if (word == "for" or word == "where" or word == "when" or word == "with" or word == "if")
          and not before:match("[%w_]") then
        flush()
      else
        buf[#buf + 1] = word
      end
      i = i + #word
    else
      if c == "(" or c == "[" then depth = depth + 1 end
      if c == ")" or c == "]" then depth = math.max(0, depth - 1) end
      if depth == 0 and (c == "," or c == ";" or c == "\n" or c == "\r" or c == "{" or c == "}") then
        flush()
      else
        buf[#buf + 1] = c
      end
      i = i + 1
    end
  end
  flush()
  return parts
end

local function isCondition(part)
  return part:find("[<>]") ~= nil or part:match("^[%a_][%w_]*%s+in%s") ~= nil
end

local function isVarName(p) return M.validVariable(p) end

-- "steps on x = 1", "step x = 0.5", "step = 2", "steps 1", "Δx = 1": draw the graph only at every step of the
-- variable, as dots joined by straight lines. Returns the text of the step size and the variable (or nil), or
-- nil when the part isn't about steps.
local function stepParts(part)
  part = trim(part)
  local v, size = part:match("^[Ss]teps?%s+on%s+([%a_][%w_]*)%s*[=:]?%s*(.+)$")
  if not v then v, size = part:match("^[Ss]teps?%s+([%a_][%w_]*)%s*[=:]%s*(.+)$") end
  if not v then v, size = part:match("^\u{0394}%s*([%a_][%w_]*)%s*=%s*(.+)$") end
  if not v then size = part:match("^[Ss]teps?%s*[=:]?%s*([^%a].*)$") end
  return size, v
end
local function isStep(part) return stepParts(part) ~= nil end

-- One condition, e.g. "0 <= t <= 64", "64 >= t >= 0", "y > 0", "x <= 3", "2 < x", "t in [0, 64]".
-- Returns name, lo, hi (lo or hi may be nil) or nil, error.
local function parseCondition(part)
  local bad = "Couldn't read '" .. part .. "'. Write conditions like  0 <= t <= 64  or  y > 0."
  local pieces, ops = {}, {}
  local v, a, b = part:match("^%s*([%a_][%w_]*)%s+in%s*[%[%(](.-),(.-)[%]%)]%s*$")
  if v then
    pieces, ops = { a, v, b }, { "<", "<" }
  else
    local pos = 1
    while true do
      local s1, e1 = part:find("[<>]=?", pos)
      if not s1 then break end
      pieces[#pieces + 1] = part:sub(pos, s1 - 1)
      ops[#ops + 1] = part:sub(s1, s1)
      pos = e1 + 1
    end
    pieces[#pieces + 1] = part:sub(pos)
  end
  for i, p in ipairs(pieces) do pieces[i] = trim(p) end

  -- absolute values: |v| < c  ->  -c < v < c,   |v - a| < c  ->  a - c < v < a + c
  local function absPart(p)
    local inner = p:match("^|%s*(.-)%s*|$")
    if not inner then return nil end
    local name = inner:match("^([%a_][%w_]*)$")
    local shift = 0
    if not name then
      local nm, sign, rest = inner:match("^([%a_][%w_]*)%s*([%+%-])%s*(.+)$")
      local c = nm and M.constant(rest)
      if not c then return nil end
      name, shift = nm, (sign == "-") and c or -c
    end
    return name, shift
  end
  if #ops == 1 then
    local absName, shift, bound, op
    local n1, s1 = absPart(pieces[1])
    local n2, s2 = absPart(pieces[2])
    if n1 then
      absName, shift, bound, op = n1, s1, pieces[2], ops[1]
    elseif n2 then
      absName, shift, bound, op = n2, s2, pieces[1], (ops[1] == "<") and ">" or "<"
    end
    if absName then
      local c = M.constant(bound)
      if not c then return nil, "'" .. bound .. "' in '" .. part .. "' should be a number." end
      if op == ">" then
        return nil, "'" .. part .. "' would split the graph in two pieces, which isn't supported. " ..
            "Write it as two formulas or use a range instead."
      end
      if c <= 0 then return nil, "'" .. part .. "' leaves nothing to draw." end
      return absName, shift - c, shift + c
    end
  end

  local function num(p)
    local val = M.constant(p)
    if not val then return nil, "'" .. p .. "' in '" .. part .. "' should be a number." end
    return val
  end

  local name, lo, hi
  if #ops == 1 then
    local left, right, op = pieces[1], pieces[2], ops[1]
    if isVarName(left) and not isVarName(right) then
      local c, e = num(right); if not c then return nil, e end
      name = left
      if op == "<" then hi = c else lo = c end
    elseif isVarName(right) and not isVarName(left) then
      local c, e = num(left); if not c then return nil, e end
      name = right
      if op == "<" then lo = c else hi = c end
    else
      return nil, bad
    end
  elseif #ops == 2 then
    if ops[1] ~= ops[2] or not isVarName(pieces[2]) then return nil, bad end
    local c1, e1 = num(pieces[1]); if not c1 then return nil, e1 end
    local c3, e3 = num(pieces[3]); if not c3 then return nil, e3 end
    name = pieces[2]
    if ops[1] == "<" then lo, hi = c1, c3 else lo, hi = c3, c1 end
  else
    return nil, bad
  end
  if lo and hi and lo >= hi then
    return nil, "In '" .. part .. "' the smaller number must come first."
  end
  return name, lo, hi
end

--- Reads a written formula. Accepts things like
---   100 - t^2                      y = x^2 - 3x, -2 <= x <= 5
---   x = 100 - t^2, 0 <= t <= 64     f(x) = sin(x) for 0 <= x <= 2pi
---   y = 100 - x^2, 0 <= x <= 64, y > 0     (extra conditions cut the curve)
---   x = cos(t), y = sin(t), 0 <= t <= 2pi  (parametric)
---   y = x^2; y = 2x + 1             (several functions on the same axes)
--- Returns { curves = {{exprX, exprY}...}, var, labelX, labelY, tMin, tMax, clip = {xMin, xMax, yMin, yMax} }
--- (tMin/tMax may be nil, clip values may be nil), or nil plus an error message.
local parseOne

-- Splits into lines at new lines and semicolons that aren't inside brackets.
local function splitLines(text)
  local lines, depth, start = {}, 0, 1
  for i = 1, #text do
    local c = text:sub(i, i)
    if c == "(" or c == "[" then depth = depth + 1
    elseif c == ")" or c == "]" then depth = math.max(0, depth - 1)
    elseif depth == 0 and (c == "\n" or c == ";") then
      lines[#lines + 1] = text:sub(start, i - 1)
      start = i + 1
    end
  end
  lines[#lines + 1] = text:sub(start)
  local out = {}
  for _, l in ipairs(lines) do if trim(l) ~= "" then out[#out + 1] = l end end
  return out
end

-- v(0 <= t <= 3) = t  ->  v(t) = t, 0 <= t <= 3: a range written inside the brackets of the name.
-- Each such formula becomes a line of its own (a piece), keeping the other parts of its line.
local function liftRangesFromNames(text)
  local out = {}
  for _, line in ipairs(splitLines(text)) do
    local rest, lifted = {}, {}
    for _, part in ipairs(splitParts(line)) do
      local name, inner, rhs = part:match("^%s*([%a_][%w_]*)%s*(%b())%s*=(.*)$")
      local cond = inner and trim(inner:sub(2, -2))
      local var = cond and isCondition(cond) and not rhs:find("^=") and parseCondition(cond)
      if var then
        lifted[#lifted + 1] = name .. "(" .. var .. ") = " .. rhs .. ", " .. cond
      else
        rest[#rest + 1] = part
      end
    end
    if #lifted == 0 then
      out[#out + 1] = line
    elseif #lifted == 1 then
      out[#out + 1] = table.concat({ lifted[1], table.unpack(rest) }, ", ")
    else
      for _, l in ipairs(lifted) do out[#out + 1] = l end
      if #rest > 0 then out[#out + 1] = table.concat(rest, ", ") end
    end
  end
  return table.concat(out, "\n")
end

local parseFormulaRaw
local rewriteDifferentials

-- Whether the name found at position at (ending before after) in str stands on its own: not the end of a longer
-- name, and not the exponent of a number like 1e5 or 8.85e-12 (but 2R and 3e are a number times a name).
local function standsAlone(str, at, id, after)
  local before = at > 1 and str:sub(at - 1, at - 1) or " "
  if before:match("[%a_]") then return false end
  if before:match("[%d%.]") and id:match("^[eE]%d*$") and (#id > 1 or str:match("^[%+%-]?%d", after)) then
    return false
  end
  return true
end

-- Constants: a line like  R = 0.1  or  k = 1/(4π ε0)  whose name is used in the other formulas is a constant, not a
-- graph: its value is put in wherever the name is used (in formulas and ranges like 0 <= r <= 3R). Constants can
-- use constants written before or after them.
local function substituteConstants(text)
  local lines = splitLines(text)
  local candidates, order = {}, {}
  for li, line in ipairs(lines) do
    local parts = splitParts(line)
    if #parts == 1 then
      local nm, rhs = trim(parts[1]):match("^([%a_][%w_]*)%s*=%s*(.+)$")
      if nm and not rhs:find("[<>=]") then
        candidates[nm] = { line = li, rhs = rhs }
        order[#order + 1] = nm
      end
    end
  end
  if #order == 0 then return text end
  -- only names used somewhere else (bare, not called like f(x)) are constants
  local function usedElsewhere(nm, skipLine)
    for li, line in ipairs(lines) do
      if li ~= skipLine then
        for at, id, after in line:gmatch("()([%a_][%w_]*)()") do
          if id == nm and standsAlone(line, at, id, after) and not line:match("^%s*%(", after) then return true end
        end
      end
    end
    return false
  end
  local values = {}
  local function put(expr)
    return (expr:gsub("()([%a_][%w_]*)()", function(at, id, after)
      if values[id] == nil or not standsAlone(expr, at, id, after) or expr:match("^%s*%(", after) then return nil end
      return string.format("(%.17g)", values[id])
    end))
  end
  local constants = {}
  for _, nm in ipairs(order) do
    if usedElsewhere(nm, candidates[nm].line) then constants[#constants + 1] = nm end
  end
  if #constants == 0 then return text end
  local progress = true
  while progress do
    progress = false
    for _, nm in ipairs(constants) do
      if values[nm] == nil then
        local v = M.constant(put(candidates[nm].rhs))
        if v then
          values[nm] = v
          progress = true
        end
      end
    end
  end
  local out = {}
  for li, line in ipairs(lines) do
    local isConstant = false
    for _, nm in ipairs(constants) do
      if candidates[nm].line == li and values[nm] ~= nil then isConstant = true end
    end
    if not isConstant then out[#out + 1] = put(line) end
  end
  return table.concat(out, "\n")
end

-- Replaces the bare name of a defined function with a call (E -> E(x)), except where it is called already.
local function callBareNames(expr, defs, var)
  return (expr:gsub("()([%a_][%w_]*)('*)()", function(at, name, primes, after)
    if not standsAlone(expr, at, name, after) or not defs[name] then return nil end
    if expr:match("^%s*%(", after) then return nil end
    return name .. primes .. "(" .. var .. ")"
  end))
end

-- Differentials and derivatives on the left side become functions the plugin can draw:
--   dV = -E dx,   dV/dx = -E,   V' = -E,   V'(x) = -E(x)      -> V is the integral of -E
--   dv = -0.5 v dt,   v' = -0.5v                              -> v solves the equation (it may use itself)
-- The start value comes from a line like  V(0) = 0  (else V is 0 at the start of the range given for x, or at 0).
-- Also collects the names of all defined functions (knownDefs).
function rewriteDifferentials(text)
  local lines = splitLines(text)
  local partsOf, starts = {}, {}
  local lowest = {}
  -- the names on the left sides, start values and the ranges
  for li, line in ipairs(lines) do
    local parts = splitParts(line)
    partsOf[li] = parts
    for pi, part in ipairs(parts) do
      local p = trim(part)
      if isCondition(p) then
        local nm, lo = parseCondition(p)
        if nm and lo then lowest[nm] = math.min(lowest[nm] or lo, lo) end
      else
        local nm, at, value = p:match("^([%a_][%w_]*)%s*(%b())%s*=%s*([^=]+)$")
        local a = nm and not isCondition(at) and M.constant(at:sub(2, -2))
        local v = a and M.constant(value)
        if a and v then
          starts[nm] = { a, v }
          parts[pi] = false
        else
          local name = p:match("^d%s*([%a_][%w_]*)%s*/%s*d%s*[%a_][%w_]*%s*=")
              or p:match("^([%a_][%w_]*)%s*'+%s*%(?[^=]*=") or p:match("^([%a_][%w_]*)%s*%b()%s*=")
              or p:match("^([%a_][%w_]*)%s*=")
          local dname = p:match("^d%s*([%a_][%w_]*)%s*=.*d%s*[%a_][%w_]*%s*$")
          name = name or dname
          if name then knownDefs[name] = true end
        end
      end
    end
  end

  local out = {}
  for li, parts in ipairs(partsOf) do
    local kept = {}
    for _, part in ipairs(parts) do
      if part then
        local p = trim(part)
        local name, rhs, var = p:match("^d%s*([%a_][%w_]*)%s*=%s*(.-)%s*%*?%s*d%s*([%a_][%w_]*)%s*$")
        if not name then name, var, rhs = p:match("^d%s*([%a_][%w_]*)%s*/%s*d%s*([%a_][%w_]*)%s*=%s*(.+)$") end
        if not name then name, var, rhs = p:match("^([%a_][%w_]*)%s*'%s*%(%s*([%a_][%w_]*)%s*%)%s*=%s*(.+)$") end
        if not name then
          name, rhs = p:match("^([%a_][%w_]*)%s*'%s*=%s*(.+)$")
          if name then
            -- the variable: the one with a range, or x
            var = nil
            for nm in pairs(lowest) do if not knownDefs[nm] then var = var or nm end end
            var = var or "x"
          end
        end
        if name and var and name ~= var and rhs and trim(rhs) ~= "" then
          rhs = trim(rhs)
          local start = starts[name]
          local x0 = start and start[1] or lowest[var] or 0
          local y0 = start and start[2] or 0
          -- does the rate use the function itself (dv = -k v dt)?
          local selfUse = false
          local own = rhs:gsub("()" .. name .. "(%s*%(%s*" .. var .. "%s*%))", function(at)
            local b = at > 1 and rhs:sub(at - 1, at - 1) or " "
            if b:match("[%w_]") then return nil end
            selfUse = true
            return "_Y"
          end)
          own = own:gsub("()([%a_][%w_]*)()", function(at, nm, after)
            if nm ~= name then return nil end
            local b = at > 1 and own:sub(at - 1, at - 1) or " "
            if b:match("[%w_]") or own:match("^%s*%(", after) then return nil end
            selfUse = true
            return "_Y"
          end)
          local defsButSelf = {}
          for nm in pairs(knownDefs) do if nm ~= name then defsButSelf[nm] = true end end
          own = callBareNames(own, defsButSelf, var)
          local f
          if selfUse then
            f = string.format("%s(%s) = _odesolve(%s, %.17g, %.17g)", name, var, own, x0, y0)
          else
            f = string.format("%s(%s) = %.17g + integral(%s, %.17g, %s)", name, var, y0, own, x0, var)
          end
          kept[#kept + 1] = f
        else
          kept[#kept + 1] = part
        end
      end
    end
    if #kept > 0 then out[#out + 1] = table.concat(kept, ", ") end
  end
  return table.concat(out, "\n")
end

-- Splits "1, e, root(8, 3)" at the commas and semicolons that aren't inside brackets.
local function splitList(text)
  local items, depth, start = {}, 0, 1
  for i = 1, #text do
    local c = text:sub(i, i)
    if c == "(" or c == "[" then depth = depth + 1
    elseif c == ")" or c == "]" then depth = math.max(0, depth - 1)
    elseif depth == 0 and (c == "," or c == ";") then
      items[#items + 1] = text:sub(start, i - 1)
      start = i + 1
    end
  end
  items[#items + 1] = text:sub(start)
  local out = {}
  for _, item in ipairs(items) do if trim(item) ~= "" then out[#out + 1] = trim(item) end end
  return out
end

-- Lines asking for a value table:  "table" (values chosen automatically), "table: 1, e, 1/e" or
-- "table x = 1, e, 1/e" (these x values), "table y = 0, 1" (where the graph reaches these y values).
-- Returns the text without them, and the table wanted (or nil).
local function takeTableLines(text)
  local wanted, kept = nil, {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local axis, rest = line:match("^%s*[Tt]able%s*([xXyY]?)%s*[:=]?%s*(.-)%s*$")
    if axis and (axis == "" or rest ~= "" or line:match("^%s*[Tt]able%s*[xXyY]%s*$")) then
      wanted = wanted or { x = {}, y = {} }
      local list = axis:lower() == "y" and wanted.y or wanted.x
      for _, item in ipairs(splitList(rest)) do list[#list + 1] = item end
    else
      kept[#kept + 1] = line
    end
  end
  if wanted then wanted.auto = #wanted.x == 0 and #wanted.y == 0 end
  return table.concat(kept, "\n"), wanted
end
M.takeTableLines = takeTableLines

--- Reads a formula. Returns the parsed formula, or nil and an error message.
-- Lines choosing which functions are drawn:  "draw V", "plot V, E", "show φ". The others are only definitions,
-- used by the drawn ones. Returns the text without them, and the names (or nil).
local function takeDrawLines(text)
  local names, kept = nil, {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local rest = line:match("^%s*[Dd]raw%s*:?%s+(.-)%s*$") or line:match("^%s*[Pp]lot%s*:?%s+(.-)%s*$")
        or line:match("^%s*[Ss]how%s*:?%s+(.-)%s*$")
    if rest and not rest:find("[=<>]") and rest ~= "" then
      names = names or {}
      for item in rest:gmatch("[^,;%s]+") do names[#names + 1] = trim(M.normalize(item)) end
    else
      kept[#kept + 1] = line
    end
  end
  return table.concat(kept, "\n"), names
end

-- Units for the axes: "V(x)[V] = ..." or "E [V/m] = ..." on a formula's left side, and lines like
-- "units: x [m], V [V]" or "unit x = m". Returns the text without them, and the units by name.
local NAME_CHARS = "[%w_\128-\255]+"
local function takeUnits(text)
  local units = {}
  local function add(name, unit)
    name, unit = trim(M.normalize(name)), trim(unit)
    if name ~= "" and unit ~= "" then units[name] = unit end
  end
  local kept = {}
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local rest = line:match("^%s*[Uu]nits?%s*:?%s+(.-)%s*$")
    if rest and not rest:find("[<>]") then
      for _, item in ipairs(splitList(rest)) do
        local nm, u = item:match("^(" .. NAME_CHARS .. ")%s*%[(.-)%]$")
        if not nm then nm, u = item:match("^(" .. NAME_CHARS .. ")%s*[=:]%s*(.+)$") end
        if not nm then nm, u = item:match("^(" .. NAME_CHARS .. ")%s+(.+)$") end
        if nm then add(nm, (u:gsub("^%[(.*)%]$", "%1"))) end
      end
    else
      kept[#kept + 1] = line
    end
  end
  text = table.concat(kept, "\n")
  -- V(x)[V] = ...  and  E [V/m] = ...
  text = text:gsub("(" .. NAME_CHARS .. ")(%s*%b())%s*%[([^%[%]]*)%]%s*=", function(nm, args, u)
    add(nm, u)
    return nm .. args .. " ="
  end)
  text = text:gsub("(" .. NAME_CHARS .. ")%s*%[([^%[%]]*)%]%s*=", function(nm, u)
    add(nm, u)
    return nm .. " ="
  end)
  return text, units
end

-- Lines like  "E in units of ρR/3ε0"  or  "r in units of R": the key values on that axis are written as multiples
-- of it (ρR/3ε0, 1/4·ρR/3ε0, 2R). Returns the text without them, and the symbols by name.
local function takeSymbols(text)
  local symbols, kept = {}, {}
  text = text:gsub("[,;]%s*(" .. NAME_CHARS .. "%s+in%s+units%s+of%s)", "\n%1")
  for line in (text .. "\n"):gmatch("(.-)\r?\n") do
    local nm, sym = line:match("^%s*(" .. NAME_CHARS .. ")%s+in%s+units%s+of%s+(.-)%s*$")
    if nm and sym ~= "" then
      symbols[trim(M.normalize(nm))] = sym
    else
      kept[#kept + 1] = line
    end
  end
  return table.concat(kept, "\n"), symbols
end

--- A key value as a multiple of a symbol: 1 -> "ρR/3ε0", 0.25 -> "0.25·ρR/3ε0", 1/9 -> "1/9·ρR/3ε0", 2 -> "2R".
function M.formatSymbolic(v, sym)
  local k = M.formatKey(v)
  -- (next to a symbol a fraction reads better: 1/4·ρR/3ε0 rather than 0.25·ρR/3ε0)
  if v ~= 0 and abs(v) < 1 then
    for q = 2, 16 do
      local p = floor(v * q + 0.5)
      if p ~= 0 and abs(v - p / q) <= 1e-6 then
        k = (p < 0 and "-" or "") .. tostring(abs(p)) .. "/" .. tostring(q)
        break
      end
    end
  end
  if k == "0" then return "0" end
  if k == "1" then return sym end
  if k == "-1" then return "-" .. sym end
  if k:match("^%-?%d+$") then return k .. sym end
  return k .. "·" .. sym
end

-- "V" with the unit V -> "V [V]"
local function withUnit(label, unit)
  if not label or not unit then return label end
  return label .. " [" .. unit .. "]"
end

function M.parseFormula(text)
  local tableWanted, drawn, units, symbols
  if type(text) == "string" then
    text, symbols = takeSymbols(text)
    -- (", units: ..." and ", draw V" at the end of a line work like lines of their own)
    text = text:gsub("[,;]%s*([Uu]nits?%s*:?%s)", "\n%1"):gsub("[,;]%s*([Dd]raw%s*:?%s)", "\n%1")
    text, tableWanted = takeTableLines(text)
    text, drawn = takeDrawLines(text)
    text, units = takeUnits(text)
  end
  units = units or {}
  symbols = symbols or {}
  knownDefs = {}
  local result, err = parseFormulaRaw(text)
  knownDefs = {}
  if not result then return nil, M.display(err) end
  for _, c in ipairs(result.curves) do c.rawName = c.name end
  if drawn then
    local want = {}
    for _, nm in ipairs(drawn) do want[nm] = true end
    local shown, shownNames = 0, {}
    for _, c in ipairs(result.curves) do
      c.hidden = not (c.rawName and want[c.rawName]) or nil
      if not c.hidden then
        shown = shown + 1
        shownNames[c.rawName] = true
      end
    end
    for _, nm in ipairs(drawn) do
      if not shownNames[nm] then
        return nil, M.display("'draw " .. nm .. "': there's no function called " .. nm .. ".")
      end
    end
    if #drawn == 1 then result.labelY = drawn[1] end
  end
  -- key values written as multiples of a symbol ("E in units of ρR/3ε0")
  result.symbolX = symbols[result.labelX]
  result.symbolY = symbols[result.labelY]
  if not result.symbolY then
    for _, c in ipairs(result.curves) do
      if not c.hidden and c.rawName and symbols[c.rawName] then result.symbolY = symbols[c.rawName] end
    end
  end
  -- units on the axes: the variable's, and the function's (or the one all the drawn functions share)
  result.labelX = withUnit(result.labelX, units[result.labelX])
  local yUnit = units[result.labelY]
  if not yUnit then
    for _, c in ipairs(result.curves) do
      if not c.hidden and not result.parametric then
        local u = c.rawName and units[c.rawName]
        if yUnit == nil then yUnit = u or false elseif yUnit ~= u then yUnit = false end
      end
    end
  end
  result.labelY = withUnit(result.labelY, yUnit or nil)
  result.labelX, result.labelY = M.display(result.labelX), M.display(result.labelY)
  for _, c in ipairs(result.curves) do c.name = M.display(c.name) end
  result.table = tableWanted
  return result
end

function parseFormulaRaw(text)
  if type(text) ~= "string" or trim(text) == "" then
    return nil, "There's no formula. Write something like  y = 100 - t^2, 0 <= t <= 64"
  end
  text = liftRangesFromNames(substituteConstants(M.normalize(text)))
  text = rewriteDifferentials(text)

  -- Piecewise: several lines that each have a formula and their own range, e.g.
  --   0 <= t <= 0.6, v(t) = 3t
  --   0.6 <= t <= 2, v(t) = 1.8
  -- Lines with only conditions apply to every piece. Without at least two such lines, all conditions apply to all
  -- formulas (y = x^2; y = 2x + 1; -2 <= x <= 2).
  local formulaLines, condLines, withRange = {}, {}, 0
  for _, line in ipairs(splitLines(text)) do
    local hasFormula, hasCond = false, false
    for _, part in ipairs(splitParts(line)) do
      if isCondition(part) or isStep(part) then hasCond = true else hasFormula = true end
    end
    if hasFormula then
      formulaLines[#formulaLines + 1] = line
      if hasCond then withRange = withRange + 1 end
    else
      condLines[#condLines + 1] = line
    end
  end
  if withRange < 2 then return parseOne(text) end

  local shared = table.concat(condLines, "\n")
  local result
  for i, line in ipairs(formulaLines) do
    local piece, err = parseOne(line .. "\n" .. shared)
    if not piece then
      return nil, (#formulaLines > 1 and ("Line " .. i .. ": ") or "") .. err
    end
    if not result then
      result = { curves = {}, var = piece.var, parametric = piece.parametric, labelX = piece.labelX,
        labelY = piece.labelY, tMin = piece.tMin, tMax = piece.tMax, clip = {} }
    elseif piece.var ~= result.var then
      return nil, string.format("The lines use different variables (%s and %s).", result.var, piece.var)
    else
      if piece.labelY ~= result.labelY then result.labelY = "y" end
      if piece.labelX ~= result.labelX then result.labelX = result.var end
      -- (a piece without a range of its own, like V in "dV = -E dx", spans the others)
      result.tMin = (result.tMin and piece.tMin) and math.min(result.tMin, piece.tMin) or (result.tMin or piece.tMin)
      result.tMax = (result.tMax and piece.tMax) and math.max(result.tMax, piece.tMax) or (result.tMax or piece.tMax)
    end
    for _, c in ipairs(piece.curves) do
      -- pieces with the same name (or no name) are parts of one function
      c.group = piece.parametric and "(parametric)" or (c.name or "(unnamed)")
      c.name = c.name or (not piece.parametric and piece.labelY) or nil
      c.tMin, c.tMax, c.clip = piece.tMin, piece.tMax, piece.clip
      result.curves[#result.curves + 1] = c
    end
  end
  return result
end

--- Reads one formula (or several sharing the same conditions).
function parseOne(text)

  local formulas, conds, condOrder = {}, {}, {}
  local step, stepVar
  for _, part in ipairs(splitParts(text)) do
    if isStep(part) then
      local size, v = stepParts(part)
      local value = M.constant(size)
      if not (value and value > 0 and value < math.huge) then
        return nil, "Couldn't read the step size in '" .. trim(part) .. "'. Write it like  steps on x = 1"
      end
      step, stepVar = value, v
    elseif isCondition(part) then
      local name, lo, hi = parseCondition(part)
      if not name then return nil, lo end
      local c = conds[name]
      if not c then
        c = {}
        conds[name] = c
        condOrder[#condOrder + 1] = name
      end
      if lo then c.lo = c.lo and math.max(c.lo, lo) or lo end
      if hi then c.hi = c.hi and math.min(c.hi, hi) or hi end
      if c.lo and c.hi and c.lo >= c.hi then
        return nil, "The conditions on " .. name .. " leave nothing to draw."
      end
    else
      local lhs, rhs = part:match("^(.-)=(.*)$")
      if lhs then
        local name, arg = trim(lhs):match("^([%a_][%w_]*)%s*%(%s*([%a_][%w_]*)%s*%)$")
        name = name or trim(lhs):match("^([%a_][%w_]*)$")
        if not name then
          return nil, "Couldn't read '" .. trim(lhs) .. " ='. Write it like  y = x^2  or  f(x) = x^2."
        end
        if rhs:find("=") then return nil, "Too many = signs in '" .. part .. "'." end
        formulas[#formulas + 1] = { name = name, arg = arg, expr = trim(rhs) }
      else
        formulas[#formulas + 1] = { expr = part }
      end
    end
  end
  if #formulas == 0 then
    return nil, "There are only conditions, no formula. Write something like  y = 100 - t^2, 0 <= t <= 64"
  end
  for _, f in ipairs(formulas) do
    local unknown = M.unknownFunction(f.expr)
    if unknown then
      return nil, string.format("Unknown function '%s'. The functions are: %s.", unknown,
        table.concat(M.FUNCTION_NAMES, ", "))
    end
  end

  local lhsNames = {}
  for _, f in ipairs(formulas) do if f.name then lhsNames[f.name] = true end end
  -- condition names that aren't a formula's left side: candidates for the variable
  local condVars = {}
  for _, nm in ipairs(condOrder) do if not lhsNames[nm] then condVars[#condVars + 1] = nm end end

  local function range(var)
    local c = conds[var]
    return c and c.lo, c and c.hi
  end
  local function clipOf(name)
    local c = conds[name]
    return c and c.lo, c and c.hi
  end
  local function checkConds(allowed)
    for _, nm in ipairs(condOrder) do
      if not allowed[nm] then
        local list = {}
        for k in pairs(allowed) do list[#list + 1] = k end
        table.sort(list)
        return nil, string.format("There's a condition on %s, but the formula only has %s.", nm,
          table.concat(list, " and "))
      end
    end
    return true
  end

  -- parametric: x = ..., y = ... (or x(t) = ..., y(t) = ...) both in a third variable.
  -- Other names, like f(t) = ... and g(t) = ..., are two separate graphs.
  local n1, n2 = formulas[1].name, formulas[2] and formulas[2].name
  if #formulas == 2 and ((n1 == "x" and n2 == "y") or (n1 == "y" and n2 == "x")) then
    local a, b = formulas[1], formulas[2]
    if a.name == "y" and b.name == "x" then a, b = b, a end
    local used = {}
    for _, f in ipairs({ a, b }) do
      for _, nm in ipairs(M.names(f.expr)) do used[nm] = true end
    end
    local var = condVars[1] or a.arg or b.arg
    if not var then
      local list = {}
      for nm in pairs(used) do list[#list + 1] = nm end
      if #list == 1 then var = list[1] elseif used.t then var = "t" end
    end
    if var and var ~= a.name and var ~= b.name and not used[a.name] and not used[b.name] then
      local ok, err = checkConds({ [var] = true, [a.name] = true, [b.name] = true })
      if not ok then return nil, err end
      local tMin, tMax = range(var)
      local xLo, xHi = clipOf(a.name)
      local yLo, yHi = clipOf(b.name)
      if stepVar and stepVar ~= var then
        return nil, string.format("The steps are on %s, but the curve's variable is %s.", stepVar, var)
      end
      return { curves = { { exprX = a.expr, exprY = b.expr, step = step } }, var = var, parametric = true,
        labelX = a.name, labelY = b.name, tMin = tMin, tMax = tMax,
        clip = { xMin = xLo, xMax = xHi, yMin = yLo, yMax = yHi } }
    end
  end

  -- ordinary function(s) of one variable
  local var
  for _, f in ipairs(formulas) do
    if f.arg then
      if var and var ~= f.arg then
        return nil, string.format("The formulas use different variables (%s and %s).", var, f.arg)
      end
      var = f.arg
    end
  end
  if not var and #condVars == 1 then
    local exprNames = {}
    for _, f in ipairs(formulas) do
      for _, nm in ipairs(M.names(f.expr)) do exprNames[nm] = true end
    end
    if next(exprNames) and not exprNames[condVars[1]] then
      local list = {}
      for k in pairs(exprNames) do list[#list + 1] = k end
      table.sort(list)
      return nil, string.format("There's a condition on %s, but the formula uses %s.", condVars[1],
        table.concat(list, " and "))
    end
    var = condVars[1]
  end
  if not var then
    local seen, list = {}, {}
    for _, f in ipairs(formulas) do
      for _, nm in ipairs(M.names(f.expr)) do
        if not seen[nm] then seen[nm] = true; list[#list + 1] = nm end
      end
    end
    if #list > 1 then
      return nil, "The formula uses more than one variable (" .. table.concat(list, ", ") .. ")."
    end
    var = list[1] or condVars[1] or "x"
  end
  if var:find("'") then
    local base = var:gsub("'+$", "")
    return nil, string.format("%s' is the derivative of %s, but there's no formula for %s. Write it first, "
      .. "e.g.  %s(x) = x^2  and then  %s'(x).", base, base, base, base, base)
  end
  if not M.validVariable(var) then
    return nil, "'" .. var .. "' can't be used as a variable name."
  end
  if not (var:match("^%a[%d_]*$") or var:match("^_g%d+$")) then
    return nil, "'" .. var .. "' isn't a formula variable. Use a single letter like t or x."
  end
  local curves, depName = {}, nil
  for _, f in ipairs(formulas) do
    for _, nm in ipairs(M.names(f.expr)) do
      if nm ~= var then
        return nil, string.format("The formula uses %s, but the variable is %s.", nm, var)
      end
    end
    if f.name == var then
      return nil, string.format("'%s' can't be on both sides of the formula.", var)
    end
    depName = depName or f.name
    curves[#curves + 1] = { exprX = var, exprY = f.expr, name = f.name }
  end
  -- several functions with different names (v and x) share the vertical axis: call it y
  local differentNames = false
  for _, f in ipairs(formulas) do
    if f.name and f.name ~= depName then differentNames = true end
  end
  if not depName or (#formulas > 1 and (depName:match("^f") or differentNames)) then
    depName = (var == "y") and "f" or "y"
  end
  -- conditions on the result (y > 0) cut the curve; "y" always means the vertical value
  local allowed = { [var] = true, [depName] = true }
  for nm in pairs(lhsNames) do allowed[nm] = true end
  if var ~= "y" then allowed.y = true end
  local ok, err = checkConds(allowed)
  if not ok then return nil, err end
  local yLo, yHi
  for _, nm in ipairs(condOrder) do
    if nm ~= var then
      local lo, hi = clipOf(nm)
      if lo then yLo = yLo and math.max(yLo, lo) or lo end
      if hi then yHi = yHi and math.min(yHi, hi) or hi end
    end
  end
  if yLo and yHi and yLo >= yHi then
    return nil, "The conditions on " .. depName .. " leave nothing to draw."
  end
  if stepVar and stepVar ~= var then
    return nil, string.format("The steps are on %s, but the graph's variable is %s.", stepVar, var)
  end
  for _, c in ipairs(curves) do c.step = step end
  local tMin, tMax = range(var)
  return { curves = curves, var = var, parametric = false,
    labelX = var, labelY = depName, tMin = tMin, tMax = tMax,
    clip = { yMin = yLo, yMax = yHi } }
end

--- Fills in a missing end of the range from the defaults (e.g. "x >= 0" with default -3..3 -> 0..3).
function M.resolveRange(parsed, defLo, defHi)
  local lo, hi = parsed.tMin or defLo, parsed.tMax or defHi
  if lo >= hi then
    local width = math.max(defHi - defLo, 1)
    if parsed.tMin and not parsed.tMax then hi = lo + width
    elseif parsed.tMax and not parsed.tMin then lo = hi - width end
  end
  return lo, hi
end

---------------------------------------------------------------------------
-- LaTeX (TeX tool) formulas -> plain formulas
---------------------------------------------------------------------------

local TEX_SYMBOLS = {
  cdot = "*", times = "*", div = "/", ast = "*", lvert = "|", rvert = "|", vert = "|", lVert = "|", rVert = "|",
  le = "<=", leq = "<=", leqslant = "<=", ge = ">=", geq = ">=", geqslant = ">=", lt = "<", gt = ">",
  pi = "pi", ["in"] = " in ", left = "", right = "", displaystyle = "", textstyle = "", big = "", Big = "",
  quad = " ", qquad = " ", [","] = " ", [";"] = " ", [":"] = " ", ["!"] = "", [" "] = " ",
  ["{"] = " { ", ["}"] = " } ", ["%"] = "%", cdots = "", ldots = "", mid = " , ",
  colon = ":", land = ",", wedge = ",", text = "", mathrm = "", mathit = "", operatorname = "",
}
for name, cp in pairs(M.GREEK) do TEX_SYMBOLS[name] = utf8.char(cp) end
local TEX_FUNCTIONS = {
  sin = true, cos = true, tan = true, arcsin = true, arccos = true, arctan = true, sinh = true, cosh = true,
  tanh = true, ln = true, log = true, exp = true, min = true, max = true, sqrt = true,
}

-- returns the text of a {...} group starting at i (s:sub(i,i) == "{") and the index after it
local function braceGroup(s, i)
  local depth = 0
  for j = i, #s do
    local c = s:sub(j, j)
    if c == "\\" then
      -- skip escaped characters such as \{
    elseif c == "{" and s:sub(j - 1, j - 1) ~= "\\" then depth = depth + 1
    elseif c == "}" and s:sub(j - 1, j - 1) ~= "\\" then
      depth = depth - 1
      if depth == 0 then return s:sub(i + 1, j - 1), j + 1 end
    end
  end
  return nil, i
end

-- one argument: {group}, a single command like \pi, or a single character
local function texArg(s, i)
  while s:sub(i, i):match("%s") do i = i + 1 end
  local c = s:sub(i, i)
  if c == "{" then return braceGroup(s, i) end
  if c == "\\" then
    local cmd = s:match("^\\[%a]+", i) or s:sub(i, i + 1)
    return cmd, i + #cmd
  end
  return c, i + 1
end

local function texToPlain(s)
  local out, i, n = {}, 1, #s
  local function push(x) out[#out + 1] = x end
  while i <= n do
    local c = s:sub(i, i)
    if c == "\\" then
      local cmd = s:match("^\\(%a+)", i)
      if cmd then
        i = i + 1 + #cmd
        if cmd == "frac" or cmd == "dfrac" or cmd == "tfrac" then
          local a, b
          a, i = texArg(s, i)
          b, i = texArg(s, i)
          push("((" .. texToPlain(a or "") .. ")/(" .. texToPlain(b or "") .. "))")
        elseif cmd == "sqrt" then
          local root
          if s:sub(i, i) == "[" then
            local close = s:find("]", i, true)
            if close then root = s:sub(i + 1, close - 1); i = close + 1 end
          end
          local a
          a, i = texArg(s, i)
          if root then
            push("root(" .. texToPlain(a or "") .. "," .. texToPlain(root) .. ")")
          else
            push("sqrt(" .. texToPlain(a or "") .. ")")
          end
        elseif cmd == "text" or cmd == "mathrm" or cmd == "mathit" or cmd == "operatorname" or cmd == "textrm" then
          local a
          a, i = texArg(s, i)
          push(" " .. texToPlain(a or "") .. " ")
        elseif TEX_FUNCTIONS[cmd] then
          -- \sin x  ->  sin(x)
          local j = i
          while s:sub(j, j):match("%s") do j = j + 1 end
          local nextc = s:sub(j, j)
          if nextc == "(" or s:match("^\\left", j) then
            push(cmd)
          else
            local a
            a, i = texArg(s, j)
            -- take a whole number or name, not just its first character
            if a and a:match("^[%w%.]$") then
              local word = s:match("^[%w%.]+", i - 1)
              if word then a = word; i = i - 1 + #word end
            end
            push(cmd .. "(" .. texToPlain(a or "") .. ")")
          end
        elseif TEX_SYMBOLS[cmd] then
          push(TEX_SYMBOLS[cmd])
        else
          push(cmd) -- unknown command: keep its name, the formula check will report it
        end
      else
        local sym = s:sub(i + 1, i + 1)
        if sym == "\\" then push("\n") else push(TEX_SYMBOLS[sym] or "") end
        i = i + 2
      end
    elseif c == "{" then
      local a, ni = braceGroup(s, i)
      if a then push("(" .. texToPlain(a) .. ")"); i = ni else i = i + 1 end
    elseif c == "^" then
      local a
      a, i = texArg(s, i + 1)
      a = texToPlain(a or "")
      push(a:match("^[%w%.]+$") and ("^" .. a) or ("^(" .. a .. ")"))
    elseif c == "_" then
      local a
      a, i = texArg(s, i + 1)
      push("_" .. texToPlain(a or ""):gsub("[^%w]", ""))
    elseif c == "$" or c == "&" then
      i = i + 1
    else
      push(c)
      i = i + 1
    end
  end
  return table.concat(out)
end

--- Converts a LaTeX formula (as typed in the TeX tool) to the plain form parseFormula reads.
function M.fromLatex(tex)
  tex = tex:gsub("\\%[", ""):gsub("\\%]", ""):gsub("\\%(", "("):gsub("\\%)", ")")
  -- v(t) = \begin{cases} 3t & 0 \le t \le 0.6 \\ 1.8 & 0.6 \le t \le 2 \end{cases}
  --   ->  one line per case:  v(t) = 3t, 0 <= t <= 0.6  /  v(t) = 1.8, 0.6 <= t <= 2
  local lhs, body, rest = tex:match("^(.-)=%s*\\begin%s*{cases}(.-)\\end%s*{cases}(.*)$")
  if lhs then
    local rows = {}
    for row in (body .. "\\\\"):gmatch("(.-)\\\\") do
      if not row:match("^%s*$") then
        local expr, cond = row:match("^(.-)&(.*)$")
        rows[#rows + 1] = lhs .. "=" .. (expr or row) .. (cond and (", " .. cond) or "")
      end
    end
    -- anything after the cases (", -2 \le x") applies to every case: give it a line of its own
    rest = rest:gsub("^%s*[,;]?", "")
    tex = table.concat(rows, " \\\\ ") .. (rest:match("%S") and (" \\\\ " .. rest) or "")
  end
  return texToPlain(tex)
end

---------------------------------------------------------------------------
-- Reading TeX elements from Xournal++'s clipboard data ("application/xournal")
---------------------------------------------------------------------------

--- Returns a list of { text, x, y, width, height } for the TeX elements in the data, or nil, error.
function M.readClipboardTex(data)
  if type(data) ~= "string" or #data < 4 then return nil, "no data" end
  local pos, n = 1, #data
  local stack = {} -- open objects: { name, strings = {}, doubles = {}, children = {} }
  local root = { strings = {}, doubles = {}, children = {} }
  local found = {}
  local function cur() return stack[#stack] or root end
  local pendingName = false
  while pos <= n - 1 do
    local tag = data:sub(pos, pos + 1)
    pos = pos + 2
    if tag == "_{" then
      local obj = { strings = {}, doubles = {}, children = {} }
      local parent = cur()
      parent.children[#parent.children + 1] = obj
      stack[#stack + 1] = obj
      pendingName = true
    elseif tag == "_}" then
      local obj = table.remove(stack)
      if not obj then return nil, "bad structure" end
      if obj.name == "TexImage" then
        local el = obj.children[1] or { doubles = {} }
        found[#found + 1] = { text = obj.strings[1] or "", x = el.doubles[1] or 0, y = el.doubles[2] or 0,
          width = obj.doubles[1] or 0, height = obj.doubles[2] or 0 }
      end
    elseif tag == "_s" or tag == "_m" then
      if pos + 7 > n then return nil, "truncated" end
      local len = string.unpack("<i8", data, pos)
      pos = pos + 8
      if len < 0 or len > n - pos + 1 then return nil, "truncated" end
      local str = data:sub(pos, pos + len - 1)
      pos = pos + len
      if pendingName then
        cur().name = str
        pendingName = false
      else
        local o = cur()
        o.strings[#o.strings + 1] = str
      end
    elseif tag == "_d" then
      if pos + 7 > n then return nil, "truncated" end
      local o = cur()
      o.doubles[#o.doubles + 1] = string.unpack("<d", data, pos)
      pos = pos + 8
    elseif tag == "_i" or tag == "_u" then
      pos = pos + 4
    elseif tag == "_l" then
      pos = pos + 8
    elseif tag == "_b" then
      if pos + 15 > n then return nil, "truncated" end
      local len, width = string.unpack("<i8i8", data, pos)
      pos = pos + 16
      -- (a negative or overflowing size would send the reader backwards, possibly forever)
      if len < 0 or width < 0 or (width > 0 and len > (n - pos + 1) // width) then return nil, "truncated" end
      pos = pos + len * width
    else
      return nil, "unknown data"
    end
  end
  return found
end

---------------------------------------------------------------------------
-- Numbers and axes
---------------------------------------------------------------------------

local function finite(v) return type(v) == "number" and v == v and v ~= huge and v ~= -huge end
M.finite = finite

--- A "nice" step (1, 2 or 5 times a power of ten) close to the given raw step.
function M.niceStep(raw)
  if not finite(raw) or raw <= 0 then return 1 end
  local p = 10 ^ floor(math.log(raw, 10))
  local f = raw / p
  local nice
  if f < 1.5 then nice = 1 elseif f < 3.5 then nice = 2 elseif f < 7.5 then nice = 5 else nice = 10 end
  return nice * p
end

--- Formats a tick value without floating-point noise (0.30000000000000004 -> 0.3, -0 -> 0).
function M.formatNumber(v, step)
  if step and abs(v) < abs(step) * 1e-9 then v = 0 end
  local s = string.format("%.6g", v)
  if s:find("e") then
    local mant, ex = s:match("^(.-)e(.*)$")
    s = mant .. "e" .. tostring(tonumber(ex))
  end
  if s == "-0" then s = "0" end
  return s
end

local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

--- Formats a key value (a range end, a crossing) with up to 4 significant digits: 1.8, 0.6, 51, 0.3333.
function M.formatKey(v)
  -- a simple fraction below 1 that has no short decimal (1/9 rather than 0.1111, 2/3 rather than 0.6667)
  if v ~= 0 and abs(v) < 1 and abs(v * 1000 - floor(v * 1000 + 0.5)) > 1e-6 * math.max(1, abs(v * 1000)) then
    for q = 3, 12 do
      local p = floor(v * q + 0.5)
      if p ~= 0 and abs(v - p / q) <= 1e-6 * math.max(1, abs(v)) then
        return (p < 0 and "-" or "") .. tostring(abs(p)) .. "/" .. tostring(q)
      end
    end
  end
  local s = string.format("%.4g", v)
  if s:find("e") then
    local mant, ex = s:match("^(.-)e(.*)$")
    s = mant .. "e" .. tostring(tonumber(ex))
  end
  if s == "-0" then s = "0" end
  return s
end

---------------------------------------------------------------------------
-- Sampling and clipping
---------------------------------------------------------------------------

--- Evaluates the curve only at lo, lo + step, lo + 2 step, ... up to hi. Same results as M.sample.
function M.sampleSteps(fx, fy, lo, hi, step)
  local pts, used = {}, {}
  local n = floor((hi - lo) / step + 1e-9)
  for k = 0, n do
    local t = lo + k * step
    if abs(t) < step * 1e-9 then t = 0.0 end -- -5 + 5 * 1 can come out as 1e-16
    local x, y = fx(t), fy(t)
    if x and y then pts[#pts + 1] = { x, y } else pts[#pts + 1] = false end
    used[#used + 1] = t
  end
  return pts, used
end

--- Evaluates the curve. Returns a list where each entry is {x, y} or false (undefined),
--- and the list of parameter values they belong to.
function M.sample(fx, fy, tMin, tMax, samples)
  samples = finite(samples) and clamp(floor(samples), 2, 20000) or 300
  local ts = {}
  for i = 0, samples - 1 do
    ts[#ts + 1] = tMin + (tMax - tMin) * i / (samples - 1)
  end
  -- Also sample every whole number in the range: some formulas, like (-2)^x, only exist there
  if tMax - tMin <= 2000 then
    for k = ceil(tMin), floor(tMax) do ts[#ts + 1] = k + 0.0 end
    table.sort(ts)
  end
  local pts, used, last = {}, {}, nil
  for _, t in ipairs(ts) do
    if t ~= last then
      local x, y = fx(t), fy(t)
      if x and y then pts[#pts + 1] = { x, y } else pts[#pts + 1] = false end
      used[#used + 1] = t
      last = t
    end
  end
  return pts, used
end

-- Liang–Barsky: clips segment p->q to the window, returns the clipped endpoints or nil.
local function clipSegment(x0, y0, x1, y1, w)
  local dx, dy = x1 - x0, y1 - y0
  local u0, u1 = 0, 1
  local checks = {
    { -dx, x0 - w.xMin }, { dx, w.xMax - x0 },
    { -dy, y0 - w.yMin }, { dy, w.yMax - y0 },
  }
  for _, c in ipairs(checks) do
    local p, q = c[1], c[2]
    if p == 0 then
      if q < 0 then return nil end
    else
      local r = q / p
      if p < 0 then
        if r > u1 then return nil end
        if r > u0 then u0 = r end
      else
        if r < u0 then return nil end
        if r < u1 then u1 = r end
      end
    end
  end
  return x0 + u0 * dx, y0 + u0 * dy, x0 + u1 * dx, y0 + u1 * dy, u0 > 0, u1 < 1
end

--- Splits the sampled points into polylines inside the window (in graph coordinates).
--- Undefined points and parts outside the window break the curve.
function M.polylines(pts, w)
  local lines, cur = {}, nil
  local function finish()
    if cur and #cur >= 2 then lines[#lines + 1] = cur end
    cur = nil
  end
  -- A point whose neighbours are undefined (e.g. (-2)^x at whole numbers) becomes a dot
  for i = 1, #pts do
    local p = pts[i]
    if p and not pts[i - 1] and not pts[i + 1] and #pts > 1
        and p[1] >= w.xMin and p[1] <= w.xMax and p[2] >= w.yMin and p[2] <= w.yMax then
      lines[#lines + 1] = { { p[1], p[2] }, { p[1], p[2] } }
    end
  end
  for i = 1, #pts - 1 do
    local p, q = pts[i], pts[i + 1]
    if p and q then
      local ax, ay, bx, by, startCut, endCut = clipSegment(p[1], p[2], q[1], q[2], w)
      if ax then
        if startCut or not cur then
          finish()
          cur = { { ax, ay } }
        end
        cur[#cur + 1] = { bx, by }
        if endCut then finish() end
      else
        finish()
      end
    else
      finish()
    end
  end
  finish()
  return lines
end

--- Clips several polylines (lists of points) to a window.
function M.polylinesOf(lines, w)
  local out = {}
  for _, line in ipairs(lines) do
    for _, l in ipairs(M.polylines(line, w)) do out[#out + 1] = l end
  end
  return out
end

---------------------------------------------------------------------------
-- Building the drawing
---------------------------------------------------------------------------

local ARROW = 8          -- arrow length in pt
local DOT_RADIUS = 1.8   -- pt, for graphs that only exist at whole numbers
local MARK_RADIUS = 2.4  -- pt, for the value table's points
local MAX_DOTS = 2000    -- whole numbers checked at most
local MAX_LINES = 60     -- more ticks/grid lines than this per axis gets a coarser step
local MIN_TICKS = 4      -- fewer ticks than this per axis gets a finer step
local MAX_KEY_POINTS = 10 -- key values marked at most
local MAX_STEPS = 2000   -- points of a graph drawn in steps

-- Picks the tick step for one axis. Returns step, wasAdjusted.
-- smallest 1/2/5 x 10^k that is >= v
local function niceStepUp(v)
  local p = 10 ^ floor(math.log(v, 10))
  for _, m in ipairs({ 1, 2, 5, 10 }) do
    if m * p >= v * (1 - 1e-9) then return finite(m * p) and m * p or v end
  end
  return finite(10 * p) and 10 * p or v
end

-- Picks the tick step for one axis so ticks are at least minGap pt apart on the page.
-- Returns step, wasAdjusted.
local function tickStep(unit, lo, hi, lengthPt, minGap)
  local range = hi - lo
  local minStep = range / math.max(lengthPt, 1) * minGap -- divide first: range * minGap may overflow
  if not finite(unit) or unit <= 0 or range / unit > MAX_LINES or unit < minStep then
    return niceStepUp(math.max(minStep, range / MAX_LINES)), true
  end
  -- too few ticks to read the graph (0 <= t <= 2 with a step of 1): use a finer step, if there's room
  if range / unit < MIN_TICKS then
    local finer = math.max(M.niceStep(range / (MIN_TICKS + 2)), niceStepUp(minStep))
    if finer < unit then return finer, true end
  end
  return unit, false
end

local function tickValues(step, lo, hi)
  local vals = {}
  for k = ceil(lo / step - 1e-9), floor(hi / step + 1e-9) do
    vals[#vals + 1] = k * step
  end
  return vals
end

local function textWidth(text, size) return #text * size * 0.6 end

--- Builds everything to draw.
--- cfg fields:
---   exprX, exprY, tMin, tMax, samples
---   autoFit, xMin, xMax, yMin, yMax, xUnit, yUnit
---   width, height (pt), cx, cy (centre of the graph on the page, pt)
---   axes, axisLabels, labelX, labelY, axisColor, axisWidth, axisStyle
---   ticks, numbers, tickHeight
---   grid, gridColor, gridWidth, gridStyle
---   fontName, fontSize
--- Returns result {strokes, texts, window, notes} or nil, error message.
-- Key values of the graphs: where a range written in the formula starts and ends, maximums and minimums, zeros,
-- the value at 0, and where two graphs cross. accept(x, y) says whether a point is wanted. Returns a list of
-- {x, y, t = the variable's value, curve = index}.
local function keyPointsOf(funcs, curveDefs, ranges, groupOf, var, givenTMin, givenTMax, accept, maxPoints)
  local keyPts = {}
  local function addKey(x, y, t, i)
    if not (finite(x) and finite(y)) or #keyPts >= maxPoints or not accept(x, y) then return end
    for _, k in ipairs(keyPts) do
      if abs(k[1] - x) <= 1e-9 * math.max(1, abs(x)) and abs(k[2] - y) <= 1e-9 * math.max(1, abs(y)) then
        return
      end
    end
    keyPts[#keyPts + 1] = { x, y, t = t, curve = i }
  end
  for i, c in ipairs(curveDefs) do
    local lo, hi = c.tMin, c.tMax
    if not (lo or hi) then lo, hi = givenTMin, givenTMax end
    for _, t in ipairs({ lo or false, hi or false }) do
      if t then addKey(funcs[i][1](t), funcs[i][2](t), t, i) end
    end
  end
  -- maximums and minimums inside each graph's range (the top of 20t - t^2 at t = 10)
  -- (not for graphs in steps: their highest point is one of the steps, between them is only a straight line)
  for i, c in ipairs(curveDefs) do
    if c.exprX == var and not c.step then
      local f = funcs[i][2]
      local lo, hi = ranges[i][1], ranges[i][2]
      local N = 400
      local ts, ys = {}, {}
      for k = 0, N do
        ts[k] = lo + (hi - lo) * k / N
        ys[k] = f(ts[k])
      end
      local yMinS, yMaxS = huge, -huge
      for k = 0, N do
        if ys[k] then yMinS, yMaxS = math.min(yMinS, ys[k]), math.max(yMaxS, ys[k]) end
      end
      local tol = 1e-9 * math.max(1, abs(yMinS), abs(yMaxS))
      local extremes = {}
      for k = 1, N - 1 do
        local a, b, d = ys[k - 1], ys[k], ys[k + 1]
        if a and b and d then
          local isMax = b > a + tol and b >= d + tol
          local isMin = b < a - tol and b <= d - tol
          if isMax or isMin then
            -- golden-section search between the neighbouring samples
            local x0, x1 = ts[k - 1], ts[k + 1]
            local g = (math.sqrt(5) - 1) / 2
            local function better(u, v) -- is f(u) more extreme than f(v)?
              local fu, fv = f(u), f(v)
              if not (fu and fv) then return false end
              if isMax then return fu > fv else return fu < fv end
            end
            local m1, m2 = x1 - g * (x1 - x0), x0 + g * (x1 - x0)
            for _ = 1, 80 do
              if better(m1, m2) then x1 = m2 else x0 = m1 end
              m1, m2 = x1 - g * (x1 - x0), x0 + g * (x1 - x0)
            end
            local tm = (x0 + x1) / 2
            if f(tm) then extremes[#extremes + 1] = tm end
          end
        end
      end
      -- a wiggly graph (sin(10x)) would get a key value at every bump: then mark none
      if #extremes <= 4 then
        for _, t in ipairs(extremes) do addKey(funcs[i][1](t), f(t), t, i) end
      end
    end
  end
  -- where each graph crosses the axes: its zeros (v = 0 where the motion turns around) and its value at 0
  for i, c in ipairs(curveDefs) do
    if c.exprX == var and not c.step then
      local f = funcs[i][2]
      local lo, hi = ranges[i][1], ranges[i][2]
      local zeros = {}
      local N = 400
      local prevT, prevV
      for k = 0, N do
        local t = lo + (hi - lo) * k / N
        local v = f(t)
        if v == 0 then
          zeros[#zeros + 1] = t
          v = nil -- don't count it again with the next sample
        elseif v and prevV and (prevV < 0) ~= (v < 0) then
          local t0, t1, v0 = prevT, t, prevV
          for _ = 1, 60 do
            local m = (t0 + t1) / 2
            local vm = f(m)
            if not vm then break end
            if vm == 0 then t0, t1 = m, m break end
            if (vm < 0) == (v0 < 0) then t0, v0 = m, vm else t1 = m end
          end
          local tz = (t0 + t1) / 2
          local vz = f(tz)
          -- a real zero, not a jump across a pole (1/x)
          if vz and abs(vz) <= 1e-6 * (1 + abs(prevV) + abs(v)) then zeros[#zeros + 1] = tz end
        end
        prevT, prevV = t, v
      end
      if #zeros <= 4 then
        for _, t in ipairs(zeros) do addKey(funcs[i][1](t), 0, t, i) end
      end
      if lo < 0 and hi > 0 then addKey(funcs[i][1](0), f(0), 0, i) end
    end
  end
  -- crossings of graphs of the same variable (not of pieces of one function)
  for i = 1, #curveDefs do
    for j = i + 1, #curveDefs do
      local fi, fj = funcs[i][2], funcs[j][2]
      if groupOf[i] ~= groupOf[j] and curveDefs[i].exprX == var and curveDefs[j].exprX == var
          and not curveDefs[i].step and not curveDefs[j].step then
        local lo, hi = math.max(ranges[i][1], ranges[j][1]), math.min(ranges[i][2], ranges[j][2])
        local found = {}
        local function diff(t)
          local a, b = fi(t), fj(t)
          return a and b and a - b
        end
        if lo < hi then
          local N = 400
          local prevT, prevD
          for k = 0, N do
            local t = lo + (hi - lo) * k / N
            local d = diff(t)
            if d == 0 then
              found[#found + 1] = t
              d = nil -- don't count it again with the next sample
            elseif d and prevD and (prevD < 0) ~= (d < 0) then
              local t0, t1, d0 = prevT, t, prevD
              for _ = 1, 60 do
                local m = (t0 + t1) / 2
                local dm = diff(m)
                if not dm then break end
                if dm == 0 then t0, t1 = m, m break end
                if (dm < 0) == (d0 < 0) then t0, d0 = m, dm else t1 = m end
              end
              local tc = (t0 + t1) / 2
              local a, dc = fi(tc), diff(tc)
              -- a real crossing, not a jump across a pole (1/x)
              if a and dc and abs(dc) <= 1e-6 * (1 + abs(a)) then found[#found + 1] = tc end
            end
            prevT, prevD = t, d
          end
        end
        if #found <= 4 then
          for _, t in ipairs(found) do addKey(funcs[i][1](t), fi(t), t, i) end
        end
      end
    end
  end
  return keyPts
end

local buildRaw

--- Builds the graph. Returns {strokes, texts, ...}, or nil and an error message.
function M.build(cfg)
  local result, err = buildRaw(cfg)
  if not result then return nil, M.display(err) end
  return result
end

-- The functions the formulas define (for E(x), E'(x), integral(E, 0, x) ...), and the curves to draw (without the
-- ones that are only definitions, see "draw V").
local function definitionsAndShown(curveDefs, var)
  local defs = M.definitions(curveDefs, var)
  local shown = {}
  for _, c in ipairs(curveDefs) do
    if not c.hidden then shown[#shown + 1] = c end
  end
  return defs, shown
end

function buildRaw(cfg)
  local var = cfg.var
  local defs, curveDefs = definitionsAndShown(cfg.curves or { { exprX = cfg.exprX, exprY = cfg.exprY } }, var)
  -- Curves of the same group are pieces of one function (v(t) = 3t for 0 <= t <= 0.6, v(t) = 1.8 after that):
  -- they share a colour and a name. Otherwise every curve is a graph of its own.
  local groupOf, groupNames, groupCount = {}, {}, 0
  do
    local seen = {}
    for i, c in ipairs(curveDefs) do
      local key = c.group or i
      if not seen[key] then
        groupCount = groupCount + 1
        seen[key] = groupCount
        groupNames[groupCount] = c.name
      end
      groupOf[i] = seen[key]
    end
  end
  local single = groupCount == 1
  local funcs = {}
  for i, c in ipairs(curveDefs) do
    local fx, errX = M.compile(c.exprX, var, defs)
    if not fx then return nil, (#curveDefs == 1 and "" or ("Formula " .. i .. ", ")) .. "x part: " .. errX end
    local fy, errY = M.compile(c.exprY, var, defs)
    if not fy then return nil, (#curveDefs == 1 and "" or ("Formula " .. i .. ": ")) .. errY end
    funcs[i] = { fx, fy }
  end

  local tMin, tMax = cfg.tMin, cfg.tMax
  if not (finite(tMin) and finite(tMax)) or tMin >= tMax then
    return nil, "The start of the range must be smaller than the end."
  end
  if not finite(tMax - tMin) then
    return nil, "The range is too large to draw."
  end
  if not (cfg.width > 0 and cfg.height > 0) then
    return nil, "Width and height must be bigger than 0."
  end
  -- each curve may have its own range (pieces of a piecewise function); the rest use the overall one
  local ranges = {}
  for i, c in ipairs(curveDefs) do
    local lo, hi = tMin, tMax
    if c.tMin or c.tMax then lo, hi = M.resolveRange(c, tMin, tMax) end
    if not (finite(lo) and finite(hi) and lo < hi and finite(hi - lo)) then
      return nil, (#curveDefs == 1 and "" or ("Formula " .. i .. ": ")) .. "the start of the range must be smaller than the end."
    end
    ranges[i] = { lo, hi }
  end

  local sampled, sampledTs = {}, {}
  for i, f in ipairs(funcs) do
    local tMin, tMax = ranges[i][1], ranges[i][2]
    local step = curveDefs[i].step
    if step and (tMax - tMin) / step > MAX_STEPS then
      return nil, string.format("Steps of %s from %s to %s are too many to draw (at most %d).",
        M.formatKey(step), M.formatKey(tMin), M.formatKey(tMax), MAX_STEPS)
    end
    local pts, ts
    if step then
      pts, ts = M.sampleSteps(f[1], f[2], tMin, tMax, step)
    else
      pts, ts = M.sample(f[1], f[2], tMin, tMax, cfg.samples or 300)
    end
    -- When the curve only exists on a small part of the range (sqrt(x) for -50 <= x <= 3), most samples are
    -- wasted and the curve looks angular: sample that part again, as finely as the whole range.
    local first, last
    for j = 1, #pts do
      if pts[j] then first = first or j; last = j end
    end
    if not step and first and ts[last] - ts[first] < 0.5 * (tMax - tMin) then
      local a, b = ts[math.max(first - 1, 1)], ts[math.min(last + 1, #ts)]
      if b > a then pts, ts = M.sample(f[1], f[2], a, b, cfg.samples or 300) end
    end
    sampled[i], sampledTs[i] = pts, ts
  end
  local notes = {}

  -- conditions such as y > 0 cut the curve exactly where they stop holding
  local regions = {}
  for i, def in ipairs(curveDefs) do
    local c = def.clip or cfg.clip or {}
    regions[i] = { xMin = c.xMin or -huge, xMax = c.xMax or huge, yMin = c.yMin or -huge, yMax = c.yMax or huge }
  end
  local pieces, anyDefined = {}, false
  for i, pts in ipairs(sampled) do
    for _, p in ipairs(pts) do if p then anyDefined = true break end end
    pieces[i] = M.polylines(pts, regions[i])
  end

  -- Some functions only exist at whole numbers, e.g. (-2)^x. Evaluate those exactly and draw them as dots
  -- wherever the sampled curve doesn't already pass.
  local dots, anyDots = {}, false
  local function inside(x, y, r) return x >= r.xMin and x <= r.xMax and y >= r.yMin and y <= r.yMax end
  for i, f in ipairs(funcs) do
    dots[i] = {}
    local pts = sampled[i]
    local tMin, tMax, region = ranges[i][1], ranges[i][2], regions[i]
    local indexOf = {} -- whole numbers among the sampled parameter values -> their index
    for j, t in ipairs(sampledTs[i]) do
      if t == floor(t) then indexOf[t] = j end
    end
    local isolated = {} -- points the sampling already drew as tiny dots; drawn as proper dots instead
    if curveDefs[i].step then
      -- a graph in steps: a dot at every step, joined by the straight lines already sampled
      for _, p in ipairs(pts) do
        if p and inside(p[1], p[2], region) then
          dots[i][#dots[i] + 1] = { p[1], p[2] }
          isolated[#isolated + 1] = p
          anyDefined = true
        end
      end
    elseif tMax - tMin <= MAX_DOTS then
      for k = ceil(tMin), floor(tMax) do
        local x, y = f[1](k + 0.0), f[2](k + 0.0)
        if x and y and inside(x, y, region) then
          -- is k already on a drawn segment of the sampled curve?
          local j = indexOf[k + 0.0]
          if not (j and pts[j] and (pts[j - 1] or pts[j + 1])) then
            dots[i][#dots[i] + 1] = { x, y }
            if j and pts[j] then isolated[#isolated + 1] = pts[j] end
            anyDefined, anyDots = true, true
          end
        end
      end
    end
    if #isolated > 0 then
      local drop = {}
      for _, p in ipairs(isolated) do drop[p[1] .. "," .. p[2]] = true end
      local kept = {}
      for _, line in ipairs(pieces[i]) do
        local a, b = line[1], line[2]
        if not (#line == 2 and a[1] == b[1] and a[2] == b[2] and drop[a[1] .. "," .. a[2]]) then
          kept[#kept + 1] = line
        end
      end
      pieces[i] = kept
    end
  end
  if not anyDefined then
    return nil, "The function isn't defined anywhere in that range."
  end
  if anyDots then
    notes[#notes + 1] = "Parts of the graph only exist at whole numbers and are drawn as dots."
  end

  -- coordinate window
  local w
  if cfg.autoFit then
    local xMin, xMax, yMin, yMax = huge, -huge, huge, -huge
    local function include(p)
      xMin, xMax = math.min(xMin, p[1]), math.max(xMax, p[1])
      yMin, yMax = math.min(yMin, p[2]), math.max(yMax, p[2])
    end
    for _, lines in ipairs(pieces) do
      for _, line in ipairs(lines) do
        for _, p in ipairs(line) do include(p) end
      end
    end
    for _, list in ipairs(dots) do
      for _, p in ipairs(list) do include(p) end
    end
    if xMin == huge then
      return nil, "No part of the curve meets all the conditions."
    end
    -- The arrowhead covers the end of each axis, so leave a bit more room there: otherwise the number at the
    -- end of the range (7 in 0 <= t <= 7) has no room
    local function endRoom(lengthPt)
      if not cfg.axes then return 0.05 end
      local q = math.min(0.4, (2 * ARROW + 6) / math.max(lengthPt, 1))
      return math.max(0.05, 1.1 * q / (1 - q))
    end
    local function pad(lo, hi, hiRoom)
      local span = hi - lo
      if span < 1e-12 * math.max(1, abs(lo), abs(hi)) then -- constant: give it some room
        local r = math.max(1, abs(lo) * 0.1)
        return lo - r, hi + r
      end
      return lo - 0.05 * span, hi + hiRoom * span
    end
    xMin, xMax = pad(xMin, xMax, endRoom(cfg.width))
    yMin, yMax = pad(yMin, yMax, endRoom(cfg.height))
    w = { xMin = xMin, xMax = xMax, yMin = yMin, yMax = yMax }
    if not (finite(xMin) and finite(xMax) and finite(yMin) and finite(yMax)
        and finite(xMax - xMin) and finite(yMax - yMin)) then
      return nil, "The values are too large to draw. Try a smaller range or a fixed coordinate window."
    end
  else
    w = { xMin = cfg.xMin, xMax = cfg.xMax, yMin = cfg.yMin, yMax = cfg.yMax }
    if not (w.xMin < w.xMax) then return nil, "xmin must be smaller than xmax." end
    if not (w.yMin < w.yMax) then return nil, "ymin must be smaller than ymax." end
    if not (finite(w.xMax - w.xMin) and finite(w.yMax - w.yMin)) then
      return nil, "The coordinate window is too large to draw."
    end
  end

  -- page placement
  local left, top = cfg.cx - cfg.width / 2, cfg.cy - cfg.height / 2
  local right, bottom = left + cfg.width, top + cfg.height
  local sx = cfg.width / (w.xMax - w.xMin)
  local sy = cfg.height / (w.yMax - w.yMin)
  local function X(x) return left + (x - w.xMin) * sx end
  local function Y(y) return top + (w.yMax - y) * sy end

  -- axes sit at 0, or at the window edge when 0 is outside the window
  local axisXval = clamp(0, w.yMin, w.yMax) -- the horizontal axis is at y = this
  local axisYval = clamp(0, w.xMin, w.xMax) -- the vertical axis is at x = this
  local ax, ay = X(axisYval), Y(axisXval)

  local strokes, texts = {}, {}
  local axisColor, gridColor = cfg.axisColor or 0, cfg.gridColor or 0x9a9996

  -- numbers need more room than bare ticks
  local fontSize = cfg.fontSize or 8
  local gapX = cfg.numbers and math.max(12, 3.2 * fontSize) or 6
  local gapY = cfg.numbers and math.max(10, 1.8 * fontSize) or 6
  local xStep, xAdj = tickStep(cfg.xUnit, w.xMin, w.xMax, cfg.width, gapX)
  local yStep, yAdj = tickStep(cfg.yUnit, w.yMin, w.yMax, cfg.height, gapY)
  if (cfg.ticks or cfg.grid or cfg.numbers) and (xAdj or yAdj) then
    notes[#notes + 1] = string.format("Tick spacing adjusted to %s (x) and %s (y).",
      M.formatNumber(xStep), M.formatNumber(yStep))
  end
  local xTicks, yTicks = tickValues(xStep, w.xMin, w.xMax), tickValues(yStep, w.yMin, w.yMax)
  local arrowRoom = cfg.axes and 2 * ARROW or 0

  if cfg.grid then
    for _, v in ipairs(xTicks) do
      local px = X(v)
      strokes[#strokes + 1] = { x = { px, px }, y = { top, bottom }, width = cfg.gridWidth,
        color = gridColor, lineStyle = cfg.gridStyle, tool = "pen" }
    end
    for _, v in ipairs(yTicks) do
      local py = Y(v)
      strokes[#strokes + 1] = { x = { left, right }, y = { py, py }, width = cfg.gridWidth,
        color = gridColor, lineStyle = cfg.gridStyle, tool = "pen" }
    end
  end

  if cfg.axes then
    local axisStroke = function(xs, ys, style)
      return { x = xs, y = ys, width = cfg.axisWidth, color = axisColor, lineStyle = style or "plain", tool = "pen" }
    end
    strokes[#strokes + 1] = axisStroke({ left, right }, { ay, ay }, cfg.axisStyle)
    strokes[#strokes + 1] = axisStroke({ ax, ax }, { bottom, top }, cfg.axisStyle)
    strokes[#strokes + 1] = axisStroke({ right - ARROW, right, right - ARROW },
      { ay - 0.6 * ARROW, ay, ay + 0.6 * ARROW })
    strokes[#strokes + 1] = axisStroke({ ax - 0.6 * ARROW, ax, ax + 0.6 * ARROW },
      { top + ARROW, top, top + ARROW })
  end

  local th = cfg.tickHeight or 4
  if cfg.ticks then
    for _, v in ipairs(xTicks) do
      local px = X(v)
      if px < right - arrowRoom and abs(v - axisYval) > xStep * 1e-9 then
        strokes[#strokes + 1] = { x = { px, px }, y = { ay - th / 2, ay + th / 2 }, width = cfg.axisWidth,
          color = axisColor, lineStyle = "plain", tool = "pen" }
      end
    end
    for _, v in ipairs(yTicks) do
      local py = Y(v)
      if py > top + arrowRoom and abs(v - axisXval) > yStep * 1e-9 then
        strokes[#strokes + 1] = { x = { ax - th / 2, ax + th / 2 }, y = { py, py }, width = cfg.axisWidth,
          color = axisColor, lineStyle = "plain", tool = "pen" }
      end
    end
  end

  -- Key values: where a range written in the formula starts and ends (0.6 and 1.8 in "v(t) = 3t, 0 <= t <= 0.6"),
  -- and where two graphs cross. They get their numbers on the axes and dashed guide lines.
  local keyPts = {}
  if cfg.axes and cfg.numbers and cfg.keyValues ~= false then
    keyPts = keyPointsOf(funcs, curveDefs, ranges, groupOf, var, cfg.givenTMin, cfg.givenTMax,
      function(x, y) return x >= w.xMin and x <= w.xMax and y >= w.yMin and y <= w.yMax end, MAX_KEY_POINTS)
    -- dashed guide lines from each key point to the axes, and tick marks
    for _, k in ipairs(keyPts) do
      local px, py = X(k[1]), Y(k[2])
      local onYAxis, onXAxis = abs(px - ax) < 0.5, abs(py - ay) < 0.5
      if not onYAxis and not onXAxis then
        strokes[#strokes + 1] = { x = { px, px }, y = { py, ay }, width = 0.5, color = gridColor, lineStyle = "dash",
          tool = "pen" }
        strokes[#strokes + 1] = { x = { px, ax }, y = { py, py }, width = 0.5, color = gridColor, lineStyle = "dash",
          tool = "pen" }
      end
      if not onYAxis then
        strokes[#strokes + 1] = { x = { px, px }, y = { ay - th / 2, ay + th / 2 }, width = cfg.axisWidth,
          color = axisColor, lineStyle = "plain", tool = "pen" }
      end
      if not onXAxis then
        strokes[#strokes + 1] = { x = { ax - th / 2, ax + th / 2 }, y = { py, py }, width = cfg.axisWidth,
          color = axisColor, lineStyle = "plain", tool = "pen" }
      end
    end
  end

  -- the curves, drawn last so they sit on top. One curve: current pen colour and width.
  -- Several curves: each gets its own colour so they can be told apart.
  local PALETTE = { 0x1a5fb4, 0xc01c28, 0x26a269, 0xe66100, 0x613583, 0x865e3c }
  local curves = 0
  local marked = {} -- value table points already drawn (pieces of one function share their ends)
  local curveEnds = {} -- where each group's curve ends on the page (its piece reaching furthest), for its name
  local endT = {}
  for i, lines in ipairs(pieces) do
    for _, line in ipairs(M.polylinesOf(lines, w)) do
      local xs, ys = {}, {}
      for j, p in ipairs(line) do xs[j], ys[j] = X(p[1]), Y(p[2]) end
      local g = groupOf[i]
      if not endT[g] or ranges[i][2] >= endT[g] then
        curveEnds[g], endT[g] = { xs[#xs], ys[#ys] }, ranges[i][2]
      end
      -- fill = -1: never fill the area under the curve, even if the pen has "fill" turned on
      local s = { x = xs, y = ys, tool = "pen", fill = -1 }
      if cfg.curveColor then s.color = cfg.curveColor end
      if not single then s.color = PALETTE[(groupOf[i] - 1) % #PALETTE + 1] end
      if cfg.curveWidth then s.width = cfg.curveWidth end
      strokes[#strokes + 1] = s
      curves = curves + 1
    end
    -- the value table's points (cfg.markT: values of the variable), as bigger dots
    for _, t in ipairs(cfg.markT or {}) do
      local lo, hi = ranges[i][1], ranges[i][2]
      local tol = 1e-9 * math.max(1, abs(lo), abs(hi))
      if t >= lo - tol and t <= hi + tol then
        local x, y = funcs[i][1](t), funcs[i][2](t)
        local key = x and y and (groupOf[i] .. ":" .. x .. "," .. y)
        if key and not marked[key] and inside(x, y, w) then
          marked[key] = true
          dots[i][#dots[i] + 1] = { x, y, big = true }
        end
      end
    end
    -- isolated points: small filled circles in the curve's colour
    for _, p in ipairs(dots[i]) do
      if inside(p[1], p[2], w) then
        local cx, cy = X(p[1]), Y(p[2])
        local xs, ys = {}, {}
        local r = p.big and MARK_RADIUS or DOT_RADIUS
        for j = 0, 12 do
          local a = 2 * math.pi * j / 12
          xs[#xs + 1], ys[#ys + 1] = cx + r * math.cos(a), cy + r * math.sin(a)
        end
        local s = { x = xs, y = ys, tool = "pen", fill = 255, width = 0.5 }
        if cfg.curveColor then s.color = cfg.curveColor end
        if not single then s.color = PALETTE[(groupOf[i] - 1) % #PALETTE + 1] end
        strokes[#strokes + 1] = s
        curves = curves + 1
      end
    end
  end
  if curves == 0 then
    return nil, "No part of the graph falls inside the coordinate window. Try auto-fit."
  end

  local size = cfg.fontSize or 8
  local font = { name = cfg.fontName or "Sans", size = size }
  if cfg.numbers then
    -- key values first: the regular numbers make way for them
    local keyX, keyY = {}, {} -- {page position, text}
    local function addLabel(list, pos, s)
      for _, l in ipairs(list) do if abs(l[1] - pos) < 0.5 then return end end
      list[#list + 1] = { pos, s }
    end
    for _, k in ipairs(keyPts) do
      local px, py = X(k[1]), Y(k[2])
      if abs(px - ax) >= 0.5 then
        addLabel(keyX, px, cfg.symbolX and M.formatSymbolic(k[1], cfg.symbolX) or M.formatKey(k[1]))
      end
      if abs(py - ay) >= 0.5 then
        addLabel(keyY, py, cfg.symbolY and M.formatSymbolic(k[2], cfg.symbolY) or M.formatKey(k[2]))
      end
    end
    local function freeX(px, s)
      for _, l in ipairs(keyX) do
        if abs(l[1] - px) < (textWidth(s, size) + textWidth(l[2], size)) / 2 + 2 then return false end
      end
      return true
    end
    local function freeY(py)
      for _, l in ipairs(keyY) do if abs(l[1] - py) < 1.1 * size then return false end end
      return true
    end
    for _, v in ipairs(xTicks) do
      local px = X(v)
      local s = M.formatNumber(v, xStep)
      if cfg.symbolX then s = M.formatSymbolic(v, cfg.symbolX) end
      if px < right - arrowRoom and abs(v - axisYval) > xStep * 1e-9 and freeX(px, s) then
        texts[#texts + 1] = { text = s, font = font, color = axisColor,
          x = px - textWidth(s, size) / 2, y = ay + th / 2 + 1 }
      end
    end
    for _, v in ipairs(yTicks) do
      local py = Y(v)
      -- (an axis in units of a symbol shows only its key values, like ρR/3ε0 and 1/9·ρR/3ε0)
      if not cfg.symbolY and py > top + arrowRoom and abs(v - axisXval) > yStep * 1e-9 and freeY(py) then
        local s = M.formatNumber(v, yStep)
        texts[#texts + 1] = { text = s, font = font, color = axisColor,
          x = ax - th / 2 - 2 - textWidth(s, size), y = py - 0.75 * size }
      end
    end
    -- key labels that would overlap each other: keep the first
    local placedX, placedY = {}, {}
    for _, l in ipairs(keyX) do
      local ok = true
      for _, p in ipairs(placedX) do
        if abs(p[1] - l[1]) < (textWidth(p[2], size) + textWidth(l[2], size)) / 2 + 2 then ok = false end
      end
      if ok then
        placedX[#placedX + 1] = l
        texts[#texts + 1] = { text = l[2], font = font, color = axisColor,
          x = l[1] - textWidth(l[2], size) / 2, y = ay + th / 2 + 1 }
      end
    end
    for _, l in ipairs(keyY) do
      local ok = true
      for _, p in ipairs(placedY) do if abs(p[1] - l[1]) < 1.1 * size then ok = false end end
      if ok then
        placedY[#placedY + 1] = l
        texts[#texts + 1] = { text = l[2], font = font, color = axisColor,
          x = ax - th / 2 - 2 - textWidth(l[2], size), y = l[1] - 0.75 * size }
      end
    end
  end
  -- several named graphs (f(t) = ..., g(t) = ...): write each name at the end of its curve, in its colour
  if not single and cfg.axes and cfg.axisLabels then
    local seen, named = {}, true
    for g = 1, groupCount do
      local nm = groupNames[g]
      if not nm or seen[nm] then named = false break end
      seen[nm] = true
    end
    if named then
      local placed = {}
      local lineH = 1.3 * size
      local function overlaps(x, y, tw)
        for _, b in ipairs(placed) do
          if x < b[1] + b[3] and b[1] < x + tw and y < b[2] + lineH and b[2] < y + lineH then return true end
        end
        return false
      end
      for g = 1, groupCount do
        local e, name = curveEnds[g], groupNames[g]
        if e then
          local tw = textWidth(name, size)
          local tx = e[1] + 3
          if tx + tw > right then tx = e[1] - tw - 3 end
          local ty = clamp(e[2] - lineH, top, bottom - lineH)
          -- curves that end at the same place (or close): put the names below each other
          local tries = 0
          while overlaps(tx, ty, tw) and tries < groupCount do
            ty = ty + lineH
            if ty > bottom - lineH then ty = top end
            tries = tries + 1
          end
          placed[#placed + 1] = { tx, ty, tw }
          texts[#texts + 1] = { text = name, font = font, color = PALETTE[(g - 1) % #PALETTE + 1], x = tx, y = ty }
        end
      end
    end
  end

  local labelX = (cfg.labelX and cfg.labelX ~= "") and cfg.labelX or cfg.autoLabelX
  local labelY = (cfg.labelY and cfg.labelY ~= "") and cfg.labelY or cfg.autoLabelY
  if cfg.axes and cfg.axisLabels then
    if labelX and labelX ~= "" then
      texts[#texts + 1] = { text = labelX, font = font, color = axisColor,
        x = right - textWidth(labelX, size), y = ay - 0.6 * ARROW - 1.6 * size }
    end
    if labelY and labelY ~= "" then
      texts[#texts + 1] = { text = labelY, font = font, color = axisColor,
        x = ax + 0.6 * ARROW + 2, y = top - 0.4 * size }
    end
  end

  -- final safety net: never hand non-finite coordinates to Xournal++
  for _, s in ipairs(strokes) do
    for i = 1, #s.x do
      if not (finite(s.x[i]) and finite(s.y[i])) then
        return nil, "Internal error: a coordinate came out invalid. Please report this."
      end
    end
  end

  return { strokes = strokes, texts = texts, window = w, notes = notes,
    xStep = xStep, yStep = yStep }
end


---------------------------------------------------------------------------
-- Value tables
---------------------------------------------------------------------------

local MAX_TABLE_COLUMNS = 6 -- columns chosen automatically
local MAX_KEY_COLUMNS = 4   -- of which at most this many key values (zeros, highest points ...)

--- A number for a table cell: whole numbers as they are, others with 2 decimals (0.69), very small or large
--- ones with 4 significant digits.
function M.formatTableValue(v)
  if v == nil or not finite(v) then return "–" end
  if abs(v - math.floor(v + 0.5)) <= 1e-9 * math.max(1, abs(v)) and abs(v) < 1e15 then
    local s = string.format("%d", math.floor(v + 0.5))
    return s == "-0" and "0" or s
  end
  if abs(v) >= 0.01 and abs(v) < 1e6 then
    local s = string.format("%.2f", v):gsub("0+$", ""):gsub("%.$", "")
    if s ~= "0" and s ~= "-0" then return s end
  end
  return M.formatKey(v)
end

-- Labels for multiples of pi: 1/2 -> "π/2", 3/2 -> "3π/2", -1 -> "-π"
local function piLabel(num, den)
  local function gcd(a, b) while b ~= 0 do a, b = b, a % b end return a end
  local g = gcd(abs(num), den)
  num, den = num // g, den // g
  if num == 0 then return "0" end
  local sign = num < 0 and "-" or ""
  local n = abs(num)
  local s = sign .. (n == 1 and "" or tostring(n)) .. "π"
  if den ~= 1 then s = s .. "/" .. den end
  return s
end

local SUPERSCRIPT = { ["2"] = "²", ["3"] = "³" }

-- x values that make good table columns for these formulas, with how they should be written:
-- whole numbers, halves on short ranges, multiples of π for trigonometry, powers of e for ln and exp,
-- powers of 10 for log.
local function tableCandidates(lo, hi, exprText)
  local list = {}
  local function add(t, label, nice)
    if t >= lo - 1e-12 and t <= hi + 1e-12 then list[#list + 1] = { t = t, label = label, nice = nice } end
  end
  local span = hi - lo
  local step = span <= 30 and 1 or M.niceStep(span / 10)
  for k = math.ceil(lo / step), math.floor(hi / step) do
    add(k * step, M.formatTableValue(k * step), 1)
  end
  if span <= 6 then
    for k = math.ceil(lo - 0.5), math.floor(hi - 0.5) do add(k + 0.5, M.formatTableValue(k + 0.5), 0.5) end
  end
  if exprText:find("sin") or exprText:find("cos") or exprText:find("tan") then
    for _, den in ipairs({ 2, 3, 4, 6 }) do
      for num = math.ceil(lo * den / math.pi - 1e-9), math.floor(hi * den / math.pi + 1e-9) do
        if num % den ~= 0 or abs(num) <= 2 * den then add(num * math.pi / den, piLabel(num, den), 1) end
      end
    end
  end
  if exprText:find("ln") or exprText:find("exp") or exprText:find("%f[%w_]e%f[^%w_]") then
    for k = -3, 3 do
      local label = k == 0 and "1" or k == 1 and "e" or k == -1 and "1/e"
        or (k > 0 and ("e" .. SUPERSCRIPT[tostring(k)]) or ("1/e" .. SUPERSCRIPT[tostring(-k)]))
      add(math.exp(k), label, 1)
    end
  end
  if exprText:find("log%(") or exprText:find("log%s") then
    for k = -2, 3 do add(10.0 ^ k, M.formatTableValue(10.0 ^ k), 1) end
  end
  if exprText:find("log2") then
    for k = -2, 6 do add(2.0 ^ k, M.formatTableValue(2.0 ^ k), 1) end
  end
  return list
end

-- How "nice" a value is to read in a table: whole numbers best, then one decimal.
local function niceness(v)
  if not v then return -1 end
  if abs(v) > 1000 then return 0 end
  if abs(v - math.floor(v + 0.5)) < 1e-9 then return 3 end
  if abs(v * 10 - math.floor(v * 10 + 0.5)) < 1e-8 then return 2 end
  return 0
end

-- The curves of a configuration, compiled: funcs[i] = {fx, fy}, their ranges and groups (pieces of one function
-- share a group).
local function prepareCurves(cfg)
  local defs, curveDefs = definitionsAndShown(cfg.curves, cfg.var)
  local funcs, ranges, groupOf, groups = {}, {}, {}, {}
  local seen = {}
  for i, c in ipairs(curveDefs) do
    local fx, errX = M.compile(c.exprX, cfg.var, defs)
    if not fx then return nil, errX end
    local fy, errY = M.compile(c.exprY, cfg.var, defs)
    if not fy then return nil, errY end
    funcs[i] = { fx, fy }
    local lo, hi = cfg.tMin, cfg.tMax
    if c.tMin or c.tMax then lo, hi = M.resolveRange(c, cfg.tMin, cfg.tMax) end
    ranges[i] = { lo, hi }
    local key = c.group or i
    if not seen[key] then
      groups[#groups + 1] = { name = c.name, curves = {}, parametric = c.exprX ~= cfg.var }
      seen[key] = #groups
    end
    groupOf[i] = seen[key]
    local g = groups[seen[key]].curves
    g[#g + 1] = i
  end
  return funcs, ranges, groupOf, groups, curveDefs
end

-- A group's point at t: the first of its pieces whose range holds t and that is defined there.
local function groupPoint(group, t, funcs, ranges)
  for _, i in ipairs(group.curves) do
    local lo, hi = ranges[i][1], ranges[i][2]
    local tol = 1e-9 * math.max(1, abs(lo), abs(hi))
    if t >= lo - tol and t <= hi + tol then
      local x, y = funcs[i][1](t), funcs[i][2](t)
      if x and y then return x, y end
    end
  end
  return nil
end

--- The columns of a value table: a list of {t = value of the variable (or nil), label = how to write it,
--- y = {value per group}} sorted by t, the row names, and notes. wanted = {auto = true} or
--- {x = {"1", "e", ...}, y = {"0", ...}} as read from the formula's "table" lines.
function M.tableColumns(cfg, wanted)
  local funcs, ranges, groupOf, groups, shownCurves = prepareCurves(cfg)
  if not funcs then return nil, ranges end
  local lo, hi = huge, -huge
  for _, r in ipairs(ranges) do lo, hi = math.min(lo, r[1]), math.max(hi, r[2]) end
  local parametric = groups[1].parametric
  local exprText = ""
  for _, c in ipairs(shownCurves) do exprText = exprText .. " " .. c.exprX .. " " .. c.exprY end
  local candidates = tableCandidates(lo, hi, exprText)
  -- values found numerically (a highest point at 1.5707963) are a hair off: snap them to a nearby exact one (π/2)
  local tolT = 1e-6 * math.max(1, hi - lo)
  local function snap(t)
    if abs(t) <= tolT then return 0.0, "0" end
    for _, c in ipairs(candidates) do
      if abs(c.t - t) <= tolT then return c.t, c.label end
    end
    return t, M.formatTableValue(t)
  end

  local columns, notes = {}, {}
  local function addColumn(t, label, fixedY)
    if t and not label then t, label = snap(t) end
    for _, c in ipairs(columns) do
      if t and c.t and abs(c.t - t) <= tolT then return false end
    end
    local col = { t = t, label = label, values = {} }
    for g, group in ipairs(groups) do
      if t then
        local x, y = groupPoint(group, t, funcs, ranges)
        col.values[g] = parametric and { x, y } or y
      else
        col.values[g] = parametric and { nil, fixedY } or fixedY
      end
    end
    columns[#columns + 1] = col
    return true
  end

  wanted = wanted or { auto = true }
  for _, item in ipairs(wanted.x or {}) do
    local t = M.constant(M.normalize(item))
    if not t then return nil, "Couldn't read the table value '" .. item .. "'. Write it like  table: 1, e, 1/e, 2" end
    addColumn(t, M.display((item:gsub("%f[%w_]pi%f[^%w_]", "π"):gsub("%*", ""))))
  end
  for _, item in ipairs(wanted.y or {}) do
    local target = M.constant(M.normalize(item))
    if not target then return nil, "Couldn't read the table value '" .. item .. "'. Write it like  table y = 0, 1" end
    -- every x where a graph reaches this value
    local found = 0
    for i in ipairs(shownCurves) do
      do -- (for a parametric curve: where its y reaches the value)
        local f = funcs[i][2]
        local a, b = ranges[i][1], ranges[i][2]
        local N = 400
        local prevT, prevD
        for k = 0, N do
          local t = a + (b - a) * k / N
          local v = f(t)
          local d = v and v - target
          if d == 0 then
            if addColumn(t) then found = found + 1 end
            d = nil
          elseif d and prevD and (prevD < 0) ~= (d < 0) then
            local t0, t1, d0 = prevT, t, prevD
            for _ = 1, 60 do
              local m = (t0 + t1) / 2
              local vm = f(m)
              if not vm then break end
              local dm = vm - target
              if dm == 0 then t0, t1 = m, m break end
              if (dm < 0) == (d0 < 0) then t0, d0 = m, dm else t1 = m end
            end
            local tz = (t0 + t1) / 2
            local vz = f(tz)
            if vz and abs(vz - target) <= 1e-6 * (1 + abs(target)) then
              if addColumn(tz) then found = found + 1 end
            end
          end
          prevT, prevD = t, d
        end
      end
    end
    if found == 0 then
      addColumn(nil, "–", target)
      notes[#notes + 1] = string.format("The graph never reaches %s.", item)
    end
  end
  if wanted.auto then
    -- the key values first (zeros, highest and lowest points, value at 0, crossings, range ends) ...
    local keys = keyPointsOf(funcs, shownCurves, ranges, groupOf, cfg.var, cfg.givenTMin, cfg.givenTMax,
      function() return true end, 20)
    local nKeys = 0
    for _, k in ipairs(keys) do
      if nKeys >= MAX_KEY_COLUMNS then break end
      if addColumn(k.t) then nKeys = nKeys + 1 end
    end
    -- ... then x values with nice results, spread over the range
    for _, c in ipairs(candidates) do
      local score = c.nice
      for _, group in ipairs(groups) do
        local x, y = groupPoint(group, c.t, funcs, ranges)
        if not y then score = nil break end
        score = score + niceness(y) + (parametric and niceness(x) or 0)
      end
      c.score = score
    end
    table.sort(candidates, function(a, b)
      if (a.score or -1) ~= (b.score or -1) then return (a.score or -1) > (b.score or -1) end
      return abs(a.t) < abs(b.t)
    end)
    local minGap = (hi - lo) / 40
    for _, c in ipairs(candidates) do
      if #columns >= MAX_TABLE_COLUMNS then break end
      if c.score then
        local free = true
        for _, col in ipairs(columns) do
          if col.t and abs(col.t - c.t) < minGap then free = false break end
        end
        if free then addColumn(c.t, c.label) end
      end
    end
  end
  table.sort(columns, function(a, b)
    if a.t and b.t then return a.t < b.t end
    return a.t ~= nil and b.t == nil
  end)

  -- row names: the variable, then one row per function (x and y rows for a parametric curve)
  local rows = { M.display(parametric and cfg.var or (cfg.autoLabelX or cfg.var)) }
  if parametric then
    rows[#rows + 1], rows[#rows + 2] = "x", "y"
  else
    for _, group in ipairs(groups) do rows[#rows + 1] = group.name or cfg.autoLabelY or "y" end
  end
  if #columns == 0 then return nil, "There are no values to put in the table." end
  return { columns = columns, rows = rows, parametric = parametric, notes = notes }
end

--- The table as strokes and texts with its top left corner at (left, top). Returns
--- {strokes, texts, width, height}.
function M.buildTable(tbl, left, top, fontName, fontSize, color)
  local size = fontSize or 12
  local font = { name = fontName or "Sans", size = size }
  color = color or 0
  local pad, rowH = 0.5 * size, 1.6 * size
  -- (counting characters, not bytes: "³" and "–" are one character each)
  local function textWidth(text, sz) return (utf8.len(text) or #text) * sz * 0.6 end
  -- cell texts: cells[row][column], column 0 = the row names
  local cells = {}
  for r, name in ipairs(tbl.rows) do cells[r] = { [0] = name } end
  for c, col in ipairs(tbl.columns) do
    cells[1][c] = col.label
    if tbl.parametric then
      local v = col.values[1] or {}
      cells[2][c], cells[3][c] = M.formatTableValue(v[1]), M.formatTableValue(v[2])
    else
      for g = 1, #tbl.rows - 1 do cells[g + 1][c] = M.formatTableValue(col.values[g]) end
    end
  end
  local widths, xs = {}, {}
  local x = left
  for c = 0, #tbl.columns do
    local w = 0
    for r = 1, #tbl.rows do w = math.max(w, textWidth(cells[r][c] or "", size)) end
    widths[c] = math.max(w + 2 * pad, c == 0 and 1.4 * size or 2.2 * size)
    xs[c] = x
    x = x + widths[c]
  end
  local width, height = x - left, rowH * #tbl.rows
  local strokes, texts = {}, {}
  local function line(x1, y1, x2, y2)
    strokes[#strokes + 1] = { x = { x1, x2 }, y = { y1, y2 }, width = 1, color = color, tool = "pen", lineStyle = "plain" }
  end
  -- a line under the variable's row, and lines between the columns
  line(left, top + rowH, left + width + pad, top + rowH)
  for c = 1, #tbl.columns do line(xs[c], top + 0.15 * size, xs[c], top + height - 0.1 * size) end
  for r = 1, #tbl.rows do
    for c = 0, #tbl.columns do
      local s = cells[r][c] or ""
      texts[#texts + 1] = { text = s, font = font, color = color,
        x = xs[c] + (widths[c] - textWidth(s, size)) / 2, y = top + (r - 1) * rowH + (rowH - 1.25 * size) / 2 }
    end
  end
  return { strokes = strokes, texts = texts, width = width, height = height }
end

return M
