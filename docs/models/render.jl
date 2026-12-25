# Renders the model pages of the "Paper models" section and their downloads. Each Literate
# script `docs/models/<name>.jl` becomes
#
# - the page `docs/src/models/<name>.md`, executed later by Documenter;
# - the download `docs/src/models/scripts/<name>.jl`: the same code and prose as one plain
#   Julia script, without the Documenter markup. It runs with `julia <name>.jl` and opens
#   as a notebook in KaimonSlate, which reads Literate comments as text cells.
#
# Both are generated and gitignored.
#
#     include(joinpath(@__DIR__, "models", "render.jl"))     # from docs/make.jl
#     model_pages = render_models() # ["models/graner_glazier.md", …], relative to docs/src
#     pages = [..., "Paper models" => [...; model_pages], ...]
#
# A model with a reproduction page (`REPRODUCTION_PAGES`) has no model page of its own:
# `render_model_stub` writes a short page at its old URL that links to the reproduction page
# (D-185). Its script is written all the same: the reproduction page and the gallery
# `docs/src/models/index.md` (hand-written, committed) link to it.
#
# The placeholders of the scripts, each alone on a markdown line:
#
# - `# <<fragment NAME>>`: a (non-executed) code listing of the lines after the marker
#   `#> NAME` in `docs/models/src/<name>_model.jl`, up to the next `#>` or `#<` marker;
# - `# <<model>>`: an executed code block with that whole model file, without its header
#   comment and markers. lib/PottsModels/test/tutorial_models_tests.jl checks that the file
#   compiles to the same problem as the shipped constructor;
# - `# <<shipped FILE NAME as NEW>>`: an executed code block with the `@potts_model NAME` of
#   `lib/PottsModels/src/FILE.jl`, renamed to `NEW` (the page already uses the exported
#   `NAME`);
# - `# <<shipped FILE MODULE.FUNCTION>>`: an executed code block with the field module
#   `MODULE` of that file, reduced to its one function `FUNCTION`;
# - `# <<figure>>`: the code of `docs/models/src/<name>_figure.jl`, which draws committed
#   full-run records. The page shows the figure only; the script has the code;
# - `# <<paper_run>>`: the video `docs/src/assets/paper_runs/<stem>.mp4` (made outside the
#   build) with the caption of its sidecar `<stem>.toml`, or a note when there is no video;
# - `# <<download>>`: the links to the script (and to the page's notebook in
#   `docs/models/slates/`, if there is one), with the commands that open them.
#
# The listings are cut from the files that run, so they cannot drift from the models.
using Literate: Literate
using TOML: TOML

const MODEL_PAGES = [
    "graner_glazier", "merks", "foam", "akeeb", "wortel_act", "openvt", "fortuna",
]
# the models whose page is a reproduction, `lib/PottsModels/reproductions/<stem>.jl`,
# built at `published/<stem>/`
const REPRODUCTION_PAGES = Dict(
    "merks" => "01_merks", "foam" => "04_foam", "graner_glazier" => "09_cell_sorting",
    "akeeb" => "10_akeeb"
)
const MODELS_DIR = @__DIR__
const PAPER_RUNS = joinpath(dirname(MODELS_DIR), "src", "assets", "paper_runs")
const MODEL_PAGES_OUT = joinpath(dirname(MODELS_DIR), "src", "models")
const SHIPPED_SRC = joinpath(dirname(dirname(MODELS_DIR)), "lib", "PottsModels", "src")
# where the downloads point back to: the docs of `main`, which always exist
const DOCS_URL = "https://praneethmerugu.github.io/PottsDynamics.jl/dev"

# the web address of a model's page
function _page_url(name)
    haskey(REPRODUCTION_PAGES, name) || return "$DOCS_URL/models/$name/"
    return "$DOCS_URL/published/$(REPRODUCTION_PAGES[name])/"
end

_is_marker(line) = startswith(lstrip(line), "#>") || startswith(lstrip(line), "#<")

# the model file without the header comment (the lines before the first code line)
function _model_lines(name)
    lines = readlines(joinpath(MODELS_DIR, "src", name * "_model.jl"))
    first_code = findfirst(l -> !isempty(strip(l)) && !startswith(lstrip(l), "#"), lines)
    return lines[first_code:end]
end

