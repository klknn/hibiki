#include "engine/effects/builtin_kumi.hpp"

#include <algorithm>
#include <cmath>
#include <cstring>

#include "engine/effects/registry.hpp"
#include "engine/instruments/registry.hpp"

namespace hibiki {

static const std::string kKumiName = BuiltinKumi::kName;
static const std::string kKumiPath = BuiltinKumi::kPath;
static constexpr float kButterworthQ = 0.70710678f;

void BuiltinKumi::StereoDelayLine::setDelay(int samples) {
  int clamped = std::max(0, samples);
  if (clamped == delay_samples &&
      buf_l.size() == static_cast<size_t>(clamped + 1)) {
    return;
  }
  delay_samples = clamped;
  buf_l.assign(static_cast<size_t>(delay_samples + 1), 0.0f);
  buf_r.assign(static_cast<size_t>(delay_samples + 1), 0.0f);
  write_pos = 0;
}

void BuiltinKumi::StereoDelayLine::reset() {
  std::fill(buf_l.begin(), buf_l.end(), 0.0f);
  std::fill(buf_r.begin(), buf_r.end(), 0.0f);
  write_pos = 0;
}

void BuiltinKumi::StereoDelayLine::process(float* l, float* r,
                                           int num_samples) {
  if (delay_samples <= 0 || num_samples <= 0) return;
  const size_t n = buf_l.size();
  if (n <= static_cast<size_t>(delay_samples)) return;
  for (int i = 0; i < num_samples; ++i) {
    buf_l[write_pos] = l[i];
    buf_r[write_pos] = r[i];
    size_t read_pos = (write_pos + n - static_cast<size_t>(delay_samples)) % n;
    l[i] = buf_l[read_pos];
    r[i] = buf_r[read_pos];
    write_pos = (write_pos + 1) % n;
  }
}

BuiltinKumi::BuiltinKumi() {
  for (int i = 0; i < kNumMacros; ++i) {
    params_[i] = 0.0;
  }
  params_[P_ROUTING_MODE] = 0.0;   // ROUTE_PARALLEL
  params_[P_LOW_MID_FREQ] = 0.5;   // 200 Hz
  params_[P_MID_HIGH_FREQ] = 0.5;  // ~2828 Hz
  params_[P_DRY_WET] = 1.0;        // 100% wet
  params_[P_OUTPUT_GAIN] = 0.5;    // 0 dB
  params_[P_ENABLE] = 1.0;         // enabled
  updateCrossoverFilters();
}

BuiltinKumi::~BuiltinKumi() = default;

bool BuiltinKumi::load(const std::string& /*path*/, int /*plugin_index*/,
                       double sample_rate) {
  sample_rate_ = sample_rate > 0.0 ? sample_rate : 44100.0;
  for (int i = 0; i < 2; ++i) {
    lp1_l_[i].reset();
    lp1_r_[i].reset();
    hp1_l_[i].reset();
    hp1_r_[i].reset();
    lp2_l_[i].reset();
    lp2_r_[i].reset();
    hp2_l_[i].reset();
    hp2_r_[i].reset();
    ap2_lp_l_[i].reset();
    ap2_lp_r_[i].reset();
    ap2_hp_l_[i].reset();
    ap2_hp_r_[i].reset();
  }
  updateCrossoverFilters();
  dry_pdc_delay_.reset();
  for (auto& chain : chains_) {
    chain.pdc_delay.reset();
    for (size_t i = 0; i < chain.plugins.size(); ++i) {
      if (chain.plugins[i]) {
        chain.plugins[i]->load(chain.plugin_paths[i], 0, sample_rate_);
      }
    }
  }
  return true;
}

void BuiltinKumi::ensureScratchBuffers(int num_samples) {
  size_t need = static_cast<size_t>(std::max(1, num_samples));
  if (scratch_in_l_.size() >= need) return;
  scratch_in_l_.resize(need, 0.0f);
  scratch_in_r_.resize(need, 0.0f);
  scratch_a_l_.resize(need, 0.0f);
  scratch_a_r_.resize(need, 0.0f);
  scratch_b_l_.resize(need, 0.0f);
  scratch_b_r_.resize(need, 0.0f);
  scratch_sum_l_.resize(need, 0.0f);
  scratch_sum_r_.resize(need, 0.0f);
  for (int b = 0; b < 3; ++b) {
    band_l_[b].resize(need, 0.0f);
    band_r_[b].resize(need, 0.0f);
  }
}

void BuiltinKumi::updateCrossoverFilters() {
  float f_low = normToLowMidHz(params_[P_LOW_MID_FREQ]);
  float f_high = normToMidHighHz(params_[P_MID_HIGH_FREQ]);
  if (f_high < f_low * 1.1f) {
    f_high = std::min(18000.0f, f_low * 1.1f);
  }
  float sr = static_cast<float>(sample_rate_);
  for (int i = 0; i < 2; ++i) {
    lp1_l_[i].setParams(BiquadFilter::Type::LOWPASS, f_low, kButterworthQ, 0.0f,
                        sr);
    lp1_r_[i].setParams(BiquadFilter::Type::LOWPASS, f_low, kButterworthQ, 0.0f,
                        sr);
    hp1_l_[i].setParams(BiquadFilter::Type::HIGHPASS, f_low, kButterworthQ,
                        0.0f, sr);
    hp1_r_[i].setParams(BiquadFilter::Type::HIGHPASS, f_low, kButterworthQ,
                        0.0f, sr);

    lp2_l_[i].setParams(BiquadFilter::Type::LOWPASS, f_high, kButterworthQ,
                        0.0f, sr);
    lp2_r_[i].setParams(BiquadFilter::Type::LOWPASS, f_high, kButterworthQ,
                        0.0f, sr);
    hp2_l_[i].setParams(BiquadFilter::Type::HIGHPASS, f_high, kButterworthQ,
                        0.0f, sr);
    hp2_r_[i].setParams(BiquadFilter::Type::HIGHPASS, f_high, kButterworthQ,
                        0.0f, sr);

    // Phase-alignment allpass for Low band = LP2^2 + HP2^2
    ap2_lp_l_[i].setParams(BiquadFilter::Type::LOWPASS, f_high, kButterworthQ,
                           0.0f, sr);
    ap2_lp_r_[i].setParams(BiquadFilter::Type::LOWPASS, f_high, kButterworthQ,
                           0.0f, sr);
    ap2_hp_l_[i].setParams(BiquadFilter::Type::HIGHPASS, f_high, kButterworthQ,
                           0.0f, sr);
    ap2_hp_r_[i].setParams(BiquadFilter::Type::HIGHPASS, f_high, kButterworthQ,
                           0.0f, sr);
  }
}

int BuiltinKumi::computeChainLatency(const Chain& chain) const {
  int total = 0;
  for (const auto& p : chain.plugins) {
    if (p) total += std::max(0, p->getLatencySamples());
  }
  return total;
}

bool BuiltinKumi::isChainActive(int chain_index, bool any_solo) const {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size())) {
    return false;
  }
  const Chain& c = chains_[chain_index];
  if (c.muted) return false;
  if (any_solo && !c.solo) return false;
  return true;
}

