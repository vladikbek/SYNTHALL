#pragma once

#include "Modes.hpp"
#include "Convolution.hpp"
#include <array>
#include <atomic>
#include <cstdint>
#include <vector>
#include <memory>

namespace synth {
constexpr int kMacros = 32, kMaxVoices = 128, kNodes = 65535, kFrames = 16, kBins = 64;
constexpr int kMip = 7, kTable = 512;
constexpr int kDelaySlots = 32, kMemorySlots = 128;
using Index = uint16_t;
enum Param : int { Master = kMacros, Bend, Wheel, Sustain, Pressure, Panic, Dry, NumParams };
using Values = std::array<float, NumParams>;
using Table = std::array<float, kTable + 1>;
struct Spectra {
    std::array<std::array<Table, kMip>, kFrames> waves{};
    std::array<float, kFrames> levels{};
    std::array<std::array<float, kBins>, kFrames> amplitudes{};
    std::array<std::array<float, 8>, kFrames> residual{};
    bool hasResidual = false;
    std::vector<int16_t> pcm;
    float root = 440.f, anchor = 440.f;
    std::unique_ptr<SpectralBank> bank;
    int channels = 1, pcmRate = 24000;
    float sample(float position, int side = -1) const noexcept;
    void load(const int16_t* coefficients);
    float read(float phase, float position, float cyclesPerSample) const noexcept;
    float level(float position) const noexcept;
    float partial(int harmonic, float position) const noexcept;
};

enum class Op : uint8_t {
    Const,
    Control,
    Tempo,
    Beat,
    BarPhase,
    BarBeats,
    Playing,
    Sync,
    Wheel,
    Pressure,
    Bend,
    Rate,
    Add,
    Sub,
    Mul,
    Div,
    Mod,
    Pow,
    Abs,
    Min,
    Max,
    Clip,
    Mix,
    Fold,
    Sin,
    Cos,
    Tanh,
    Sqrt,
    Exp,
    Log,
    Floor,
    Fract,
    Detune,
    Harmonic,
    Less,
    Choose,
    Pow2,
    Freq,
    Note,
    Velocity,
    Time,
    Random,
    Gate,
    Touch,
    Lift,
    Slide,
    Sine,
    Saw,
    Triangle,
    Square,
    Phase,
    Noise,
    Rand,
    FM,
    Decay,
    Rise,
    Lfo,
    Lowpass,
    Highpass,
    Bandpass,
    Notch,
    Slew,
    Hold,
    Resynth,
    Contour,
    TableOsc,
    Sample,
    SampleAt,
    Left,
    Right,
    History,
    Remember,
    Tap,
    Send,
    Partial,
    Resonator,
    Residual,
    Spectrum,
    Strength,
    Resonances,
    TimedModes,
    Latch,
    Integrator,
    Lookup
};
enum class Fx : uint8_t {
    Reverb,
    Delay,
    Chorus,
    Drive,
    Width,
    Compress,
    Crush,
    EQ,
    Phaser,
    Stereo,
    Convolve,
    Count
};
struct Node {
    Op op{};
    Index a{}, b{}, c{}, d{}, dst{};
    uint32_t state{};
    Index bankOutput{};
    bool leader = false;
    uint8_t perFrame = 0;
    float value{};
};
struct Effect {
    Fx op{};
    Index a{}, b{}, c{};
    uint8_t perFrame = 0;
};
constexpr int tileSize = modeBlock;
struct alignas(64) Signal {
    float sample[tileSize];
};
struct Cell {
    float x, y, z;
    uint32_t rng;
};
// A spectral tile belongs to one voice, not to a host buffer. All banks
// with common inputs share the same phase and prepared samples.
struct ModeHistory {
    ModeOutput block;
    uint64_t start{}, release{};
    int note{-1};
    double phase{}, increment{};
};
struct ModeView {
    ModeOutput joined;
    const ModeOutput* data{};
    int offset{};
};
struct Program {
    // Each installed program owns the exact working set provisioned by its
    // decoder. Ownership moves across the three-slot exchange, never shared
    // between audio engines or allocated inside the processing loop.
    std::unique_ptr<Cell[]> state;
    std::unique_ptr<Signal[]> signals;
    std::unique_ptr<ModeHistory[]> histories;
    std::unique_ptr<ModeView[]> banks;
    int bankCount{};
    int voiceStride{}, busCells{};
    bool serialFeedback{}, clocked{};
    std::vector<Node> global, local, post;
    std::array<Index, 7> out{};
    std::array<Index, 2> direct{};
    bool hasDirect = false;
    std::array<Effect, int(Fx::Count)> effects{};
    int globalCount{}, localCount{}, postCount{}, fxCount{};
    uint32_t switchMask{};
    float trim = 1;
    int oversampling = 1;
    bool matched = false, hasMinimum = false;
    Index minimum = 0;
    std::array<Index, 3> performance{};
    int voiceCount = 16;
    int voiceTaps = 0;
    std::array<int, kDelaySlots> tapIndex{};
    bool legato{}, wheelAssigned{};
    std::array<std::shared_ptr<const Spectra>, 132> spectral{};
    std::vector<Material> materials;
    std::vector<std::vector<float>> curves;
    std::unique_ptr<Convolution> convolver;
};

// One serialized producer and one audio reader. Each owns a private slot.
// Only the middle slot crosses threads. No waiting or reclamation in process().
class Exchange {
    static constexpr unsigned dirty = 4;
    std::array<Program, 3> slots{};
    std::atomic<unsigned> middle{1};
    unsigned front = 0, back = 2;