function _fragment(lines, fragment, name)
    start = findfirst(l -> strip(l) == "#> " * fragment, lines)
    start === nothing && error("docs/models: no fragment `$fragment` in $(name)_model.jl")
    stop = findnext(_is_marker, lines, start + 1)
    body = lines[(start + 1):((stop === nothing ? length(lines) + 1 : stop) - 1)]
    indent = minimum(l -> length(l) - length(lstrip(l)), filter(!isempty ∘ strip, body))
    return [isempty(strip(l)) ? "" : l[(indent + 1):end] for l in body]
end

# the paper-run video of each page (file stem in docs/src/assets/paper_runs/)
const PAPER_RUN_STEMS = Dict(
    "graner_glazier" => "graner_glazier", "merks" => "merks_vasculogenesis",
    "akeeb" => "akeeb_invasion", "wortel_act" => "wortel_act",
    "openvt" => "openvt_monolayer"
)

# the sidecar's one-line `caption` entry (the other entries are provenance, not for readers)
_caption(meta) = replace(strip(get(meta, "caption", "")), r"\s*\n\s*" => " ")

function _paper_run(name)
    stem = get(PAPER_RUN_STEMS, name, name)
    video, sidecar = joinpath.(PAPER_RUNS, stem .* (".mp4", ".toml"))
    if isfile(video)
        caption = isfile(sidecar) ? _caption(TOML.parsefile(sidecar)) : ""
        # raw HTML, not Markdown emphasis: `A*(0)` and `J_cc` would otherwise read as
        # emphasis
        html = replace(
            caption, "&" => "&amp;", "<" => "&lt;", ">" => "&gt;",
            "*" => "&#42;", "_" => "&#95;"
        )
        lines = [
            "```@raw html",
            "<video src=\"../../assets/paper_runs/$stem.mp4\" controls loop muted \
                playsinline width=\"560\"></video>",
            isempty(caption) ? "" : "<p><em>$html</em></p>",
            "```",
        ]
    else
        lines = [
            "!!! note \"Paper run\"",
            "    The video of the paper run is being generated and will appear here.",
        ]
    end
    return [isempty(l) ? "#" : "# " * l for l in lines]
end

# The lines `first … last` of a shipped source file, from the line equal to `head` to the
# next unindented `end`.
function _shipped_block(file, head)
    lines = readlines(joinpath(SHIPPED_SRC, file * ".jl"))
    start = findfirst(==(head), lines)
    start === nothing && error("docs/models: no line `$head` in PottsModels/src/$file.jl")
    return lines[start:findnext(==("end"), lines, start)]
end

# The shipped `@potts_model name`, renamed. The check of a structural keyword's value
# (`_structural_choice`, private to PottsModels) is reduced to the keyword.
function _shipped_model(file, name, new)
    block = join(_shipped_block(file, "@potts_model $name begin"), '\n')
    block = replace(
        block, "@potts_model $name begin" => "@potts_model $new begin",
        r"_structural_choice\(\s*(\w+), \([^)]*\), \"[^\"]*\", :\w+\s*\)" => s"\1"
    )
    occursin("_structural_choice", block) && error("docs/models: unread check in $name")
    return split(block, '\n')
end

# The shipped field module `mod`, with only its function `keep` (and that function's
# comment).
function _shipped_module(file, mod, keep)
    lines = _shipped_block(file, "module $mod")
    out, pending, inside, found = String[], String[], false, false
    for line in lines[2:(end - 1)]
        if inside
            found && push!(out, line)
            line == "    end" && (inside = false; found = false)
        elseif startswith(line, "    #")
            push!(pending, line)
        elseif startswith(line, "    function ")
            inside, found = true, startswith(line, "    function $keep(")
            found && append!(out, [""; pending; line])
            empty!(pending)
        elseif !isempty(strip(line))
            append!(out, pending)
            push!(out, line)
            empty!(pending)
        end
    end
    any(startswith("    function $keep("), out) ||
        error("docs/models: no function `$keep` in module $mod of PottsModels/src/$file.jl")
    return ["module $mod"; out; "end"]
end

_shipped(file, what, ::Nothing) = _shipped_module(file, split(what, '.')...)
_shipped(file, what, new) = _shipped_model(file, what, new)

