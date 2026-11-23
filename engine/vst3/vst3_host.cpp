#include "engine/vst3/vst3_host.hpp"

#include <atomic>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <memory>
#include <string>
#include <thread>
#include <vector>

#include "absl/log/check.h"
#include "absl/log/log.h"
#include "engine/vst3/vst3_host_impl.hpp"
#include "pluginterfaces/base/ustring.h"
#include "pluginterfaces/gui/iplugview.h"
#include "pluginterfaces/vst/ivstaudioprocessor.h"
#include "pluginterfaces/vst/ivsteditcontroller.h"
#include "pluginterfaces/vst/ivstevents.h"
#include "pluginterfaces/vst/ivstmessage.h"
#include "pluginterfaces/vst/ivstparameterchanges.h"
#include "pluginterfaces/vst/ivstprocesscontext.h"
#include "public.sdk/source/common/memorystream.h"
#include "public.sdk/source/vst/hosting/hostclasses.h"
#include "public.sdk/source/vst/hosting/module.h"
#include "public.sdk/source/vst/hosting/plugprovider.h"

namespace hibiki {

namespace {

class VstEventList : public Steinberg::Vst::IEventList {
  std::vector<Steinberg::Vst::Event> events;

 public:
  VstEventList() {}
  virtual ~VstEventList() {}

  // FUnknown
  Steinberg::uint32 PLUGIN_API addRef() override { return 1; }
  Steinberg::uint32 PLUGIN_API release() override { return 1; }
  Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid,
                                               void** obj) override {
    QUERY_INTERFACE(_iid, obj, Steinberg::Vst::IEventList::iid,
                    Steinberg::Vst::IEventList)
    return Steinberg::kNoInterface;
  }

  Steinberg::int32 PLUGIN_API getEventCount() override { return events.size(); }
  Steinberg::tresult PLUGIN_API getEvent(Steinberg::int32 index,
                                         Steinberg::Vst::Event& e) override {
    if (index < 0 || index >= (int)events.size())
      return Steinberg::kResultFalse;
    e = events[index];
    return Steinberg::kResultTrue;
  }
  Steinberg::tresult PLUGIN_API addEvent(Steinberg::Vst::Event& e) override {
    events.push_back(e);
    return Steinberg::kResultTrue;
  }
  void clear() { events.clear(); }
};

class Vst3HostContext : public Steinberg::Vst::IHostApplication,
                        public Steinberg::Vst::IComponentHandler {
 public:
  Vst3HostContext() : refCount(1) {}
  virtual ~Vst3HostContext() {}

  // FUnknown
  Steinberg::uint32 PLUGIN_API addRef() override { return ++refCount; }

  Steinberg::uint32 PLUGIN_API release() override {
    Steinberg::uint32 r = --refCount;
    if (r == 0) delete this;
    return r;
  }
  Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID _iid,
                                               void** obj) override {
    QUERY_INTERFACE(_iid, obj, Steinberg::Vst::IHostApplication::iid,
                    Steinberg::Vst::IHostApplication)
    QUERY_INTERFACE(_iid, obj, Steinberg::Vst::IComponentHandler::iid,
                    Steinberg::Vst::IComponentHandler)
    if (Steinberg::FUnknownPrivate::iidEqual(_iid, Steinberg::FUnknown::iid)) {
      *obj = static_cast<Steinberg::Vst::IHostApplication*>(this);
      addRef();
      return Steinberg::kResultTrue;
    }
    return Steinberg::kNoInterface;
  }

  // IHostApplication
  Steinberg::tresult PLUGIN_API
  getName(Steinberg::Vst::String128 name) override {
    Steinberg::UString str(name, 128);
    str.fromAscii("Hibiki DAW");
    return Steinberg::kResultTrue;
  }
  Steinberg::tresult PLUGIN_API createInstance(Steinberg::TUID cid,
                                               Steinberg::TUID iid,
                                               void** obj) override {
    *obj = nullptr;
    if (Steinberg::FUnknownPrivate::iidEqual(cid,
                                             Steinberg::Vst::IMessage::iid) &&
        Steinberg::FUnknownPrivate::iidEqual(iid,
                                             Steinberg::Vst::IMessage::iid)) {
      *obj = new Steinberg::Vst::HostMessage;
      return Steinberg::kResultTrue;
    }
    if (Steinberg::FUnknownPrivate::iidEqual(
            cid, Steinberg::Vst::IAttributeList::iid) &&
        Steinberg::FUnknownPrivate::iidEqual(
            iid, Steinberg::Vst::IAttributeList::iid)) {
      if (auto attr = Steinberg::Vst::HostAttributeList::make()) {
        attr->addRef();
        *obj = attr;
        return Steinberg::kResultTrue;
      }
    }
    return Steinberg::kResultFalse;
  }

