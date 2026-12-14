# The two-way check of the Experimental API page (`docs/src/experimental.md`, D-397): every
# listed name with a docstring carries the experimental note, and every docstring with the
# note is listed. The root names test checks Potts, CorePotts, the field libraries and
# PottsModels; the MakiePotts names test includes this file for MakiePotts.

const EXPERIMENTAL_NOTE = "This name is experimental: it can change or be removed in any \
0.x release, without deprecation."

const EXPERIMENTAL_PAGE = normpath(
    joinpath(@__DIR__, "..", "..", "docs", "src", "experimental.md")
)

# the page's table rows by section: `section => [names]`, from the first column of each row
# (a column can hold several names, `a`, `b`)
function experimental_rows(path = EXPERIMENTAL_PAGE)
    rows = Dict{String, Vector{String}}()
    section = ""
    for line in eachline(path)
        if startswith(line, "## ")
            section = strip(line[4:end])
        elseif startswith(line, "| `")
            first = split(line, " | ")[1]
            for m in eachmatch(r"`([^`]+)`", first)
                push!(get!(rows, section, String[]), m.captures[1])
            end
        end
    end
    return rows
end

# `A.B.c` resolved from the root module `roots[A]`, or `nothing` if a root is not loaded
function experimental_binding(roots, qualified::AbstractString)
    parts = Symbol.(split(qualified, '.'))
    haskey(roots, parts[1]) || return nothing
    mod = roots[parts[1]]
    for p in parts[2:(end - 1)]
        mod = getglobal(mod, p)
    end
    return Base.Docs.Binding(mod, parts[end])
end

# the docstrings of `b` from every module: a method of another package's function
# (`LatticePDE.symbolic_discretize` is SciMLBase's) keeps its docstring in our module
function _doc_texts(b::Base.Docs.Binding)
    texts = String[]
    for mod in Base.Docs.modules
        meta = Base.Docs.meta(mod)
        haskey(meta, b) || continue
        for d in values(meta[b].docs)
            push!(texts, join(string(t) for t in d.text if t isa AbstractString))
        end
    end
    return texts
end

_squash(s) = replace(s, r"\s+" => " ")

has_experimental_note(b) = any(t -> occursin(EXPERIMENTAL_NOTE, _squash(t)), _doc_texts(b))
has_docstring(b) = !isempty(_doc_texts(b))

# every module under `mod` (itself included) that `mod` defines
function own_modules(mod::Module, acc = Module[])
    mod in acc && return acc
    push!(acc, mod)
    for n in names(mod; all = true)
        isdefined(mod, n) || continue
        x = getglobal(mod, n)
        x isa Module && parentmodule(x) === mod && x !== mod && own_modules(x, acc)
    end
    return acc
end

# the bindings of `mods` whose docstrings carry the note
function noted_bindings(mods)
    out = Set{Base.Docs.Binding}()
    for mod in mods, (b, _) in Base.Docs.meta(mod)
        has_experimental_note(b) && push!(out, b)
    end
    return out
end