# The code that draws a page's record figure. On the page every line carries Literate's
# and Documenter's `#hide`, so only the figure shows.
function _figure(name; hide)
    lines = readlines(joinpath(MODELS_DIR, "src", name * "_figure.jl"))
    code = lines[findfirst(l -> !isempty(strip(l)) && !startswith(l, "#"), lines):end]
    return hide ? [l * " #hide" for l in code if !isempty(strip(l))] : code
end

_slate_file(name) = joinpath(MODELS_DIR, "slates", name * "_slate.jl")

function _download(name)
    notebook = isfile(_slate_file(name))
    lines = [
        "!!! tip \"Take this page with you\"",
        "    **[Download the script `$name.jl`](scripts/$name.jl)**: all the code of this \
            page in one plain Julia file.",
        "",
        "    - **Run it** in a project that has the packages \
            ([Installation](../index.md#Quickstart)): `julia --project=. $name.jl`. The \
            movies go to the folder `$name`.",
        "    - **Open it as a notebook** in \
            [KaimonSlate](https://github.com/kahliburke/KaimonSlate.jl). Install it once \
            with `pkg> app add KaimonSlate`, then run `slate $name.jl` in a terminal, in \
            the same project folder.",
        "    - **Work on it with an agent.** With \
            [Kaimon](https://github.com/kahliburke/Kaimon.jl) running, an agent can read, \
            edit and run the cells of the open notebook.",
    ]
    notebook && append!(
        lines, [
            "",
            "    **Experimental: [download the interactive notebook \
                `$(name)_slate.jl`](scripts/$(name)_slate.jl)**, with sliders. Open it \
                with `slate $(name)_slate.jl`. It needs KaimonSlate, also to run as a \
                script.",
        ]
    )
    return [isempty(l) ? "#" : "# " * l for l in lines]
end

# Code for a page: Literate reads a comment line, also an indented one, as prose unless it
# starts with `##`
_page_code(lines) = [replace(l, r"^(\s*)#(?!#)" => s"\1##") for l in lines]

# Replace the placeholders. `script = true` expands them for the download: the figure's
# code is visible, and the video becomes a link.
function _expand(content, name; script = false)
    # read lazily: a page that shows its shipped constructor has no `<name>_model.jl`
    lines = if occursin(
            r"^# <<(fragment \S+|model)>>"m,
            content
        )
        _model_lines(name)
    else
        String[]
    end
    out = String[]
    for line in split(content, '\n')
        m = match(r"^# <<(\w+)(?: (.*))?>>\s*$", line)
        if m === nothing
            push!(out, line)
        elseif m[1] == "fragment"
            push!(out, "# ```julia")
            append!(
                out,
                [isempty(l) ? "#" : "# " * l for l in _fragment(lines, m[2], name)]
            )
            push!(out, "# ```")
        elseif m[1] == "paper_run"
            # a reproduction page shows other videos; the gallery has this one
            place = haskey(REPRODUCTION_PAGES, name) ? "[model gallery]($DOCS_URL/models/)" :
                "[model page]($(_page_url(name)))"
            append!(
                out,
                script ? ["# The video of the paper run is on the $place."] :
                    _paper_run(name)
            )
        elseif m[1] == "model"
            code = filter(!_is_marker, lines)
            append!(out, script ? code : _page_code(code))
            script || push!(out, "nothing #hide")
        elseif m[1] == "shipped"
            q = match(r"^(\w+) ([\w.]+)(?: as (\w+))?$", m[2])
            code = _shipped(q[1], q[2], q[3])
            append!(out, script ? code : _page_code(code))
            script || push!(out, "nothing #hide")
        elseif m[1] == "figure"
            append!(out, _figure(name; hide = !script))
        elseif m[1] == "download"
            script || append!(out, _download(name))
        else
            error("docs/models: unknown placeholder `$line` in $name.jl")
        end
    end
    return join(out, '\n')
end

# ---------------------------------------------------------------------------------------
# The downloads

# the web address of a page `@id`, for the pages this section links to; `nothing` for others
function _ref_url(id)
    startswith(id, "model-") &&
        return _page_url(replace(id[7:end], "-" => "_"))
    id == "fortuna-polarization" && return "$DOCS_URL/models/fortuna/#$id"
    id == "paper-status" && return "$DOCS_URL/status/"
    return nothing
end

