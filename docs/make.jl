# Build the documentation offline: `julia --project=docs docs/make.jl`.
#
# The "Paper models" section (D-185) opens with the gallery, `models/index.md`, and has one
# page per paper:
#
# - Default build: the model pages rendered from the Literate scripts in `docs/models/` (see
#   `docs/models/render.jl`), at `models/<name>/`.
# - `POTTS_DOCS_PUBLISHED=true`: the paper reproductions in
#   `lib/PottsModels/reproductions/*.jl` are rendered by Literate into `docs/src/published/`
#   (generated, gitignored) and replace the model page of their paper. The old URL
#   `models/<name>/` becomes a short page linking to `published/<NN_name>/`. A model with no
#   reproduction page (Wortel Act) keeps its model page in both builds.
#
# Either way the heading of each paper's page carries the `@id model-<name>`, so
# `[…](@ref model-merks)` reaches the paper's page in both builds.
# `POTTS_FULL_REPRODUCTION=true` makes the reproduction pages run their full-size ensembles.
#
# `POTTS_DOCS_DEPLOY_ONLY=true` builds nothing: it pushes an existing `docs/build` to
# `gh-pages` and exits. It needs only Documenter. The `deploy` job of
# `.github/workflows/docs.yml` runs it; a normal build never deploys.
using Documenter

const SITE = "https://praneethmerugu.github.io/PottsDynamics.jl"
const REPO = "github.com/PraneethMerugu/PottsDynamics.jl.git"

if get(ENV, "POTTS_DOCS_DEPLOY_ONLY", "false") == "true"
    # `deploydocs` skips a repository that does not match `repo`, and the job stays green
    let repository = get(ENV, "GITHUB_REPOSITORY", "")
        occursin(repository, REPO) || error("the docs deploy to $REPO, not to $repository")
    end
    # A push to `main` updates `dev/`. A tag `vX.Y.Z` adds `vX.Y.Z/` and moves `stable`.
    deploydocs(;
        root = @__DIR__, target = "build", repo = REPO, devbranch = "main",
        push_preview = false
    )
    exit()
end

using Literate, TOML
using PottsDynamics, CorePotts, PottsModels, LatticePDE, LatticeFields
using CairoMakie: CairoMakie   # loads the Makie extensions of CorePotts and LatticeFields

const SRC = joinpath(@__DIR__, "src")
const REPRODUCTIONS = joinpath(dirname(@__DIR__), "lib", "PottsModels", "reproductions")
const PUBLISHED = joinpath(SRC, "published")
const MODELS = joinpath(SRC, "models")
const WITH_PUBLISHED = get(ENV, "POTTS_DOCS_PUBLISHED", "false") == "true"

# One page per paper, in the order of the status page: the reproduction page's stem, the
# model page it replaces (`docs/models/<name>.jl`, `@id model-<name>`), and its title in
# the navigation. A reproduction script not listed here is added after these, under its
# own heading. A paper with no model page (no `docs/models/<name>.jl`) gets no short page at
# `models/<name>/`, and appears only in the published build.
const PAPER_PAGES = [
    ("01_merks", "merks", "Vasculogenesis (Merks et al. 2006, 2008)"),
    ("04_foam", "foam", "Foam rheology (Jiang et al. 1999)"),
    ("09_cell_sorting", "graner_glazier", "Cell sorting (Graner & Glazier 1992)"),
    ("10_akeeb", "akeeb", "Leader–follower invasion (Akeeb, Marcus & Jiang 2026)"),
    ("14_fortuna", "fortuna", "Nucleus migration (Fortuna et al. 2020)"),
]
# model pages that are not reproductions of a paper's results (the status page says so)
const NOT_REPRODUCTIONS = [
    ("openvt", "Growing monolayer (OpenVT benchmark)"),
    ("wortel_act", "Actin-driven migration (Act model)"),
]

_model_id(name) = "model-" * replace(name, "_" => "-")

# Give a reproduction page's first heading the `@id` of the model page it replaces, unless
# the heading already has an `@id`. Returns the script's text and whether it got the id.
function _with_model_id(src, name)
    lines = String.(split(src, '\n'))
    i = findfirst(l -> startswith(l, "# # "), lines)
    (i === nothing || occursin("(@id ", lines[i])) &&
        return src, occursin("(@id $(_model_id(name)))", src)
    lines[i] = "# # [" * strip(lines[i][5:end]) * "](@id $(_model_id(name)))"
    return join(lines, '\n'), true
