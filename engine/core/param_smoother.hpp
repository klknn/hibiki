#pragma once

#include <cstdint>

extern "C" {

// POD mirror of `engine.core.param_smoother.ParamSmoother`.
struct ParamSmootherD {
  float current_val = 0.0f;
  float target_val = 0.0f;
  float coeff = 1.0f;
  float smoothing_ms = 7.0f;
  float sample_rate = 48000.0f;
  bool initialized = false;
};

// POD mirror of `engine.core.param_smoother.ParamRamp`.
struct ParamRampD {
  float current_val = 0.0f;
  float target_val = 0.0f;
  float step_per_sample = 0.0f;
  int32_t samples_remaining = 0;
  bool initialized = false;
};

void d_param_smoother_configure(ParamSmootherD* s, float sr, float smoothMs);
void d_param_smoother_jump(ParamSmootherD* s, float value);
void d_param_smoother_set_target(ParamSmootherD* s, float target);
float d_param_smoother_next(ParamSmootherD* s);

void d_param_ramp_jump(ParamRampD* r, float value);
void d_param_ramp_to(ParamRampD* r, float target, int32_t rampSamples);
void d_param_ramp_ms(ParamRampD* r, float target, float rampMsVal, float sr);
float d_param_ramp_next(ParamRampD* r);

}  // extern "C"

namespace hibiki {

class ParamSmoother {
 public:
  void configure(float sample_rate, float smooth_ms = 7.0f) {
    d_param_smoother_configure(&state_, sample_rate, smooth_ms);
  }
  void jumpTo(float value) { d_param_smoother_jump(&state_, value); }
  void setTarget(float target) { d_param_smoother_set_target(&state_, target); }
  float next() { return d_param_smoother_next(&state_); }
  float current() const { return state_.current_val; }
  float target() const { return state_.target_val; }

 private:
  ParamSmootherD state_;
};

class ParamRamp {
 public:
  void jumpTo(float value) { d_param_ramp_jump(&state_, value); }
  void rampTo(float target, int32_t ramp_samples) {
    d_param_ramp_to(&state_, target, ramp_samples);
  }
  void rampMs(float target, float ramp_ms, float sample_rate) {
    d_param_ramp_ms(&state_, target, ramp_ms, sample_rate);
  }
  float next() { return d_param_ramp_next(&state_); }
  float current() const { return state_.current_val; }
  float target() const { return state_.target_val; }

 private:
  ParamRampD state_;
};

}  // namespace hibiki