int BuiltinKumi::getLatencySamples() const {
  if (params_[P_ENABLE] < 0.5 || chains_.empty()) return 0;
  bool any_solo = false;
  for (const auto& c : chains_) {
    if (c.solo) {
      any_solo = true;
      break;
    }
  }
  RoutingMode mode = getRoutingMode();
  if (mode == ROUTE_SERIAL) {
    int sum = 0;
    for (int i = 0; i < static_cast<int>(chains_.size()); ++i) {
      if (isChainActive(i, any_solo)) {
        sum += computeChainLatency(chains_[i]);
      }
    }
    return sum;
  }
  int max_lat = 0;
  for (int i = 0; i < static_cast<int>(chains_.size()); ++i) {
    if (isChainActive(i, any_solo)) {
      max_lat = std::max(max_lat, computeChainLatency(chains_[i]));
    }
  }
  return max_lat;
}

void BuiltinKumi::process(float** inputs, float** outputs, int num_samples,
                          const HostProcessContext& context,
                          const std::vector<MidiNoteEvent>& events,
                          float** sidechain) {
  if (!outputs || !outputs[0] || !outputs[1] || num_samples <= 0) return;

  if (context.sampleRate > 0.0 &&
      std::fabs(context.sampleRate - sample_rate_) > 1e-3) {
    sample_rate_ = context.sampleRate;
    updateCrossoverFilters();
  }

  const size_t nbytes = static_cast<size_t>(num_samples) * sizeof(float);
  if (params_[P_ENABLE] < 0.5 || chains_.empty()) {
    if (inputs && inputs[0] && inputs[1]) {
      if (outputs[0] != inputs[0]) std::memcpy(outputs[0], inputs[0], nbytes);
      if (outputs[1] != inputs[1]) std::memcpy(outputs[1], inputs[1], nbytes);
    } else {
      std::memset(outputs[0], 0, nbytes);
      std::memset(outputs[1], 0, nbytes);
    }
    return;
  }

  ensureScratchBuffers(num_samples);
  if (inputs && inputs[0] && inputs[1]) {
    std::memcpy(scratch_in_l_.data(), inputs[0], nbytes);
    std::memcpy(scratch_in_r_.data(), inputs[1], nbytes);
  } else {
    std::memset(scratch_in_l_.data(), 0, nbytes);
    std::memset(scratch_in_r_.data(), 0, nbytes);
  }

  bool any_solo = false;
  for (const auto& c : chains_) {
    if (c.solo) {
      any_solo = true;
      break;
    }
  }

  const RoutingMode mode = getRoutingMode();
  const int total_lat = getLatencySamples();

  auto computePanGains = [](float pan, float& gl, float& gr) {
    float p = std::clamp(pan, -1.0f, 1.0f);
    gl = (p > 0.0f) ? (1.0f - p) : 1.0f;
    gr = (p < 0.0f) ? (1.0f + p) : 1.0f;
  };

  if (mode == ROUTE_SERIAL) {
    std::memcpy(scratch_a_l_.data(), scratch_in_l_.data(), nbytes);
    std::memcpy(scratch_a_r_.data(), scratch_in_r_.data(), nbytes);

    for (int ci = 0; ci < static_cast<int>(chains_.size()); ++ci) {
      if (!isChainActive(ci, any_solo)) continue;
      Chain& chain = chains_[ci];

      // Save chain dry input in scratch_sum temporarily if needed
      const bool blend_dry = chain.dry_wet < 0.9999f;
      if (blend_dry) {
        std::memcpy(scratch_sum_l_.data(), scratch_a_l_.data(), nbytes);
        std::memcpy(scratch_sum_r_.data(), scratch_a_r_.data(), nbytes);
      }

      for (auto& plugin : chain.plugins) {
        if (!plugin) continue;
        float* in_p[2] = {scratch_a_l_.data(), scratch_a_r_.data()};
        float* out_p[2] = {scratch_b_l_.data(), scratch_b_r_.data()};
        plugin->process(in_p, out_p, num_samples, context, events, sidechain);
        std::swap(scratch_a_l_, scratch_b_l_);
        std::swap(scratch_a_r_, scratch_b_r_);
      }

      float gl = 1.0f, gr = 1.0f;
      computePanGains(chain.pan, gl, gr);
      gl *= chain.gain;
      gr *= chain.gain;
      const float wet = std::clamp(chain.dry_wet, 0.0f, 1.0f);
      const float dry = 1.0f - wet;

      for (int i = 0; i < num_samples; ++i) {
        float l = scratch_a_l_[i];
        float r = scratch_a_r_[i];
        if (blend_dry) {
          l = scratch_sum_l_[i] * dry + l * wet;
          r = scratch_sum_r_[i] * dry + r * wet;
        }
        scratch_a_l_[i] = l * gl;
        scratch_a_r_[i] = r * gr;
      }
    }
    std::memcpy(scratch_sum_l_.data(), scratch_a_l_.data(), nbytes);
    std::memcpy(scratch_sum_r_.data(), scratch_a_r_.data(), nbytes);
  } else {
    // ROUTE_PARALLEL or ROUTE_MULTIBAND_3
    if (mode == ROUTE_MULTIBAND_3) {
      for (int i = 0; i < num_samples; ++i) {
        float xl = scratch_in_l_[i];
        float xr = scratch_in_r_[i];

        float low_raw_l = lp1_l_[1].process(lp1_l_[0].process(xl));
        float low_raw_r = lp1_r_[1].process(lp1_r_[0].process(xr));
        float mh_l = hp1_l_[1].process(hp1_l_[0].process(xl));
        float mh_r = hp1_r_[1].process(hp1_r_[0].process(xr));

        band_l_[1][i] = lp2_l_[1].process(lp2_l_[0].process(mh_l));
        band_r_[1][i] = lp2_r_[1].process(lp2_r_[0].process(mh_r));
        band_l_[2][i] = hp2_l_[1].process(hp2_l_[0].process(mh_l));
        band_r_[2][i] = hp2_r_[1].process(hp2_r_[0].process(mh_r));

        // Phase-matched Low band via AP2 = LP2^2 + HP2^2
        band_l_[0][i] = ap2_lp_l_[1].process(ap2_lp_l_[0].process(low_raw_l)) +
                        ap2_hp_l_[1].process(ap2_hp_l_[0].process(low_raw_l));
        band_r_[0][i] = ap2_lp_r_[1].process(ap2_lp_r_[0].process(low_raw_r)) +
                        ap2_hp_r_[1].process(ap2_hp_r_[0].process(low_raw_r));
      }
    }

    std::memset(scratch_sum_l_.data(), 0, nbytes);
    std::memset(scratch_sum_r_.data(), 0, nbytes);

    for (int ci = 0; ci < static_cast<int>(chains_.size()); ++ci) {
      if (!isChainActive(ci, any_solo)) continue;
      Chain& chain = chains_[ci];

      const float* src_l = (mode == ROUTE_MULTIBAND_3 && ci < 3)
                               ? band_l_[ci].data()
                               : scratch_in_l_.data();
      const float* src_r = (mode == ROUTE_MULTIBAND_3 && ci < 3)
                               ? band_r_[ci].data()
                               : scratch_in_r_.data();
      std::memcpy(scratch_a_l_.data(), src_l, nbytes);
      std::memcpy(scratch_a_r_.data(), src_r, nbytes);

      for (auto& plugin : chain.plugins) {
        if (!plugin) continue;
        float* in_p[2] = {scratch_a_l_.data(), scratch_a_r_.data()};
        float* out_p[2] = {scratch_b_l_.data(), scratch_b_r_.data()};
        plugin->process(in_p, out_p, num_samples, context, events, sidechain);
        std::swap(scratch_a_l_, scratch_b_l_);
        std::swap(scratch_a_r_, scratch_b_r_);
      }

      // Per-chain dry/wet mix
      const float wet = std::clamp(chain.dry_wet, 0.0f, 1.0f);
      if (wet < 0.9999f) {
        const float dry = 1.0f - wet;
        for (int i = 0; i < num_samples; ++i) {
          scratch_a_l_[i] = src_l[i] * dry + scratch_a_l_[i] * wet;
          scratch_a_r_[i] = src_r[i] * dry + scratch_a_r_[i] * wet;
        }
      }

      // Automatic parallel PDC alignment for shorter chains
      int chain_lat = computeChainLatency(chain);
      int comp = std::max(0, total_lat - chain_lat);
      chain.pdc_delay.setDelay(comp);
      if (comp > 0) {
        chain.pdc_delay.process(scratch_a_l_.data(), scratch_a_r_.data(),
                                num_samples);
      }

      float gl = 1.0f, gr = 1.0f;
      computePanGains(chain.pan, gl, gr);
      gl *= chain.gain;
      gr *= chain.gain;

      for (int i = 0; i < num_samples; ++i) {
        scratch_sum_l_[i] += scratch_a_l_[i] * gl;
        scratch_sum_r_[i] += scratch_a_r_[i] * gr;
      }
    }
  }

  // Master dry/wet (PDC-aligned) + output gain
  const float master_wet =
      std::clamp(static_cast<float>(params_[P_DRY_WET]), 0.0f, 1.0f);
  const float gain_db =
      static_cast<float>((params_[P_OUTPUT_GAIN] - 0.5) * 48.0);
  const float out_gain =
      (std::fabs(gain_db) < 1e-4f) ? 1.0f : std::pow(10.0f, gain_db / 20.0f);

  if (master_wet < 0.9999f) {
    dry_pdc_delay_.setDelay(total_lat);
    if (total_lat > 0) {
      dry_pdc_delay_.process(scratch_in_l_.data(), scratch_in_r_.data(),
                             num_samples);
    }
    const float master_dry = 1.0f - master_wet;
    for (int i = 0; i < num_samples; ++i) {
      outputs[0][i] =
          (scratch_in_l_[i] * master_dry + scratch_sum_l_[i] * master_wet) *
          out_gain;
      outputs[1][i] =
          (scratch_in_r_[i] * master_dry + scratch_sum_r_[i] * master_wet) *
          out_gain;
    }
  } else {
    for (int i = 0; i < num_samples; ++i) {
      outputs[0][i] = scratch_sum_l_[i] * out_gain;
      outputs[1][i] = scratch_sum_r_[i] * out_gain;
    }
  }
}