  // IComponentHandler
  Steinberg::tresult PLUGIN_API
  beginEdit(Steinberg::Vst::ParamID tag) override {
    return Steinberg::kResultTrue;
  }
  Steinberg::tresult PLUGIN_API
  performEdit(Steinberg::Vst::ParamID tag,
              Steinberg::Vst::ParamValue valueNormalized) override {
    return Steinberg::kResultTrue;
  }
  Steinberg::tresult PLUGIN_API endEdit(Steinberg::Vst::ParamID tag) override {
    return Steinberg::kResultTrue;
  }
  Steinberg::tresult PLUGIN_API
  restartComponent(Steinberg::int32 flags) override {
    return Steinberg::kResultTrue;
  }

 private:
  std::atomic<uint32_t> refCount;
};

}  // namespace

Vst3Plugin::Vst3Plugin() : impl(std::make_unique<Vst3PluginImpl>()) {}

Vst3Plugin::~Vst3Plugin() {
  stopEditor();

  if (impl->processor) {
    impl->processor->setProcessing(false);
  }

  // Disconnect connection points before terminating
  if (impl->component && impl->controller) {
    Steinberg::IPtr<Steinberg::Vst::IConnectionPoint> cp1, cp2;
    impl->component->queryInterface(Steinberg::Vst::IConnectionPoint::iid,
                                    (void**)&cp1);
    impl->controller->queryInterface(Steinberg::Vst::IConnectionPoint::iid,
                                     (void**)&cp2);
    if (cp1 && cp2) {
      cp1->disconnect(cp2);
      cp2->disconnect(cp1);
    }
  }

  // VST3 spec requires: setActive(false) before terminate()
  if (impl->component) {
    impl->component->setActive(false);
  }

  if (impl->controller) {
    impl->controller->setComponentHandler(nullptr);
    impl->controller->terminate();
  }

  if (impl->component) {
    impl->component->terminate();
  }

  // Explicitly release interfaces in correct order before module is destroyed
  impl->view = nullptr;
  impl->processor = nullptr;
  impl->controller = nullptr;
  impl->component = nullptr;
  impl->hostContext = nullptr;
  impl->module = nullptr;
}

