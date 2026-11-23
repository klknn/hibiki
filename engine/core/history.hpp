#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <unordered_map>
#include <vector>

#include "pb/history.pb.h"

namespace hibiki {

// Tree-structured Delta Transaction Log & Undo/Redo Manager (Phase 2).
//
// Maintains an undo tree of UndoTransaction nodes indexed by monotonic
// node_id (with node 0 as the initial root state). Supports:
//   - Non-destructive branching (undo followed by a new edit creates a sibling
//     branch without losing previous redo branches)
//   - Branch-selectable redo (`redo(branch_index)`)
//   - Direct LCA-based jumping between any two tree nodes (`switchToNode`)
//   - Time-windowed gesture coalescing (`<= 400 ms` with matching non-empty
//     `coalesce_key`, preserving initial `old_value` and updating `new_value`)
class HistoryManager {
 public:
  static constexpr size_t kDefaultMaxHistory = 50;
  static constexpr int64_t kDefaultCoalesceWindowMs = 400;

  HistoryManager();

  // Resets the undo tree to a single root node (node_id = 0).
  void clear();

  // Configures maximum undo depth along any active root->current path.
  void setMaxHistory(size_t max_history) { max_history_ = max_history; }
  size_t maxHistory() const { return max_history_; }

  // Configures the gesture coalescing time window in milliseconds.
  void setCoalesceWindowMs(int64_t window_ms) {
    coalesce_window_ms_ = window_ms;
  }
  int64_t coalesceWindowMs() const { return coalesce_window_ms_; }

  uint64_t currentNodeId() const { return current_node_id_; }
  uint64_t rootNodeId() const { return root_node_id_; }
  size_t nodeCount() const { return nodes_.size(); }

  // Returns the number of undo steps from currentNodeId() back to rootNodeId().
  size_t undoCount() const;

  // Returns the number of child branches available for redo at currentNodeId().
  size_t redoCount() const;

  bool canUndo() const { return current_node_id_ != root_node_id_; }
  bool canRedo(int branch_index = -1) const;

  // Looks up a node in the undo tree by node_id (nullptr if not found).
  const pb::history::UndoTransaction* getNode(uint64_t node_id) const;

  // Returns the child node IDs of the given node_id.
  std::vector<uint64_t> childrenIds(uint64_t node_id) const;

  // Returns all active UndoTransaction nodes in creation order.
  const std::vector<pb::history::UndoTransaction>& nodes() const {
    return nodes_;
  }
  std::vector<pb::history::UndoTransaction> listHistoryTree() const {
    return nodes_;
  }

  // Pushes or coalesces an UndoTransaction into the undo tree and returns the
  // active current_node_id (either the coalesced head or newly allocated node).
  uint64_t pushTransaction(pb::history::UndoTransaction tx);

  // Steps current_node_id to its parent and returns the transaction to undo,
  // or nullptr if already at rootNodeId().
  const pb::history::UndoTransaction* undoTransaction();

  // Steps current_node_id to a child branch (`branch_index < 0` selects the
  // most recently created child branch) and returns the transaction to redo,
  // or nullptr if no matching child branch exists.
  const pb::history::UndoTransaction* redoTransaction(int branch_index = -1);

  // Computes the LCA shortest path from currentNodeId() to `target_node_id`,
  // populating `out_undo_path` (transactions to undo from current -> LCA) and
  // `out_redo_path` (transactions to redo from LCA -> target), and updates
  // currentNodeId() to `target_node_id`.
  bool switchToNode(uint64_t target_node_id,
                    std::vector<pb::history::UndoTransaction>& out_undo_path,
                    std::vector<pb::history::UndoTransaction>& out_redo_path);

  // Snapshot fallback helpers (routes byte snapshots through UndoTransaction
  // with `full_snapshot_fallback` while preserving full undo-tree branching).
  void pushState(const std::vector<uint8_t>& state,
                 const std::string& label = "Snapshot",
                 int64_t timestamp_ms = 0,
                 const std::string& coalesce_key = "");
  bool undo(const std::vector<uint8_t>& current_state,
            std::vector<uint8_t>& out_state);
  bool redo(const std::vector<uint8_t>& current_state,
            std::vector<uint8_t>& out_state, int branch_index = -1);
  bool switchToNode(uint64_t target_node_id,
                    const std::vector<uint8_t>& current_state,
                    std::vector<uint8_t>& out_state);

 private:
  pb::history::UndoTransaction* findMutableNode(uint64_t node_id);
  bool isDescendantOrSelf(uint64_t node_id, uint64_t ancestor_id) const;
  std::vector<uint64_t> pathToRoot(uint64_t node_id) const;
  void enforceMaxHistory();
  static void coalesceDeltaOp(pb::history::DeltaOp& dst,
                              const pb::history::DeltaOp& src);

  std::vector<pb::history::UndoTransaction> nodes_;
  std::unordered_map<uint64_t, size_t> node_index_ById_;
  std::unordered_map<uint64_t, std::vector<uint8_t>> node_snapshots_;
  uint64_t current_node_id_ = 0;
  uint64_t root_node_id_ = 0;
  uint64_t next_node_id_ = 1;
  size_t max_history_ = kDefaultMaxHistory;
  int64_t coalesce_window_ms_ = kDefaultCoalesceWindowMs;
};

}  // namespace hibiki