int BuiltinKumi::getParameterCount() const { return kTotalParams; }

bool BuiltinKumi::getParameterInfo(int index, VstParamInfo& info) const {
  if (index < 0 || index >= kTotalParams) return false;
  static const char* kParamNames[kTotalParams] = {
      "Macro 1",       "Macro 2", "Macro 3",     "Macro 4",      "Macro 5",
      "Macro 6",       "Macro 7", "Macro 8",     "Routing Mode", "Low-Mid Freq",
      "Mid-High Freq", "Dry/Wet", "Output Gain", "Enable",
  };
  static const double kDefaults[kTotalParams] = {
      0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.0, 0.5, 0.5, 1.0, 0.5, 1.0,
  };
  info.id = static_cast<uint32_t>(index);
  info.name = kParamNames[index];
  info.defaultValue = kDefaults[index];
  return true;
}

void BuiltinKumi::setParameterValue(uint32_t id, double value) {
  if (id >= static_cast<uint32_t>(kTotalParams)) return;
  params_[id] = std::clamp(value, 0.0, 1.0);
  if (id < static_cast<uint32_t>(kNumMacros)) {
    applyMacro(static_cast<int>(id));
  } else if (id == P_LOW_MID_FREQ || id == P_MID_HIGH_FREQ) {
    updateCrossoverFilters();
  }
}

