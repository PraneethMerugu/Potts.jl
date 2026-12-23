# Publication figures stay outline-free (D-396, amending D-156's rendering rule):
# `pottsplot` draws cell outlines by default, so every `pottsplot` and `pottsplot!` call of
# the paper-model pages (docs/models), the paper runs (docs/paper_runs) and the
# reproduction pages with their re-render scripts (lib/PottsModels/reproductions,
# recursively) passes `boundaries = false`. The videos are Makie's `record` of these plots.
# A source scan: no model is built and nothing is drawn.
#
# Limits of the scan (a text match, not a parse):
#   - a parenthesis inside a string literal in the call can end the call early or late;
#   - a trailing comment inside the call that contains `boundaries = false` passes;
#   - the keyword is found anywhere in the call, also in the wrong tuple (`axis = (; …)`);
#   - `pottsboundaries` calls, which draw only outlines, are not scanned;
#   - keywords splatted in (`p.plot...`) are not seen.

@testitem "publication figures pass boundaries = false" tags = [:pottsmodels, :core] begin
    root = normpath(joinpath(@__DIR__, "..", "..", ".."))
    dirs = (
        joinpath(root, "docs", "models"), joinpath(root, "docs", "paper_runs"),
        joinpath(root, "lib", "PottsModels", "reproductions"),
    )
    # the calls of `name` in `code`, each from its name to its closing parenthesis
    function calls(code, name)
        out = String[]
        for m in eachmatch(Regex("\\b" * name * "\\("), code)
            depth, j = 0, m.offset + ncodeunits(name)
            while j <= lastindex(code)
                c = code[j]
                c == '(' && (depth += 1)
                c == ')' && (depth -= 1; depth == 0 && break)
                j = nextind(code, j)
            end
            push!(out, code[m.offset:min(j, lastindex(code))])
        end
        return out
    end
    # code lines only: Literate prose and comments start with `#`
    code_of(file) = join(filter(l -> !startswith(lstrip(l), "#"), readlines(file)), "\n")
    outline_free(call) = occursin(r"\bboundaries\s*=\s*false\b", call)
    found = Pair{String, String}[]
    files = String[]
    for dir in dirs, (path, _, names) in walkdir(dir), name in names
        endswith(name, ".jl") && push!(files, joinpath(path, name))
    end
    for file in files
        code = code_of(file)
        for name in ("pottsplot!", "pottsplot"), call in calls(code, name)
            push!(found, relpath(file, root) => call)
        end
    end
    # the scan reaches the pages and the scripts: the 23 calls of 2026-12-23 (docs/models
    # 11, docs/paper_runs 2, reproduction pages 7, re-render scripts under data/ 3)
    @test length(found) >= 22
    for (file, call) in found
        ok = outline_free(call)
        ok || @info "outlined publication figure" file first(call, 160)
        @test ok
    end
    # controls: the predicate rejects a call without the keyword and one with `true`
    @test !outline_free("pottsplot(sol; index = 1, medium_color = :white)")
    @test !outline_free("pottsplot!(ax, sol; boundaries = true)")
    @test outline_free("pottsplot!(ax, sol; boundaries = false, medium_color = :white)")
end
