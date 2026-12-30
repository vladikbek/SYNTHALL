#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include "State.hpp"
#include "Spectral.hpp"
#include "LabSpectrum.hpp"
#include "Audit.hpp"
#include <ImageIO/ImageIO.h>
#include <algorithm>
#include <cmath>
#include <Accelerate/Accelerate.h>
#include <numbers>
#include <memory>

// Render in an isolated helper, using the very same Engine and state validation
// as the VST. This is the model's audition path, never a second playback engine.
static PyObject* render(PyObject*, PyObject* args) {
    @autoreleasepool {
        const char* data;
        Py_ssize_t size;
        double hz, duration;
        if (!PyArg_ParseTuple(args, "s#dd", &data, &size, &hz, &duration)) return nullptr;
        auto p = std::make_unique<synth::Program>();
        synth::Values values;
        auto patch = synth::parseJSON([NSData dataWithBytes:data length:size]);
        if (!synth::decode(patch, *p, values, 24000) || !std::isfinite(hz) || !std::isfinite(duration)) {
            PyErr_SetString(PyExc_ValueError, "The native engine rejected this graph.");
            return nullptr;
        }
        auto engine = std::make_unique<synth::Engine>();
        constexpr int rate = 24000;
        engine->prepare(rate);
        values[synth::Master] = .75f;
        engine->load(p.get(), values);
        double key = 69 + 12 * std::log2(std::clamp(hz, 24., 3000.) / 440);
        int pitch = int(std::round(key));
        engine->noteOn(0, pitch, .90f, 11, (key - pitch) * 100);
        int n = int(std::clamp(duration, .25, 8.) * rate);
        std::vector<int16_t> preview(n);
        double e = 0;
        int clipped = 0;
        std::array<synth::Values, 64> targets;
        targets.fill(values);
        synth::Pair samples[64];
        int off = int(n * .82);
        for (int i = 0; i < n;) {
            if (i == off) engine->noteOff(0, pitch, 11);
            int count = std::min(64, (i < off ? off : n) - i);
            engine->process(targets.data(), samples, count);
            for (int j = 0; j < count; ++j) {
                const auto& frame = samples[j];
                e += frame.l * frame.l + frame.r * frame.r;
                clipped += std::max(std::abs(frame.l), std::abs(frame.r)) > .96f;
                preview[i++] = int16_t(std::lround((frame.l + frame.r) * 16383));
            }
        }
        if (!std::isfinite(e) || e < n * 1e-10 || clipped > n / 5) {
            PyErr_SetString(PyExc_ValueError,
                            "Unusable output. Check gain, phase, start time and signal routing.");
            return nullptr;
        }
        return PyBytes_FromStringAndSize(reinterpret_cast<const char*>(preview.data()), n * 2);
    }
}

