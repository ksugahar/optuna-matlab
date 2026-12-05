/*
Copyright (c) 2005-2025, NumPy Developers.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions are
met:

    * Redistributions of source code must retain the above copyright
       notice, this list of conditions and the following disclaimer.

    * Redistributions in binary form must reproduce the above
       copyright notice, this list of conditions and the following
       disclaimer in the documentation and/or other materials provided
       with the distribution.

    * Neither the name of the NumPy Developers nor the names of any
       contributors may be used to endorse or promote products derived
       from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.

Copyright (c) 2001-2002 Enthought, Inc. 2003, SciPy Developers.
All rights reserved.

Redistribution and use in source and binary forms, with or without
modification, are permitted provided that the following conditions
are met:

1. Redistributions of source code must retain the above copyright
   notice, this list of conditions and the following disclaimer.

2. Redistributions in binary form must reproduce the above
   copyright notice, this list of conditions and the following
   disclaimer in the documentation and/or other materials provided
   with the distribution.

3. Neither the name of the copyright holder nor the names of its
   contributors may be used to endorse or promote products derived
   from this software without specific prior written permission.

THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS
"AS IS" AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT
LIMITED TO, THE IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR
A PARTICULAR PURPOSE ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT
OWNER OR CONTRIBUTORS BE LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL,
SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES (INCLUDING, BUT NOT
LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES; LOSS OF USE,
DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON ANY
THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
(INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE
OF THIS SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
*/
/*
 * Relicensed MIT in May 2019
 *
 * The MIT License
 *
 * PCG Random Number Generation for C.
 *
 * Copyright 2014 Melissa O'Neill <oneill@pcg-random.org>
 *
 * Permission is hereby granted, free of charge, to any person obtaining
 * a copy of this software and associated documentation files (the "Software"),
 * to deal in the Software without restriction, including without limitation
 * the rights to use, copy, modify, merge, publish, distribute, sublicense,
 * and/or sell copies of the Software, and to permit persons to whom the
 * Software is furnished to do so, subject to the following conditions:
 *
 * The above copyright notice and this permission notice shall be included in
 * all copies or substantial portions of the Software.
 *
 * THE SOFTWARE IS PROVIDED "AS IS", WITHOUT WARRANTY OF ANY KIND, EXPRESS OR
 * IMPLIED, INCLUDING BUT NOT LIMITED TO THE WARRANTIES OF MERCHANTABILITY, FITNESS
 * FOR A PARTICULAR PURPOSE AND NONINFRINGEMENT. IN NO EVENT SHALL THE AUTHORS OR
 * COPYRIGHT HOLDERS BE LIABLE FOR ANY CLAIM, DAMAGES OR OTHER LIABILITY, WHETHER
 * IN AN ACTION OF CONTRACT, TORT OR OTHERWISE, ARISING FROM, OUT OF OR IN
 * CONNECTION WITH THE SOFTWARE OR THE USE OR OTHER DEALINGS IN THE SOFTWARE.
*/
#pragma once

#include <array>
#include <bit>
#include <cstddef>
#include <cstdint>
#include <numeric>
#include <utility>
#include <vector>

namespace optuna_qmc {

// NumPy v2.5.2: random/bit_generator.pyx, _pcg64.pyx,
// src/pcg64/pcg64.h, src/distributions/distributions.c, _generator.pyx.
class Generator {
public:
    explicit Generator(std::uint32_t seed) {
        std::array<std::uint32_t, 4> pool{seed, 0, 0, 0};
        std::uint32_t hash = 0x43b0d7e5U;
        const auto hash_mix = [&hash](std::uint32_t value) {
            value ^= hash;
            hash *= 0x931e8875U;
            value *= hash;
            return value ^ (value >> 16);
        };
        for (auto& word : pool)
            word = hash_mix(word);
        for (const auto& source : pool) {
            for (auto& target : pool) {
                if (&source == &target)
                    continue;
                const std::uint32_t mixed =
                    0xca01f9ddU * target - 0x4973f715U * hash_mix(source);
                target = mixed ^ (mixed >> 16);
            }
        }

        std::array<std::uint32_t, 8> words{};
        hash = 0x8b51f9ddU;
        for (std::size_t i = 0; i < words.size(); ++i) {
            std::uint32_t value = pool[i % pool.size()] ^ hash;
            hash *= 0x58f38dedU;
            value *= hash;
            words[i ^ 2U] = value ^ (value >> 16);
        }
        // NumPy assembles adjacent words little-endian, then passes the
        // first uint64 of each pair as the high half. The xor above puts
        // the resulting 128-bit values in low-word-first order.
        for (std::size_t i = 0; i < increment_.size(); ++i) {
            const std::uint32_t carry = i == 0 ? 1U : words[i + 3] >> 31;
            increment_[i] = (words[i + 4] << 1) | carry;
        }
        step();
        std::uint64_t carry = 0;
        for (std::size_t i = 0; i < state_.size(); ++i) {
            const std::uint64_t sum = std::uint64_t(state_[i]) + words[i] + carry;
            state_[i] = static_cast<std::uint32_t>(sum);
            carry = sum >> 32;
        }
        step();
    }

