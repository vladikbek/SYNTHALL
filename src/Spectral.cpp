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
constexpr int order = 11, N = 1 << order, hop = N / 2, bins = hop + 1;
constexpr double pi = std::numbers::pi;

struct Transform {
    FFTSetup setup = vDSP_create_fftsetup(order, kFFTRadix2);
    std::array<float, N> re{}, im{}, window{};
    Transform() {
        for (int i = 0; i < N; ++i)
            window[i] = float(std::sin(pi * (i + .5) / N));
    }
    ~Transform() {
        if (setup) vDSP_destroy_fftsetup(setup);
    }
    void apply(FFTDirection direction) {
        DSPSplitComplex split{re.data(), im.data()};
        vDSP_fft_zip(setup, &split, 1, order, direction);
    }
    void load(std::span<const float> input, int start, int channels, int channel) {
        int n = int(input.size() / channels);
        for (int i = 0; i < N; ++i) {
            int f = start + i;
            float x = f >= 0 && f < n ? input[f * channels + channel] : 0;
            re[i] = std::isfinite(x) ? window[i] * std::clamp(x, -4.f, 4.f) : 0;
        }
        im.fill(0);
        apply(kFFTDirection_Forward);
    }
    void inverse() {
        for (int i = 1; i < hop; ++i) {
            re[N - i] = re[i];
            im[N - i] = -im[i];
        }
        im[0] = im[hop] = 0;
        apply(kFFTDirection_Inverse);
    }
};

float amplitude(float r, float i) {
    return std::max(std::abs(r), std::abs(i));
}
double db(double power) {
    return 10 * std::log10(std::max(1.e-12, power));
}
constexpr std::array<int, 7> edges = {24, 66, 160, 1000, 5000, 12000, 20000};

// Offline rate conversion for aligned original and candidate comparisons.
constexpr int phases = 512, taps = 48, filters = 24;
struct Kernels {
    float tapsFor[filters][phases + 1][taps]{};
    Kernels() {
        for (int b = 0; b < filters; ++b)
            for (int p = 0; p <= phases; ++p) {
                double cut = std::pow(2., -.125 * b), sum = 0;
                auto& kernel = tapsFor[b][p];
                for (int i = 0; i < taps; ++i) {
                    double x = i - (taps / 2 - 1) - double(p) / phases;
                    double s = x == 0 ? cut : std::sin(pi * x * cut) / (pi * x);
                    double w = .42 + .5 * std::cos(2 * pi * x / taps) + .08 * std::cos(4 * pi * x / taps);
                    sum += (kernel[i] = float(s * w));
                }
                for (float& a : kernel)
                    a /= float(sum);
            }
    }
};
const Kernels& kernels() {
    static const Kernels data;
    return data;
}
} // namespace

std::vector<float> resample(std::span<const float> data, int channels, int from, int to) {
    if (from == to) return {data.begin(), data.end()};
    int frames = int(data.size() / channels);
    int n = int(std::round(double(frames) * to / from));
    double step = double(from) / to;
    std::vector<float> result(n * channels);
    int filter = step <= 1 ? 0 : std::min(filters - 1, int(std::ceil(std::log2(step) * 8)));
    for (int i = 0; i < n; ++i) {
        double t = i * step;
        int j = int(t);
        int phase = std::clamp(int((t - j) * phases), 0, phases - 1);
        float fraction = float((t - j) * phases - phase);
        auto weights = kernels().tapsFor[filter][phase];
        auto next = kernels().tapsFor[filter][phase + 1];
        for (int l = 0; l < taps; ++l) {
            int frame = j + l - (taps / 2 - 1);
            if (frame < 0 || frame >= frames) continue;
            for (int c = 0; c < channels; ++c)
                result[i * channels + c] +=
                    data[frame * channels + c] * (weights[l] + fraction * (next[l] - weights[l]));
        }
    }
    return result;
}