end

# stale generated pages would be built even when they are not in `pages`
for f in (isdir(PUBLISHED) ? readdir(PUBLISHED) : String[])
    endswith(f, ".md") && rm(joinpath(PUBLISHED, f))
end
published = String[]       # every rendered reproduction page, `published/<stem>.md`
has_model_id = Set{String}()   # reproduction stems whose heading carries `model-<name>`
if WITH_PUBLISHED
    for f in sort(readdir(REPRODUCTIONS))
        endswith(f, ".jl") || continue
        stem = splitext(f)[1]
        k = findfirst(p -> p[1] == stem, PAPER_PAGES)
        pre = s -> begin
            k === nothing && return s
            s, ok = _with_model_id(s, PAPER_PAGES[k][2])
            ok && push!(has_model_id, stem)
            s
        end
        kw = (; documenter = true, credit = false, preprocess = pre)
        Literate.markdown(joinpath(REPRODUCTIONS, f), PUBLISHED; kw...)
        push!(published, joinpath("published", stem * ".md"))
    end
    # the old index page of the "Published models" section, now a page linking onward
    write(
        joinpath(PUBLISHED, "index.md"), """
        # [Published models (moved)](@id published-models)

        !!! note "This section has moved"
            The reproduction pages are now in the **Paper models** section, one page per \
        paper,
            listed on [Paper models: status](../status.md). Their addresses are unchanged.
        """
    )
end

# The model pages (`docs/models/render.jl`): a model whose reproduction page is built gets a
# short page at its old URL instead (`render_model_stub`), linking to the reproduction page.
include(joinpath(@__DIR__, "models", "render.jl"))
paper_pages = Any[]
let built = Set(basename.(published))
    rendered = String[]
    for (stem, name, title) in PAPER_PAGES
        has_model_page = isfile(joinpath(@__DIR__, "models", name * ".jl"))
        if stem * ".md" in built && !has_model_page
            push!(paper_pages, title => joinpath("published", stem * ".md"))
        elseif !has_model_page
            continue
        elseif stem * ".md" in built
            render_model_stub(
                name, joinpath("published", stem * ".md"), title;
                id = stem in has_model_id ? nothing : _model_id(name)
            )
            push!(paper_pages, title => joinpath("published", stem * ".md"))
        else
            append!(rendered, render_models(; names = [name]))
            push!(paper_pages, title => joinpath("models", name * ".md"))
        end
    end
    # reproduction pages with no model page of their own, under their own headings
    for p in published
        any(q -> q[1] * ".md" == basename(p), PAPER_PAGES) || push!(paper_pages, p)
    end
    for (name, title) in NOT_REPRODUCTIONS
        render_models(; names = [name])
        push!(paper_pages, title => joinpath("models", name * ".md"))
    end
end

# Names that a model or reproduction page documents with an `@docs` block; the API page
# leaves them out, since Documenter allows each docstring on one page only. A name that no
# page documents (e.g. on a moved model's short page) is listed on the API page.
const MODEL_PAGE_NAMES = let names = Set{Symbol}()
    for d in (MODELS, PUBLISHED), f in (isdir(d) ? readdir(d; join = true) : String[])
        endswith(f, ".md") || continue
        for m in eachmatch(r"```@docs\n(.*?)```"s, read(f, String)), l in split(m[1], '\n')
            l = strip(l)
            isempty(l) || push!(names, Symbol(l))
        end
    end
    names
end
on_model_page(x) = x isa Union{Function, Type} && nameof(x) in MODEL_PAGE_NAMES

# CorePotts' interface for model compilers (`CorePotts.MODEL_COMPILER_INTERFACE`): public,
# but listed apart from the modeling API on the API page
function corepotts_interface(x)
    return any(n -> getfield(CorePotts, n) === x, CorePotts.MODEL_COMPILER_INTERFACE)
end

# the CorePotts names that `using PottsDynamics` brings in (PottsDynamics re-exports the
# CorePotts exports)
function corepotts_exported(x)
    return any(names(CorePotts)) do n
        Base.isexported(CorePotts, n) && isdefined(CorePotts, n) &&
            getfield(CorePotts, n) === x
    end
end

