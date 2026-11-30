#include "optuna_kernels.hpp"
#include <algorithm>
#include <cfloat>
#include <climits>
#include <cmath>
#include <limits>
#include <stdexcept>
#include <omp.h>

namespace optuna_kernels {
namespace {
Statistics stats;
std::size_t product(std::size_t a, std::size_t b) {
    if (b && a > std::numeric_limits<std::size_t>::max() / b)
        throw std::overflow_error("Optuna kernel size overflow");
    return a * b;
}
std::size_t sum(std::size_t a, std::size_t b) {
    if (a > std::numeric_limits<std::size_t>::max() - b)
        throw std::overflow_error("Optuna kernel size overflow");
    return a + b;
}
// Offsets into one packed value array per mixture dimension.
struct Descriptor {
    std::size_t weights, mu, sigma, probabilities, kernels, choices;
    double low, high, step;
    bool categorical, log_scale;
    std::size_t denominator = static_cast<std::size_t>(-1);
    std::size_t log_sigma = static_cast<std::size_t>(-1);
};
struct Packed {
    std::vector<Descriptor> estimators;
    std::vector<double> values;
    std::size_t normalization_count = 0;
    std::size_t append(const std::vector<double>* value) {
        const auto offset = values.size();
        if (value) values.insert(values.end(), value->begin(), value->end());
        return offset;
    }
    explicit Packed(const std::vector<Estimator>& source) {
        if (source.empty()) throw std::invalid_argument("Optuna kernels require estimators");
        const auto kernels = source.front().weights->size();
        estimators.resize(source.size());
        for (std::size_t d = 0; d < source.size(); ++d) {
            const auto& e = source[d]; auto& descriptor = estimators[d];
            if (!kernels || e.weights->size() != kernels)
                throw std::invalid_argument("Optuna mixture sizes disagree");
            descriptor.weights = append(e.weights); descriptor.mu = append(e.mu);
            descriptor.sigma = append(e.sigma); descriptor.probabilities = append(e.probabilities);
            descriptor.kernels = kernels; descriptor.choices = e.choices;
            descriptor.low = e.low; descriptor.high = e.high; descriptor.step = e.step;
            descriptor.categorical = e.categorical; descriptor.log_scale = e.log_scale;
            if (!e.categorical) {
                descriptor.denominator = normalization_count;
                normalization_count = sum(normalization_count, kernels);
                descriptor.log_sigma = normalization_count;
                normalization_count = sum(normalization_count, kernels);
            }
        }
    }
};
double log_mass(double lower, double upper) {
    constexpr double inv = 0.70710678118654752440;
    double mass;
    if (upper <= 0.0) mass = 0.5 * (std::erfc(-upper * inv) - std::erfc(-lower * inv));
    else if (lower >= 0.0) mass = 0.5 * (std::erfc(lower * inv) - std::erfc(upper * inv));
    else mass = 0.5 * (std::erf(upper * inv) - std::erf(lower * inv));
    return std::log(std::fmax(mass, DBL_MIN));
}
double component(const Descriptor& e, const double* data, double sample,
                 std::size_t kernel, const double* normalization) {
    if (e.categorical) {
        const auto choice = static_cast<std::size_t>(sample) - 1;
        return std::log(std::fmax(data[e.probabilities + kernel * e.choices + choice], DBL_MIN));
    }
    const double mu = data[e.mu + kernel], sigma = data[e.sigma + kernel];
    const double denominator = normalization[e.denominator + kernel];
    if (std::isfinite(e.step)) {
        double lo = sample - 0.5 * e.step, hi = sample + 0.5 * e.step;
        if (e.log_scale) { lo = std::log(lo); hi = std::log(hi); }
        return log_mass((lo - mu) / sigma, (hi - mu) / sigma) - denominator;
    }
    const double x = e.log_scale ? std::log(sample) : sample;
    const double z = (x - mu) / sigma;
    return -0.5 * z * z - 0.91893853320467274178 -
        normalization[e.log_sigma + kernel] - denominator;
}
// Parallelize candidates only. Ordered per-candidate summation and
// first-maximum selection preserve the pinned upstream oracle behaviour.
std::vector<double> host_pdf(const std::vector<double>& samples,
                             const std::vector<Estimator>& estimators) {
    Packed packed(estimators);
    std::vector<double> normalization(packed.normalization_count);
    for (std::size_t d = 0; d < estimators.size(); ++d) {
        const auto& e = packed.estimators[d];
        if (e.categorical) continue;
        const auto* cached = estimators[d].denominator;
        const bool reuse = cached && cached->size() == e.kernels;
        for (std::size_t k = 0; k < e.kernels; ++k) {
            const double mu = packed.values[e.mu + k], sigma = packed.values[e.sigma + k];
            normalization[e.denominator + k] = reuse ? (*cached)[k] :
                log_mass((e.low - mu) / sigma, (e.high - mu) / sigma);
            normalization[e.log_sigma + k] = std::log(sigma);
        }
        if (reuse) stats.cpu_cached_normalizer_values += e.kernels;
    }
    ++stats.cpu_preparation_calls;
    if (samples.size() % estimators.size())
        throw std::invalid_argument("Optuna CPU sample shape");
    const auto count = samples.size() / estimators.size();
    const auto kernels = packed.estimators.front().kernels;
    if (count > static_cast<std::size_t>(LLONG_MAX))
        throw std::overflow_error("Optuna CPU loop size overflow");
    const auto component_count = product(count, kernels);
    const auto work = product(component_count, estimators.size());
    std::vector<double> terms(component_count), result(count);
    // Default TPE has only 24 candidates but can have thousands of components.
    // Keep short densities serial and bound the team by independent rows.
    const int threads = static_cast<int>(std::min<std::size_t>(count, omp_get_max_threads()));
    const bool parallel = threads > 1 && (count >= 256 || work >= 16384);
    int used_threads = 1;
    #pragma omp parallel if(parallel) num_threads(threads > 0 ? threads : 1)
    {
    #pragma omp single
    used_threads = omp_get_num_threads();
    #pragma omp for schedule(static)
    for (long long row = 0; row < static_cast<long long>(count); ++row) {
        double* values = terms.data() + static_cast<std::size_t>(row) * kernels;
        double maximum = -INFINITY;
        for (std::size_t k = 0; k < kernels; ++k) {
            double value = std::log(packed.values[packed.estimators[0].weights + k]);
            for (std::size_t d = 0; d < estimators.size(); ++d)
                value += component(packed.estimators[d], packed.values.data(),
                                   samples[row * estimators.size() + d], k, normalization.data());
            values[k] = value;
            maximum = std::fmax(maximum, value);
        }
        double total = 0.0;
        for (std::size_t k = 0; k < kernels; ++k)
            total += std::exp(values[k] - maximum);
        result[row] = maximum + std::log(total);
    }
    }
    for (double value : result)
        if (!std::isfinite(value)) throw std::runtime_error("Optuna CPU density is nonfinite");
    ++stats.cpu_density_calls;
    if (used_threads > 1) ++stats.cpu_parallel_density_calls;
    stats.cpu_max_density_threads = std::max(stats.cpu_max_density_threads, used_threads);
    stats.cpu_last_density_threads = used_threads;
    return result;
}
}
std::vector<double> log_pdf(const std::vector<double>& samples,
                            const std::vector<Estimator>& estimators) {
    return host_pdf(samples, estimators);
}
std::size_t best(const std::vector<double>& candidates,
                 const std::vector<Estimator>& below, const std::vector<Estimator>& above) {
    if (below.empty() || below.size() != above.size() || candidates.empty() || candidates.size() % below.size())
        throw std::invalid_argument("Optuna CPU candidate shape");
    const auto lower = host_pdf(candidates, below), upper = host_pdf(candidates, above);
    std::size_t result = 0;
    double maximum = -INFINITY;
    for (std::size_t row = 0; row < lower.size(); ++row) {
        const double acquisition = lower[row] - upper[row];
        if (!std::isfinite(acquisition))
            throw std::runtime_error("Optuna CPU candidate acquisition is nonfinite");
        if (acquisition > maximum) { maximum = acquisition; result = row; }
    }
    ++stats.cpu_selection_calls;
    return result;
}
Statistics statistics() { return stats; }
}