static PyObject* checkPatch(PyObject*, PyObject* args) {
    @autoreleasepool {
        const char* data;
        Py_ssize_t size;
        int experiment = 0;
        if (!PyArg_ParseTuple(args, "s#|p", &data, &size, &experiment)) return nullptr;
        auto p = std::make_unique<synth::Program>();
        synth::Values values;
        auto patch = synth::parseJSON([NSData dataWithBytes:data length:size]);
        if (!synth::decode(patch, *p, values, 48000, experiment)) {
            PyErr_SetString(PyExc_ValueError, "Invalid patch.");
            return nullptr;
        }
        auto engine = std::make_unique<synth::Engine>();
        engine->prepare(48000);
        auto main = synth::probe(*engine, *p, values, 57, .9f, 1, 0);
        auto soft = synth::probe(*engine, *p, values, 57, .32f, 1, 0);
        auto wheel = synth::probe(*engine, *p, values, 57, .9f, 1, 1);
        auto bass = synth::probe(*engine, *p, values, 36, .86f, 1, 0);
        auto treble = synth::probe(*engine, *p, values, 84, .86f, 1, 0);
        auto chord = synth::probe(*engine, *p, values, 48, .92f, std::min(4, p->voiceCount), 0);
        double fraction = synth::budgetFraction(*engine, *p, values);
        auto quiet = synth::controlAudit(*engine, *p, values, int([patch[@"controls"] count]));
        return Py_BuildValue(
            "{s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:I,s:d}", "peak_db",
            synth::Audit::db(main.peak), "rms_db", main.rmsDb(), "dc", main.offset(), "mono_loss_db",
            main.monoLoss(), "correlation", main.correlation(), "jump", main.jump, "tail_db", main.tailDb(),
            "soft_db", soft.rmsDb(), "wheel_db", wheel.rmsDb(), "low_note_db", bass.rmsDb(), "high_note_db",
            treble.rmsDb(), "chord_peak_db", synth::Audit::db(chord.peak), "chord_limited", chord.overload(),
            "limited", main.overload(), "quiet_controls", quiet, "four_voice_budget_fraction", fraction);
    }
}
// Flatten metadata and cap the artwork before it becomes part of a session.
static PyObject* thumbnail(PyObject*, PyObject* args) {
    @autoreleasepool {
        const char* data;
        Py_ssize_t size;
        if (!PyArg_ParseTuple(args, "y#", &data, &size)) return nullptr;
        NSData* raw = [NSData dataWithBytesNoCopy:const_cast<char*>(data) length:size freeWhenDone:NO];
        CGImageSourceRef src = CGImageSourceCreateWithData((__bridge CFDataRef)raw, nullptr);
        if (!src) {
            PyErr_SetString(PyExc_ValueError, "Invalid cover image.");
            return nullptr;
        }
        NSDictionary* options = @{
            (id)kCGImageSourceCreateThumbnailFromImageAlways : @YES,
            (id)kCGImageSourceCreateThumbnailWithTransform : @YES,
            (id)kCGImageSourceThumbnailMaxPixelSize : @1100
        };
        CGImageRef image = CGImageSourceCreateThumbnailAtIndex(src, 0, (__bridge CFDictionaryRef)options);
        CFRelease(src);
        if (!image) {
            PyErr_SetString(PyExc_ValueError, "Cannot resize cover.");
            return nullptr;
        }
        NSMutableData* encoded = [NSMutableData data];
        CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)encoded,
                                                                      CFSTR("public.jpeg"), 1, nullptr);
        NSDictionary* props = @{(id)kCGImageDestinationLossyCompressionQuality : @.87};
        if (dest) CGImageDestinationAddImage(dest, image, (__bridge CFDictionaryRef)props);
        bool ok = dest && CGImageDestinationFinalize(dest);
        CGImageRelease(image);
        if (dest) CFRelease(dest);
        if (!ok || encoded.length > 320000) {
            PyErr_SetString(PyExc_ValueError, "Cover image is too large.");
            return nullptr;
        }
        return PyBytes_FromStringAndSize(static_cast<const char*>(encoded.bytes), encoded.length);
    }
}