# Markdown for readers other than Documenter: `$…$` math, web links for `@ref`s and for the
# sections of the page at the address `page`, plain headings. The results of a script with a
# reproduction page are under that page's "Does it match?".
function _plain_markdown(text, page)
    if occursin("/published/", page)
        text = replace(text, r"\]\(#Results-[^)]*\)" => "]($page#Does-it-match?)")
    end
    text = replace(text, "](#" => "]($page#")
    text = replace(text, r"\[([^\]]*)\]\(@id [^)]*\)" => s"\1")
    text = replace(
        text, r"\[([^\]]*)\]\(@ref\s*([^)]*)\)" => function (link)
            m = match(r"\[([^\]]*)\]\(@ref\s*([^)]*)\)", link)
            url = _ref_url(m[2])
            return url === nothing ? m[1] : "[$(m[1])]($url)"
        end
    )
    return replace(text, r"(?<!`)``(?!`)([^`]+)``(?!`)" => s"$\1$")
end

# One fenced block of prose, without the leading `# `: `info` is the text after the
# backticks. Raw HTML keeps only the title of a collapsed section.
function _plain_fence(info, body)
    if info == "@raw html"
        m = match(r"<summary>(.*?)</summary>"s, join(body, ' '))
        return m === nothing ? String[] : ["## " * m[1]]
    elseif info == "@docs"
        names = join(("`?$(strip(l))`" for l in body if !isempty(strip(l))), ", ")
        return ["Docstrings, in the REPL: $names."]
    elseif info == "math"
        return ["\$\$"; body; "\$\$"]
    elseif startswith(info, "@")
        error("docs/models: no plain form of a `$info` block")
    end
    return ["```" * info; body; "```"]
end

function _plain_prose(lines, page)
    out, text = String[], String[]
    function flush_text!()
        append!(out, split(_plain_markdown(join(text, '\n'), page), '\n'))
        return empty!(text)
    end
    i = 1
    while i <= length(lines)
        if startswith(lines[i], "```")
            isempty(text) || flush_text!()
            stop = findnext(==("```"), lines, i + 1)
            append!(out, _plain_fence(strip(lines[i][4:end]), lines[(i + 1):(stop - 1)]))
            i = stop + 1
        else
            push!(text, lines[i])
            i += 1
        end
    end
    isempty(text) || flush_text!()
    # one blank line in a row, none at the ends
    keep = [
        k for k in eachindex(out)
            if !isempty(out[k]) || (k > 1 && !isempty(out[k - 1]))
    ]
    out = out[keep]
    while !isempty(out) && isempty(out[end])
        pop!(out)
    end
    return out
end

function _plain_code(lines)
    out = String[]
    for line in lines
        line == "#-" && continue
        shown = replace(line, r"\s*#\s?hide\s*$" => "")
        shown != line && strip(shown) == "nothing" && continue
        push!(out, shown)
    end
    while !isempty(out) && isempty(strip(out[1]))
        popfirst!(out)
    end
    while !isempty(out) && isempty(strip(out[end]))
        pop!(out)
    end
    return out
end

_is_prose(line) = line == "#" || startswith(line, "# ")

# The lines that say what the download is, after the page's title
function _script_header(name, code)
    pkgs = String[]
    for m in eachmatch(r"^using (\w+(?:, \w+)*)$"m, code), p in split(m[1], ", ")
        p in pkgs || push!(pkgs, p)
    end
    for m in eachmatch(r"^using (\w+)[.:]"m, code)
        m[1] in pkgs || push!(pkgs, m[1])
    end
    short = haskey(REPRODUCTION_PAGES, name)
    about = short ? "a short tour of the model on" : "the script of"
    return [
        "",
        "This is $about the PottsDynamics.jl page <$(_page_url(name))>.",
        "",
        "- **Packages:** " * join(("`$p`" for p in pkgs), ", ") *
            ". Install: <$DOCS_URL/#Quickstart>.",
        "- **Run it:** `julia --project=. $name.jl`. Movies go to the folder `$name`. To",
        "  see the figures too, run it in an editor or a notebook.",
        "- **Open it as a notebook:** `slate $name.jl`, with KaimonSlate",
        "  (`pkg> app add KaimonSlate`).",
        "",
    ]
end

function _parses(ex)
    ex isa Expr || return true
    return !(ex.head in (:error, :incomplete)) && all(_parses, ex.args)