# The sections of LatticePDE's names on the fields API page (`fields/api.md`): the exported
# names by topic; the public, unexported names are the interface for front ends.
const LATTICEPDE_VOCABULARY = [
    :laplacian, :Δ, :Advect, :DivKGrad, :Upwind1, :AbstractAdvectionScheme, :masked,
    :ismember, :value_at, :step_index, :Coarse, :LatticeSpacing, :LatticeStorage,
    :LatticeLevel, :LatticePlacement, :LatticeInputName, :get_lattice_spacing,
    :get_lattice_storage, :get_lattice_level, :get_lattice_placement,
    :get_lattice_input_name, :check_vocabulary, :vocabulary_issues,
]
const LATTICEPDE_DISCRETIZATION = [
    :LatticeDiscretization, :FiniteVolume, :lattice_domain, :parse_bcs, :linearity,
    :CompiledField, :discretize, :symbolic_discretize,
]
const LATTICEPDE_REPORTS = [:stability_bound, :StabilityBound, :bound_parts]
# the SciML names LatticePDE re-exports; the page names each in its "Re-exported names"
const LATTICEPDE_REEXPORTS = [
    :solve, :solve!, :init, :step!, :remake, :getp, :getu, :setp, :Interval,
]

function latticepde_section(x)
    for n in names(LatticePDE)
        isdefined(LatticePDE, n) && getfield(LatticePDE, n) === x || continue
        n in LATTICEPDE_VOCABULARY && return :vocabulary
        n in LATTICEPDE_DISCRETIZATION && return :discretization
        n in LATTICEPDE_REPORTS && return :reports
        return Base.isexported(LatticePDE, n) ? :unsorted : :interface
    end
    return :unsorted
end

# Every exported LatticePDE name must be on the fields API page: in a section list above
# (shown by that section's `@autodocs`), in a `@docs` block of the page, or (a re-exported
# SciML name) written as code on the page. A new export in none of these would drop out of
# the page silently, so the build stops.
function missing_from_fields_api(page::AbstractString)
    listed = Set(
        strip(line) for m in eachmatch(r"```@docs\s*\n(.*?)```"s, page)
            for line in split(m[1], '\n')
    )
    sections = vcat(LATTICEPDE_VOCABULARY, LATTICEPDE_DISCRETIZATION, LATTICEPDE_REPORTS)
    return filter(names(LatticePDE)) do n
        Base.isexported(LatticePDE, n) && n !== :LatticePDE || return false
        n in sections && return false
        "LatticePDE.$n" in listed && return false
        return !(n in LATTICEPDE_REEXPORTS && occursin("`$n`", page))
    end
end
let page = read(joinpath(@__DIR__, "src", "fields", "api.md"), String)
    missing = missing_from_fields_api(page)
    isempty(missing) || error(
        "fields/api.md: exported LatticePDE names not on the page: $(join(missing, ", ")); \
        add each to a section list in make.jl or to a `@docs` block of the page"
    )
    # negative control: a page without one `@docs` entry is caught
    cut = replace(page, "LatticePDE.field_report\n" => "")
    missing_from_fields_api(cut) == [:field_report] ||
        error("the fields API check missed a removed entry")
    cut = replace(page, "`remake`" => "")
    missing_from_fields_api(cut) == [:remake] ||
        error("the fields API check missed a removed re-export")
end

# the LatticeFields names that LatticePDE re-exports, shown in its sections
function shown_by_latticepde(x)
    return any(names(LatticePDE)) do n
        isdefined(LatticePDE, n) && getfield(LatticePDE, n) === x &&
            Base.binding_module(LatticePDE, n) !== LatticePDE
    end
end

const PAPER_RUNS = joinpath(SRC, "assets", "paper_runs")

# The "Paper models: status" page, generated from the committed verdict records at build
# time (`docs/status/render.jl`; the page itself is gitignored).
include(joinpath(@__DIR__, "status", "render.jl"))
const STATUS_PAGE = render_status(; published = WITH_PUBLISHED)