    std::uint32_t binary_integer() { return next32() >> 31; }

    void shuffle(std::vector<std::uint32_t>& values) {
        for (auto i = static_cast<std::uint32_t>(values.size()) - 1; i > 0; --i) {
            const std::uint32_t mask = ~std::uint32_t{0} >> std::countl_zero(i);
            std::uint32_t choice;
            do {
                choice = next32() & mask;
            } while (choice > i);
            std::swap(values[i], values[choice]);
        }
    }

private:
    void step() {
        constexpr std::uint64_t low = 4865540595714422341ULL;
        constexpr std::uint64_t high = 2549297995355413924ULL;
        constexpr std::array<std::uint32_t, 4> multiplier{
            static_cast<std::uint32_t>(low), static_cast<std::uint32_t>(low >> 32),
            static_cast<std::uint32_t>(high), static_cast<std::uint32_t>(high >> 32)};
        auto result = increment_;
        for (std::size_t i = 0; i < state_.size(); ++i) {
            std::uint64_t carry = 0;
            for (std::size_t j = 0; i + j < result.size(); ++j) {
                const std::uint64_t sum = std::uint64_t(state_[i]) * multiplier[j]
                    + result[i + j] + carry;
                result[i + j] = static_cast<std::uint32_t>(sum);
                carry = sum >> 32;
            }
        }
        state_ = result;
    }

    std::uint32_t next32() {
        if (has_cached_) {
            has_cached_ = false;
            return cached_;
        }
        step();
        const std::uint64_t low = (std::uint64_t(state_[1]) << 32) | state_[0];
        const std::uint64_t high = (std::uint64_t(state_[3]) << 32) | state_[2];
        const auto raw = std::rotr(low ^ high, static_cast<int>(high >> 58));
        cached_ = static_cast<std::uint32_t>(raw >> 32);
        has_cached_ = true;
        return static_cast<std::uint32_t>(raw);
    }

    std::array<std::uint32_t, 4> state_{};
    std::array<std::uint32_t, 4> increment_{};
    std::uint32_t cached_ = 0;
    bool has_cached_ = false;
};

inline constexpr unsigned sobol_bits = 30;

// SciPy v1.17.1 stats/_qmc.py: Sobol._scramble, and stats/_sobol.pyx:
// _cscramble. Directions and output use the existing MATLAB column layout.
inline void scramble_sobol(const std::uint32_t* directions, std::size_t dimension,
                           std::uint32_t seed, std::uint32_t* scrambled,
                           std::uint32_t* shifts) {
    Generator rng(seed);
    for (std::size_t dim = 0; dim < dimension; ++dim) {
        shifts[dim] = 0;
        for (unsigned bit = 0; bit < sobol_bits; ++bit)
            shifts[dim] |= rng.binary_integer() << bit;
    }
    for (std::size_t dim = 0; dim < dimension; ++dim) {
        std::array<std::uint32_t, sobol_bits> matrix{};
        for (unsigned row = 0; row < sobol_bits; ++row) {
            const unsigned out_bit = sobol_bits - 1 - row;
            matrix[row] = std::uint32_t{1} << out_bit;
            for (unsigned col = 0; col < sobol_bits; ++col) {
                // NumPy draws a full matrix before taking the lower triangle.
                const auto bit = rng.binary_integer();
                if (col < row)
                    matrix[row] |= bit << (sobol_bits - 1 - col);
            }
        }
        for (unsigned col = 0; col < sobol_bits; ++col) {
            const auto offset = dim + col * dimension;
            const auto input = directions[offset] >> (32 - sobol_bits);
            std::uint32_t result = 0;
            for (unsigned row = 0; row < sobol_bits; ++row)
                result = (result << 1) | (std::popcount(matrix[row] & input) & 1U);
            scrambled[offset] = result;
        }
    }
}

// SciPy v1.17.1 stats/_qmc.py: _van_der_corput_permutations, and
// stats/_qmc_cy.pyx: _cy_van_der_corput_scrambled_loop.
inline void scrambled_halton(const std::uint32_t* bases, std::size_t dimension,
                             const std::uint32_t* ids, std::size_t count,
                             std::uint32_t seed, double* points) {
    Generator rng(seed);
    std::vector<std::uint32_t> indices(count);
    for (std::size_t dim = 0; dim < dimension; ++dim) {
        const auto base = bases[dim];
        const double divisor = static_cast<double>(base);
        const auto last_power = ((std::uint64_t{1} << 54) - 1) / base;
        std::vector<std::uint32_t> permutation(base);
        for (std::size_t row = 0; row < count; ++row)
            indices[row] = ids[row];
        double factor = 1.0 / divisor;
        // Keep every digit for which base^(-digit) is strictly above 2^-54.
        for (std::uint64_t power = 1; power <= last_power; power *= base) {
            std::iota(permutation.begin(), permutation.end(), std::uint32_t{0});
            rng.shuffle(permutation);
            for (std::size_t row = 0; row < count; ++row) {
                // Preserve two separate binary64 operations on both hosts.
                volatile double term = permutation[indices[row] % base] * factor;
                points[row + dim * count] += term;
                indices[row] /= base;
            }
            factor /= divisor;
        }
    }
}

} // namespace optuna_qmc