double BuiltinKumi::getParameterValue(uint32_t id) const {
  if (id >= static_cast<uint32_t>(kTotalParams)) return 0.0;
  return params_[id];
}

const std::string& BuiltinKumi::getName() const { return kKumiName; }
const std::string& BuiltinKumi::getPath() const { return kKumiPath; }
int BuiltinKumi::getPluginIndex() const { return 0; }
bool BuiltinKumi::isInstrument() const { return false; }

int BuiltinKumi::addChain(const std::string& name) {
  Chain c;
  c.name =
      name.empty() ? ("Chain " + std::to_string(chains_.size() + 1)) : name;
  chains_.push_back(std::move(c));
  return static_cast<int>(chains_.size()) - 1;
}

bool BuiltinKumi::removeChain(int chain_index) {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size())) {
    return false;
  }
  chains_.erase(chains_.begin() + chain_index);
  return true;
}

void BuiltinKumi::clearChains() { chains_.clear(); }

int BuiltinKumi::getChainCount() const {
  return static_cast<int>(chains_.size());
}

int BuiltinKumi::addPluginToChain(int chain_index,
                                  std::unique_ptr<IPlugin> plugin,
                                  const std::string& path) {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size()) ||
      !plugin) {
    return -1;
  }
  std::string resolved_path = path.empty() ? plugin->getPath() : path;
  chains_[chain_index].plugins.push_back(std::move(plugin));
  chains_[chain_index].plugin_paths.push_back(std::move(resolved_path));
  return static_cast<int>(chains_[chain_index].plugins.size()) - 1;
}

