# Code stats for review (D-371): counts of the source patterns that the project's rules
# care about, for one tree or compared between a base and a head tree. Nothing here fails a
# build. The report shows a reviewer what a change adds or removes, and the reviewer asks
# for a reason where a count goes up.
#
#     julia --startup-file=no .github/ci/code_stats.jl <root>
#     julia --startup-file=no .github/ci/code_stats.jl --base <base-root> <head-root>
#     julia --startup-file=no .github/ci/code_stats.jl --max-chars 60000 --base <b> <h>
#
# The output is Markdown on stdout. `--max-chars` drops the changes by file when the report
# would be longer (a GitHub comment holds 65,536 characters). Only Base is used, so no
# project is instantiated, and the script of the head tree reads both trees.

const JS = Base.JuliaSyntax
const WIDTH = 92
const MARKER = "<!-- potts-code-stats -->"
const MAX_NEW_HITS = 25

struct Hit
    stat::String
    file::String
    line::Int
    text::String
end

# ── Stats and their scopes ──────────────────────────────────────────────────────────────

const CORE_SRC = [
    "src", "lib/CorePotts/src", "lib/LatticeFields/src", "lib/LatticePDE/src",
    "lib/CorePotts/ext", "lib/LatticeFields/ext",
]
const DEVICE_SRC = [
    "src", "lib/CorePotts/src", "lib/LatticeFields/src", "lib/LatticePDE/src",
]
const TRANSFER_HELPERS = ["lib/CorePotts/src/transfers.jl"]
const LINE_EXCLUDE = [
    "lib/PottsModels/reproductions/data/", "docs/references/", "docs/design/",
]

const STATS = [
    "lines over $WIDTH columns" => "tracked `.jl` files",
    "raw host transfers" => "`src` of PottsDynamics, CorePotts, LatticeFields, LatticePDE, \
        outside the counting helpers",
    "model or author names in code" => "`src` of the core packages and `ext` of CorePotts \
        and LatticeFields, outside comments and docstrings",
    "`error` / `ErrorException` calls" => "`src` and `ext` of every package",
    "bare `catch`" => "`src` and `ext` of every package",
    "\"please report\" invariants" => "`src` and `ext` of every package",
    "\"please report\" outside `AssertionError`" => "`src` and `ext` of every package",
    "`@generated`" => "`src` and `ext` of every package",
    "unparameterized `::Function` arguments" => "`src` and `ext` of every package",
    "`Float64` fields of adapted structs" => "`src` and `ext` of every package",
    "`@inbounds`" => "`src` and `ext` of every package",
    "`@inbounds` with no comment on its line or the line above" =>
        "`src` and `ext` of every package",
]
const STAT_NAMES = first.(STATS)
const S_LINES, S_TRANSFER, S_NAMES, S_ERROR, S_CATCH, S_INVARIANT, S_INVARIANT_FORM,
    S_GENERATED, S_FUNCTION, S_F64, S_INBOUNDS, S_INBOUNDS_BARE = STAT_NAMES

# ── Files ───────────────────────────────────────────────────────────────────────────────

is_git(root) = ispath(joinpath(root, ".git"))

function julia_files(root)
    if is_git(root)
        cmd = Cmd(`git ls-files -z -- '*.jl'`; dir = root)
        return sort!(filter!(!isempty, split(read(cmd, String), '\0')))
    end
    out = String[]
    for (d, _, fs) in walkdir(root), f in fs
        endswith(f, ".jl") && push!(out, relpath(joinpath(d, f), root))
    end
    return sort!(out)
end

function package_dirs(root)
    libs = joinpath(root, "lib")
    pkgs = ["."]
    isdir(libs) || return pkgs
    for d in sort!(readdir(libs))
        isfile(joinpath(libs, d, "Project.toml")) && push!(pkgs, "lib/$d")
    end
    return pkgs
end

function src_trees(root)
    out = String[]
    for p in package_dirs(root), sub in ("src", "ext")
        push!(out, normpath(p == "." ? sub : "$p/$sub"))
    end
    return out