namespace {
template <class T> PyObject* bytesOf(const std::vector<T>& v) {
    return PyBytes_FromStringAndSize(reinterpret_cast<const char*>(v.data()), v.size() * sizeof(T));
}
bool parseAudio(PyObject* args, std::vector<float>& x, int& channels, int& off, int minimum = 1200) {
    const char* data;
    Py_ssize_t bytes;
    if (!PyArg_ParseTuple(args, "y#i|i", &data, &bytes, &channels, &off)) return false;
    if ((channels != 1 && channels != 2) || bytes < channels * 4 * minimum ||
        bytes > channels * 4 * (synth::maxSourceFrames + 48000) || bytes % (4 * channels)) {
        PyErr_SetString(PyExc_ValueError, "Expected 48 kHz mono or stereo audio.");
        return false;
    }
    x.resize(bytes / 4);
    memcpy(x.data(), data, bytes);
    for (float sample : x)
        if (!std::isfinite(sample) || std::abs(sample) > 16) {
            PyErr_SetString(PyExc_ValueError, "The recording contains invalid samples.");
            return false;
        }
    return true;
}
static PyObject* pack(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off, 1103)) return nullptr;
    auto frames = synth::SpectralBank::analyze(x, ch, off == -1 ? synth::sourceRate : off);
    if (frames.empty()) {
        PyErr_SetString(PyExc_ValueError, "Could not analyze this sound.");
        return nullptr;
    }
    return bytesOf(frames);
}
static PyObject* convert(PyObject*, PyObject* args) {
    int ch, rate = synth::sourceRate;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, rate, 600)) return nullptr;
    if (rate != 44100 && rate != 48000 && rate != 24000) {
        PyErr_SetString(PyExc_ValueError, "Unsupported recording rate.");
        return nullptr;
    }
    if (x.size() < size_t(((rate + 39) / 40) * ch) || x.size() > size_t(8 * rate * ch)) {
        PyErr_SetString(PyExc_ValueError, "Use 25 milliseconds to eight seconds of audio.");
        return nullptr;
    }
    auto full = synth::resample(x, ch, rate, synth::sourceRate);
    auto low = synth::resample(full, ch, synth::sourceRate, 24000);
    std::vector<int16_t> mono(low.size() / ch);
    // Use the stronger side if summation would null a stereo source.
    double l2 = 0, r2 = 0, mid2 = 0;
    for (size_t i = 0; i < mono.size(); ++i) {
        double l = low[i * ch], r = low[i * ch + ch - 1];
        l2 += l * l;
        r2 += r * r;
        mid2 += (l + r) * (l + r) * .25;
    }
    for (size_t i = 0; i < mono.size(); ++i) {
        float l = low[i * ch], r = low[i * ch + ch - 1];
        float m = mid2 < (l2 + r2) * .025 ? (l2 > r2 ? l : r) : (l + r) * .5f;
        mono[i] = int16_t(std::round(std::clamp(m * 32768.f, -32768.f, 32767.f)));
    }
    return Py_BuildValue("(NN)", bytesOf(full), bytesOf(mono));
}
static PyObject* peaks(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off)) return nullptr;
    // Independent, longer spectral windows verify the periods found in the
    // waveform. A pitch sweep can have a completely different attack note.
    constexpr int size = 65536;
    FFTSetup fft = vDSP_create_fftsetup(16, kFFTRadix2);
    if (!fft) return PyErr_NoMemory();
    std::vector<float> re(size), im(size);
    std::vector<double> energy(size / 2);
    int samples = int(x.size() / ch);
    int start = 0, stop = samples;
    float top = 0;
    for (auto sample : x)
        top = std::max(top, std::abs(sample));
    auto level = [&](int n) { return std::max(std::abs(x[n * ch]), std::abs(x[n * ch + ch - 1])); };
    while (start < samples && level(start) < top * .006f)
        ++start;
    while (stop > start && level(stop - 1) < top * .01f)
        --stop;
    const int n = std::min(24000, stop - start);
    for (double fraction : {.13, .42, .72}) {
        int a = std::min(stop - n, start + int(fraction * (stop - start - n)));
        for (int c = 0; c < ch; ++c) {
            std::fill(re.begin(), re.end(), 0);
            std::fill(im.begin(), im.end(), 0);
            for (int j = 0; j < n; ++j)
                re[j] = x[(j + a) * ch + c] * float(.5 - .5 * std::cos(2 * std::numbers::pi * (j + .5) / n));
            DSPSplitComplex signal{re.data(), im.data()};
            vDSP_fft_zip(fft, &signal, 1, 16, kFFTDirection_Forward);
            for (int k = 1; k < size / 2; ++k)
                energy[k] += re[k] * re[k] + im[k] * im[k];
        }
    }
    vDSP_destroy_fftsetup(fft);
    std::vector<int> bins;
    for (int k = 33; k < size / 2 - 1; ++k)
        if (energy[k] > energy[k - 1] && energy[k] >= energy[k + 1]) bins.push_back(k);
    std::sort(bins.begin(), bins.end(), [&](int x, int y) { return energy[x] > energy[y]; });
    PyObject* result = PyList_New(0);
    for (int k : bins) {
        if (PyList_Size(result) >= 72 || energy[k] < energy[bins[0]] * 1.e-6) break;
        double a = log(energy[k - 1] + 1e-30), b = log(energy[k] + 1e-30), c = log(energy[k + 1] + 1e-30);
        double hz = (k + std::clamp(.5 * (a - c) / (a + c - 2 * b - 1.e-20), -.5, .5)) * 48000 / size;
        auto p = Py_BuildValue("[dd]", round(hz * 1000) / 1000,
                               round(100 * log10(energy[k] / energy[bins[0]])) / 10);
        PyList_Append(result, p);
        Py_DECREF(p);
    }
    return result;
}

