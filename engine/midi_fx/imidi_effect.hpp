#pragma once

#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "engine/plugin/iplugin.hpp"

namespace hibiki {

/**
 * @brief Abstract interface for native pre-generator MIDI effects.
 *
 * MIDI effects run before the track's instrument generator (and feed
 * MIDI-to-FX insert effects) with deterministic, real-time @nogc -betterC
 * DSP backends.
 */
class IMidiEffect {
 public:
  virtual ~IMidiEffect() = default;

  /**
   * @brief Processes one block of MIDI events.
   *
   * @param in_events Input MIDI events for the current audio block.
   * @param out_events Output buffer populated with processed MIDI events.
   * @param context Current host transport/tempo/sample-rate context.
   * @param num_samples Number of audio samples in the current block.
   */
  virtual void processMidi(const std::vector<MidiNoteEvent>& in_events,
                           std::vector<MidiNoteEvent>& out_events,
                           const HostProcessContext& context,
                           int num_samples) = 0;

  /** @brief Resets internal held-note, timer, and PRNG state. */
  virtual void reset() = 0;

  /** @brief Display name of the MIDI effect (e.g. "ArpGen"). */
  virtual const std::string& getName() const = 0;

  /** @brief Canonical URI path (e.g. "midi://arp"). */
  virtual const std::string& getPath() const = 0;

  /** @brief Total number of normalized [0, 1] parameters. */
  virtual int getParameterCount() const = 0;

  /** @brief Retrieves metadata for parameter at `index`. */
  virtual bool getParameterInfo(int index, VstParamInfo& info) const = 0;

  /** @brief Sets normalized [0, 1] parameter value for `id`. */
  virtual void setParameterValue(uint32_t id, double valueNormalized) = 0;

  /** @brief Gets normalized [0, 1] parameter value for `id`. */
  virtual double getParameterValue(uint32_t id) const = 0;
};

/**
 * @brief Factory creating a built-in MIDI effect by URI path.
 *
 * Supported URIs:
 * - `midi://arp`      (`ArpGen`)
 * - `midi://scale`    (`ScaleLock`)
 * - `midi://chord`    (`Chordify`)
 * - `midi://velocity` (`Humanize`)
 *
 * @return Newly created effect, or nullptr if `path` is unrecognized.
 */
std::unique_ptr<IMidiEffect> CreateBuiltinMidiEffect(const std::string& path);

}  // namespace hibiki
