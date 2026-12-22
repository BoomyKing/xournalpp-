FunctionPlotter for Xournal++ 1.3
=================================

Plots formulas as normal Xournal++ strokes: with axes, ticks, numbers and
axis names, or just the line on its own.

BUNDLED: in BoomyKing's Xournal++ build (github.com/BoomyKing/xournalpp-) this plugin is
installed and enabled automatically; the steps below are only needed for other builds.
If you installed it yourself before, delete that copy (%LOCALAPPDATA%\xournalpp\plugins\FunctionPlotter),
otherwise both are loaded and every menu entry appears twice.

INSTALL (Windows)
1. Close Xournal++.
2. Press Win+R, type  %LOCALAPPDATA%\xournalpp  and press Enter.
3. Create a folder named  plugins  there if it doesn't exist.
4. Copy the whole FunctionPlotter folder into it, so you end up with
   %LOCALAPPDATA%\xournalpp\plugins\FunctionPlotter\main.lua
5. Start Xournal++. If the Plugin menu doesn't show the FunctionPlotter entries,
   open Plugin > Plugin Manager, tick FunctionPlotter and restart.

ADD THE TOOLBAR BUTTONS
1. Edit > Toolbars > Customize.
2. If it asks whether to create a copy of the predefined toolbar, click Yes.
3. Click the "Plugins" tab on the left of the panel that opens.
4. Drag "Plot formula from text box" (graph icon), "Plot formula from text box (line only)"
   (curve icon) and/or "Value table from text box" (table icon) onto a toolbar, then Close.
If the Plugins tab is empty, the plugin isn't loaded: check the Plugin menu, the
folder location above, and Plugin > Plugin Manager.

WRITE A FORMULA, PRESS THE BUTTON
1. Write the formula in a text box, e.g.
      x = 100 - t^2, 0 <= t <= 64
2. Press the toolbar button (or Plugin > Plot formula from text box).
The graph appears under the text box, already selected so you can drag or resize it.
It uses the newest formula text box on the page; if you have several, select the
one you want first (a selected TeX formula works too). Selecting several boxes draws them all on the same axes.

