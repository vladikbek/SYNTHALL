#pragma once
// This SDK header needs to precede the other VST headers (combined controller).
#include "public.sdk/source/vst/vstsinglecomponenteffect.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstmidicontrollers.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivstplugview.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "State.hpp"
#include <mutex>

namespace synth {
using namespace Steinberg;
using namespace Steinberg::Vst;
constexpr ParamID firstID = 1000;
constexpr ParamID paramID(int slot) {
    return firstID + slot;
}
constexpr bool validID(ParamID id) {
    return id >= firstID && id < firstID + NumParams;
}
constexpr int scopeSize = 1024;
class Instrument;
void closeInterface(Instrument*);

class Instrument final : public SingleComponentEffect, public IMidiMapping, public INoteExpressionController {
    Engine engine;
    Exchange exchange;
    std::array<std::atomic<float>, NumParams> targets{};
    std::array<int, kMacros> controllers{};
    std::mutex lock;
    NSDictionary* patch = nil;
    std::atomic<uint64_t> revision{};
    std::atomic<bool> resetRequested{false};
    std::array<std::atomic<uint32_t>, 4> notes{};
    std::array<std::atomic<float>, scopeSize> waveform{};
    std::atomic<uint32_t> waveHead{};
    std::atomic<float> level{};
    std::atomic<int> active{};
    std::atomic<uint32> latency{};
    struct Key {
        int pitch;
        float velocity;
    };
    std::array<Key, 256> keyboard{};
    std::atomic<uint32_t> keyIn{}, keyOut{};
    std::atomic<bool> emergency{};
    uint32_t activeSwitches{};
    bool ready = false;
    std::atomic<double> outputRate{48000};
    std::atomic<double> lastBpm{}, lastBeat{}, lastBar{}, cycleStart{}, cycleEnd{};
    std::atomic<int> numerator{4}, denominator{4};
    std::atomic<uint32_t> clockFlags{};
    void readTransport(const ProcessContext* context) noexcept;
    void handle(const Event& e) noexcept;
    void drain(IEventList* out) noexcept;
    void titles(NSDictionary* model, const Values& v);

  public:
    // Temporary editor data belongs to an instance, never to the project stream.
    NSMutableDictionary* ui = nil;
    id editorSession = nil;
    Instrument();
    static FUnknown* create(void*) { return static_cast<IComponent*>(new Instrument); }
    tresult PLUGIN_API initialize(FUnknown* host) override;
    tresult PLUGIN_API terminate() override;
    tresult PLUGIN_API setBusArrangements(SpeakerArrangement*, int32 nIn, SpeakerArrangement* out,
                                          int32 nOut) override;
    tresult PLUGIN_API canProcessSampleSize(int32 size) override;
    tresult PLUGIN_API setupProcessing(ProcessSetup& setup) override;
    tresult PLUGIN_API setActive(TBool state) override;
    tresult PLUGIN_API setProcessing(TBool state) override;
    tresult PLUGIN_API process(ProcessData& d) override;
    uint32 PLUGIN_API getLatencySamples() override { return latency.load(); }
    uint32 PLUGIN_API getTailSamples() override;
    tresult PLUGIN_API getState(IBStream* stream) override;
    tresult PLUGIN_API setState(IBStream* stream) override;
    tresult PLUGIN_API setComponentState(IBStream* stream) override;
    ParamValue PLUGIN_API getParamNormalized(ParamID tag) override;
    tresult PLUGIN_API setParamNormalized(ParamID tag, ParamValue value) override;
    tresult PLUGIN_API getMidiControllerAssignment(int32 bus, int16 channel, CtrlNumber cc,
                                                   ParamID& result) override;
    int32 PLUGIN_API getNoteExpressionCount(int32 bus, int16 channel) override;
    tresult PLUGIN_API getNoteExpressionInfo(int32, int16, int32, NoteExpressionTypeInfo&) override;
    tresult PLUGIN_API getNoteExpressionStringByValue(int32, int16, NoteExpressionTypeID, NoteExpressionValue,
                                                      String128) override;
    tresult PLUGIN_API getNoteExpressionValueByString(int32, int16, NoteExpressionTypeID, const TChar*,
                                                      NoteExpressionValue&) override;
    IPlugView* PLUGIN_API createView(FIDString name) override;
    DEFINE_INTERFACES
    DEF_INTERFACE(IMidiMapping)
    DEF_INTERFACE(INoteExpressionController)
    END_DEFINE_INTERFACES(SingleComponentEffect)
    REFCOUNT_METHODS(SingleComponentEffect)

    Values values() const noexcept;
    NSDictionary* snapshot();
    NSDictionary* transportInfo() const;
    bool install(NSDictionary* state, bool notify);
    bool setArt(NSString* image, uint64_t expected);
    void gesture(int slot, float value);
    void key(int pitch, float velocity) noexcept;
    void panic() noexcept { emergency.store(true); }
    bool playing(int pitch) const noexcept;
    uint64_t version() const { return revision.load(); }
    float meter() const { return level.load(); }
    int count() const { return active.load(); }
    void scope(float* buffer, int size) const noexcept;
};
} // namespace synth