namespace {
// ITU-R BS.1770-5, Annex 1. All analysis input is at 48 kHz.
// Keep playback stereo, including for a mono file mapped to both outputs.
struct KWeight {
    struct Section {
        double b0, b1, b2, a1, a2, z1 = 0, z2 = 0;
        double tick(double x) {
            double y = b0 * x + z1;
            z1 = b1 * x - a1 * y + z2;
            z2 = b2 * x - a2 * y;
            return y;
        }
    };
    Section pre{1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, .73248077421585};
    Section rlb{1, -2, 1, -1.99004745483398, .99007225036621};
    double energy(double x) {
        auto y = rlb.tick(pre.tick(x));
        return y * y;
    }
};

void levels(SoundStats& stats, std::span<const float> data, int ch) {
    int n = int(data.size() / ch);
    constexpr int hop = sourceRate / 10;
    constexpr int block = 4 * hop;
    KWeight left, right;
    std::vector<double> sums(std::max(n, block) + 1, 0.);
    for (int i = 0; i < std::max(n, block); ++i) {
        auto l = i < n ? data[ch * i] : 0;
        auto r = i < n ? data[ch * i + ch - 1] : 0;
        sums[i + 1] = sums[i] + left.energy(l) + right.energy(r);
    }
    std::vector<double> blocks;
    double initial = 0, top = 0;
    for (int t = block; t <= std::max(n, block); t += hop) {
        double e = (sums[t] - sums[t - block]) / block;
        top = std::max(top, e);
        if (db(e) - .691 > -70) {
            blocks.push_back(e);
            initial += e;
        }
    }
    stats.momentary = db(top) - .691;
    stats.lufs = -120;
    if (!blocks.empty()) {
        double threshold = .1 * initial / blocks.size();
        double total = 0;
        int count = 0;
        for (double e : blocks)
            if (e > threshold) {
                total += e;
                count++;
            }
        if (count) stats.lufs = db(total / count) - .691;
    }
    // The sample-rate-independent analysis path uses band-limited
    // four-phase interpolation, including the original sample phase.
    float maximum = 0;
    const auto& h = kernels().tapsFor[0];
    for (int c = 0; c < ch; ++c) {
        std::vector<float> padded(n + 2 * taps);
        for (int i = 0; i < n; ++i)
            padded[i + taps] = data[i * ch + c];
        for (int i = -taps / 2; i < n + taps / 2; ++i) {
            maximum = std::max(maximum, std::abs(padded[i + taps]));
            const float* x = padded.data() + i + taps / 2 + 1;
            for (int j = 1; j < 4; ++j) {
                float y = 0;
                vDSP_dotpr(x, 1, h[phases * j / 4], 1, &y, taps);
                maximum = std::max(maximum, std::abs(y));
            }
        }
    }
    stats.truePeak = db(double(maximum) * maximum);
}
} // namespace

SoundStats measure(std::span<const float> x, int ch, int off) {
    SoundStats result{};
    if ((ch != 1 && ch != 2) || x.size() < 2) return result;
    int frames = int(x.size() / ch);
    double energy = 1.e-18, side = 0, mid = 0, highest = 0, left = 0, right = 0, cross = 0;
    std::array<double, 8> panLeft{}, panRight{};
    int peakFrame = 0;
    constexpr int block = 240;
    std::vector<double> power((frames + block - 1) / block);
    for (int i = 0; i < frames; ++i) {
        float l = x[i * ch], r = ch == 2 ? x[i * 2 + 1] : l;
        result.peak = std::max({result.peak, double(std::abs(l)), double(std::abs(r))});
        double e = (double(l) * l + double(r) * r) * .5;
        power[i / block] += e / block;
        energy += e;
        side += (double(l) - r) * (double(l) - r) * .25;
        mid += (double(l) + r) * (double(l) + r) * .25;
        left += l * l;
        right += r * r;
        cross += l * r;
        panLeft[i * 8 / frames] += l * l;
        panRight[i * 8 / frames] += r * r;
    }
    for (int i = 0; i < int(power.size()); ++i)
        if (power[i] > highest) {
            highest = power[i];
            peakFrame = i;
        }
    int active = 0, last = 0;
    double mean = 0;
    for (int i = 0; i < int(power.size()); ++i) {
        if (power[i] > highest * .001) {
            mean += power[i];
            ++active;
        }
        if (power[i] > highest * .0001) last = i;
    }
    result.active = db(mean / std::max(1, active));
    result.peak = db(result.peak * result.peak);
    result.crest = result.peak - result.active;
    result.side = db(side / energy);
    result.midDb = db(mid / energy);
    result.correlation = std::clamp(cross / std::max(1.e-18, std::sqrt(left * right)), -1., 1.);
    result.balance = db(right / frames) - db(left / frames);
    for (int i = 0; i < 8; ++i)
        result.pan[i] = db(panRight[i] / frames) - db(panLeft[i] / frames);
    result.attackMs = 5 * peakFrame;
    result.tailMs = std::max(0., 5. * (last + 1) - std::max(0, off) * 1000. / sourceRate);
    constexpr int ms[] = {0, 5, 10, 20, 35, 55, 85, 125, 200, 300, 500, 1000, 8500};
    for (int i = 0; i < 12; ++i) {
        int n = 0;
        double total = 0;
        for (int j = ms[i] / 5; j < std::min(int(power.size()), ms[i + 1] / 5); ++j) {
            total += power[j];
            ++n;
        }
        result.envelope[i] = db(total / std::max(1, n));
    }
    Transform fft;
    if (!fft.setup) return result;
    std::array<double, bins> spectrum{};
    constexpr int cuts[] = {24, 66, 160, 1000, 2000, 5000, 12000, 16000, 20000};
    std::array<double, 8> real{}, imag{};
    double all = 1.e-20;
    for (int i = -hop; i < frames; i += hop) {
        fft.load(x, i, ch, 0);
        auto l = fft.re, m = fft.im;
        if (ch == 2) fft.load(x, i, ch, 1);
        int band = 0;
        for (int k = 1; k < bins; ++k) {
            double L = l[k] * l[k] + m[k] * m[k], R = fft.re[k] * fft.re[k] + fft.im[k] * fft.im[k];
            double u = l[k] - fft.re[k], v = m[k] - fft.im[k];
            spectrum[k] += L + R;
            all += (L + R) * .5;
            float hz = float(k) * sourceRate / N;
            while (band < 8 && hz >= cuts[band + 1])
                ++band;
            if (band == 8 || hz < cuts[0]) continue;
            real[band] += l[k] * fft.re[k] + m[k] * fft.im[k];
            imag[band] += l[k] * fft.im[k] - m[k] * fft.re[k];
            result.left[band] += L;
            result.right[band] += R;
            result.width[band] += (u * u + v * v) * .25;
        }
    }
    for (int i = 0; i < 8; ++i) {
        double strength = std::sqrt(result.left[i] * result.right[i]);
        result.coherence[i] =
            strength > all * 1.e-11 ? std::min(1., std::hypot(real[i], imag[i]) / strength) : 0;
        result.phase[i] = result.coherence[i] > .05 ? std::atan2(imag[i], real[i]) * 180 / pi : 0;
        result.left[i] = db(result.left[i] / all);
        result.right[i] = db(result.right[i] / all);
        result.width[i] = db(result.width[i] / all);
    }
    double total = 1.e-18, upper = 0, logUpper = 0, peak = 0;
    int count = 0;
    for (int k = 1; k < bins; ++k) {
        double hz = k * double(sourceRate) / N, s = spectrum[k];
        total += s;
        result.centroid += hz * s;
        for (int i = 0; i < 6; ++i)
            if (hz >= edges[i] && hz < edges[i + 1]) result.bands[i] += s;
        if (hz >= 5000 && hz < 20000) {
            upper += s;
            logUpper += std::log(s + 1.e-16);
            ++count;
        }
        if (hz >= 650 && hz < 12000) peak = std::max(peak, s);
    }
    result.centroid /= total;
    for (auto& v : result.bands)
        v = db(v / total);
    result.flatness = db(std::exp(logUpper / count) / (upper / count + 1.e-16));
    result.ringDb = db(peak / total);
    levels(result, x, ch);
    return result;
}

