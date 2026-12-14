# The paired 32-bit words (`src/paired_words.jl`): an `Int64` value held as a low word
# (`UInt32`) and a high word (`Int32`), whose atomic sums and key minima need only 32-bit
# atomics. Kernels add signed values into a few slots and take two-pass key minima; the
# results match `Int64` sums and `minimum`. The values carry across the low word's 2³²
# boundary, go negative, and sum beyond 2³¹ in one slot.

@testsetup module CP_paired_words
using Test, CorePotts, Random, KernelAbstractions
using CorePotts: _PairedArray, _sum_zeros, _key_fill, _atomic_add!, _key_min_high!,
    _key_min_low!
include(joinpath(@__DIR__, "..", "..", "..", "test", "shared", "devices.jl"))

@kernel function add_kernel!(acc, @Const(slot), @Const(v))
    i = @index(Global)
    _atomic_add!(acc, (slot[i],), v[i])
end

@kernel function min_high_kernel!(m, @Const(slot), @Const(k))
    i = @index(Global)
    _key_min_high!(m, (slot[i],), k[i])
end

@kernel function min_low_kernel!(m, @Const(slot), @Const(k))
    i = @index(Global)
    _key_min_low!(m, (slot[i],), k[i])
end

"""The `Int64` sums of `v` by slot (`n` slots)."""
function host_sums(slot, v, n)
    s = zeros(Int64, n)
    for (j, x) in zip(slot, v)
        s[j] += x
    end
    return s
end

"""The least key of `k` by slot (`typemax` where a slot gets no key)."""
function host_mins(slot, k, n)
    return [minimum(k[slot .== j]; init = typemax(Int64)) for j in 1:n]
end

"""`v` added into `n` slots on `backend` by one kernel (paired words)."""
function paired_sums(backend, arr, slot, v, n)
    acc = _sum_zeros(backend, Int64, n)
    add_kernel!(backend)(acc, arr(slot), arr(v); ndrange = length(v))
    KernelAbstractions.synchronize(backend)
    return Array(acc)
end

"""The least key of `k` by slot on `backend`: the high-word pass, then the low-word pass
in a second launch. The slots start at `start`."""
function paired_mins(backend, arr, slot, k, n; start = typemax(Int64))
    m = _key_fill(backend, start, n)
    s, kd = arr(slot), arr(k)
    min_high_kernel!(backend)(m, s, kd; ndrange = length(k))
    KernelAbstractions.synchronize(backend)
    min_low_kernel!(backend)(m, s, kd; ndrange = length(k))
    KernelAbstractions.synchronize(backend)
    return Array(m)
end

"""The sum cases: values near 2³², negative values, and many adds into one slot whose
total is beyond 2³¹."""
function sum_cases(rng)
    return [
        "carry across 2³²" => (fill(1, 8), fill(Int64(2)^31 + 7, 8), 1),
        "negatives" => (rand(rng, 1:3, 500), rand(rng, -2^40:(2^20), 500), 3),
        "mixed signs, low-word borrows" => (
            rand(rng, 1:2, 400), rand(rng, (-1, 1, typemax(UInt32) % Int64, -2^33), 400), 2,
        ),
        "many adds, total beyond 2³¹" => (fill(1, 4096), fill(Int64(2)^20 + 3, 4096), 1),
        "random 64-bit" => (rand(rng, 1:5, 1000), rand(rng, -2^50:(2^50), 1000), 5),
    ]
end

"""The minimum cases: keys that differ only in the low word, only in the high word, and
negative keys."""
function min_cases(rng)
    hi = Int64(5) << 32
    return [
        "low word only" => (
            rand(rng, 1:3, 300), hi .+ rand(rng, 0:Int64(typemax(UInt32)), 300), 3,
        ),
        "high word only" => (rand(rng, 1:3, 300), rand(rng, -40:40, 300) .<< 32, 3),
        "negative keys" => (rand(rng, 1:4, 600), rand(rng, -2^45:-1, 600), 4),
        "random 64-bit" => (rand(rng, 1:6, 800), rand(rng, Int64, 800), 6),
        "one high word, near ties" => (
            rand(rng, 1:2, 200), -(Int64(1) << 32) .+ rand(rng, 0:3, 200), 2,
        ),
    ]