end

under(file, dirs) = any(d -> startswith(file, rstrip(d, '/') * "/"), dirs)

short_text(s) = (t = strip(s); length(t) > 100 ? first(t, 97) * "..." : t)

# ── Line length ─────────────────────────────────────────────────────────────────────────

function line_hits!(hits, file, lines)
    for (i, l) in enumerate(lines)
        textwidth(l) > WIDTH && push!(hits, Hit(S_LINES, file, i, short_text(l)))
    end
    return hits
end

# ── Expression walk ─────────────────────────────────────────────────────────────────────

is_doc_macro(h) = h === Symbol("@doc") || h == GlobalRef(Core, Symbol("@doc"))

function strip_docs(ex)
    ex isa Expr || return ex
    if ex.head === :macrocall && length(ex.args) >= 4 && is_doc_macro(ex.args[1])
        return strip_docs(ex.args[end])
    end
    return Expr(ex.head, map(strip_docs, ex.args)...)
end

function is_macro(ex, name::Symbol)
    ex isa Expr && ex.head === :macrocall && !isempty(ex.args) || return false
    head = ex.args[1]
    head === name && return true
    head isa GlobalRef && head.name === name && return true
    return head isa Expr && head.head === :. && length(head.args) == 2 &&
        head.args[2] === QuoteNode(name)
end

# The name a callee ends in: `f`, `M.f` and `M.N.f` give `:f`, `T{…}` gives `T`'s name
function callee_name(c)
    c isa Symbol && return c
    c isa GlobalRef && return c.name
    if c isa Expr && c.head === :. && length(c.args) == 2 && c.args[2] isa QuoteNode
        return c.args[2].value
    elseif c isa Expr && c.head === :curly
        return callee_name(c.args[1])
    end
    return nothing
end

is_array_type(x) = callee_name(x) in (:Array, :Vector)

function is_raw_transfer(ex)
    ex.head === :call && !isempty(ex.args) || return false
    f = ex.args[1]
    name = callee_name(f)
    args = ex.args[2:end]
    if name in (:copyto!, :unsafe_copyto!, :synchronize)
        return true
    elseif name in (:Array, :Vector)
        # `Vector{T}(undef, n)` allocates; it moves nothing
        return !isempty(args) && args[1] !== :undef
    elseif name in (:convert, :adapt)
        return !isempty(args) && is_array_type(args[1])
    end
    return false
end

function is_error_call(ex)
    ex.head === :call && !isempty(ex.args) || return false
    return callee_name(ex.args[1]) in (:error, :ErrorException)
end

function is_assertion_call(ex)
    ex.head === :call && !isempty(ex.args) || return false
    return callee_name(ex.args[1]) === :AssertionError
end

function sig_params(sig)
    sig isa Expr || return Any[]
    if sig.head === :where || sig.head === :(::)
        return sig_params(sig.args[1])
    elseif sig.head === :call
        out = Any[]
        for a in sig.args[2:end]
            if a isa Expr && a.head === :parameters
                append!(out, a.args)
            else
                push!(out, a)
            end
        end
        return out
    elseif sig.head === :tuple
        return collect(Any, sig.args)
    end
    return Any[]
end

function is_bare_function_param(p)
    p isa Expr || return false
    if p.head === :kw || p.head === :...
        return is_bare_function_param(p.args[1])
    elseif p.head === :(::)
        ty = p.args[end]
        return ty === :Function ||
            (ty isa Expr && ty.head === :. && ty.args[end] === QuoteNode(:Function))
    end
    return false
end

function is_method_def(ex)
    (ex.head === :function || ex.head === :->) && return true
    return ex.head === :(=) && ex.args[1] isa Expr && ex.args[1].head in (:call, :where)
end

function has_float64(ex)
    (ex === :Float64 || ex === :ComplexF64) && return true
    ex isa QuoteNode && return has_float64(ex.value)
    ex isa Expr || return false
    return any(has_float64, ex.args)
end

