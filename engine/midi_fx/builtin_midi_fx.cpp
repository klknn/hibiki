#include <algorithm>
#include <array>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/midi_fx/imidi_effect.hpp"

extern "C" {

struct HbkMidiFxEvent {
  int sampleOffset;
  unsigned int channel;
  unsigned int pitch;
  float velocity;
  bool isNoteOn;
};

struct HbkMidiFxContext {
  double sampleRate;
  double tempo;
  int timeSigNumerator;
  int timeSigDenominator;
  long long continuousTimeSamples;
  double projectTimeMusic;
  int numSamples;
};

struct ArpGenState;
ArpGenState* hbk_arp_create();
void hbk_arp_destroy(ArpGenState* st);
void hbk_arp_reset(ArpGenState* st);
void hbk_arp_set_param(ArpGenState* st, uint32_t paramId, double value);
double hbk_arp_get_param(const ArpGenState* st, uint32_t paramId);
int hbk_arp_process(ArpGenState* st, const HbkMidiFxEvent* inEvents,
                    int inCount, HbkMidiFxEvent* outEvents, int maxOut,
                    const HbkMidiFxContext* ctx);

struct ScaleLockState;
ScaleLockState* hbk_scale_create();
void hbk_scale_destroy(ScaleLockState* st);
void hbk_scale_reset(ScaleLockState* st);
void hbk_scale_set_param(ScaleLockState* st, uint32_t paramId, double value);
double hbk_scale_get_param(const ScaleLockState* st, uint32_t paramId);
int hbk_scale_process(ScaleLockState* st, const HbkMidiFxEvent* inEvents,
                      int inCount, HbkMidiFxEvent* outEvents, int maxOut,
                      const HbkMidiFxContext* ctx);

struct ChordifyState;
ChordifyState* hbk_chordify_create();
void hbk_chordify_destroy(ChordifyState* st);
void hbk_chordify_reset(ChordifyState* st);
void hbk_chordify_set_param(ChordifyState* st, uint32_t paramId, double value);
double hbk_chordify_get_param(const ChordifyState* st, uint32_t paramId);
int hbk_chordify_process(ChordifyState* st, const HbkMidiFxEvent* inEvents,
                         int inCount, HbkMidiFxEvent* outEvents, int maxOut,
                         const HbkMidiFxContext* ctx);

struct HumanizeState;
HumanizeState* hbk_humanize_create();
void hbk_humanize_destroy(HumanizeState* st);
void hbk_humanize_reset(HumanizeState* st);
void hbk_humanize_set_param(HumanizeState* st, uint32_t paramId, double value);
double hbk_humanize_get_param(const HumanizeState* st, uint32_t paramId);
int hbk_humanize_process(HumanizeState* st, const HbkMidiFxEvent* inEvents,
                         int inCount, HbkMidiFxEvent* outEvents, int maxOut,
                         const HbkMidiFxContext* ctx);

}  // extern "C"

namespace hibiki {
namespace {

constexpr int kMaxMidiFxEventsPerBlock = 512;

struct ParamDesc {
  uint32_t id;
  const char* name;
  double default_value;
};

HbkMidiFxContext toCContext(const HostProcessContext& ctx, int num_samples) {
  HbkMidiFxContext c{};
  c.sampleRate = ctx.sampleRate;
  c.tempo = ctx.tempo;
  c.timeSigNumerator = ctx.timeSigNumerator;
  c.timeSigDenominator = ctx.timeSigDenominator;
  c.continuousTimeSamples = ctx.continuousTimeSamples;
  c.projectTimeMusic = ctx.projectTimeMusic;
  c.numSamples = num_samples;
  return c;
}

template <typename StateT, StateT* (*CreateFn)(), void (*DestroyFn)(StateT*),
          void (*ResetFn)(StateT*),
          void (*SetParamFn)(StateT*, uint32_t, double),
          double (*GetParamFn)(const StateT*, uint32_t),
          int (*ProcessFn)(StateT*, const HbkMidiFxEvent*, int, HbkMidiFxEvent*,
                           int, const HbkMidiFxContext*)>
class BuiltinMidiEffectWrapper final : public IMidiEffect {
 public:
  BuiltinMidiEffectWrapper(std::string name, std::string path,
                           std::vector<ParamDesc> params)
      : name_(std::move(name)),
        path_(std::move(path)),
        params_(std::move(params)),
        state_(CreateFn()) {}

  ~BuiltinMidiEffectWrapper() override {
    if (state_) DestroyFn(state_);
  }