static PyObject* pcm16(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off)) return nullptr;
    std::vector<int16_t> result(x.size());
    for (size_t i = 0; i < x.size(); ++i)
        result[i] = int16_t(std::round(std::clamp(x[i] * 32768.f, -32768.f, 32767.f)));
    return bytesOf(result);
}
static PyObject* scaled(PyObject*, PyObject* args) {
    int channels;
    Py_ssize_t n;
    const char* data;
    double gain;
    if (!PyArg_ParseTuple(args, "y#id", &data, &n, &channels, &gain)) return nullptr;
    if ((channels != 1 && channels != 2) || n % (4 * channels) || n > 432000 * channels * 4 ||
        !std::isfinite(gain)) {
        PyErr_SetString(PyExc_ValueError, "Invalid listening copy.");
        return nullptr;
    }
    auto multiplier = std::pow(10., std::clamp(gain, -90., 24.) / 20) * 32768;
    std::vector<int16_t> out(n / 4);
    for (size_t i = 0; i < out.size(); ++i) {
        float x;
        memcpy(&x, data + 4 * i, 4);
        out[i] = std::isfinite(x) ? int16_t(std::round(std::clamp(x * multiplier, -32768., 32767.))) : 0;
    }
    return bytesOf(out);
}

static PyObject* difference(PyObject*, PyObject* args) {
    const char *a, *b;
    Py_ssize_t na, nb;
    int ch;
    if (!PyArg_ParseTuple(args, "y#iy#", &a, &na, &ch, &b, &nb)) return nullptr;
    if ((ch != 1 && ch != 2) || na < 4 * ch || na % (4 * ch) || nb != na * 2 / ch ||
        nb > 8 * synth::maxSourceFrames) {
        PyErr_SetString(PyExc_ValueError, "The render must match the reference duration.");
        return nullptr;
    }
    double err = 0, ref = 0, cross = 0, signal = 0;
    for (Py_ssize_t i = 0; i < nb / 4; ++i) {
        float x, y;
        memcpy(&x, a + (i * ch / 2) * 4, 4);
        memcpy(&y, b + i * 4, 4);
        ref += double(x) * x;
        signal += double(y) * y;
        cross += double(x) * y;
        err += (x - y) * (x - y);
    }
    double corr = cross / std::max(1.e-20, std::sqrt(ref * signal));
    return Py_BuildValue("{s:d,s:d,s:d}", "null_db",
                         10 * std::log10(std::max(1.e-16, err / std::max(ref, 1.e-20))), "correlation", corr,
                         "level_matched_null_db", 10 * std::log10(std::max(1.e-16, 1. - corr * corr)));
}
static PyObject* inspectAudio(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off)) return nullptr;
    const auto m = synth::measure(x, ch, off);
    auto list = [](auto& items) {
        PyObject* arr = PyList_New(items.size());
        for (unsigned i = 0; i < items.size(); ++i)
            PyList_SET_ITEM(arr, i, PyFloat_FromDouble(items[i]));
        return arr;
    };
    return Py_BuildValue(
        "{s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:d,s:N,s:N,s:d,s:d,s:d,s:N,s:N,s:N,s:N,s:d,s:d,s:d,s:N,s:N}",
        "peak_db", m.peak, "active_db", m.active, "crest_db", m.crest, "side_db", m.side, "peak_ms",
        m.attackMs, "tail_ms", m.tailMs, "peak_bin_db", m.ringDb, "hf_flatness_db", m.flatness, "centroid",
        m.centroid, "bands_db", list(m.bands), "envelope_db", list(m.envelope), "mid_db", m.midDb,
        "lr_correlation", m.correlation, "right_minus_left_db", m.balance, "left_bands_db", list(m.left),
        "right_bands_db", list(m.right), "side_bands_db", list(m.width), "pan_db", list(m.pan), "lufs",
        m.lufs, "max_momentary_lufs", m.momentary, "dbtp", m.truePeak, "phase_deg", list(m.phase),
        "coherence", list(m.coherence));
}
static PyObject* channels(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off)) return nullptr;
    std::vector<int16_t> m, s, l, r;
    auto toPCM = [](double value) {
        return int16_t(std::round(std::clamp(value * 32768., -32768., 32767.)));
    };
    for (size_t n = 0; n < x.size(); n += ch) {
        double a = x[n], b = x[n + ch - 1];
        m.push_back(toPCM((a + b) * .5));
        s.push_back(toPCM((a - b) * .5));
        l.push_back(toPCM(a));
        r.push_back(toPCM(b));
    }
    return Py_BuildValue("(NNNN)", bytesOf(m), bytesOf(s), bytesOf(l), bytesOf(r));
}
static PyObject* extremes(PyObject*, PyObject* args) {
    int ch, off = -1;
    std::vector<float> x;
    if (!parseAudio(args, x, ch, off)) return nullptr;
    auto lo = synth::translate(x, ch, 22, 160, 225);
    auto hi = synth::translate(x, ch, 5000, 12000, -4100);
    auto air = synth::translate(x, ch, 12000, 20000, -10600);
    return Py_BuildValue("(NNN)", bytesOf(lo), bytesOf(hi), bytesOf(air));
}
static PyObject* frequencyProbe(PyObject*, PyObject* args) {
    const char* data;
    Py_ssize_t size;
    int n, first, angle;
    double hz;
    if (!PyArg_ParseTuple(args, "y#iipd", &data, &size, &n, &first, &angle, &hz)) return nullptr;
    bool track = hz != 0;
    if (size < 4 || size % 4 || size > 384000 * 4 || n < 32 || n > 65536 || first < 0 || first > 384000 ||
        (!track && (n & (n - 1))) ||
        (track && (first < 48 || !(hz > 0 && hz < 24000) || (size / 4 + first - 1) / first * n > 24000000))) {
        PyErr_SetString(PyExc_ValueError, "Use a shorter window or a larger measurement step.");
        return nullptr;
    }
    std::vector<float> values(size / 4);
    memcpy(values.data(), data, size);
    if (track) return bytesOf(synth::lab::track(values, hz, n, first, angle));
    auto result = synth::lab::bins(values, n, first, angle);
    if (result.empty()) return PyErr_NoMemory();
    return bytesOf(result);
}