bool Vst3Plugin::load(const std::string& path, int plugin_index,
                      double sample_rate) {
  std::string error;
  impl->module = VST3::Hosting::Module::create(path, error);
  if (!impl->module) {
    LOG(ERROR) << "Failed to load VST3 module '" << path << "': " << error;
    return false;
  }

  auto factory = impl->module->getFactory();
  auto classes = factory.classInfos();
  std::vector<VST3::Hosting::ClassInfo> audioEffects;
  for (auto& info : classes) {
    if (info.category() == kVstAudioEffectClass) {
      audioEffects.push_back(info);
    }
  }
  if (audioEffects.empty()) {
    LOG(WARNING) << "No audio effects found in '" << path << "'";
    return false;
  }

  if (plugin_index < 0 || plugin_index >= (int)audioEffects.size()) {
    LOG(ERROR) << "Plugin index " << plugin_index << " out of range (found "
               << audioEffects.size() << " audio effects)";
    return false;
  }

  auto& info = audioEffects[plugin_index];
  impl->name = info.name();
  impl->path = path;
  impl->pluginIndex = plugin_index;
  impl->isInstrument = false;
  for (const auto& cat : info.subCategories()) {
    if (cat == "Instrument") {
      impl->isInstrument = true;
      break;
    }
  }
  impl->component =
      factory.createInstance<Steinberg::Vst::IComponent>(info.ID());
  if (!impl->component) {
    LOG(ERROR) << "Failed to create IComponent for " << info.name();
    return false;
  }

  impl->component->queryInterface(Steinberg::Vst::IAudioProcessor::iid,
                                  (void**)&impl->processor);
  if (!impl->processor) {
    impl->processor =
        factory.createInstance<Steinberg::Vst::IAudioProcessor>(info.ID());
  }

  if (!impl->processor) {
    LOG(ERROR) << "Failed to create IAudioProcessor for " << info.name();
    return false;
  }

  impl->hostContext = Steinberg::owned(new Vst3HostContext());
  if (impl->component->initialize(impl->hostContext) !=
      Steinberg::kResultTrue) {
    LOG(ERROR) << "Failed to initialize component for '" << impl->name << "'";
    return false;
  }

  // Get EditController (needed for GUI)
  if (impl->component->queryInterface(Steinberg::Vst::IEditController::iid,
                                      (void**)&impl->controller) !=
      Steinberg::kResultTrue) {
    Steinberg::TUID controllerCID;
    if (impl->component->getControllerClassId(controllerCID) ==
        Steinberg::kResultTrue) {
      impl->controller =
          factory.createInstance<Steinberg::Vst::IEditController>(
              controllerCID);
    }

    if (!impl->controller) {
      LOG(WARNING) << "Failed to get IEditController from component '"
                   << impl->name << "', trying factory as fallback...";
      impl->controller =
          factory.createInstance<Steinberg::Vst::IEditController>(info.ID());
    }
  }

  if (impl->controller) {
    impl->controller->initialize(impl->hostContext);

    Steinberg::Vst::IComponentHandler* handler = nullptr;
    if (impl->hostContext->queryInterface(
            Steinberg::Vst::IComponentHandler::iid, (void**)&handler) ==
        Steinberg::kResultTrue) {
      impl->controller->setComponentHandler(handler);
      handler->release();
    }

    // Connect component and controller

    Steinberg::IPtr<Steinberg::Vst::IConnectionPoint> cp1, cp2;
    impl->component->queryInterface(Steinberg::Vst::IConnectionPoint::iid,
                                    (void**)&cp1);
    impl->controller->queryInterface(Steinberg::Vst::IConnectionPoint::iid,
                                     (void**)&cp2);
    if (cp1 && cp2) {
      cp1->connect(cp2);
      cp2->connect(cp1);
    }

    // Sync state
    Steinberg::MemoryStream stream;
    if (impl->component->getState(&stream) == Steinberg::kResultTrue) {
      LOG(INFO) << "Vst3Plugin::load: Syncing state to controller for '"
                << impl->name << "'";
      stream.seek(0, Steinberg::IBStream::kIBSeekSet, nullptr);
      impl->controller->setComponentState(&stream);
    }
  } else {
    LOG(WARNING) << "Vst3Plugin::load: No controller available for '"
                 << impl->name << "'";
  }

  // Activate audio buses
  int numInBuses = impl->component->getBusCount(Steinberg::Vst::kAudio,
                                                Steinberg::Vst::kInput);
  for (int i = 0; i < numInBuses; i++) {
    impl->component->activateBus(Steinberg::Vst::kAudio, Steinberg::Vst::kInput,
                                 i, true);
  }
  int numOutBuses = impl->component->getBusCount(Steinberg::Vst::kAudio,
                                                 Steinberg::Vst::kOutput);
  for (int i = 0; i < numOutBuses; i++) {
    impl->component->activateBus(Steinberg::Vst::kAudio,
                                 Steinberg::Vst::kOutput, i, true);
  }

  // Activate event buses (MIDI)
  int numInEventBuses = impl->component->getBusCount(Steinberg::Vst::kEvent,
                                                     Steinberg::Vst::kInput);
  for (int i = 0; i < numInEventBuses; i++) {
    impl->component->activateBus(Steinberg::Vst::kEvent, Steinberg::Vst::kInput,
                                 i, true);
  }

  if (impl->component->setActive(true) != Steinberg::kResultTrue) {
    LOG(ERROR) << "Failed to activate component for '" << impl->name << "'";
    return false;
  }

  Steinberg::Vst::ProcessSetup setup;
  setup.processMode = Steinberg::Vst::kRealtime;
  setup.symbolicSampleSize = Steinberg::Vst::kSample32;
  setup.maxSamplesPerBlock = 512;
  setup.sampleRate = sample_rate;

  if (impl->processor->setupProcessing(setup) != Steinberg::kResultTrue) {
    LOG(ERROR) << "Failed to setup processing for '" << impl->name << "'";
    impl->component->setActive(false);
    return false;
  }

  LOG(INFO) << "Plugin: " << info.name()
            << " - Audio Buses - In: " << numInBuses
            << ", Out: " << numOutBuses;

  impl->processor->setProcessing(true);

  return true;
}