  void processMidi(const std::vector<MidiNoteEvent>& in_events,
                   std::vector<MidiNoteEvent>& out_events,
                   const HostProcessContext& context,
                   int num_samples) override {
    out_events.clear();
    if (!state_) return;

    std::array<HbkMidiFxEvent, kMaxMidiFxEventsPerBlock> in_buf{};
    std::array<HbkMidiFxEvent, kMaxMidiFxEventsPerBlock> out_buf{};

    const int in_n =
        std::min(static_cast<int>(in_events.size()), kMaxMidiFxEventsPerBlock);
    for (int i = 0; i < in_n; ++i) {
      in_buf[i].sampleOffset = in_events[i].sampleOffset;
      in_buf[i].channel = static_cast<unsigned int>(in_events[i].channel);
      in_buf[i].pitch = static_cast<unsigned int>(in_events[i].pitch);
      in_buf[i].velocity = in_events[i].velocity;
      in_buf[i].isNoteOn = in_events[i].isNoteOn;
    }

    const HbkMidiFxContext c_ctx = toCContext(context, num_samples);
    const int out_n = ProcessFn(state_, in_buf.data(), in_n, out_buf.data(),
                                kMaxMidiFxEventsPerBlock, &c_ctx);
    out_events.reserve(static_cast<size_t>(std::max(0, out_n)));
    for (int i = 0; i < out_n; ++i) {
      MidiNoteEvent e{};
      e.sampleOffset = out_buf[i].sampleOffset;
      e.channel = static_cast<int>(out_buf[i].channel);
      e.pitch = static_cast<int>(out_buf[i].pitch);
      e.velocity = out_buf[i].velocity;
      e.isNoteOn = out_buf[i].isNoteOn;
      out_events.push_back(e);
    }
  }

  void reset() override {
    if (state_) ResetFn(state_);
  }

  const std::string& getName() const override { return name_; }
  const std::string& getPath() const override { return path_; }

  int getParameterCount() const override {
    return static_cast<int>(params_.size());
  }

  bool getParameterInfo(int index, VstParamInfo& info) const override {
    if (index < 0 || index >= static_cast<int>(params_.size())) return false;
    info.id = params_[index].id;
    info.name = params_[index].name;
    info.defaultValue = params_[index].default_value;
    return true;
  }

  void setParameterValue(uint32_t id, double valueNormalized) override {
    if (state_) SetParamFn(state_, id, valueNormalized);
  }

  double getParameterValue(uint32_t id) const override {
    return state_ ? GetParamFn(state_, id) : 0.0;
  }

 private:
  std::string name_;
  std::string path_;
  std::vector<ParamDesc> params_;
  StateT* state_ = nullptr;
};

}  // namespace

std::unique_ptr<IMidiEffect> CreateBuiltinMidiEffect(const std::string& path) {
  if (path == "midi://arp") {
    return std::make_unique<BuiltinMidiEffectWrapper<
        ArpGenState, hbk_arp_create, hbk_arp_destroy, hbk_arp_reset,
        hbk_arp_set_param, hbk_arp_get_param, hbk_arp_process>>(
        "ArpGen", "midi://arp",
        std::vector<ParamDesc>{
            {0, "Mode", 0.0},
            {1, "Octaves", 0.0},
            {2, "Rate", 4.0 / 7.0},
            {3, "Gate", 0.5},
            {4, "Swing", 0.0},
        });
  }
  if (path == "midi://scale") {
    return std::make_unique<BuiltinMidiEffectWrapper<
        ScaleLockState, hbk_scale_create, hbk_scale_destroy, hbk_scale_reset,
        hbk_scale_set_param, hbk_scale_get_param, hbk_scale_process>>(
        "ScaleLock", "midi://scale",
        std::vector<ParamDesc>{
            {0, "Root", 0.0},
            {1, "Scale", 0.0},
            {2, "Mode", 0.0},
        });
  }
  if (path == "midi://chord") {
    return std::make_unique<BuiltinMidiEffectWrapper<
        ChordifyState, hbk_chordify_create, hbk_chordify_destroy,
        hbk_chordify_reset, hbk_chordify_set_param, hbk_chordify_get_param,
        hbk_chordify_process>>("Chordify", "midi://chord",
                               std::vector<ParamDesc>{
                                   {0, "Interval 1", 0.5},
                                   {1, "Interval 2", 28.0 / 48.0},
                                   {2, "Interval 3", 31.0 / 48.0},
                                   {3, "Interval 4", 0.5},
                                   {4, "Interval 5", 0.5},
                                   {5, "Interval 6", 0.5},
                                   {6, "Strum", 0.0},
                                   {7, "Inversion", 0.0},
                               });
  }
  if (path == "midi://velocity") {
    return std::make_unique<BuiltinMidiEffectWrapper<
        HumanizeState, hbk_humanize_create, hbk_humanize_destroy,
        hbk_humanize_reset, hbk_humanize_set_param, hbk_humanize_get_param,
        hbk_humanize_process>>("Humanize", "midi://velocity",
                               std::vector<ParamDesc>{
                                   {0, "Curve", 0.5},
                                   {1, "Comp", 0.0},
                                   {2, "Vel Min", 0.0},
                                   {3, "Vel Max", 1.0},
                                   {4, "Vel Jitter", 0.0},
                                   {5, "Timing Ms", 0.0},
                                   {6, "Seed", 0.0},
                               });
  }
  return nullptr;
}

}  // namespace hibiki
