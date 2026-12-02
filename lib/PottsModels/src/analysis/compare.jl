# Two-sample comparison of per-seed values: the Welch two-sample z of independent runs, for
# example of two algorithms on one model (D-214, D-216, D-372).

# sample mean and sd (n − 1) of finite values; a constant sample has its value as mean and
# sd exactly 0
_welch_mean(x) = allequal(x) ? Float64(first(x)) : sum(Float64, x) / length(x)
function _welch_sd(x, m)
    allequal(x) && return 0.0
    return sqrt(sum(v -> abs2(Float64(v) - m), x) / (length(x) - 1))
end
function _welch_check(x, name)
    length(x) >= 2 ||
        throw(ArgumentError("welch_test: `$name` needs at least 2 values, \
            got $(length(x))"))
    all(isfinite, x) ||
        throw(ArgumentError("welch_test: `$name` has a non-finite value"))
    return nothing
end

"""
    welch_test(ref, alt; z = 4.42) -> NamedTuple

Return whether the per-seed values `alt` of one metric (for example of `CheckerboardCPM`
runs) differ from the per-seed values `ref` (for example of `SequentialCPM` runs) beyond the
seed spread, by the Welch two-sample z of independent runs.

- `diff = mean(alt) − mean(ref)` and `se = √(sd_ref²/n_ref + sd_alt²/n_alt)`, with sample
  standard deviations (`n − 1`); the statistic is `z = diff / se`.
- `se == 0` gives `z = 0` when `diff == 0` and `±Inf` (the sign of `diff`) otherwise.
- `beyond = |z| > z`, where the keyword `z` is the critical value.

The default critical value uses the normal limit, so it is meant for about 100 seeds per
arm. For fewer seeds, pass a t-quantile at `ν ≈ n − 1` as `z`.

# Arguments
- `ref::AbstractVector{<:Real}`: the reference values, at least 2, all finite.
- `alt::AbstractVector{<:Real}`: the compared values, at least 2, all finite.

Throws an `ArgumentError` for fewer than 2 values or a value that is not finite.

# Keywords
- `z::Real = 4.42`: the critical value. The default is Φ⁻¹(1 − 5·10⁻⁶): a family
  false-alarm budget of 10⁻³ split over at most 100 two-sided checks.

# Returns
- `NamedTuple`: `(; n_ref, n_alt, mean_ref, mean_alt, sd_ref, sd_alt, diff, se, z,
  beyond)`. The counts are `Int`, `beyond` is a `Bool` and the rest are `Float64`.

# Examples
```jldoctest
julia> using PottsModels.Analysis

julia> r = welch_test([1.0, 2.0, 3.0], [1.5, 2.5, 3.5]);

julia> r.diff, r.beyond
(0.5, false)
```

See also [`welch_test_table`](@ref).
"""
function welch_test(
        ref::AbstractVector{<:Real}, alt::AbstractVector{<:Real};
        z::Real = 4.42
    )
    _welch_check(ref, "ref")
    _welch_check(alt, "alt")
    n_ref, n_alt = length(ref), length(alt)
    mean_ref, mean_alt = _welch_mean(ref), _welch_mean(alt)
    sd_ref, sd_alt = _welch_sd(ref, mean_ref), _welch_sd(alt, mean_alt)
    diff = mean_alt - mean_ref
    se = sqrt(sd_ref^2 / n_ref + sd_alt^2 / n_alt)
    zs = if se == 0
        diff == 0 ? 0.0 : copysign(Inf, diff)
    else
        diff / se
    end
    return (;
        n_ref, n_alt, mean_ref, mean_alt, sd_ref,
        sd_alt, diff, se, z = zs, beyond = abs(zs) > z,
    )
end

"""
    welch_test_table(ref, alt; z = 4.42) -> Vector{NamedTuple}

Apply [`welch_test`](@ref) to every metric of a table.

There is one row per metric, sorted by metric name, each
`merge((; metric), welch_test(ref[metric], alt[metric]; z))`.

# Arguments
- `ref::AbstractDict{String, <:AbstractVector}`: metric name => reference per-seed values.
- `alt::AbstractDict{String, <:AbstractVector}`: metric name => compared per-seed values,
  with the same metric names as `ref`. Throws an `ArgumentError` otherwise.

# Keywords
- `z::Real = 4.42`: the critical value.

# Returns
- `Vector{NamedTuple}`: the rows.

# Examples
```jldoctest
julia> using PottsModels.Analysis

julia> ref = Dict("N" => [1.0, 2.0, 3.0]); alt = Dict("N" => [1.0, 2.0, 4.0]);

julia> only(welch_test_table(ref, alt)).metric
"N"
```

See also [`welch_test`](@ref).
"""
function welch_test_table(
        ref::AbstractDict{String, <:AbstractVector},
        alt::AbstractDict{String, <:AbstractVector}; z::Real = 4.42
    )
    Set(keys(ref)) == Set(keys(alt)) || throw(
        ArgumentError(
            "welch_test_table: `ref` and `alt` have different metrics: " *
                "only in ref $(sort!(collect(setdiff(keys(ref), keys(alt))))), " *
                "only in alt $(sort!(collect(setdiff(keys(alt), keys(ref)))))"
        )
    )
    return [
        merge((; metric), welch_test(ref[metric], alt[metric]; z))
            for metric in sort!(collect(keys(ref)))
    ]
end