  public:
    void publish(Program&& program) {
        slots[back] = std::move(program);
        back = middle.exchange(back | dirty, std::memory_order_acq_rel) & 3;
    }
    const Program* consume() noexcept {
        if (!(middle.load(std::memory_order_acquire) & dirty)) return nullptr;
        front = middle.exchange(front, std::memory_order_acq_rel) & 3;
        return &slots[front];
    }
};

struct Pair {
    float l = 0, r = 0;
    Pair operator*(float m) const noexcept { return {l * m, r * m}; }
    Pair operator+(Pair y) const noexcept { return {l + y.l, r + y.r}; }
    Pair operator-(Pair y) const noexcept { return {l - y.l, r - y.r}; }
};

struct Voice {
    enum Stage : uint8_t { Off, Attack, Decay, Sustain, Release };
    Cell* state{};
    struct Ring {
        int head = 0, valid = 0;
    };
    std::array<Ring, kDelaySlots> delays{};
    int id{}, note{}, channel{};
    Stage stage = Off;
    bool deferred = false, down = false, pendingRelease = false;
    uint64_t serial{};
    uint32_t rng{};
    double age{};
    uint64_t frames{}, releaseFrame = UINT64_MAX;
    float hz{}, destination{}, velocity{}, lift{}, slide{}, tuning = 1.f, volume = 1.f, pan = .5f;
    float glideStart{}, glideElapsed{};
    float level{}, random{}, pressure{}, releaseStart{}, releaseTime{};
    Pair last{};
    std::array<float, kMemorySlots> memory{};
    float nextRandom() noexcept;
};

class DelayLine {
    std::unique_ptr<float[]> data;
    int head = 0, valid = 0, capacity = 0;

  public:
    void prepare(int n);
    void clear() noexcept { head = valid = 0; }
    void write(float v) noexcept;
    float read(float delay) const noexcept;
};

class Engine;
class Effects {
    float rate = 48000;
    std::array<DelayLine, 2> delay, chorus;
    std::array<DelayLine, 8> tank;
    std::array<float, 8> damping{}, length{};
    std::array<Pair, 4> allpass{};
    float chorusPhase{}, phaserPhase{}, delayTime{}, envelope{};
    Pair dcIn{}, dcOut{}, low{}, high{};
    float lowRate{}, highRate{}, dcRate{};
    float delaySlew{}, compAttack{}, compRelease{};
    Pair verb(Pair in, float mix, float size, float damp) noexcept;

  public:
    void prepare(float capacityRate);
    void configure(float sampleRate) noexcept;
    void reset() noexcept;
    Pair process(Pair in, Pair direct, const Program& patch, int frame, float gain, float dry,
                 Engine& engine) noexcept;
};

constexpr int filterDelay = 16;
constexpr int maxFactor = 4;
class Engine {
    float hostRate = 48000;
    int factor = 1;
    struct LowPass {
        std::array<float, 2 * maxFactor * filterDelay + 1> taps{};
        void prepare(int factor);
    };
    LowPass twice, fourfold;
    std::array<Pair, 256> down{};
    int head = 0;
    void configure(int multiplier) noexcept;
    void processInternal(const Values* target, Pair* out, int count) noexcept;
    float rate = 48000, step = 1.f / 48000, smoothing = .01f;
    const Program* program = nullptr;
    std::array<Voice, kMaxVoices> voices{};
    struct Key {
        int channel, note, id;
        float velocity, hz;
    };
    std::array<Key, 128> held{};
    int heldCount{};
    float priorPitch{};
    Values current{};
    float previousTempo = 0;
    std::array<Values, tileSize> controls{};
    std::array<float, tileSize> frequency{}, age{}, bendFactors{};
    std::array<float, 7> bandFilters{};
    int reusable = 0;
    uint64_t serial{};
    bool pedal{};
    Pair retiring{}, lastOutput{}, swapTail{};
    int fadeLeft{};
    float stealFade{};
    Effects effects;
    Voice bus{};
    // Reserve address space during prepare. Touch only the voices, taps and
    // state cells the patch uses. No per-note heap activity.
    Cell* nodeMemory = nullptr;
    std::unique_ptr<float[]> echoMemory;
    static constexpr int echoCapacity = 2 * 1024 * 1024;
    int echoSpan = 0;
    float voiceTap(Voice& v, int slot, float delay) const noexcept;
    void voiceSend(Voice& v, int slot, float value) noexcept;
    std::array<DelayLine, 4> taps;
    Signal* values = nullptr;
    void release(Voice& v) noexcept;
    void start(Voice& v, Key key, bool connected) noexcept;
    template <int N> void evaluate(const Node* nodes, int count, Voice* voice, int frame = 0) noexcept;
    template <int N> void render(const Values* target, Pair* out) noexcept;
    Pair envelope(Voice& voice, int frame, Pair& direct) noexcept;

  public:
    Pair stereo(Pair input, const Effect& fx, int frame) noexcept;
    float tempo = 120;
    // Host position and meter are in quarter notes. Without a running
    // transport, a local clock keeps the instrument playable.
    double beat = 0, barStart = 0, barLength = 4;
    bool playing = false;
    void transport(double bpm, double ppq, double downbeat, double beats, bool running) noexcept;
    void prepare(double sampleRate);
    void load(const Program* patch, const Values& parameters) noexcept;
    void reset(const Values& parameters) noexcept;
    void noteOn(int channel, int pitch, float velocity, int id, float tuning = 0) noexcept;
    void noteOff(int channel, int pitch, int id, float lift = 0) noexcept;
    void expression(int id, int kind, float normalized) noexcept;
    void polyPressure(int channel, int pitch, int id, float value) noexcept;
    void pedalChange(bool isDown) noexcept;
    void allNotesOff(bool hard) noexcept;
    Pair tick(const Values& target) noexcept;
    void process(const Values* target, Pair* out, int count) noexcept;
    int activeNotes(std::array<uint32_t, 4>& mask) const noexcept;
};
} // namespace synth