end

"""
    model_script(name) -> String

The download of the model page `name`: its Literate script with the placeholders expanded
and the Documenter markup turned into plain Markdown comments. Throws an error when the
result is not valid Julia or still has Documenter markup.
"""
function model_script(name)
    source = read(joinpath(MODELS_DIR, name * ".jl"), String)
    lines = split(_expand(source, name; script = true), '\n')
    blocks = Pair{Bool, Vector{String}}[]       # prose or code => lines
    for line in lines
        prose = _is_prose(line)
        # a blank line between two comment runs does not split the text
        if isempty(blocks) || (blocks[end].first != prose && !isempty(strip(line)))
            push!(blocks, prose => String[])
        end
        text = blocks[end].first && prose ? line[min(3, end + 1):end] : line
        push!(blocks[end].second, text)
    end
    out = String[]
    titled = false
    for (prose, body) in blocks
        body = prose ? _plain_prose(body, _page_url(name)) : _plain_code(body)
        isempty(body) && continue
        if prose && !titled
            titled = true
            code = join((l for (p, b) in blocks if !p for l in b), '\n')
            body = [body[1]; _script_header(name, code); body[3:end]]
        end
        append!(out, prose ? [isempty(l) ? "#" : "# " * l for l in body] : body)
        push!(out, "")
    end
    script = join(out[1:(end - 1)], '\n') * '\n'
    _parses(Meta.parseall(script)) ||
        error("docs/models: the script $name.jl does not parse")
    left = match(r"\(@(ref|id)|```@|#\s?hide|<<\w+", script)
    left === nothing || error("docs/models: `$(left.match)` is left in the script $name.jl")
    return script
end

# Write the download of a page, and its notebook, into `<outdir>/scripts/`.
function _write_downloads(name, outdir)
    dir = mkpath(joinpath(outdir, "scripts"))
    write(joinpath(dir, name * ".jl"), model_script(name))
    slate = _slate_file(name)
    isfile(slate) && cp(slate, joinpath(dir, basename(slate)); force = true)
    return nothing
end

# Every `@example` block of a rendered page is complete Julia code. A block cut in two by a
# comment that Literate read as prose fails here, before the docs build runs the page.
function _check_examples(file)
    for m in eachmatch(r"^(```+)@example[^\n]*\n(.*?)^\1$"ms, read(file, String))
        _parses(Meta.parseall(m[2])) ||
            error("docs/models: an `@example` block of $file does not parse:\n$(m[2])")
    end
    return nothing
end

"""
    render_models(; outdir = docs/src/models, names = MODEL_PAGES) -> Vector{String}

Render the model pages `names` to Markdown in `outdir`, write their downloads to
`outdir/scripts`, and return the pages' paths relative to `docs/src` (without the
hand-written `models/index.md`), in section order.
"""
function render_models(; outdir = MODEL_PAGES_OUT, names = MODEL_PAGES)
    pages = String[]
    for name in names
        Literate.markdown(
            joinpath(MODELS_DIR, name * ".jl"), outdir; documenter = true, credit = false,
            preprocess = s -> _expand(s, name)
        )
        _check_examples(joinpath(outdir, name * ".md"))
        _write_downloads(name, outdir)
        push!(pages, joinpath("models", name * ".md"))
    end
    return pages
end

"""
    render_model_stub(name, target, title; outdir = docs/src/models) -> String

Write `docs/src/models/<name>.md` as a short page that links to `target` (a page path
relative to `docs/src`, e.g. `"published/01_merks.md"`), for a Models page whose content
moved to its paper's page. Its URL, `models/<name>/`, keeps working. The stub has no `@id`
(the paper's page carries `model-<name>`) and no `@docs` block. The page's downloads are
written too. Returns the stub's path relative to `docs/src`.
"""
function render_model_stub(name, target, title; outdir = MODEL_PAGES_OUT)
    _write_downloads(name, outdir)
    write(
        joinpath(outdir, name * ".md"), """
        # $title (moved)

        !!! note "This page has moved"
            This model is now documented on its paper's page, \
        **[$title]($(relpath(target, "models")))**,
            which builds the model, runs it and compares it with the paper. All paper \
        models are
            listed on [Paper models: status](../status.md).
        """
    )
    return joinpath("models", name * ".md")
end