std::vector<PluginDescription> Vst3Plugin::listPlugins(
    const std::string& path) {
  LOG(INFO) << "BACKEND: Listing plugins in " << path;
  std::vector<PluginDescription> plugins;
  std::string error;
  auto mod = VST3::Hosting::Module::create(path, error);
  if (!mod) {
    LOG(ERROR) << "Failed to list VST3 plugins in '" << path << "': " << error;
    return plugins;
  }

  auto factory = mod->getFactory();
  auto classes = factory.classInfos();
  int idx = 0;
  for (auto& info : classes) {
    if (info.category() == kVstAudioEffectClass) {
      bool is_inst = false;
      for (const auto& cat : info.subCategories()) {
        if (cat == "Instrument") {
          is_inst = true;
          break;
        }
      }
      plugins.push_back({idx++, info.name(), info.vendor(), is_inst});
    }
  }
  LOG(INFO) << "BACKEND: Found " << plugins.size() << " plugin(s) in " << path;
  return plugins;
}

void Vst3Plugin::process(float** inputs, float** outputs, int numSamples,
                         const HostProcessContext& context,
                         const std::vector<MidiNoteEvent>& events,
                         float** sidechain) {
  if (!impl->processor) return;

  Steinberg::Vst::AudioBusBuffers inBuses[2] = {};
  inBuses[0].numChannels = inputs ? 2 : 0;
  inBuses[0].silenceFlags = 0;
  inBuses[0].channelBuffers32 = inputs;
  inBuses[1].numChannels = sidechain ? 2 : 0;
  inBuses[1].silenceFlags = sidechain ? 0ULL : ~0ULL;
  inBuses[1].channelBuffers32 = sidechain;

  Steinberg::Vst::AudioBusBuffers outBuses = {};
  outBuses.numChannels = 2;
  outBuses.silenceFlags = 0;
  outBuses.channelBuffers32 = outputs;

  VstEventList eventList;
  for (const auto& me : events) {
    Steinberg::Vst::Event e = {};
    e.sampleOffset = me.sampleOffset;
    if (me.isNoteOn) {
      e.type = Steinberg::Vst::Event::kNoteOnEvent;
      e.noteOn.channel = me.channel;
      e.noteOn.pitch = me.pitch;
      e.noteOn.velocity = me.velocity;
    } else {
      e.type = Steinberg::Vst::Event::kNoteOffEvent;
      e.noteOff.channel = me.channel;
      e.noteOff.pitch = me.pitch;
      e.noteOff.velocity = me.velocity;
    }
    eventList.addEvent(e);
  }

  Steinberg::Vst::ProcessContext vstContext = {};
  vstContext.state = Steinberg::Vst::ProcessContext::kPlaying;
  vstContext.sampleRate = context.sampleRate;
  vstContext.tempo = context.tempo;
  vstContext.timeSigNumerator = context.timeSigNumerator;
  vstContext.timeSigDenominator = context.timeSigDenominator;
  vstContext.continousTimeSamples = context.continuousTimeSamples;
  vstContext.projectTimeMusic = context.projectTimeMusic;

  Steinberg::Vst::ProcessData data;
  data.processMode = Steinberg::Vst::kRealtime;
  data.symbolicSampleSize = Steinberg::Vst::kSample32;
  data.numSamples = numSamples;
  data.numInputs = sidechain ? 2 : 1;
  data.inputs = inBuses;
  data.numOutputs = 1;
  data.outputs = &outBuses;

  // Populate VST3 IParameterChanges from sample-accurate ParamAutomationEvents.
  class VstParamValueQueue : public Steinberg::Vst::IParamValueQueue {
   public:
    explicit VstParamValueQueue(Steinberg::Vst::ParamID id) : id_(id) {}
    Steinberg::uint32 PLUGIN_API addRef() override { return 1; }
    Steinberg::uint32 PLUGIN_API release() override { return 1; }
    Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID iid,
                                                 void** obj) override {
      if (Steinberg::FUnknownPrivate::iidEqual(
              iid, Steinberg::Vst::IParamValueQueue::iid) ||
          Steinberg::FUnknownPrivate::iidEqual(iid, Steinberg::FUnknown::iid)) {
        *obj = this;
        return Steinberg::kResultOk;
      }
      *obj = nullptr;
      return Steinberg::kNoInterface;
    }
    Steinberg::Vst::ParamID PLUGIN_API getParameterId() override { return id_; }
    Steinberg::int32 PLUGIN_API getPointCount() override {
      return static_cast<Steinberg::int32>(points_.size());
    }
    Steinberg::tresult PLUGIN_API
    getPoint(Steinberg::int32 index, Steinberg::int32& sampleOffset,
             Steinberg::Vst::ParamValue& value) override {
      if (index < 0 || index >= static_cast<Steinberg::int32>(points_.size())) {
        return Steinberg::kInvalidArgument;
      }
      sampleOffset = points_[index].first;
      value = points_[index].second;
      return Steinberg::kResultOk;
    }
    Steinberg::tresult PLUGIN_API addPoint(Steinberg::int32 sampleOffset,
                                           Steinberg::Vst::ParamValue value,
                                           Steinberg::int32& index) override {
      index = static_cast<Steinberg::int32>(points_.size());
      points_.emplace_back(sampleOffset, value);
      return Steinberg::kResultOk;
    }

   private:
    Steinberg::Vst::ParamID id_;
    std::vector<std::pair<Steinberg::int32, Steinberg::Vst::ParamValue>>
        points_;
  };

  class VstParameterChanges : public Steinberg::Vst::IParameterChanges {
   public:
    Steinberg::uint32 PLUGIN_API addRef() override { return 1; }
    Steinberg::uint32 PLUGIN_API release() override { return 1; }
    Steinberg::tresult PLUGIN_API queryInterface(const Steinberg::TUID iid,
                                                 void** obj) override {
      if (Steinberg::FUnknownPrivate::iidEqual(
              iid, Steinberg::Vst::IParameterChanges::iid) ||
          Steinberg::FUnknownPrivate::iidEqual(iid, Steinberg::FUnknown::iid)) {
        *obj = this;
        return Steinberg::kResultOk;
      }
      *obj = nullptr;
      return Steinberg::kNoInterface;
    }
    Steinberg::int32 PLUGIN_API getParameterCount() override {
      return static_cast<Steinberg::int32>(queues_.size());
    }
    Steinberg::Vst::IParamValueQueue* PLUGIN_API
    getParameterData(Steinberg::int32 index) override {
      if (index < 0 || index >= static_cast<Steinberg::int32>(queues_.size())) {
        return nullptr;
      }
      return queues_[index].get();
    }
    Steinberg::Vst::IParamValueQueue* PLUGIN_API addParameterData(
        const Steinberg::Vst::ParamID& id, Steinberg::int32& index) override {
      for (size_t i = 0; i < queues_.size(); ++i) {
        if (queues_[i]->getParameterId() == id) {
          index = static_cast<Steinberg::int32>(i);
          return queues_[i].get();
        }
      }
      index = static_cast<Steinberg::int32>(queues_.size());
      queues_.push_back(std::make_unique<VstParamValueQueue>(id));
      return queues_.back().get();
    }

   private:
    std::vector<std::unique_ptr<VstParamValueQueue>> queues_;
  };

  VstParameterChanges paramChanges;
  if (!pending_param_events_.empty()) {
    for (const auto& pev : pending_param_events_) {
      Steinberg::int32 q_idx = 0;
      auto* q = paramChanges.addParameterData(pev.param_id, q_idx);
      if (q) {
        Steinberg::int32 pt_idx = 0;
        int32_t off =
            std::clamp(pev.sample_offset, 0, std::max(0, numSamples - 1));
        q->addPoint(off,
                    static_cast<Steinberg::Vst::ParamValue>(pev.target_value),
                    pt_idx);
      }
    }
    pending_param_events_.clear();
  }

  data.inputParameterChanges =
      paramChanges.getParameterCount() > 0 ? &paramChanges : nullptr;
  data.outputParameterChanges = nullptr;
  data.inputEvents = &eventList;
  data.outputEvents = nullptr;
  data.processContext = &vstContext;

  CHECK(impl->processor != nullptr)
      << "process() called on unloaded plugin '" << impl->name << "'";
  impl->processor->process(data);
}

