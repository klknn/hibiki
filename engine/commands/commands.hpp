#pragma once

#include "absl/status/status.h"
#include "engine/core/history.hpp"
#include "engine/core/project.hpp"
#include "pb/commands.pb.h"
#include "pb/history.pb.h"
#include "pb/notifications.pb.h"

namespace hibiki {

// Monotonic timestamp in milliseconds for UndoTransaction coalescing.
int64_t currentTimestampMs();

// Phase 2 O(1) DeltaOp & UndoTransaction application helpers.
// Callers must hold state.tracks_mutex.
absl::Status applyDeltaOpUndo(ProjectState& state,
                              const pb::history::DeltaOp& op);
absl::Status applyDeltaOpRedo(ProjectState& state,
                              const pb::history::DeltaOp& op);
absl::Status applyTransactionUndo(ProjectState& state,
                                  const pb::history::UndoTransaction& tx);
absl::Status applyTransactionRedo(ProjectState& state,
                                  const pb::history::UndoTransaction& tx);
bool undoProjectTransaction(ProjectState& state, HistoryManager& history);
bool redoProjectTransaction(ProjectState& state, HistoryManager& history,
                            int branch_index = -1);
bool switchToProjectHistoryNode(ProjectState& state, HistoryManager& history,
                                uint64_t target_node_id);

// Phase 1 SSOT revision commit & StateSync emission helpers.
// Callers must hold state.tracks_mutex when inspecting tracks/sequencer state.
void emitFullStateSync(const ProjectState& state);
void commitFullStateSync(ProjectState& state);
void commitStateDiff(ProjectState& state, pb::notifications::StateDiff&& diff);
void commitProjectMetaDiff(ProjectState& state,
                           const pb::notifications::ProjectMetaDiff& meta);
void commitTrackDiff(ProjectState& state, int track_index,
                     bool removed = false);
void commitClipDiff(ProjectState& state, int track_index, int clip_index,
                    uint64_t removed_clip_id = 0);
void commitChannelDiff(ProjectState& state, int channel_index,
                       bool include_generator_track = false);
void commitPatternDiff(ProjectState& state, int pattern_index);
void commitPluginParamDiff(ProjectState& state, int track_index,
                           int plugin_index, uint32_t param_id, float value);

// Extract the filename portion from a path (everything after the last / or \).
inline std::string pathBasename(const std::string& path) {
  size_t pos = path.find_last_of("/\\");
  return pos != std::string::npos ? path.substr(pos + 1) : path;
}

void handleProjectCmd(const pb::commands::ProjectCmd& cmd, ProjectState& state,
                      HistoryManager& history);
void handleTransportCmd(const pb::commands::TransportCmd& cmd,
                        ProjectState& state);
void handleTrackCmd(const pb::commands::TrackCmd& cmd, ProjectState& state,
                    HistoryManager& history);
void handlePluginCmd(const pb::commands::PluginCmd& cmd, ProjectState& state,
                     HistoryManager& history);
std::vector<std::string> resolvePluginListTargets(
    const pb::commands::PluginCmd& cmd);
void handleAutomationCmd(const pb::commands::AutomationCmd& cmd,
                         ProjectState& state, HistoryManager& history);
void handleMidiCmd(const pb::commands::MidiCmd& cmd, ProjectState& state,
                   HistoryManager& history);
void handleSetPluginHostMode(const pb::commands::SetPluginHostMode& cmd,
                             ProjectState& state);
void handleScanRemotePlugins(const pb::commands::ScanRemotePlugins& cmd);
void handleSetAudioBufferSize(const pb::commands::SetAudioBufferSize& cmd,
                              ProjectState& state);
void handleListAudioInputs();
void handleListMidiInputs();
void handleSendVirtualMidi(const pb::commands::SendVirtualMidi& cmd,
                           ProjectState& state);
void handleModulationCmd(const pb::commands::ModulationCmd& cmd,
                         ProjectState& state);
void handleSetProcessingPrecision(
    const pb::commands::SetProcessingPrecision& cmd, ProjectState& state);
void handleAudioEditorCmd(const pb::commands::AudioEditorCmd& cmd,
                          ProjectState& state);
void handleDrumPadCmd(const pb::commands::DrumPadCmd& cmd, ProjectState& state);
void handleSequencerCmd(const pb::commands::SequencerCmd& cmd,
                        ProjectState& state, HistoryManager& history);
void handleMidiFxCmd(const pb::commands::MidiFxCmd& cmd, ProjectState& state,
                     HistoryManager& history);

// Config file persistence (.hibikirc.textproto)
constexpr const char* kConfigFile = ".hibikirc.textproto";
void loadConfig(ProjectState& state);
void saveConfig(const ProjectState& state);

}  // namespace hibiki