// Offline analysis only. Columns are centered on time, rows are logarithmic
// in frequency. Preserve the strongest bin per row instead of averaging away
// narrow partials. The dB range is fixed for the entire picture.
static PyObject* spectrogram(PyObject*, PyObject* args) {
    const char* data;
    Py_ssize_t size;
    int n;
    double lo, hi, floorDb;
    if (!PyArg_ParseTuple(args, "y#iddd", &data, &size, &n, &lo, &hi, &floorDb)) return nullptr;
    if (size < 4 || size % 4 || size > 384000 * 4 || n < 128 || n > 16384 || (n & (n - 1)) ||
        !(lo >= 1 && hi <= 24000 && hi > lo && floorDb >= -160 && floorDb <= -6)) {
        PyErr_SetString(PyExc_ValueError, "Check spectrogram bounds.");
        return nullptr;
    }
    constexpr int w = 512, h = 240;
    const int frames = int(size / 4);
    std::vector<float> x(frames), win(n), re(n), im(n);
    std::vector<uint8_t> pixels(w * h);
    memcpy(x.data(), data, size);
    for (float v : x) {
        if (!std::isfinite(v) || std::abs(v) > 16) {
            PyErr_SetString(PyExc_ValueError, "Invalid spectrogram sample.");
            return nullptr;
        }
    }
    std::array<int, h + 1> bins{};
    for (int y = 0; y <= h; ++y)
        bins[y] = std::clamp(int(std::round(n * lo / 48000 * std::pow(hi / lo, double(y) / h))), 1, n / 2);
    for (int i = 0; i < n; ++i)
        win[i] = float((2. - 2. * std::cos(2 * std::numbers::pi * i / n)) / n);
    int order = int(std::log2(n));
    FFTSetup setup = vDSP_create_fftsetup(order, kFFTRadix2);
    if (!setup) return PyErr_NoMemory();
    for (int t = 0; t < w; ++t) {
        int start = t * (frames - 1) / (w - 1) - n / 2;
        for (int i = 0; i < n; ++i)
            re[i] = start + i < 0 || start + i >= frames ? 0.f : win[i] * x[start + i];
        std::fill(im.begin(), im.end(), 0);
        DSPSplitComplex z{re.data(), im.data()};
        vDSP_fft_zip(setup, &z, 1, order, kFFTDirection_Forward);
        for (int y = 0; y < h; ++y) {
            float peak = 1.e-17f;
            for (int k = bins[y]; k < std::max(bins[y] + 1, bins[y + 1]); ++k)
                peak = std::max(peak, re[k] * re[k] + im[k] * im[k]);
            pixels[(h - 1 - y) * w + t] =
                uint8_t(std::clamp(1. - 10 * std::log10(peak) / floorDb, 0., 1.) * 255 + .5);
        }
    }
    vDSP_destroy_fftsetup(setup);
    return bytesOf(pixels);
}

