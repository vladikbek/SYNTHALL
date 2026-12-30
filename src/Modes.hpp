#pragma once
#include <array>
#include <cstdint>
#include <span>
#include <vector>

namespace synth {
constexpr int sourceRate = 48000;
constexpr int maxSourceFrames = sourceRate * 8;
constexpr int parts = 5;
constexpr int modeBlock = 16;
constexpr uint32_t modeFormat = 0x324d4153; // SAM2
constexpr std::array<int, 3> modeSpans{4096, 1024, 256};

struct Mode {
    float frequency = 0, center = 0;
    // Cosine and sine gains of the two channels, relative to the
    // envelope center. No waveform or playback cursor.
    float realL = 0, imagL = 0, realR = 0, imagR = 0;
    int group = 0;
    float restingHz = 0, loss = 0;
};
struct ModeFrame {
    std::vector<Mode> oscillators;
};
struct alignas(64) ModeOutput {
    float signal[parts * 2][modeBlock]{};
    float sustain[parts * 2][modeBlock]{};
    float crossfade[modeBlock]{};
};

// A pitch/velocity response surface specified by Python. Each entry
// describes a time-varying partial, independent of the recorded bank.
struct Material {
    struct Tone {
        float ratio, phase, spread, left, right;
        int band;
    };
    int count = 0;
    float decay = 1, spread = 1, stiffness = 1;
    std::vector<float> response;
    std::vector<float> forcePoints, timePoints;
    struct Blend {
        int lower;
        float weight;
    };
    std::array<Blend, 128> keyBlend{};
    std::array<std::vector<Tone>, 128> keys;
    bool prepare(std::span<const uint8_t> data);
    void synthesize(ModeOutput& out, int count, float rate, int key, double seconds, double cycles, double hz,
                    float force, float variation) const noexcept;
};
struct SpectralBank {
    // Linked into the offline helper only.
    static std::vector<uint8_t> analyze(std::span<const float> interleaved, int channels,
                                        int rate = sourceRate);
    bool prepare(std::span<const uint8_t> archive, float pitch);
    void synthesize(ModeOutput& out, int count, float rate, uint64_t clock, uint64_t release,
                    double bendSeconds, double delta) const noexcept;
    float amplitude(float frequency, float position) const noexcept;
    std::array<std::vector<ModeFrame>, modeSpans.size()> layers;
    std::vector<Mode> resonances;
    int frames = 0, channels = 0, sampleRate = sourceRate, onset = 0;
    float nativeGain = 1, convertedGain = 1;
    double transition = 0, fade = 1;
    double sustainCenter = 0;
    uint32_t oscillatorCount = 0;
};
} // namespace synth
