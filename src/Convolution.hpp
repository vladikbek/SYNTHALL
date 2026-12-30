#pragma once
#include <Accelerate/Accelerate.h>
#include <array>
#include <span>
#include <vector>
#include <cstdint>

namespace synth {
// The first 128 samples are a direct FIR. All later partitions are
// scheduled one block ahead, distributed across input samples.
class Convolution {
    static constexpr int order = 8, size = 1 << order, hop = size / 2;
    struct Spectrum {
        std::array<float, size> re{}, im{};
    };
    struct Channel {
        std::array<float, hop> first{}, tail{}, overlap{};
        std::array<float, hop * 2> ring{};
        Spectrum acc;
        std::vector<Spectrum> ir, history;
        int cursor = 0, valid = 0, slice = 0;
        int position = 0;
        float process(FFTSetup fft, float input) noexcept;
        void reset() noexcept;
    };
    FFTSetup setup = nullptr;
    std::array<Channel, 2> channels{};

  public:
    Convolution() = default;
    Convolution(const Convolution&) = delete;
    Convolution& operator=(const Convolution&) = delete;
    ~Convolution() {
        if (setup) vDSP_destroy_fftsetup(setup);
    }
    bool prepare(std::span<const int16_t> impulse, double rate);
    void reset() noexcept {
        for (auto& channel : channels)
            channel.reset();
    }
    float process(int channel, float value) noexcept { return channels[channel].process(setup, value); }
};
} // namespace synth