"""
    paper_run(stem, prefix = "")

HTML for the committed full paper run of a published model: the video
`docs/src/assets/paper_runs/<stem>.mp4` with a caption from its sidecar `<stem>.toml` (the
`caption` entry; the other entries are provenance). `prefix` is the path from the
page's built location to the build root (`""` for `index.md`, `"../"` for a top-level page,
`"../../"` for a page in a section folder, with pretty URLs). A missing video gives a short
note instead. Used by the tutorials as `Main.paper_run(…) # hide` in an `@example` block.
"""
function paper_run(stem::AbstractString, prefix::AbstractString = "")
    video = joinpath(PAPER_RUNS, stem * ".mp4")
    isfile(video) || return Base.Docs.HTML(
        "<p><em>The full paper run of this model is being generated " *
            "and will appear here.</em></p>"
    )
    side = joinpath(PAPER_RUNS, stem * ".toml")
    caption = isfile(side) ? strip(get(TOML.parsefile(side), "caption", "")) : ""
    function esc_html(s)
        return replace(
            String(s), "&" => "&amp;", "<" => "&lt;",
            ">" => "&gt;", "*" => "&#42;", "_" => "&#95;"
        )
    end  # `*`/`_` would read as emphasis
    return Base.Docs.HTML(
        """<figure><video src="$(prefix)assets/paper_runs/$stem.mp4" controls loop muted \
        playsinline width="480"></video>""" *
            "<figcaption>$(esc_html(caption))</figcaption></figure>"
    )
end

# The navigation follows Diátaxis: tutorials to read in order, guides to look up one task,
# the manual as reference, and the pages on how far to trust the package. The files of the
# guides stay in `tutorials/`, so their addresses do not change.
tutorials = [
    "tutorials/energies.md",
    "tutorials/chemotaxis.md",
    "tutorials/growth.md",
    "tutorials/tumor_3d.md",
]

guides = Any[
    "tutorials/layouts.md",
    "tutorials/cell_odes.md",
    "tutorials/links.md",
    "tutorials/scans.md",
    "tutorials/gpu.md",
    "Coming from CompuCell3D or Morpheus" => "coming_from.md",
]

manual = [
    "Model language" => [
        "manual/models.md",
        "manual/kinds.md",
        "manual/parameters.md",
        "manual/variables.md",
        "manual/references.md",
        "manual/lattice.md",
    ],
    "Physics and biology" => [
        "manual/energy.md",
        "manual/drive.md",
        "manual/constraint.md",
        "manual/connectivity.md",
        "manual/updates.md",
        "manual/equations.md",
        "manual/lifecycle.md",
        "manual/relationships.md",
    ],
    "Solvers and analysis" => [
        "manual/sweep.md",
        "manual/problems.md",
        "manual/algorithms.md",
        "manual/callbacks.md",
        "manual/indexing.md",
        "manual/observables.md",
        "manual/analysis.md",
        "manual/derivatives.md",
    ],
    "Layouts and plotting" => [
        "manual/layouts.md",
        "manual/plotting.md",
    ],
]

# The fields section: LatticePDE on its own, in the order of a SciML package's docs
fields = [
    "Getting started" => "fields/getting_started.md",
    "Boundary conditions" => "fields/boundaries.md",
    "Solvers" => "fields/solvers.md",
    "Grids" => "fields/grids.md",
    "Number types" => "fields/types.md",
    "Maps" => "fields/maps.md",
    "SciML interop" => "fields/sciml.md",
    "Coupling to a Potts model" => "fields/coupling.md",
    "How it works" => "fields/how_it_works.md",
    "Convergence" => "fields/convergence.md",
    "API" => "fields/api.md",
    "Developer reference" => "fields/developer.md",
]

# `published/index.md` (the old section index page) is built at its old URL, but is not in
# the navigation.
pages = Any[
    "Home" => "index.md",
    "Getting started" => "getting_started.md",
    "Core tutorials" => tutorials,
    "How-to guides" => guides,
    "Paper models" => Any["Model gallery" => "models/index.md"; paper_pages],
    "Workshop" => "workshop.md",
    "Manual" => manual,
    "Fields (LatticePDE)" => fields,
    "API" => Any["API" => "api.md", "Experimental API" => "experimental.md"],
    "Verification and project" => Any[
        "Paper models: status" => STATUS_PAGE,
        "Performance" => "performance.md",
        "Relation to ModelingToolkit" => "modelingtoolkit.md",
        "FAQ and common errors" => "faq.md",
        "Known issues" => "known_issues.md",
        "Roadmap" => "roadmap.md",
    ],
]

makedocs(;
    sitename = "PottsDynamics.jl",
    modules = [
        PottsDynamics, CorePotts, LatticePDE, LatticeFields, PottsModels,
        PottsModels.Analysis,
    ],
    remotes = nothing,
    format = Documenter.HTML(;
        prettyurls = true, edit_link = nothing, repolink = nothing,
        canonical = "$SITE/stable/", assets = ["assets/custom.css"],
        size_threshold = nothing, size_threshold_warn = nothing
    ),
    checkdocs = :exports,
    doctest = true,
    pages
)
