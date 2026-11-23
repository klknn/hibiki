#include "engine/core/history.hpp"

#include <algorithm>

namespace hibiki {

HistoryManager::HistoryManager() { clear(); }

void HistoryManager::clear() {
  nodes_.clear();
  node_index_ById_.clear();
  node_snapshots_.clear();
  current_node_id_ = 0;
  root_node_id_ = 0;
  next_node_id_ = 1;

  pb::history::UndoTransaction root;
  root.set_node_id(0);
  root.set_parent_id(0);
  root.set_label("Initial State");
  root.set_timestamp_ms(0);
  node_index_ById_[0] = 0;
  nodes_.push_back(std::move(root));
}

const pb::history::UndoTransaction* HistoryManager::getNode(
    uint64_t node_id) const {
  auto it = node_index_ById_.find(node_id);
  if (it == node_index_ById_.end() || it->second >= nodes_.size()) {
    return nullptr;
  }
  return &nodes_[it->second];
}

pb::history::UndoTransaction* HistoryManager::findMutableNode(
    uint64_t node_id) {
  auto it = node_index_ById_.find(node_id);
  if (it == node_index_ById_.end() || it->second >= nodes_.size()) {
    return nullptr;
  }
  return &nodes_[it->second];
}

std::vector<uint64_t> HistoryManager::childrenIds(uint64_t node_id) const {
  const auto* node = getNode(node_id);
  if (!node) return {};
  return std::vector<uint64_t>(node->children_ids().begin(),
                               node->children_ids().end());
}

size_t HistoryManager::undoCount() const {
  size_t depth = 0;
  uint64_t cur = current_node_id_;
  while (cur != root_node_id_) {
    const auto* node = getNode(cur);
    if (!node || node->parent_id() == cur) break;
    cur = node->parent_id();
    ++depth;
  }
  return depth;
}

size_t HistoryManager::redoCount() const {
  const auto* node = getNode(current_node_id_);
  if (!node) return 0;
  return static_cast<size_t>(node->children_ids_size());
}

bool HistoryManager::canRedo(int branch_index) const {
  const auto* node = getNode(current_node_id_);
  if (!node || node->children_ids_size() == 0) return false;
  if (branch_index < 0) return true;
  return branch_index < node->children_ids_size();
}

void HistoryManager::coalesceDeltaOp(pb::history::DeltaOp& dst,
                                     const pb::history::DeltaOp& src) {
  switch (src.op_case()) {
    case pb::history::DeltaOp::kSetPluginParam:
      if (dst.has_set_plugin_param()) {
        dst.mutable_set_plugin_param()->set_new_value(
            src.set_plugin_param().new_value());
      }
      break;
    case pb::history::DeltaOp::kSetTrackProp:
      if (dst.has_set_track_prop()) {
        dst.mutable_set_track_prop()->set_new_value(
            src.set_track_prop().new_value());
        if (src.set_track_prop().has_new_state()) {
          *dst.mutable_set_track_prop()->mutable_new_state() =
              src.set_track_prop().new_state();
        }
      }
      break;
    case pb::history::DeltaOp::kMidiNote:
      if (dst.has_midi_note()) {
        auto* d = dst.mutable_midi_note();
        const auto& s = src.midi_note();
        d->clear_new_events();
        for (const auto& ev : s.new_events()) {
          *d->add_new_events() = ev;
        }
        d->set_new_duration_beats(s.new_duration_beats());
      }
      break;
    case pb::history::DeltaOp::kStepSeq:
      if (dst.has_step_seq()) {
        auto* d = dst.mutable_step_seq();
        const auto& s = src.step_seq();
        d->set_new_step_enabled(s.new_step_enabled());
        d->set_new_value(s.new_value());
        if (s.update_notes()) {
          d->set_update_notes(true);
          d->clear_new_notes();
          for (const auto& ev : s.new_notes()) {
            *d->add_new_notes() = ev;
          }
        }
        if (s.has_new_pattern()) {
          *d->mutable_new_pattern() = s.new_pattern();
        }
        if (s.has_new_channel()) {
          *d->mutable_new_channel() = s.new_channel();
        }
      }
      break;
    case pb::history::DeltaOp::kClipTransform:
      if (dst.has_clip_transform()) {
        *dst.mutable_clip_transform()->mutable_new_state() =
            src.clip_transform().new_state();
      }
      break;
    case pb::history::DeltaOp::kAutomationPoint:
      if (dst.has_automation_point()) {
        auto* d = dst.mutable_automation_point();
        d->clear_new_points();
        for (const auto& pt : src.automation_point().new_points()) {
          *d->add_new_points() = pt;
        }
      }
      break;
    case pb::history::DeltaOp::kTrackEntity:
      if (dst.has_track_entity()) {
        auto* d = dst.mutable_track_entity();
        const auto& s = src.track_entity();
        d->set_exists_after(s.exists_after());
        if (s.has_new_track()) {
          *d->mutable_new_track() = s.new_track();
        }
        if (s.has_new_lane()) {
          *d->mutable_new_lane() = s.new_lane();
        }
      }
      break;
    case pb::history::DeltaOp::kPluginEntity:
      if (dst.has_plugin_entity()) {
        auto* d = dst.mutable_plugin_entity();
        const auto& s = src.plugin_entity();
        d->set_target_plugin_index(s.target_plugin_index());
        d->set_new_bypassed(s.new_bypassed());
        d->set_new_mix(s.new_mix());
        if (s.has_new_plugin()) {
          *d->mutable_new_plugin() = s.new_plugin();
        }
      }
      break;
    case pb::history::DeltaOp::kClipEntity:
      if (dst.has_clip_entity()) {
        auto* d = dst.mutable_clip_entity();
        const auto& s = src.clip_entity();
        if (s.has_new_timeline_clip()) {
          *d->mutable_new_timeline_clip() = s.new_timeline_clip();
        }
        if (s.has_new_session_clip()) {
          *d->mutable_new_session_clip() = s.new_session_clip();
        }
      }
      break;
    case pb::history::DeltaOp::kFullSnapshotFallback:
      // Preserve dst's initial before-snapshot on coalesced fallback ops.
      break;
    case pb::history::DeltaOp::OP_NOT_SET:
      break;
  }
}

uint64_t HistoryManager::pushTransaction(pb::history::UndoTransaction tx) {
  if (max_history_ == 0) return current_node_id_;

  auto* cur = findMutableNode(current_node_id_);
  if (cur && current_node_id_ != root_node_id_ &&
      cur->children_ids_size() == 0 && !tx.coalesce_key().empty() &&
      cur->coalesce_key() == tx.coalesce_key() &&
      tx.timestamp_ms() >= cur->timestamp_ms() &&
      (tx.timestamp_ms() - cur->timestamp_ms()) <= coalesce_window_ms_) {
    // Coalesce into current leaf node in place: preserve old_value, update
    // new_value.
    if (cur->ops_size() == tx.ops_size()) {
      for (int i = 0; i < tx.ops_size(); ++i) {
        if (cur->ops(i).op_case() == tx.ops(i).op_case()) {
          coalesceDeltaOp(*cur->mutable_ops(i), tx.ops(i));
        } else {
          *cur->add_ops() = tx.ops(i);
        }
      }
    } else {
      for (const auto& op : tx.ops()) {
        bool merged = false;
        for (int i = 0; i < cur->ops_size(); ++i) {
          if (cur->ops(i).op_case() == op.op_case()) {
            coalesceDeltaOp(*cur->mutable_ops(i), op);
            merged = true;
            break;
          }
        }
        if (!merged) {
          *cur->add_ops() = op;
        }
      }
    }
    cur->set_timestamp_ms(tx.timestamp_ms());
    if (!tx.label().empty()) {
      cur->set_label(tx.label());
    }
    return current_node_id_;
  }

  const uint64_t new_id = next_node_id_++;
  tx.set_node_id(new_id);
  tx.set_parent_id(current_node_id_);
  tx.clear_children_ids();

  if (cur) {
    cur->add_children_ids(new_id);
  }
  node_index_ById_[new_id] = nodes_.size();
  nodes_.push_back(std::move(tx));
  current_node_id_ = new_id;

  enforceMaxHistory();
  return current_node_id_;
}

void HistoryManager::enforceMaxHistory() {
  if (max_history_ == 0) return;
  auto chain = pathToRoot(current_node_id_);
  // chain is [current_node_id_, ..., root_node_id_], so undo depth is
  // chain.size() - 1.
  if (chain.size() > max_history_ + 1) {
    root_node_id_ = chain[max_history_];
  }
}

const pb::history::UndoTransaction* HistoryManager::undoTransaction() {
  if (current_node_id_ == root_node_id_) return nullptr;
  const auto* cur = getNode(current_node_id_);
  if (!cur) return nullptr;
  current_node_id_ = cur->parent_id();
  return cur;
}

const pb::history::UndoTransaction* HistoryManager::redoTransaction(
    int branch_index) {
  const auto* cur = getNode(current_node_id_);
  if (!cur || cur->children_ids_size() == 0) return nullptr;
  int idx = (branch_index < 0) ? (cur->children_ids_size() - 1) : branch_index;
  if (idx < 0 || idx >= cur->children_ids_size()) return nullptr;
  uint64_t child_id = cur->children_ids(idx);
  const auto* child = getNode(child_id);
  if (!child) return nullptr;
  current_node_id_ = child_id;
  return child;
}

bool HistoryManager::isDescendantOrSelf(uint64_t node_id,
                                        uint64_t ancestor_id) const {
  uint64_t cur = node_id;
  while (true) {
    if (cur == ancestor_id) return true;
    const auto* node = getNode(cur);
    if (!node || node->parent_id() == cur) return false;
    cur = node->parent_id();
  }
}

std::vector<uint64_t> HistoryManager::pathToRoot(uint64_t node_id) const {
  std::vector<uint64_t> path;
  uint64_t cur = node_id;
  while (true) {
    path.push_back(cur);
    if (cur == root_node_id_) break;
    const auto* node = getNode(cur);
    if (!node || node->parent_id() == cur) break;
    cur = node->parent_id();
  }
  return path;
}

bool HistoryManager::switchToNode(
    uint64_t target_node_id,
    std::vector<pb::history::UndoTransaction>& out_undo_path,
    std::vector<pb::history::UndoTransaction>& out_redo_path) {
  out_undo_path.clear();
  out_redo_path.clear();
  if (!getNode(target_node_id) ||
      !isDescendantOrSelf(target_node_id, root_node_id_)) {
    return false;
  }
  if (target_node_id == current_node_id_) {
    return true;
  }

  auto cur_path = pathToRoot(current_node_id_);
  auto dst_path = pathToRoot(target_node_id);

  // Find Lowest Common Ancestor (last matching node from the root end).
  size_t cur_idx = cur_path.size();
  size_t dst_idx = dst_path.size();
  uint64_t lca_id = root_node_id_;
  while (cur_idx > 0 && dst_idx > 0 &&
         cur_path[cur_idx - 1] == dst_path[dst_idx - 1]) {
    lca_id = cur_path[cur_idx - 1];
    --cur_idx;
    --dst_idx;
  }
  (void)lca_id;

  // Transactions to undo from current_node_id_ up to LCA
  for (size_t i = 0; i < cur_idx; ++i) {
    const auto* node = getNode(cur_path[i]);
    if (node) out_undo_path.push_back(*node);
  }

  // Transactions to redo from LCA down to target_node_id
  for (size_t i = dst_idx; i > 0; --i) {
    const auto* node = getNode(dst_path[i - 1]);
    if (node) out_redo_path.push_back(*node);
  }

  current_node_id_ = target_node_id;
  return true;
}

void HistoryManager::pushState(const std::vector<uint8_t>& state,
                               const std::string& label, int64_t timestamp_ms,
                               const std::string& coalesce_key) {
  if (max_history_ == 0) return;
  const uint64_t parent_id = current_node_id_;
  pb::history::UndoTransaction tx;
  tx.set_label(label);
  tx.set_timestamp_ms(timestamp_ms);
  tx.set_coalesce_key(coalesce_key);
  auto* op = tx.add_ops();
  op->set_full_snapshot_fallback(state.data(), state.size());

  const uint64_t prev_head = current_node_id_;
  const uint64_t new_head = pushTransaction(std::move(tx));
  if (new_head != prev_head) {
    node_snapshots_[parent_id] = state;
  }
}

bool HistoryManager::undo(const std::vector<uint8_t>& current_state,
                          std::vector<uint8_t>& out_state) {
  if (!canUndo()) return false;
  node_snapshots_[current_node_id_] = current_state;
  const auto* undone = undoTransaction();
  if (!undone) return false;

  auto snap_it = node_snapshots_.find(current_node_id_);
  if (snap_it != node_snapshots_.end()) {
    out_state = snap_it->second;
    return true;
  }
  if (undone->ops_size() > 0 && undone->ops(0).has_full_snapshot_fallback()) {
    const auto& bytes = undone->ops(0).full_snapshot_fallback();
    out_state.assign(bytes.begin(), bytes.end());
    return true;
  }
  return false;
}

bool HistoryManager::redo(const std::vector<uint8_t>& current_state,
                          std::vector<uint8_t>& out_state, int branch_index) {
  if (!canRedo(branch_index)) return false;
  node_snapshots_[current_node_id_] = current_state;
  const auto* redone = redoTransaction(branch_index);
  if (!redone) return false;

  auto snap_it = node_snapshots_.find(current_node_id_);
  if (snap_it != node_snapshots_.end()) {
    out_state = snap_it->second;
    return true;
  }
  return false;
}

bool HistoryManager::switchToNode(uint64_t target_node_id,
                                  const std::vector<uint8_t>& current_state,
                                  std::vector<uint8_t>& out_state) {
  node_snapshots_[current_node_id_] = current_state;
  std::vector<pb::history::UndoTransaction> undo_path;
  std::vector<pb::history::UndoTransaction> redo_path;
  if (!switchToNode(target_node_id, undo_path, redo_path)) {
    return false;
  }
  auto snap_it = node_snapshots_.find(current_node_id_);
  if (snap_it != node_snapshots_.end()) {
    out_state = snap_it->second;
    return true;
  }
  return false;
}

}  // namespace hibiki