int BuiltinKumi::addBuiltinPluginToChain(int chain_index,
                                         const std::string& builtin_path) {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size())) {
    return -1;
  }
  std::unique_ptr<IPlugin> plugin = createBuiltinEffect(builtin_path);
  if (!plugin) {
    plugin = createBuiltinInstrument(builtin_path);
  }
  if (!plugin) return -1;
  if (!plugin->load(builtin_path, 0, sample_rate_)) return -1;
  return addPluginToChain(chain_index, std::move(plugin), builtin_path);
}

IPlugin* BuiltinKumi::getPlugin(int chain_index, int plugin_index) const {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size())) {
    return nullptr;
  }
  const auto& plugins = chains_[chain_index].plugins;
  if (plugin_index < 0 || plugin_index >= static_cast<int>(plugins.size())) {
    return nullptr;
  }
  return plugins[plugin_index].get();
}

int BuiltinKumi::getChainPluginCount(int chain_index) const {
  if (chain_index < 0 || chain_index >= static_cast<int>(chains_.size())) {
    return 0;
  }
  return static_cast<int>(chains_[chain_index].plugins.size());
}

void BuiltinKumi::setChainMute(int chain_index, bool muted) {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    chains_[chain_index].muted = muted;
  }
}

bool BuiltinKumi::isChainMuted(int chain_index) const {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    return chains_[chain_index].muted;
  }
  return false;
}