function struct_name(ex)
    hdr = ex.args[2]
    while hdr isa Expr && (hdr.head === :<: || hdr.head === :curly)
        hdr = hdr.args[1]
    end
    return hdr isa Symbol ? hdr : nothing
end

function commented_near(lines, i)
    i in eachindex(lines) && occursin('#', lines[i]) && return true
    return i - 1 in eachindex(lines) && startswith(lstrip(lines[i - 1]), '#')
end

mutable struct Walk
    file::String
    lines::Vector{String}
    transfers::Bool
    line::Int
    hits::Vector{Hit}
    structs::Dict{Symbol, Tuple{Int, Vector{Any}}}
    adapted::Set{Symbol}
end

function hit!(w::Walk, stat, line = w.line)
    text = line in eachindex(w.lines) ? short_text(w.lines[line]) : ""
    push!(w.hits, Hit(stat, w.file, line, text))
    return nothing
end

function walk!(w::Walk, ex; in_assertion::Bool = false)
    if ex isa LineNumberNode
        ex.line > 0 && (w.line = ex.line)
        return nothing
    elseif ex isa AbstractString
        if occursin("please report", ex)
            hit!(w, S_INVARIANT)
            in_assertion || hit!(w, S_INVARIANT_FORM)
        end
        return nothing
    end
    ex isa Expr || return nothing
    next_assertion = in_assertion
    if ex.head === :call
        w.transfers && is_raw_transfer(ex) && hit!(w, S_TRANSFER)
        is_error_call(ex) && hit!(w, S_ERROR)
        is_assertion_call(ex) && (next_assertion = true)
    elseif ex.head === :try && length(ex.args) >= 3
        # `try … catch; … end`: no binding (`false`) and a catch body
        ex.args[2] === false && ex.args[3] !== false && hit!(w, S_CATCH)
    elseif ex.head === :macrocall
        length(ex.args) >= 2 && ex.args[2] isa LineNumberNode &&
            ex.args[2].line > 0 && (w.line = ex.args[2].line)
        if is_macro(ex, Symbol("@generated"))
            hit!(w, S_GENERATED)
        elseif is_macro(ex, Symbol("@inbounds"))
            hit!(w, S_INBOUNDS)
            commented_near(w.lines, w.line) || hit!(w, S_INBOUNDS_BARE)
        elseif is_macro(ex, Symbol("@adapt_structure"))
            for a in ex.args[2:end]
                a isa Symbol && push!(w.adapted, a)
            end
        end
    elseif ex.head === :struct
        nm = struct_name(ex)
        body = ex.args[3]
        nm === nothing || (w.structs[nm] = (w.line, body isa Expr ? body.args : Any[]))
    end
    if ex.head !== :struct && is_method_def(ex)
        any(is_bare_function_param, sig_params(ex.args[1])) && hit!(w, S_FUNCTION)
    end
    for a in ex.args
        walk!(w, a; in_assertion = next_assertion)
    end
    return nothing
end

function adapted_float64!(w::Walk)
    for nm in sort!(collect(w.adapted))
        haskey(w.structs, nm) || continue
        line, fields = w.structs[nm]
        for fl in fields
            if fl isa LineNumberNode
                fl.line > 0 && (line = fl.line)
            elseif fl isa Expr && fl.head === :(::) && has_float64(fl.args[end])
                hit!(w, S_F64, line)
            end
        end
    end
    return nothing
end

function expr_hits!(hits, file, text, lines; transfers::Bool)
    ast = try
        strip_docs(Meta.parseall(text; filename = file))
    catch err
        err isa Meta.ParseError || rethrow()
        return hits
    end
    w = Walk(file, lines, transfers, 1, hits, Dict(), Set{Symbol}())
    walk!(w, ast)
    adapted_float64!(w)
    return hits
end

# ── Model and author names (D-051) ──────────────────────────────────────────────────────
# Identifiers, macro names, symbols and non-doc strings, split on `_` and camel case.

