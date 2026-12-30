#pragma once
#include "Modes.hpp"

namespace synth {
std::vector<float> resample(std::span<const float> data, int channels, int from, int to);
struct SoundStats {
    std::array<double, 6> bands{};
    std::array<double, 12> envelope{};
    std::array<double, 8> left{}, right{}, width{}, pan{}, phase{}, coherence{};
    double lufs = -120, momentary = -120, truePeak = -120;
    double midDb = 0, correlation = 0, balance = 0;
    double peak{}, active{}, crest{}, side{}, attackMs{}, tailMs{}, ringDb{}, flatness{}, centroid{};
};
SoundStats measure(std::span<const float> interleaved, int channels, int offFrame = -1);
// Audition copy only. Frequency translates a band into the midrange while
// preserving exact onset times, for transducers with limited bandwidth.
std::vector<int16_t> translate(std::span<const float> interleaved, int channels, float lo, float hi,
                               float shift);
} // namespace synth