void BuiltinKumi::setChainSolo(int chain_index, bool solo) {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    chains_[chain_index].solo = solo;
  }
}

bool BuiltinKumi::isChainSolo(int chain_index) const {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    return chains_[chain_index].solo;
  }
  return false;
}

void BuiltinKumi::setChainGain(int chain_index, float gain) {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    chains_[chain_index].gain = std::max(0.0f, gain);
  }
}

float BuiltinKumi::getChainGain(int chain_index) const {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    return chains_[chain_index].gain;
  }
  return 1.0f;
}

void BuiltinKumi::setChainPan(int chain_index, float pan) {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    chains_[chain_index].pan = std::clamp(pan, -1.0f, 1.0f);
  }
}

float BuiltinKumi::getChainPan(int chain_index) const {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    return chains_[chain_index].pan;
  }
  return 0.0f;
}

void BuiltinKumi::setChainDryWet(int chain_index, float mix) {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    chains_[chain_index].dry_wet = std::clamp(mix, 0.0f, 1.0f);
  }
}

float BuiltinKumi::getChainDryWet(int chain_index) const {
  if (chain_index >= 0 && chain_index < static_cast<int>(chains_.size())) {
    return chains_[chain_index].dry_wet;
  }
  return 1.0f;
}

int BuiltinKumi::addMacroMapping(const MacroTarget& target) {
  if (target.macro_index < 0 || target.macro_index >= kNumMacros) return -1;
  macro_targets_.push_back(target);
  return static_cast<int>(macro_targets_.size()) - 1;
}

void BuiltinKumi::clearMacroMappings(int macro_index) {
  if (macro_index < 0) {
    macro_targets_.clear();
    return;
  }
  macro_targets_.erase(
      std::remove_if(macro_targets_.begin(), macro_targets_.end(),
                     [macro_index](const MacroTarget& t) {
                       return t.macro_index == macro_index;
                     }),
      macro_targets_.end());
}

const std::vector<BuiltinKumi::MacroTarget>& BuiltinKumi::getMacroMappings()
    const {
  return macro_targets_;
}

float BuiltinKumi::applyMacroCurve(float norm, MacroCurve curve) {
  float t = std::clamp(norm, 0.0f, 1.0f);
  switch (curve) {
    case MacroCurve::LINEAR:
      return t;
    case MacroCurve::EXPONENTIAL:
      return t * t;
    case MacroCurve::LOGARITHMIC:
      return std::sqrt(t);
    case MacroCurve::S_CURVE:
      return t * t * (3.0f - 2.0f * t);
  }
  return t;
}

void BuiltinKumi::applyMacro(int macro_index) {
  if (macro_index < 0 || macro_index >= kNumMacros) return;
  const float norm = static_cast<float>(params_[macro_index]);
  for (const auto& t : macro_targets_) {
    if (t.macro_index != macro_index) continue;
    IPlugin* p = getPlugin(t.chain_index, t.plugin_index);
    if (!p) continue;
    float curved = applyMacroCurve(norm, t.curve);
    float mapped = t.min_val + (t.max_val - t.min_val) * curved;
    p->setParameterValue(t.param_id,
                         static_cast<double>(std::clamp(mapped, 0.0f, 1.0f)));
  }
}