// Events supplied by a private experiment, never by the audio callback.
// Stable order for simultaneous changes is pedal/controls, old note off,
// new note on, then per-note expression.
struct LabEvent {
    int frame, kind, index, id;
    double value, cents;
    bool valid() const {
        if (frame < 0 || frame > 16 * 48000 || !std::isfinite(value) || value < 0 || value > 1 ||
            !std::isfinite(cents) || std::abs(cents) > 1200 || index < 0 || id < 0)
            return false;
        switch (kind) {
        case 0:
            return index < synth::NumParams && index != synth::Panic;
        case 1:
        case 2:
            return index <= 127 && id > 0;
        case 3:
            return index <= 5 && index != 3 && id > 0;
        default:
            return false;
        }
    }
    void apply(synth::Engine& engine, synth::Values& values) const {
        switch (kind) {
        case 0:
            values[index] = float(value);
            if (index == synth::Sustain) engine.pedalChange(value >= .5);
            break;
        case 1:
            engine.noteOff(0, index, id, value);
            break;
        case 2:
            engine.noteOn(0, index, value, id, cents);
            break;
        case 3:
            engine.expression(id, index, value);
            break;
        }
    }
};

static PyObject* listen(PyObject*, PyObject* args) {
    @autoreleasepool {
        const char* data;
        Py_ssize_t size;
        int key, count, off;
        double velocity, bpm, ppq, bar = 4, wheel = 0;
        PyObject* events = Py_None;
        int running = 1, blockSize = 64, experiment = 0;
        double downbeat = NAN;
        if (!PyArg_ParseTuple(args, "s#iiiddd|ddOdpip", &data, &size, &key, &count, &off, &velocity, &bpm,
                              &ppq, &bar, &wheel, &events, &downbeat, &running, &blockSize, &experiment))
            return nullptr;
        if (key < 0 || key > 127 || count < 1200 || count > 432000 || off < 0 || !std::isfinite(velocity) ||
            !std::isfinite(wheel) || blockSize < 1 || blockSize > 64 || !std::isfinite(bpm) ||
            !std::isfinite(ppq) || !std::isfinite(bar)) {
            PyErr_SetString(PyExc_ValueError, "Invalid preview parameters.");
            return nullptr;
        }
        std::vector<LabEvent> timeline;
        if (events != Py_None) {
            if (!PyList_Check(events) || PyList_Size(events) > 4096) {
                PyErr_SetString(PyExc_ValueError, "Invalid audition event list.");
                return nullptr;
            }
            for (Py_ssize_t j = 0; j < PyList_Size(events); ++j) {
                LabEvent ev{};
                if (!PyArg_ParseTuple(PyList_GetItem(events, j), "iiiidd", &ev.frame, &ev.kind, &ev.index,
                                      &ev.id, &ev.value, &ev.cents))
                    return nullptr;
                if (!ev.valid() || (!timeline.empty() && ev.frame < timeline.back().frame)) {
                    PyErr_SetString(PyExc_ValueError, "Invalid or unsorted audition event.");
                    return nullptr;
                }
                timeline.push_back(ev);
            }
        }
        auto p = std::make_unique<synth::Program>();
        synth::Values v;
        auto patch = synth::parseJSON([NSData dataWithBytes:data length:size]);
        if (!synth::decode(patch, *p, v, 48000, experiment)) {
            PyErr_SetString(PyExc_ValueError, "The native engine rejected the audition.");
            return nullptr;
        }
        auto e = std::make_unique<synth::Engine>();
        e->prepare(48000);
        v[synth::Master] = .75f;
        v[synth::Bend] = .5f;
        v[synth::Sustain] = v[synth::Pressure] = 0;
        v[synth::Wheel] = std::clamp(wheel, 0., 1.);
        e->load(p.get(), v);
        e->transport(bpm, ppq, downbeat, bar, running);
        if (events == Py_None) e->noteOn(0, key, velocity, 12);
        size_t next = 0;
        std::array<synth::Values, 64> ts;
        ts.fill(v);
        synth::Pair block[64];
        std::vector<float> out(2 * count);
        for (int i = 0; i < count;) {
            int end = count;
            if (events == Py_None) {
                if (i == off) e->noteOff(0, key, 12);
                if (i < off) end = std::min(off, count);
            } else {
                bool dirty = false;
                while (next < timeline.size() && timeline[next].frame == i) {
                    const auto& event = timeline[next++];
                    event.apply(*e, v);
                    dirty |= event.kind == 0;
                }
                if (dirty) ts.fill(v);
                if (next < timeline.size()) end = std::min(count, timeline[next].frame);
            }
            int n = std::min(blockSize, end - i);
            e->process(ts.data(), block, n);
            for (int j = 0; j < n; ++j) {
                out[i * 2] = block[j].l;
                out[i * 2 + 1] = block[j].r;
                ++i;
            }
        }
        return bytesOf(out);
    }
}
} // namespace

