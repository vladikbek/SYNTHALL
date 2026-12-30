#pragma once
// Analysis routines for the designer process. No code in the VST callback.
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <cmath>
#include <numbers>
#include <span>
#include <vector>

namespace synth::lab {
constexpr double tau = 2 * std::numbers::pi;
constexpr double rate = 48000;

// Return either the phase in radians or the one-sided amplitude in dBFS.
// The phase origin is the first frame of the selected window.
inline std::vector<float> bins(std::span<const float> signal, int n, int first, bool angle) {
    std::vector<float> re(n), im(n);
    for (int i = 0; i < n && i + first < int(signal.size()); ++i)
        re[i] = signal[i + first] * float(.5 - .5 * std::cos(tau * i / n));
    int order = int(std::log2(n));
    FFTSetup setup = vDSP_create_fftsetup(order, kFFTRadix2);
    if (!setup) return {};
    DSPSplitComplex z{re.data(), im.data()};
    vDSP_fft_zip(setup, &z, 1, order, kFFTDirection_Forward);
    vDSP_destroy_fftsetup(setup);
    re.resize(n / 2);
    for (int i = 0; i < n / 2; ++i) {
        if (angle)
            re[i] = std::atan2(im[i], re[i]);
        else {
            float linear = std::hypot(re[i], im[i]) * ((i ? 4.f : 2.f) / n);
            re[i] = 20 * std::log10(std::max(1.e-7f, linear));
        }
    }
    return re;
}

// Project a channel onto an arbitrary frequency, without rounding to an FFT
// bin. Keep a common phase origin across windows, including the padded edges.
inline std::vector<float> track(std::span<const float> signal, double hz, int n, int hop, bool angle) {
    double omega = tau * hz / rate;
    std::vector<float> cosine(n), sine(n);
    for (int i = 0; i < n; ++i) {
        double phase = omega * (i - n / 2);
        double weight = 2. * (1. - std::cos(tau * i / n)) / n;
        cosine[i] = float(weight * std::cos(phase));
        sine[i] = float(-weight * std::sin(phase));
    }
    std::vector<float> out;
    out.reserve((signal.size() + hop - 1) / hop);
    for (int frame = 0; frame < int(signal.size()); frame += hop) {
        int start = frame - n / 2;
        int offset = std::max(0, -start);
        int count = std::min(n, int(signal.size()) - start) - offset;
        const float* x = signal.data() + (start + offset);
        float re = 0, im = 0;
        vDSP_dotpr(x, 1, cosine.data() + offset, 1, &re, count);
        vDSP_dotpr(x, 1, sine.data() + offset, 1, &im, count);
        double phi = std::remainder(std::atan2(double(im), double(re)) - frame * omega, tau);
        out.push_back(angle ? float(phi) : std::hypot(re, im));
    }
    return out;
}
} // namespace synth::lab