float BuiltinKumi::normToLowMidHz(double norm) {
  float t = std::clamp(static_cast<float>(norm), 0.0f, 1.0f);
  return 20.0f * std::pow(100.0f, t);  // 20 Hz .. 2000 Hz
}

float BuiltinKumi::normToMidHighHz(double norm) {
  float t = std::clamp(static_cast<float>(norm), 0.0f, 1.0f);
  return 500.0f * std::pow(32.0f, t);  // 500 Hz .. 16000 Hz
}

BuiltinKumi::RoutingMode BuiltinKumi::getRoutingMode() const {
  int idx = static_cast<int>(std::lround(params_[P_ROUTING_MODE] * 2.0));
  idx = std::clamp(idx, 0, 2);
  return static_cast<RoutingMode>(idx);
}

void BuiltinKumi::setRoutingMode(RoutingMode mode) {
  params_[P_ROUTING_MODE] = static_cast<double>(mode) / 2.0;
}

bool BuiltinKumi::getState(std::vector<uint8_t>& state) const {
  state.clear();
  auto appendBytes = [&](const void* ptr, size_t n) {
    const auto* b = static_cast<const uint8_t*>(ptr);
    state.insert(state.end(), b, b + n);
  };
  auto appendString = [&](const std::string& s) {
    uint32_t len = static_cast<uint32_t>(s.size());
    appendBytes(&len, sizeof(len));
    if (len > 0) appendBytes(s.data(), len);
  };

  const char magic[4] = {'K', 'U', 'M', 'I'};
  uint32_t version = 1;
  uint32_t param_count = kTotalParams;
  appendBytes(magic, 4);
  appendBytes(&version, sizeof(version));
  appendBytes(&param_count, sizeof(param_count));
  for (int i = 0; i < kTotalParams; ++i) {
    float v = static_cast<float>(params_[i]);
    appendBytes(&v, sizeof(v));
  }

  uint32_t chain_count = static_cast<uint32_t>(chains_.size());
  appendBytes(&chain_count, sizeof(chain_count));
  for (const auto& c : chains_) {
    appendString(c.name);
    uint8_t flags = (c.muted ? 1u : 0u) | (c.solo ? 2u : 0u);
    appendBytes(&flags, sizeof(flags));
    appendBytes(&c.gain, sizeof(c.gain));
    appendBytes(&c.pan, sizeof(c.pan));
    appendBytes(&c.dry_wet, sizeof(c.dry_wet));
    uint32_t pcount = static_cast<uint32_t>(c.plugins.size());
    appendBytes(&pcount, sizeof(pcount));
    for (size_t pi = 0; pi < c.plugins.size(); ++pi) {
      appendString(c.plugin_paths[pi]);
      std::vector<uint8_t> pstate;
      if (c.plugins[pi]) c.plugins[pi]->getState(pstate);
      uint32_t slen = static_cast<uint32_t>(pstate.size());
      appendBytes(&slen, sizeof(slen));
      if (slen > 0) appendBytes(pstate.data(), slen);
    }
  }

  uint32_t macro_count = static_cast<uint32_t>(macro_targets_.size());
  appendBytes(&macro_count, sizeof(macro_count));
  for (const auto& m : macro_targets_) {
    int32_t mi = m.macro_index;
    int32_t ci = m.chain_index;
    int32_t pi = m.plugin_index;
    uint32_t pid = m.param_id;
    uint8_t curve = static_cast<uint8_t>(m.curve);
    appendBytes(&mi, sizeof(mi));
    appendBytes(&ci, sizeof(ci));
    appendBytes(&pi, sizeof(pi));
    appendBytes(&pid, sizeof(pid));
    appendBytes(&m.min_val, sizeof(m.min_val));
    appendBytes(&m.max_val, sizeof(m.max_val));
    appendBytes(&curve, sizeof(curve));
  }
  return true;
}