const DENY = [
    "merks", "wortel", "niculescu", "graner", "glazier", "akeeb", "jiang", "bauer", "zajac",
    "starruss", "myxo", "fortuna", "osborne", "chaste", "artistoo",
    "openvt", "cc3d", "compucell", "morpheus",
    "savill", "hogeweg", "act", "leader", "follower", "endothelial",
    "tumor", "tumour", "vasculo", "angiogen",
    "keratocyte", "amoeboid",
]

function name_tokens(s)
    parts = split(s, r"[^A-Za-z0-9]+|(?<=[a-z])(?=[A-Z])")
    return [lowercase(t) for t in parts if !isempty(t)]
end

function denied(s)
    toks = name_tokens(s)
    return any(d -> any(t -> t == d || (length(d) > 4 && occursin(d, t)), toks), DENY)
end

# Kind names resolve at run time: Julia 1.13 spells a macro name as a `macro_name` node
# around an `Identifier`, where 1.12 has one `MacroName` leaf.
function js_kind(name)
    return try
        JS.Kind(name)
    catch
        nothing
    end
end
const K_IDENT = js_kind("Identifier")
const K_STRING = js_kind("String")
const K_MACRO = js_kind("MacroName")
const K_MACRO_NODE = js_kind("macro_name")
const K_DOC = js_kind("doc")

function name_hits!(hits, file, text)
    root = try
        JS.parseall(JS.SyntaxNode, text; filename = file)
    catch err
        err isa JS.ParseError || rethrow()
        return hits
    end
    function visit(n, indoc, inmacro)
        k = JS.kind(n)
        if k == K_DOC
            for (i, c) in enumerate(JS.children(n))
                visit(c, i == 1, false)
            end
            return nothing
        end
        indoc && return nothing
        if JS.is_leaf(n)
            if k == K_IDENT || k == K_STRING || (K_MACRO !== nothing && k == K_MACRO)
                s = string(n.val)
                inmacro && !startswith(s, '@') && (s = "@" * s)
                denied(s) && push!(
                    hits, Hit(S_NAMES, file, JS.source_location(n)[1], short_text(s))
                )
            end
        else
            m = inmacro || (K_MACRO_NODE !== nothing && k == K_MACRO_NODE)
            for c in JS.children(n)
                visit(c, false, m)
            end
        end
        return nothing
    end
    visit(root, false, false)
    return hits
end

# ── One tree ────────────────────────────────────────────────────────────────────────────

function collect_hits(root)
    hits = Hit[]
    trees = src_trees(root)
    for file in julia_files(root)
        path = joinpath(root, file)
        isfile(path) || continue
        text = read(path, String)
        lines = split(text, '\n')
        under(file, LINE_EXCLUDE) || line_hits!(hits, file, lines)
        if under(file, trees)
            transfers = under(file, DEVICE_SRC) && !(file in TRANSFER_HELPERS)
            expr_hits!(hits, file, text, lines; transfers)
        end
        under(file, CORE_SRC) && name_hits!(hits, file, text)
    end
    return hits
end

function commit_of(root)
    is_git(root) || return "?"
    return strip(read(Cmd(`git rev-parse --short HEAD`; dir = root), String))
end

function counts(hits)
    by_stat = Dict(s => 0 for s in STAT_NAMES)
    by_file = Dict{Tuple{String, String}, Int}()
    for h in hits
        by_stat[h.stat] += 1
        k = (h.stat, h.file)
        by_file[k] = get(by_file, k, 0) + 1
    end
    return by_stat, by_file
end

# ── Report ──────────────────────────────────────────────────────────────────────────────

delta(n) = n > 0 ? "+$n" : n < 0 ? "−$(-n)" : "0"

const PREAMBLE = """
Information for review, not a check: no build fails on these numbers (D-371). Where a \
count goes up, the author states why in the pull request.
"""

