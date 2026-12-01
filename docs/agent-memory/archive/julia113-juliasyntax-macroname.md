---
name: julia113-juliasyntax-macroname
description: Base.JuliaSyntax removed K"MacroName" in Julia 1.13 in favor of macro_name wrapping Identifier; resolve Kind names at runtime in test/qa.jl
metadata:
  type: project
---

In Julia 1.12.6, `Base.JuliaSyntax.parseall` parses `@foo` as a `K"MacroName"` leaf with
`n.val === Symbol("@foo")`. In Julia 1.13.3, `"MacroName"` was removed from `Base.JuliaSyntax.Kind`,
so compile-time `JS.K"MacroName"` in `test/qa.jl:169` throws `ERROR: LoadError: unknown Kind name "MacroName"`
during `fl_lower` macroexpansion. Under 1.13.3, `@foo` parses as an interior `K"macro_name"` node whose
leaf is `K"Identifier"` (`n.val === :foo`) (`~/lpwork/int2-gate/diag-qa-ast.log`).

**Fix & Ruling (2026-11-13):** resolve `Base.JuliaSyntax.Kind` names at runtime (`_js_kind(name)`) for
`"Identifier"`, `"String"`, `"doc"`, optional `"MacroName"` (`<= 1.12`), and optional `"macro_name"` (`>= 1.13`),
preserving the `@` prefix on macro-name leaves and propagating `inmacro` into children so `"$rel:$s"`
allowlist keys match identically on both 1.12.6 and 1.13.3 (`diag-qa-ast2.log`), documented as `D-277` in
`docs/design/DECISIONS.md`. Keep exact parity with `(Identifier, String, MacroName)` without adding
`StrMacroName`/`CmdMacroName`.