void Vst3Plugin::queueParamEvents(
    const std::vector<ParamAutomationEvent>& events) {
  for (const auto& ev : events) {
    pending_param_events_.push_back(ev);
    if (impl && impl->controller) {
      impl->controller->setParamNormalized(ev.param_id, ev.target_value);
    }
  }
}

int Vst3Plugin::getParameterCount() const {
  if (!impl->controller) return 0;
  return impl->controller->getParameterCount();
}

bool Vst3Plugin::getParameterInfo(int index, VstParamInfo& info) const {
  if (!impl->controller) return false;
  Steinberg::Vst::ParameterInfo vinfo = {};
  if (impl->controller->getParameterInfo(index, vinfo) ==
      Steinberg::kResultTrue) {
    info.id = vinfo.id;
    char buf[128];
    Steinberg::UString(vinfo.title, 128).toAscii(buf, 128);
    info.name = buf;
    info.defaultValue = vinfo.defaultNormalizedValue;
    return true;
  }
  return false;
}

void Vst3Plugin::setParameterValue(uint32_t id, double valueNormalized) {
  if (impl->controller) {
    impl->controller->setParamNormalized(id, valueNormalized);
  }
}

double Vst3Plugin::getParameterValue(uint32_t id) const {
  if (impl->controller) {
    return impl->controller->getParamNormalized(id);
  }
  return 0.0;
}
const std::string& Vst3Plugin::getName() const { return impl->name; }
const std::string& Vst3Plugin::getPath() const { return impl->path; }
int Vst3Plugin::getPluginIndex() const { return impl->pluginIndex; }
bool Vst3Plugin::isInstrument() const { return impl->isInstrument; }