function single_report(root)
    hits = collect_hits(root)
    by_stat, by_file = counts(hits)
    io = IOBuffer()
    println(io, MARKER)
    println(io, "## Code stats at `", commit_of(root), "`\n")
    println(io, PREAMBLE)
    println(io, "| Stat | Scope | Count |\n|---|---|---:|")
    for (s, scope) in STATS
        println(io, "| ", s, " | ", scope, " | ", by_stat[s], " |")
    end
    for (s, _) in STATS
        files = sort!([(f, n) for ((st, f), n) in by_file if st == s]; by = x -> -x[2])
        isempty(files) && continue
        println(io, "\n<details><summary>", s, "</summary>\n")
        for (f, n) in first(files, 30)
            println(io, "- `", f, "`: ", n)
        end
        length(files) > 30 && println(io, "- … and ", length(files) - 30, " more files")
        println(io, "\n</details>")
    end
    return String(take!(io))
end

function new_hits(base, head, stat, file)
    left = Dict{String, Int}()
    for h in base
        h.stat == stat && h.file == file && (left[h.text] = get(left, h.text, 0) + 1)
    end
    out = Hit[]
    for h in head
        (h.stat == stat && h.file == file) || continue
        if get(left, h.text, 0) > 0
            left[h.text] -= 1
        else
            push!(out, h)
        end
    end
    return out
end

function compare_report(base_root, head_root; max_chars = typemax(Int))
    base, head = collect_hits(base_root), collect_hits(head_root)
    bs, bf = counts(base)
    hs, hf = counts(head)
    io = IOBuffer()
    println(io, MARKER)
    println(
        io, "## Code stats: `", commit_of(base_root), "` (base) → `",
        commit_of(head_root), "` (head)\n"
    )
    println(io, PREAMBLE)
    println(io, "| Stat | Scope | Base | Head | Change |\n|---|---|---:|---:|---:|")
    for (s, scope) in STATS
        d = hs[s] - bs[s]
        mark = d > 0 ? " ⚠️" : ""
        println(io, "| $s | $scope | $(bs[s]) | $(hs[s]) | $(delta(d))$mark |")
    end
    details = IOBuffer()
    for (s, _) in STATS
        files = sort!(
            unique([f for (st, f) in Iterators.flatten((keys(bf), keys(hf))) if st == s])
        )
        rows = String[]
        for f in files
            b, h = get(bf, (s, f), 0), get(hf, (s, f), 0)
            added = new_hits(base, head, s, f)
            b == h && isempty(added) && continue
            push!(rows, "- `$f`: $b → $h")
            for a in first(added, MAX_NEW_HITS)
                push!(rows, "  - new at line $(a.line): `$(replace(a.text, '`' => "'"))`")
            end
            length(added) > MAX_NEW_HITS &&
                push!(rows, "  - … and $(length(added) - MAX_NEW_HITS) more")
        end
        isempty(rows) && continue
        println(details, "\n<details><summary>", s, "</summary>\n")
        foreach(r -> println(details, r), rows)
        println(details, "\n</details>")
    end
    d = String(take!(details))
    if isempty(d)
        println(io, "\nNo file changed any count.")
    elseif position(io) + sizeof(d) > max_chars
        println(io, "\nThe changes by file do not fit in a comment: see the job summary.")
    else
        println(io, "\n### Changes by file")
        print(io, d)
    end
    return String(take!(io))
end

const USAGE = "usage: code_stats.jl [--max-chars N] [--base <base-root>] <root>"

function main(args)
    base = nothing
    max_chars = typemax(Int)
    rest = String[]
    i = 1
    while i <= length(args)
        if args[i] in ("--base", "--max-chars") && i < length(args)
            if args[i] == "--base"
                base = args[i + 1]
            else
                max_chars = parse(Int, args[i + 1])
            end
            i += 2
        else
            push!(rest, args[i])
            i += 1
        end
    end
    if length(rest) != 1
        println(stderr, USAGE)
        return 2
    end
    report = if base === nothing
        single_report(only(rest))
    else
        compare_report(base, only(rest); max_chars)
    end
    print(report)
    return 0
end

abspath(PROGRAM_FILE) == abspath(@__FILE__()) && exit(main(ARGS))