Things you can write:
   y = x^2 - 3x                       (range -3..3 unless you give one)
   x = 100 - t^2, 0 <= t <= 64        (axes are named t and x automatically)
   y = 100 - x^2, 0 <= x <= 64, y > 0 (extra conditions cut the curve where they stop holding)
   y = sqrt(x), x >= 0                (one-sided: the other end comes from the dialog's range)
   f(x) = sin(x) for 0 <= x <= 2pi
   y = x^2; y = 2x + 1                (several graphs, each in its own colour)
   f(t) = 20t - t^2, g(t) = 21 + 10t, 0 <= t <= 7
                                      (several named graphs: each curve gets its name)
   x = cos(t), y = sin(t), 0 <= t <= 2pi, y >= 0    (parametric curve, here the top half)
Only formulas named x and y make a parametric curve; any other names are separate graphs.
   0 <= t <= 0.6, v(t) = 3t           (piecewise: one line per piece, each with its own range;
   0.6 <= t <= 2, v(t) = 1.8           pieces with the same name are one function in one colour)
   0 <= t <= 3, v(t) = t, x(t) = 0.5t^2          (several functions per piece:
   3 <= t <= 5, v(t) = 3 - 3.5(t - 3), x(t) = ...   v and x each get their own colour)
   y = 2^x, -5 <= x <= 5, steps on x = 1
                                      (only at every step: dots joined by straight lines;
                                       also  step = 0.5  or  Δx = 2. In a piecewise function,
                                       on a piece's line it's for that piece only)
   v(0 <= t <= 3) = t                 (or with the range inside the brackets)
   v(3 <= t <= 5) = 3 - 3.5(t - 3)
   y = -x if x <= 0                   ("if" works too; a line with only a condition
   y = x^2 if 0 <= x <= 2              applies to every piece)
   -3 <= x <= 3
   y = -2^x, -10 <= x <= 10, |y| < 100   (absolute values, in formulas and conditions)
   y = (-2)^x, -10 <= x <= 10            (only exists at whole numbers: drawn as dots)
Note: -2^x means -(2^x), like in maths. Write (-2)^x for a negative base.
Conditions: a <= v <= b, v > a, v < b, b >= v >= a, v in [a, b], |v| < c, |v - a| <= c.
Separate them with commas, semicolons, new lines or the word "for".
(|v| > c isn't supported, since it would split the graph in two.)

FUNCTIONS THAT USE OTHER FUNCTIONS, DERIVATIVES, INTEGRALS AND DIFFERENTIALS
A formula can use any function defined by another formula in the same text box (or in the
selected text boxes), including piecewise ones:
   f(x) = sin(x), 0 <= x <= 2pi
   g(x) = 2f(x) + 1                    (uses f)
   g(x) = f'(x)                        (the derivative of f; f''(x), f'''(x) ... go deeper)
   h(x) = integral(f, 0, x)            (the integral of f from 0 to x; also ∫(f, 0, x))
   h(x) = integral(x^2 f(x), 0, x)     (any expression in the variable)
   y = derivative(x^3)  or  y = d/dx(x^3)
Differentials and derivatives on the left side give the function whose change that is:
   dV = -E dx        dV/dx = -E        V' = -E        V'(x) = -E(x)
       V is the integral of -E (E written without (x) means E(x))
   dv = -0.5 v dt, 0 <= t <= 6         (the change uses v itself: v is solved step by step)
The function starts at 0 at the start of the range; to start somewhere else write a start
value on its own line:   V(0) = 100    or    v(0) = 10
DRAW ONLY SOME OF THEM
With "draw" (or "plot" / "show") only those functions are drawn; the others are just used by
them, e.g. the field is written out piece by piece and only the potential is drawn:
   0 < x < 2, E = -2500
   2 < x < 5, E = 1000
   dV = -E dx
   draw V
Notes: integrals and derivatives are worked out numerically (very accurately, but a value that
should be 0 can come out as 0.00006). Where a function isn't defined it counts as 0 in an
integral. In TeX formulas, write these the plain way (no \int).

CONSTANTS
A line like  R = 0.1  whose name is used in the other formulas is a constant, not a graph. Its
value goes wherever the name is used, also in ranges (0 <= r <= 3R) and start values. Constants
can use each other, and Greek letters with digits are one name (ε0):
   R = 0.1
   ρ = 1e-6
   ε0 = 8.85e-12
   0 <= r <= R, E = ρ r/(3ε0)
   R <= r <= 2R, E = ρ R^3/(3ε0 r^2)

UNITS ON THE AXES
Put the unit in square brackets after the name on the left side, or list them on a units line:
   V(x)[V] = 3x, 0 <= x <= 2          (the vertical axis is named  V [V])
   E [V/m] = 1000
   units: x [m], V [V]                (also  unit x = m)
The axes are then named like  x [m]  and  V [V]. When several functions with different units
share the vertical axis, it's just named y.

KEY VALUES IN SYMBOLS
To write the values on an axis as multiples of a symbol instead of numbers, add a line:
   E in units of ρR/3ε0         (key values: ρR/3ε0, 1/4·ρR/3ε0, 1/9·ρR/3ε0 ...)
   r in units of R              (1R is written R, then 2R, 3R ...)
Write the formula in those units (here E = r inside, E = 1/r^2 outside, r in multiples of R).
On that axis only the key values get labels, the plain tick numbers are left out.

VALUE TABLES
The table button (or Plugin > Value table from text box) puts a little x / y table under the
formula. It picks the values itself: zeros, highest and lowest points, the ends of the range
and x values with nice results (1/e, 1, e for ln x; multiples of π for sin x).
To choose them yourself, add a line to the formula:
   table: 1, e, 1/e, 2, -2       these x values (a value that doesn't exist shows as –)
   table y = 0, 1                every x where the graph reaches these y values
   table                         values picked automatically
With a table line, the graph buttons also mark the table's points on the graph and draw the
table under it (the line-only button only marks the points).

TeX FORMULAS (the TeX tool)
Select the TeX formula with the selection tool (or Edit > Select All), then press the button.
Write it the normal LaTeX way, e.g.
   y = \frac{1}{2}(100 - x^{2}),\; 0 \le x \le 64,\; y > 0
\frac, \sqrt, \sqrt[3]{}, \cdot, \le, \ge, \pi, \sin x, \left( \right) and \text{for} are understood,
and piecewise functions:  v(t) = \begin{cases} 3t & 0 \le t \le 0.6 \\ 1.8 & 0.6 \le t \le 2 \end{cases}
(Reading the TeX formula goes through the clipboard, so after this the clipboard holds
the copied formula.)
Greek letters work as names and variables:  N(ω) = 2 - 0.92ω^2, ω >= 0, N >= 0  (axes ω and N;
in TeX \omega, \theta, \alpha ...). π is always the number pi, and Δx = ... means steps.
Symbols like −  ≤  ²  π  √ also work. 2t, 3(t+1) and 2πx (or 2pix) work without the *.
|x| is the absolute value, same as abs(x); in TeX \left| \right|, \lvert \rvert work too.
Functions: sin cos tan asin acos atan sinh cosh tanh sqrt root(v,n) abs exp
ln log (base 10) log2 floor ceil round sign min max.  Constants: pi, e.

THE DIALOG (Plugin > Plot function...)
Same formulas, plus all the options: range, size (cm by default), "Only the line",
fixed coordinate window, grid, colours, font. Tick "Parametric curve" for separate
x(t) and y(t) boxes. The toolbar buttons use the size and style you last chose here.
A single curve uses your pen settings: colour, thickness and line style
(solid, dashed, dotted...). Several curves get separate colours. Axes use the
style set on the Appearance tab.

CHANGES FROM THE ORIGINAL (github.com/xournalpp/xournalpp/pull/3811)
- Works with Xournal++ 1.3 / Lua 5.5 and the bundled LuaGObject.
- Plot from a text box with toolbar buttons; "line only" option.
- One Formula box instead of x(t)/y(t); ranges and axis names read from the formula;
  several functions at once.
- No more errors where the function is undefined (sqrt of a negative, division by
  zero): the curve just has a gap there.
- Auto-fit no longer divides by zero on constant functions (which produced invalid
  coordinates and could crash on undo).
- Axes stay inside the graph when 0 is outside the window.
- Huge ranges pick a sensible tick spacing instead of drawing thousands of lines.
- Replaced the luaxp parser with a small, sandboxed one with clear error messages.
- Graph placed on the current page and selected; settings remembered; cm/mm units;
  fixed GTK warnings and a checkbox that greyed out the wrong field.

NEW IN 2.20
- Key values in symbols: "E in units of ρR/3ε0" writes them as ρR/3ε0, 1/4·ρR/3ε0 ...
- Key values below 1 that are simple fractions are written as fractions (1/9).
- Constants: R = 0.1, ρ = 1e-6, ε0 = 8.85e-12 on their own lines, used by name in formulas and ranges.

NEW IN 2.19
- Third and higher derivatives (f'''(x), f''''(x)) are accurate (they drowned in rounding errors).

NEW IN 2.18
- Units on the axes: V(x)[V] = ..., or "units: x [m], V [V]".

NEW IN 2.17
- Formulas can use functions defined by other formulas: f(x), f'(x), integral(f, 0, x),
  derivative(...) / d/dx(...), and differentials like dV = -E dx or dv = -k v dt.
- "draw V" lines choose which functions are drawn.

NEW IN 2.16
- Value tables: a table button, and "table" lines that also mark the points on the graph.

NEW IN 2.15
- Greek letters (ω, θ, α ..., or \omega in TeX) can be variables and function names.

NEW IN 2.14
- Steps: "steps on x = 1" draws the graph only at x = -5, -4, ..., 5, as dots joined by
  straight lines.

NEW IN 2.13
- Several functions with different names (v and x) share an axis named y.

NEW IN 2.12
- The range can be written inside the brackets: v(0 <= t <= 3) = t.

NEW IN 2.11
- Where a graph crosses the axes is a key value too: its zeros (v = 0 at t = 3.857) and its
  value at 0. Graphs with more than 4 zeros (sin x over a long range) get none.

NEW IN 2.10
- Maximums and minimums inside the range (the top of h(t) = 20t - 5t^2 at t = 2) are key values
  too. Graphs with more than 4 of them (sin(10x)) get none, to keep the axes readable.

NEW IN 2.9
- Key values: where a range you wrote starts and ends (0.6 and 1.8 in a piecewise function,
  21 and 91 at the ends of 0 <= t <= 7) and where two graphs cross get their numbers on the
  axes and dashed guide lines. Turn them off by unticking "Numbers".

NEW IN 2.8
- Piecewise functions: one line per piece with its own range, or \begin{cases} in TeX.
- Short ranges get finer ticks (0.5 steps for 0..2), and the number at the end of each axis
  is no longer hidden under the arrow.

FIXES IN 2.7
- f(t) = ..., g(t) = ... draws two graphs over t (it drew one parametric curve, f against g).
  Each curve is labelled with its name.

FIXES IN 2.6
- 2πx / 2pix is read as 2·π·x instead of failing with "The formula uses pix".
- No stray dot at the end of curves such as sqrt(x); (-2)^x draws each dot once.
- Curves that only exist on part of the range (sqrt(x), -50 <= x <= 3) are drawn smoothly.
- Parametric dialog: a box without "x =" but with a range (cos(t), 0 <= t <= 2pi) is read correctly.
- Saved settings keep backslashes (TeX) and line breaks exactly.
- Very large values give a clear message instead of "Internal error".
- Unknown functions such as sec(x) are named in the error message.
- Damaged clipboard data can no longer make the TeX reading hang.

Original plugin by Roland Lötscher, GPL-2.0-or-later. This modified version is
under the same licence.