std::vector<int16_t> translate(std::span<const float> x, int ch, float lo, float hi, float shift) {
    Transform fft;
    if (!fft.setup || (ch != 1 && ch != 2)) return {};
    int n = int(x.size() / ch);
    std::vector<float> signal(n);
    int offset = int(std::round(shift * N / sourceRate));
    for (int start = -hop; start < n; start += hop) {
        fft.load(x, start, ch, 0);
        auto re = fft.re, im = fft.im;
        // Where the two channels oppose, the louder channel is more useful
        // than an inaudible mono sum.
        if (ch == 2) {
            fft.load(x, start, ch, 1);
            for (int k = 0; k < bins; ++k) {
                float L = amplitude(re[k], im[k]), R = amplitude(fft.re[k], fft.im[k]);
                float a = .5f * (re[k] + fft.re[k]), b = .5f * (im[k] + fft.im[k]);
                if (amplitude(a, b) > .2f * std::max(L, R)) {
                    re[k] = a;
                    im[k] = b;
                } else if (R > L) {
                    re[k] = fft.re[k];
                    im[k] = fft.im[k];
                }
            }
        }
        fft.re.fill(0);
        fft.im.fill(0);
        float sign = ((start / hop) * offset) % 2 ? -1 : 1;
        for (int k = 1; k < bins; ++k) {
            float hz = k * float(sourceRate) / N;
            int j = k + offset;
            if (hz >= lo && hz < hi && j > 0 && j < hop) {
                fft.re[j] = sign * re[k];
                fft.im[j] = sign * im[k];
            }
        }
        fft.inverse();
        for (int i = std::max(0, -start); i < std::min(N, n - start); ++i)
            signal[start + i] += fft.re[i] * fft.window[i] / N;
    }
    float peak = 0;
    for (auto z : signal)
        peak = std::max(peak, std::abs(z));
    if (peak < 1.e-6f) return {};
    std::vector<int16_t> out(n / 2);
    for (size_t i = 0; i < out.size(); ++i)
        out[i] = int16_t(std::round(signal[i * 2] * 23000.f / peak));
    return out;
}
} // namespace synth