bool BuiltinKumi::setState(const std::vector<uint8_t>& state) {
  size_t off = 0;
  auto readBytes = [&](void* dst, size_t n) -> bool {
    if (off + n > state.size()) return false;
    std::memcpy(dst, state.data() + off, n);
    off += n;
    return true;
  };
  auto readString = [&](std::string& out) -> bool {
    uint32_t len = 0;
    if (!readBytes(&len, sizeof(len)) || len > 4096) return false;
    out.resize(len);
    if (len > 0 && !readBytes(out.data(), len)) return false;
    return true;
  };

  char magic[4] = {};
  uint32_t version = 0;
  uint32_t param_count = 0;
  if (!readBytes(magic, 4) || std::memcmp(magic, "KUMI", 4) != 0) return false;
  if (!readBytes(&version, sizeof(version)) || version != 1) return false;
  if (!readBytes(&param_count, sizeof(param_count)) ||
      param_count != kTotalParams) {
    return false;
  }
  float pvals[kTotalParams] = {};
  if (!readBytes(pvals, sizeof(pvals))) return false;

  uint32_t chain_count = 0;
  if (!readBytes(&chain_count, sizeof(chain_count)) || chain_count > 64) {
    return false;
  }

  chains_.clear();
  macro_targets_.clear();

  for (uint32_t ci = 0; ci < chain_count; ++ci) {
    std::string cname;
    uint8_t flags = 0;
    float gain = 1.0f, pan = 0.0f, dry_wet = 1.0f;
    uint32_t pcount = 0;
    if (!readString(cname) || !readBytes(&flags, sizeof(flags)) ||
        !readBytes(&gain, sizeof(gain)) || !readBytes(&pan, sizeof(pan)) ||
        !readBytes(&dry_wet, sizeof(dry_wet)) ||
        !readBytes(&pcount, sizeof(pcount)) || pcount > 64) {
      return false;
    }
    int idx = addChain(cname);
    chains_[idx].muted = (flags & 1u) != 0;
    chains_[idx].solo = (flags & 2u) != 0;
    chains_[idx].gain = gain;
    chains_[idx].pan = pan;
    chains_[idx].dry_wet = dry_wet;
    for (uint32_t pi = 0; pi < pcount; ++pi) {
      std::string ppath;
      uint32_t slen = 0;
      if (!readString(ppath) || !readBytes(&slen, sizeof(slen)) ||
          slen > 16u * 1024u * 1024u) {
        return false;
      }
      std::vector<uint8_t> pstate(slen);
      if (slen > 0 && !readBytes(pstate.data(), slen)) return false;
      int pidx = addBuiltinPluginToChain(idx, ppath);
      if (pidx >= 0 && !pstate.empty()) {
        if (auto* p = getPlugin(idx, pidx)) {
          p->setState(pstate);
        }
      }
    }
  }

  uint32_t macro_count = 0;
  if (!readBytes(&macro_count, sizeof(macro_count)) || macro_count > 512) {
    return false;
  }
  for (uint32_t i = 0; i < macro_count; ++i) {
    int32_t mi = 0, ci = 0, pi = 0;
    uint32_t pid = 0;
    float min_v = 0.0f, max_v = 1.0f;
    uint8_t curve = 0;
    if (!readBytes(&mi, sizeof(mi)) || !readBytes(&ci, sizeof(ci)) ||
        !readBytes(&pi, sizeof(pi)) || !readBytes(&pid, sizeof(pid)) ||
        !readBytes(&min_v, sizeof(min_v)) ||
        !readBytes(&max_v, sizeof(max_v)) ||
        !readBytes(&curve, sizeof(curve))) {
      return false;
    }
    MacroTarget mt;
    mt.macro_index = mi;
    mt.chain_index = ci;
    mt.plugin_index = pi;
    mt.param_id = pid;
    mt.min_val = min_v;
    mt.max_val = max_v;
    mt.curve = static_cast<MacroCurve>(std::min<uint8_t>(curve, 3));
    addMacroMapping(mt);
  }

  for (int i = 0; i < kTotalParams; ++i) {
    params_[i] = std::clamp(static_cast<double>(pvals[i]), 0.0, 1.0);
  }
  updateCrossoverFilters();
  for (int m = 0; m < kNumMacros; ++m) {
    applyMacro(m);
  }
  return true;
}

}  // namespace hibiki
