#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/core/biquad_filter.hpp"
#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/// Modular Parallel / Multiband Macro Rack (FL Patcher / Ableton Audio Effect
/// Rack inspired).
/// Hosts arbitrary parallel, serial, or 3-band Linkwitz-Riley (LR4) chains of
/// any IPlugin inside a single track slot, with 8 Macro knobs mappable to
/// multiple nested plugin parameters along configurable curves, per-chain
/// solo/mute/gain/pan/dry-wet, and automatic parallel PDC alignment.
class BuiltinKumi : public IPlugin {
 public:
  static constexpr int kNumMacros = 8;
  static constexpr int kTotalParams = 14;
  static constexpr const char* kPath = "builtin://kumi";
  static constexpr const char* kName = "Kumi";

  enum RoutingMode {
    ROUTE_PARALLEL = 0,
    ROUTE_SERIAL = 1,
    ROUTE_MULTIBAND_3 = 2,
  };

  enum class MacroCurve : uint8_t {
    LINEAR = 0,
    EXPONENTIAL = 1,
    LOGARITHMIC = 2,
    S_CURVE = 3,
  };

  enum ParamId {
    P_MACRO_1 = 0,
    P_MACRO_2 = 1,
    P_MACRO_3 = 2,
    P_MACRO_4 = 3,
    P_MACRO_5 = 4,
    P_MACRO_6 = 5,
    P_MACRO_7 = 6,
    P_MACRO_8 = 7,
    P_ROUTING_MODE = 8,
    P_LOW_MID_FREQ = 9,
    P_MID_HIGH_FREQ = 10,
    P_DRY_WET = 11,
    P_OUTPUT_GAIN = 12,
    P_ENABLE = 13,
  };

  struct MacroTarget {
    int macro_index = 0;   // 0..7
    int chain_index = 0;   // index into chains_
    int plugin_index = 0;  // index into chain.plugins
    uint32_t param_id = 0;
    float min_val = 0.0f;
    float max_val = 1.0f;
    MacroCurve curve = MacroCurve::LINEAR;
  };

  BuiltinKumi();
  ~BuiltinKumi() override;

  bool load(const std::string& path, int plugin_index = 0,
            double sample_rate = 44100.0) override;
  void showEditor() override {}
  void stopEditor() override {}
  void process(float** inputs, float** outputs, int num_samples,
               const HostProcessContext& context,
               const std::vector<MidiNoteEvent>& events,
               float** sidechain = nullptr) override;

  int getParameterCount() const override;
  bool getParameterInfo(int index, VstParamInfo& info) const override;
  void setParameterValue(uint32_t id, double value) override;
  double getParameterValue(uint32_t id) const override;
  const std::string& getName() const override;
  const std::string& getPath() const override;
  int getPluginIndex() const override;
  bool isInstrument() const override;
  int getLatencySamples() const override;

  bool getState(std::vector<uint8_t>& state) const override;
  bool setState(const std::vector<uint8_t>& state) override;

  // --- Modular Chain Management ---

  /// Adds a new chain to the rack and returns its chain index.
  int addChain(const std::string& name = "");
  bool removeChain(int chain_index);
  void clearChains();
  int getChainCount() const;

  /// Appends an already-instantiated IPlugin to the given chain and returns
  /// its plugin index within the chain (-1 on invalid chain_index).
  int addPluginToChain(int chain_index, std::unique_ptr<IPlugin> plugin,
                       const std::string& path = "");

  /// Instantiates a built-in plugin by URI (e.g. "builtin://eq") and appends
  /// it to the given chain. Returns plugin index or -1 on failure.
  int addBuiltinPluginToChain(int chain_index, const std::string& builtin_path);

  IPlugin* getPlugin(int chain_index, int plugin_index) const;
  int getChainPluginCount(int chain_index) const;

  void setChainMute(int chain_index, bool muted);
  bool isChainMuted(int chain_index) const;
  void setChainSolo(int chain_index, bool solo);
  bool isChainSolo(int chain_index) const;
  void setChainGain(int chain_index, float gain);
  float getChainGain(int chain_index) const;
  void setChainPan(int chain_index, float pan);
  float getChainPan(int chain_index) const;
  void setChainDryWet(int chain_index, float mix);
  float getChainDryWet(int chain_index) const;

  // --- Macro Mapping ---

  int addMacroMapping(const MacroTarget& target);
  void clearMacroMappings(int macro_index = -1);
  const std::vector<MacroTarget>& getMacroMappings() const;

  // --- Helpers ---
  static float applyMacroCurve(float norm, MacroCurve curve);
  static float normToLowMidHz(double norm);
  static float normToMidHighHz(double norm);
  RoutingMode getRoutingMode() const;
  void setRoutingMode(RoutingMode mode);

 private:
  struct StereoDelayLine {
    std::vector<float> buf_l;
    std::vector<float> buf_r;
    size_t write_pos = 0;
    int delay_samples = 0;

    void setDelay(int samples);
    void reset();
    void process(float* l, float* r, int num_samples);
  };

  struct Chain {
    std::string name;
    std::vector<std::unique_ptr<IPlugin>> plugins;
    std::vector<std::string> plugin_paths;
    bool muted = false;
    bool solo = false;
    float gain = 1.0f;
    float pan = 0.0f;
    float dry_wet = 1.0f;
    StereoDelayLine pdc_delay;
  };

  int computeChainLatency(const Chain& chain) const;
  bool isChainActive(int chain_index, bool any_solo) const;
  void applyMacro(int macro_index);
  void updateCrossoverFilters();
  void ensureScratchBuffers(int num_samples);

  double sample_rate_ = 44100.0;
  double params_[kTotalParams] = {};
  std::vector<Chain> chains_;
  std::vector<MacroTarget> macro_targets_;

  // 3-Band Linkwitz-Riley (LR4) crossover filters (stereo)
  // Split 1 (Low-Mid): LP1^2 -> Low_raw, HP1^2 -> MidHigh
  // Split 2 (Mid-High): LP2^2 -> Mid, HP2^2 -> High
  // Phase-alignment AP2 on Low_raw: LP2_low^2 + HP2_low^2 -> Low
  BiquadFilter lp1_l_[2], lp1_r_[2];
  BiquadFilter hp1_l_[2], hp1_r_[2];
  BiquadFilter lp2_l_[2], lp2_r_[2];
  BiquadFilter hp2_l_[2], hp2_r_[2];
  BiquadFilter ap2_lp_l_[2], ap2_lp_r_[2];
  BiquadFilter ap2_hp_l_[2], ap2_hp_r_[2];

  StereoDelayLine dry_pdc_delay_;

  // Pre-allocated scratch buffers (resized lazily if block size grows)
  std::vector<float> scratch_in_l_, scratch_in_r_;
  std::vector<float> scratch_a_l_, scratch_a_r_;
  std::vector<float> scratch_b_l_, scratch_b_r_;
  std::vector<float> scratch_sum_l_, scratch_sum_r_;
  std::vector<float> band_l_[3], band_r_[3];
};

}  // namespace hibiki