end

"""Every sum and minimum case on `backend`, against `Int64` arithmetic."""
function check_paired(backend, arr, rng)
    @testset "sum: $name" for (name, (slot, v, n)) in sum_cases(rng)
        @test paired_sums(backend, arr, slot, v, n) == host_sums(slot, v, n)
    end
    @testset "minimum: $name" for (name, (slot, k, n)) in min_cases(rng)
        @test paired_mins(backend, arr, slot, k, n) == host_mins(slot, k, n)
    end
    return nothing
end

include("shared/export_all.jl")
end

@testitem "paired words: host read, write and copies" setup = [CP_paired_words] tags = [
    :corepotts, :paired_words,
] begin
    v = Int64[0, -1, typemin(Int64), typemax(Int64), Int64(2)^32, -Int64(2)^32 + 5, 7]
    a = _sum_zeros(CorePotts.CPU(), Int64, length(v))
    @test a isa _PairedArray
    copyto!(a, v)
    @test Array(a) == v
    @test [a[i] for i in eachindex(v)] == v
    a[3] = Int32(-9)
    @test a[3] == -9
    fill!(a, -Int64(2)^40)
    @test all(==(-Int64(2)^40), Array(a))
    @test _sum_zeros(CorePotts.CPU(), Int32, 4) isa Vector{Int32}
    @test _key_fill(CorePotts.CPU(), typemax(Int32), 4) == fill(typemax(Int32), 4)
end

@testitem "paired words: sums and minima on the CPU" setup = [CP_paired_words] tags = [
    :corepotts, :paired_words,
] begin
    check_paired(CorePotts.CPU(), copy, Xoshiro(41))
end

@testitem "paired words: sums and minima on the device" setup = [
    CP_paired_words,
] tags = [:corepotts, :paired_words, :gpu, :device, :gpu_only] begin
    using CorePotts: _walk_min_key, _min_slot_empty
    if PottsDevices.on_device()
        check_paired(PottsDevices.device_backend(), PottsDevices.device_array, Xoshiro(42))
        # #252 on the device: one slot from the site walk's empty value gives the key; from
        # the Float64 empty key itself, the low word stays 0
        z = _walk_min_key(Inf)
        k = _walk_min_key(0.1)
        e = _min_slot_empty(z)
        dev = PottsDevices.device_array
        one_slot(start) =
            paired_mins(PottsDevices.device_backend(), dev, [1], [k], 1; start)[1]
        @test one_slot(e) == k
        @test one_slot(z) == (k >> 32) << 32 < k
    else
        @test_skip "device (POTTS_GPU=metal|rocm)"
    end
end

# #252: a slot of the site walk's 64-bit minima starts at `_min_slot_empty(z)`, the high
# word of the empty key `z` and the low word 0xFFFFFFFF, so the two passes give the least
# key. A slot that starts at `z` itself keeps the low word of `z`: 0 for the Float64 empty
# key (the key of Inf), below the low word of most keys.
@testitem "paired words: a minimum slot's empty value (#252)" setup = [
    CP_paired_words,
] tags = [:corepotts, :paired_words] begin
    using CorePotts: _walk_min_key, _min_slot_empty
    z = _walk_min_key(Inf)
    k = _walk_min_key(0.1)
    @test k % UInt32 != 0 && z % UInt32 == 0
    e = _min_slot_empty(z)
    @test e > z && e >> 32 == z >> 32 && e % UInt32 == typemax(UInt32)
    # a key whose low word is all ones is its own slot value; 32-bit keys are unchanged
    @test _min_slot_empty(typemax(Int64)) == typemax(Int64)
    @test _min_slot_empty(_walk_min_key(Inf32)) === _walk_min_key(Inf32)
    one_slot(start) = paired_mins(CorePotts.CPU(), copy, [1], [k], 1; start)[1]
    @test one_slot(e) == k
    # negative control: from the empty key itself, the low word stays 0
    @test one_slot(z) == (k >> 32) << 32 < k
end
