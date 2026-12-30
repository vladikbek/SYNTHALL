// Offline only. Fit freely tuned oscillators by matching pursuit, then
// model the remaining short detail with localized sine components.
#include "Spectral.hpp"
#include <Accelerate/Accelerate.h>
#include <algorithm>
#include <bit>
#include <cmath>
#include <cstring>
#include <numbers>
#include <zlib.h>

namespace synth {
namespace {
constexpr double pi = std::numbers::pi;
static_assert(std::endian::native == std::endian::little);

template <class T> void put(std::vector<uint8_t>& dest, T value) {
    size_t n = dest.size();
    dest.resize(n + sizeof(T));
    memcpy(dest.data() + n, &value, sizeof(T));
}
using Buffer = std::vector<float>;
struct Fourier {
    int order, size;
    FFTSetup setup;
    Buffer re, im;
    explicit Fourier(int n)
        : order(std::countr_zero(unsigned(n))), size(n), setup(vDSP_create_fftsetup(order, kFFTRadix2)),
          re(size), im(size) {}
    ~Fourier() {
        if (setup) vDSP_destroy_fftsetup(setup);
    }
    void analyze(const Buffer& x, const Buffer& window) {
        std::fill(re.begin(), re.end(), 0);
        std::fill(im.begin(), im.end(), 0);
        int mid = int(x.size()) / 2;
        for (int j = 0; j < int(x.size()); ++j)
            re[(j + size - mid) % size] = x[j] * window[j];
        DSPSplitComplex spectrum{re.data(), im.data()};
        vDSP_fft_zip(setup, &spectrum, 1, order, kFFTDirection_Forward);
    }
};

using Params = std::vector<Mode>;

// Shared frequency, independent stereo coefficients. Fit cosine and sine
// jointly so a partial period also represents a curved bass attack.
struct Pursuit {
    int n, channels, rate;
    Fourier fft;
    std::array<Buffer, 2> input;
    Buffer win, power, cosine, sine;
    Pursuit(int size, int ch, int sr)
        : n(size), channels(ch), rate(sr), fft(n * 2), input{Buffer(n), Buffer(n)}, win(n), power(n + 1),
          cosine(n), sine(n) {
        for (int j = 0; j < n; ++j)
            win[j] = float(.5 - .5 * std::cos(2 * pi * (j + .5) / n));
    }
    void fit(std::span<const float> x, int center, Params& modes, Buffer& generated, int budget,
             double floor) {
        const int count = int(x.size() / channels);
        double norm = 0;
        for (int j = 0; j < n; ++j) {
            int pos = center + j - n / 2;
            for (int c = 0; c < channels; ++c) {
                float value = pos >= 0 && pos < count ? x[pos * channels + c] : 0;
                input[c][j] = value;
                norm += win[j] * value * value;
            }
        }
        if (norm < floor * n) return;
        int lower = std::max(2, int(19. * fft.size / rate));
        double minPeak = std::max(norm * .0007 * n, floor * n * n);
        for (int step = 0; step < budget; ++step) {
            std::fill(power.begin(), power.end(), 0);
            for (int c = 0; c < channels; ++c) {
                fft.analyze(input[c], win);
                for (int k = lower - 1; k <= n; ++k)
                    power[k] += fft.re[k] * fft.re[k] + fft.im[k] * fft.im[k];
            }
            int k = int(std::max_element(power.begin() + lower, power.end() - 1) - power.begin());
            if (power[k] < minPeak) break;
            double before = std::log(power[k - 1] + 1.e-28), here = std::log(power[k] + 1.e-28),
                   after = std::log(power[k + 1] + 1.e-28);
            double offset = std::clamp(.5 * (before - after) / (before + after - 2 * here - 1.e-20), -.5, .5);
            float hz = float((k + offset) * rate / fft.size);
            double omega = 2 * pi * hz / rate, dc = std::cos(omega), ds = std::sin(omega);
            double a = std::cos(omega * (-n / 2)), b = std::sin(omega * (-n / 2));
            double xx = 0, xy = 0, yy = 0, lx = 0, ly = 0, rx = 0, ry = 0;
            for (int j = 0; j < n; ++j) {
                cosine[j] = float(a);
                sine[j] = float(b);
                double wa = win[j] * a, wb = win[j] * b;
                xx += wa * a;
                xy += wa * b;
                yy += wb * b;
                lx += wa * input[0][j];
                ly += wb * input[0][j];
                if (channels == 2) {
                    rx += wa * input[1][j];
                    ry += wb * input[1][j];
                }
                double next = dc * a - ds * b;
                b = ds * a + dc * b;
                a = next;
            }
            double den = xx * yy - xy * xy;
            if (den < 1.e-8) break;
            auto first = [&](double x, double y) { return float((x * yy - y * xy) / den); };
            auto second = [&](double x, double y) { return float((y * xx - x * xy) / den); };
            Mode m{hz, hz, first(lx, ly), second(lx, ly), first(rx, ry), second(rx, ry)};
            if (channels == 1) {
                m.realR = m.realL;
                m.imagR = m.imagL;
            }
            modes.push_back(m);
            for (int j = 0; j < n; ++j) {
                input[0][j] -= cosine[j] * m.realL + sine[j] * m.imagL;
                if (channels == 2) input[1][j] -= cosine[j] * m.realR + sine[j] * m.imagR;
            }
        }
        for (int j = 0; j < n; ++j) {
            int pos = center + j - n / 2;
            if (pos < 0 || pos >= count) continue;
            for (int c = 0; c < channels; ++c) {
                int p = pos * channels + c;
                generated[p] += win[j] * (x[p] - input[c][j]);
            }
        }
    }
};

void writeFrame(std::vector<uint8_t>& dest, const Params& modes, int ch, bool detail) {
    put(dest, uint16_t(modes.size()));
    float peak = 1.e-12f;
    for (const auto& m : modes)
        peak = std::max({peak, std::abs(m.realL), std::abs(m.imagL), std::abs(m.realR), std::abs(m.imagR)});
    float scale = peak / 32760;
    put(dest, scale);
    auto write = [&](float a) { put(dest, int16_t(std::lround(a / scale))); };
    for (auto& m : modes) {
        if (detail)
            put(dest, uint8_t(m.frequency));
        else
            put(dest, m.frequency);
        write(m.realL);
        write(m.imagL);
        if (ch == 2) {
            write(m.realR);
            write(m.imagR);
        }
    }
}
} // namespace

std::vector<uint8_t> SpectralBank::analyze(std::span<const float> input, int ch, int rate) {
    if ((rate != sourceRate && rate != 44100) || (ch != 1 && ch != 2) || input.size() % ch ||
        input.size() / ch > size_t(8 * rate) || input.size() / ch < size_t(rate / 40))
        return {};
    const int frames = int(input.size() / ch);
    int onset = 0;
    float peak = 1.e-9;
    for (float x : input) {
        if (!std::isfinite(x) || std::abs(x) > 4) return {};
        peak = std::max(peak, std::abs(x));
    }
    while (onset < frames &&
           std::max(std::abs(input[onset * ch]), std::abs(input[onset * ch + ch - 1])) < peak * .003)
        ++onset;
    if (onset >= frames) return {};
    std::vector<uint8_t> data;
    data.reserve(input.size() * 2);
    Buffer residual(input.begin(), input.end()), model(input.size());
    // Long windows find ringing partials. A shorter pass on the residual
    // tracks pitch changes and attacks missed by the first fit.
    for (int index = 0; index < 2; ++index) {
        int size = modeSpans[index], hop = size / 2;
        Pursuit analyzer(size, ch, rate);
        if (!analyzer.fft.setup) return {};
        std::fill(model.begin(), model.end(), 0);
        for (int center = 0; center < frames + hop; center += hop) {
            Params partials;
            analyzer.fit(residual, center, partials, model, index == 0 ? 22 : 16, peak * peak * 1.e-11);
            writeFrame(data, partials, ch, false);
        }
        for (size_t j = 0; j < residual.size(); ++j)
            residual[j] -= model[j];
    }
    // Capture non-periodic detail separately from the steady tones. Each
    // component is a short oscillator with a half-sine amplitude envelope.
    constexpr int size = modeSpans[2], hop = size / 2;
    Fourier fft(size);
    if (!fft.setup) return {};
    Buffer win(size), slice(size);
    for (int j = 0; j < size; ++j)
        win[j] = float(std::sin(pi * (j + .5) / size));
    for (int center = 0; center < frames + hop; center += hop) {
        Params detail(hop + 1);
        for (int c = 0; c < ch; ++c) {
            for (int j = 0; j < size; ++j) {
                int i = center + j - hop;
                slice[j] = i >= 0 && i < frames ? residual[i * ch + c] : 0;
            }
            fft.analyze(slice, win);
            for (int k = 0; k <= hop; ++k) {
                auto& m = detail[k];
                float normalization = k == 0 || k == hop ? 1.f / size : 2.f / size;
                m.frequency = float(k);
                if (!c) {
                    m.realL = fft.re[k] * normalization;
                    m.imagL = -fft.im[k] * normalization;
                    if (ch == 1) {
                        m.realR = m.realL;
                        m.imagR = m.imagL;
                    }
                } else {
                    m.realR = fft.re[k] * normalization;
                    m.imagR = -fft.im[k] * normalization;
                }
            }
        }
        float threshold = peak * peak * 1.5e-13f;
        std::erase_if(detail, [threshold](const auto& m) {
            return m.realL * m.realL + m.realR * m.realR + m.imagL * m.imagL + m.imagR * m.imagR < threshold;
        });
        writeFrame(data, detail, ch, true);
    }
    std::vector<uint8_t> out;
    put(out, modeFormat);
    put(out, uint32_t(frames));
    put(out, uint32_t(rate));
    put(out, uint32_t(ch));
    put(out, uint32_t(onset));
    put(out, uint32_t(data.size()));
    put(out, 1.f / std::max(1.f, peak));
    float other = 1;
    for (float a : resample(input, ch, rate, rate == 44100 ? 48000 : 44100))
        other = std::max(other, std::abs(a));
    put(out, 1.f / other);
    uLongf length = compressBound(data.size());
    out.resize(32 + length);
    if (compress2(out.data() + 32, &length, data.data(), data.size(), Z_BEST_SPEED) != Z_OK) return {};
    out.resize(32 + length);
    return out;
}
} // namespace synth