int Vst3Plugin::getLatencySamples() const {
  if (!impl || !impl->processor) return 0;
  return static_cast<int>(impl->processor->getLatencySamples());
}

#if defined(__APPLE__)
#include <mach-o/dyld.h>
#elif defined(_WIN32)
#include <windows.h>
#endif

std::vector<PluginDescription> Vst3Plugin::listPluginsIsolated(
    const std::string& path) {
  LOG(INFO) << "ISOLATED SCAN: Starting scan for " << path;
  std::vector<PluginDescription> plugins;

  char executable_path[1024];
#if defined(__APPLE__)
  uint32_t size = sizeof(executable_path);
  if (_NSGetExecutablePath(executable_path, &size) != 0) {
    LOG(WARNING) << "ISOLATED SCAN: Could not find executable path, falling "
                    "back to in-process scan";
    return listPlugins(
        path);  // Fallback to same-process if we can't find ourselves
  }
#elif defined(_WIN32)
  if (GetModuleFileNameA(NULL, executable_path, sizeof(executable_path)) == 0) {
    LOG(WARNING) << "ISOLATED SCAN: GetModuleFileNameA failed, falling back to "
                    "in-process scan";
    return listPlugins(path);
  }
#else
  // Fallback for other platforms
  return listPlugins(path);
#endif

  char tmp_buf[L_tmpnam];
  std::string tmp_file = std::tmpnam(tmp_buf);
#ifdef _WIN32
  // On Windows, std::system runs cmd /c. If the command starts and ends with
  // quotes, they are stripped. We wrap the entire command in an extra set of
  // quotes.
  std::string cmd = std::string("\"\"") + executable_path +
                    "\" --stderrthreshold=2 --list=\"" + path + "\" > \"" +
                    tmp_file + "\"\"";
#else
  std::string cmd = std::string("\"") + executable_path +
                    "\" --stderrthreshold=2 --list=\"" + path + "\" > \"" +
                    tmp_file + "\"";
#endif

  LOG(INFO) << "ISOLATED SCAN: Running command: " << cmd;
  int ret = std::system(cmd.c_str());
  if (ret != 0) {
    LOG(ERROR) << "ISOLATED SCAN: Subprocess failed with exit code " << ret
               << " for " << path;
  }

  std::ifstream ifs(tmp_file);
  if (!ifs.is_open()) return plugins;

  std::string s;
  while (std::getline(ifs, s)) {
    std::vector<std::string> parts;
    size_t start = 0;
    while (true) {
      size_t pos = s.find(':', start);
      if (pos == std::string::npos) {
        parts.push_back(s.substr(start));
        break;
      }
      parts.push_back(s.substr(start, pos - start));
      start = pos + 1;
    }
    if (parts.size() >= 3) {
      bool all_digits = !parts[0].empty();
      for (char c : parts[0])
        if (!isdigit(c)) all_digits = false;
      if (all_digits) {
        int idx = std::stoi(parts[0]);
        std::string name = parts[1];
        std::string vendor = parts[2];
        if (!vendor.empty() && (vendor.back() == '\n' || vendor.back() == '\r'))
          vendor.pop_back();
        if (!vendor.empty() && (vendor.back() == '\n' || vendor.back() == '\r'))
          vendor.pop_back();

        bool is_inst = false;
        if (parts.size() >= 4) {
          std::string is_inst_str = parts[3];
          if (!is_inst_str.empty() &&
              (is_inst_str.back() == '\n' || is_inst_str.back() == '\r'))
            is_inst_str.pop_back();
          if (!is_inst_str.empty() &&
              (is_inst_str.back() == '\n' || is_inst_str.back() == '\r'))
            is_inst_str.pop_back();
          is_inst = (is_inst_str == "1");
        }
        plugins.push_back({idx, name, vendor, is_inst});
      }
    }
  }
  ifs.close();
  std::remove(tmp_file.c_str());
  LOG(INFO) << "ISOLATED SCAN: Found " << plugins.size() << " plugin(s) in "
            << path;
  return plugins;
}

