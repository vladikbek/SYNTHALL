#include "Convolution.hpp"
#include <cmath>
#include <algorithm>

namespace synth {

void Convolution::Channel::reset() noexcept {
    ring.fill(0);
    tail.fill(0);
    overlap.fill(0);
    acc = {};
    position = cursor = valid = slice = 0;
}

bool Convolution::prepare(std::span<const int16_t> impulse, double rate) {
    if (!std::isfinite(rate) || rate < 1000 || rate > 1536000 || impulse.size() < 2 ||
        impulse.size() > 192000 || impulse.size() % 2)
        return false;
    const int original = int(impulse.size() / 2);
    int samples = std::max(1, int(std::round(original * rate / 48000)));
    if (samples > 524288) return false;
    setup = vDSP_create_fftsetup(order, kFFTRadix2);
    if (!setup) return false;
    const int blocks = (samples + hop - 1) / hop;
    std::array<std::vector<float>, 2> kernels;
    double totalEnergy = 0;
    for (int c = 0; c < 2; ++c) {
        auto& kernel = kernels[c];
        kernel.resize(samples);
        for (int i = 0; i < samples; ++i) {
            double p = i * 48000. / rate;
            int index = std::min(int(p), original - 1);
            float a = impulse[index * 2 + c] / 32768.f;
            float b = index + 1 < original ? impulse[(index + 1) * 2 + c] / 32768.f : 0;
            float value = a + (b - a) * float(p - index);
            kernel[i] = value;
            totalEnergy += value * value;
        }
    }
    if (totalEnergy < 1.e-12) return false;
    float gain = 1.f / float(std::sqrt(.5 * totalEnergy));
    for (int c = 0; c < 2; ++c) {
        auto& channel = channels[c];
        auto& kernel = kernels[c];
        channel.reset();
        channel.ir.resize(blocks - 1);
        channel.history.resize(blocks - 1);
        for (int j = 0; j < std::min(samples, hop); ++j)
            channel.first[hop - 1 - j] = kernel[j] * gain;
        for (int i = 1; i < blocks; ++i) {
            auto& block = channel.ir[i - 1];
            for (int j = 0; j < hop && j + i * hop < samples; ++j)
                block.re[j] = kernel[j + i * hop] * gain / size;
            DSPSplitComplex value{block.re.data(), block.im.data()};
            vDSP_fft_zip(setup, &value, 1, order, kFFTDirection_Forward);
        }
    }
    return true;
}

float Convolution::Channel::process(FFTSetup fft, float input) noexcept {
    ring[position] = ring[position + hop] = input;
    float wet = 0;
    vDSP_dotpr(first.data(), 1, ring.data() + position + 1, 1, &wet, hop);
    wet += tail[position];
    const int capacity = int(ir.size());
    auto accumulate = [&](int which, int age) {
        auto& x = history[which];
        const auto& y = ir[age];
        for (int j = 0; j < size; ++j) {
            acc.re[j] += x.re[j] * y.re[j] - x.im[j] * y.im[j];
            acc.im[j] += x.im[j] * y.re[j] + x.re[j] * y.im[j];
        }
    };
    int past = std::min(valid, capacity - 1);
    int until = (position + 1) * past / hop;
    while (slice < until) {
        int i = cursor - 1 - slice;
        if (i < 0) i += capacity;
        accumulate(i, slice + 1);
        ++slice;
    }
    if (++position == hop) {
        position = 0;
        slice = 0;
        if (capacity) {
            auto& x = history[cursor];
            x = {};
            std::copy_n(ring.data(), hop, x.re.data());
            DSPSplitComplex value{x.re.data(), x.im.data()};
            vDSP_fft_zip(fft, &value, 1, order, kFFTDirection_Forward);
            accumulate(cursor, 0);
            if (++cursor == capacity) cursor = 0;
            valid = std::min(capacity, valid + 1);
            DSPSplitComplex total{acc.re.data(), acc.im.data()};
            vDSP_fft_zip(fft, &total, 1, order, kFFTDirection_Inverse);
            for (int j = 0; j < hop; ++j) {
                tail[j] = overlap[j] + acc.re[j];
                overlap[j] = acc.re[j + hop];
            }
            acc = {};
        }
    }
    return wet;
}
} // namespace synth
