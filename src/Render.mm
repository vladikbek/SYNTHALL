#define PY_SSIZE_T_CLEAN
#include <Python.h>
#include "State.hpp"
#include "Audit.hpp"
#include <ImageIO/ImageIO.h>
#include <algorithm>
#include <cmath>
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
        if (!synth::decode(patch, *p, values) || !std::isfinite(hz) || !std::isfinite(duration)) {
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
        if (!PyArg_ParseTuple(args, "s#", &data, &size)) return nullptr;
        auto p = std::make_unique<synth::Program>();
        synth::Values values;
        auto patch = synth::parseJSON([NSData dataWithBytes:data length:size]);
        if (!synth::decode(patch, *p, values)) {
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

static PyMethodDef functions[] = {
    {"thumbnail", thumbnail, METH_VARARGS, "Return a small JPEG without source metadata."},
    {"audit", checkPatch, METH_VARARGS, "Measure an instrument offline."},
    {"render", render, METH_VARARGS, "Render a note from a validated patch."},
    {nullptr, nullptr, 0, nullptr}};
static PyModuleDef module = {
    PyModuleDef_HEAD_INIT, "_synthall", nullptr, -1, functions, nullptr, nullptr, nullptr, nullptr};
extern "C" PyObject* PyInit__synthall() {
    return PyModule_Create(&module);
}