bool Vst3Plugin::getState(std::vector<uint8_t>& state) const {
  if (!impl || !impl->component) {
    return false;
  }

  // 1. Get processor state
  Steinberg::MemoryStream compStream;
  if (impl->component->getState(&compStream) != Steinberg::kResultTrue) {
    return false;
  }

  // 2. Get controller state (optional)
  Steinberg::MemoryStream ctrlStream;
  bool hasCtrlState = false;
  if (impl->controller) {
    if (impl->controller->getState(&ctrlStream) == Steinberg::kResultTrue) {
      hasCtrlState = true;
    }
  }

  int32_t compSize = static_cast<int32_t>(compStream.getSize());
  int32_t ctrlSize =
      hasCtrlState ? static_cast<int32_t>(ctrlStream.getSize()) : 0;

  state.resize(sizeof(int32_t) * 2 + compSize + ctrlSize);

  uint8_t* ptr = state.data();
  std::memcpy(ptr, &compSize, sizeof(int32_t));
  ptr += sizeof(int32_t);

  if (compSize > 0) {
    std::memcpy(ptr, compStream.getData(), compSize);
    ptr += compSize;
  }

  std::memcpy(ptr, &ctrlSize, sizeof(int32_t));
  ptr += sizeof(int32_t);

  if (ctrlSize > 0) {
    std::memcpy(ptr, ctrlStream.getData(), ctrlSize);
  }

  return true;
}

bool Vst3Plugin::setState(const std::vector<uint8_t>& state) {
  if (!impl || !impl->component) {
    return false;
  }

  if (state.size() < sizeof(int32_t) * 2) {
    return false;
  }

  const uint8_t* ptr = state.data();
  int32_t compSize = 0;
  std::memcpy(&compSize, ptr, sizeof(int32_t));
  ptr += sizeof(int32_t);

  if (compSize < 0 || ptr + compSize > state.data() + state.size()) {
    return false;
  }

  const uint8_t* compData = ptr;
  ptr += compSize;

  int32_t ctrlSize = 0;
  if (ptr + sizeof(int32_t) <= state.data() + state.size()) {
    std::memcpy(&ctrlSize, ptr, sizeof(int32_t));
    ptr += sizeof(int32_t);
  }

  if (ctrlSize < 0 || ptr + ctrlSize > state.data() + state.size()) {
    return false;
  }

  const uint8_t* ctrlData = ptr;

  // Set component state
  if (compSize > 0) {
    Steinberg::MemoryStream compStream;
    int32_t written = 0;
    compStream.write((void*)compData, compSize, &written);
    compStream.seek(0, Steinberg::IBStream::kIBSeekSet, nullptr);
    if (impl->component->setState(&compStream) != Steinberg::kResultTrue) {
      LOG(WARNING) << "Vst3Plugin::setState: Failed to set component state";
    }

    // Also sync component state to controller
    if (impl->controller) {
      compStream.seek(0, Steinberg::IBStream::kIBSeekSet, nullptr);
      impl->controller->setComponentState(&compStream);
    }
  }

  // Set controller state
  if (ctrlSize > 0 && impl->controller) {
    Steinberg::MemoryStream ctrlStream;
    int32_t written = 0;
    ctrlStream.write((void*)ctrlData, ctrlSize, &written);
    ctrlStream.seek(0, Steinberg::IBStream::kIBSeekSet, nullptr);
    if (impl->controller->setState(&ctrlStream) != Steinberg::kResultTrue) {
      LOG(WARNING) << "Vst3Plugin::setState: Failed to set controller state";
    }
  }

  return true;
}

}  // namespace hibiki