static PyMethodDef functions[] = {
    {"frequency_probe", frequencyProbe, METH_VARARGS, "Spectral bins and phase-coherent amplitude tracks."},
    {"spectrogram", spectrogram, METH_VARARGS, "Return a log-frequency map of the selected channel."},
    {"peaks", peaks, METH_VARARGS, "Measure freely tuned partials and relative power."},
    {"convert", convert, METH_VARARGS, "Separate a full-band audition and a compact pitch analysis copy."},
    {"pcm16", pcm16, METH_VARARGS, "Make a linear PCM listening copy."},
    {"scaled", scaled, METH_VARARGS, "Make a gain-compensated 48 kHz audition copy."},
    {"difference", difference, METH_VARARGS, "Measure stereo level, phase and timing differences."},
    {"inspect_audio", inspectAudio, METH_VARARGS, "Measure unnormalized 48 kHz audio."},
    {"pack", pack, METH_VARARGS, "Encode sparse phase-bearing spectral frames."},
    {"channels", channels, METH_VARARGS, "Separate Mid, Side, Left and Right at identical gain."},
    {"extremes", extremes, METH_VARARGS, "Frequency-shift the bass, top and air for listening."},
    {"listen", listen, METH_VARARGS, "Render the native voice in stereo at 48 kHz."},
    {"thumbnail", thumbnail, METH_VARARGS, "Return a small JPEG without source metadata."},
    {"audit", checkPatch, METH_VARARGS, "Measure an instrument offline."},
    {"render", render, METH_VARARGS, "Render a note from a validated patch."},
    {nullptr, nullptr, 0, nullptr}};
static PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_synthall", nullptr, -1, functions, nullptr, nullptr, nullptr, nullptr};
extern "C" PyObject* PyInit__synthall() {
    return PyModule_Create(&module);
}
