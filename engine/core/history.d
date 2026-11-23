module engine.core.history;

import pb.history : DeltaOp, SetPluginParamDelta, SetTrackPropDelta, UndoTransaction;

/// @safe D Undo Tree & Delta Transaction Log manager (Phase 2).
/// Supports non-destructive branching, LCA node switching, and <= 400 ms
/// coalesce_key merging while preserving initial `old_value` and updating
/// final `new_value`.
struct HistoryManagerD {
  private UndoTransaction[] nodes_;
  private ubyte[][ulong] nodeSnapshots_;
  private ulong currentNodeId_ = 0;
  private ulong rootNodeId_ = 0;
  private ulong nextNodeId_ = 1;
  private bool initialized_ = false;

  /// Maximum number of undo steps retained along any active root->current path.
  size_t maxHistory = 50;

  /// Maximum gesture coalescing window in milliseconds.
  long coalesceWindowMs = 400;

  private void ensureInitialized() pure nothrow @safe {
    if (initialized_)
      return;
    initialized_ = true;
    UndoTransaction root;
    root.node_id = 0;
    root.parent_id = 0;
    root.label = "Initial State";
    root.timestamp_ms = 0;
    nodes_ = [root];
    currentNodeId_ = 0;
    rootNodeId_ = 0;
    nextNodeId_ = 1;
  }

  /// Resets the undo tree back to the initial root node (node_id = 0).
  void clear() pure nothrow @safe {
    nodes_ = null;
    nodeSnapshots_ = null;
    initialized_ = false;
    ensureInitialized();
  }

  ulong currentNodeId() const pure nothrow @nogc @safe {
    return currentNodeId_;
  }

  ulong rootNodeId() const pure nothrow @nogc @safe {
    return rootNodeId_;
  }

  size_t nodeCount() const pure nothrow @nogc @safe {
    return initialized_ ? nodes_.length : 1;
  }

  const(UndoTransaction)[] nodes() const pure nothrow @nogc @safe {
    return nodes_;
  }

  const(UndoTransaction)[] listHistoryTree() const pure nothrow @nogc @safe {
    return nodes_;
  }

  private ptrdiff_t findNodeIndex(ulong nodeId) const pure nothrow @nogc @safe {
    foreach (i, const ref n; nodes_) {
      if (n.node_id == nodeId)
        return cast(ptrdiff_t)i;
    }
    return -1;
  }

  /// Returns the child branch node IDs of `nodeId`.
  const(ulong)[] childrenIds(ulong nodeId) const pure nothrow @nogc @safe {
    ptrdiff_t idx = findNodeIndex(nodeId);
    if (idx < 0)
      return null;
    return nodes_[idx].children_ids;
  }

  /// Returns the number of available undo steps from currentNodeId to rootNodeId.
  size_t undoCount() const pure nothrow @nogc @safe {
    if (!initialized_)
      return 0;
    size_t depth = 0;
    ulong cur = currentNodeId_;
    while (cur != rootNodeId_) {
      ptrdiff_t idx = findNodeIndex(cur);
      if (idx < 0 || nodes_[idx].parent_id == cur)
        break;
      cur = nodes_[idx].parent_id;
      ++depth;
    }
    return depth;
  }

  /// Returns the number of child redo branches at currentNodeId.
  size_t redoCount() const pure nothrow @nogc @safe {
    if (!initialized_)
      return 0;
    ptrdiff_t idx = findNodeIndex(currentNodeId_);
    if (idx < 0)
      return 0;
    return nodes_[idx].children_ids.length;
  }

  private static void coalesceDeltaOp(ref DeltaOp dst, DeltaOp src) pure nothrow @safe {
    if (src.set_plugin_param.hasValue && dst.set_plugin_param.hasValue) {
      auto d = dst.set_plugin_param.value;
      d.new_value = src.set_plugin_param.value.new_value;
      dst.set_plugin_param.set(d);
    } else if (src.set_track_prop.hasValue && dst.set_track_prop.hasValue) {
      auto d = dst.set_track_prop.value;
      d.new_value = src.set_track_prop.value.new_value;
      d.new_state = src.set_track_prop.value.new_state;
      dst.set_track_prop.set(d);
    } else if (src.midi_note.hasValue && dst.midi_note.hasValue) {
      auto d = dst.midi_note.value;
      d.new_events = src.midi_note.value.new_events.dup;
      d.new_duration_beats = src.midi_note.value.new_duration_beats;
      dst.midi_note.set(d);
    } else if (src.step_seq.hasValue && dst.step_seq.hasValue) {
      auto d = dst.step_seq.value;
      d.new_step_enabled = src.step_seq.value.new_step_enabled;
      d.new_value = src.step_seq.value.new_value;
      if (src.step_seq.value.update_notes) {
        d.update_notes = true;
        d.new_notes = src.step_seq.value.new_notes.dup;
      }
      if (src.step_seq.value.new_pattern.hasValue)
        d.new_pattern = src.step_seq.value.new_pattern;
      if (src.step_seq.value.new_channel.hasValue)
        d.new_channel = src.step_seq.value.new_channel;
      dst.step_seq.set(d);
    } else if (src.clip_transform.hasValue && dst.clip_transform.hasValue) {
      auto d = dst.clip_transform.value;
      d.new_state = src.clip_transform.value.new_state;
      dst.clip_transform.set(d);
    } else if (src.automation_point.hasValue && dst.automation_point.hasValue) {
      auto d = dst.automation_point.value;
      d.new_points = src.automation_point.value.new_points.dup;
      dst.automation_point.set(d);
    } else if (src.track_entity.hasValue && dst.track_entity.hasValue) {
      auto d = dst.track_entity.value;
      d.exists_after = src.track_entity.value.exists_after;
      if (src.track_entity.value.new_track.hasValue)
        d.new_track = src.track_entity.value.new_track;
      if (src.track_entity.value.new_lane.hasValue)
        d.new_lane = src.track_entity.value.new_lane;
      dst.track_entity.set(d);
    } else if (src.plugin_entity.hasValue && dst.plugin_entity.hasValue) {
      auto d = dst.plugin_entity.value;
      d.target_plugin_index = src.plugin_entity.value.target_plugin_index;
      d.new_bypassed = src.plugin_entity.value.new_bypassed;
      d.new_mix = src.plugin_entity.value.new_mix;
      if (src.plugin_entity.value.new_plugin.hasValue)
        d.new_plugin = src.plugin_entity.value.new_plugin;
      dst.plugin_entity.set(d);
    } else if (src.clip_entity.hasValue && dst.clip_entity.hasValue) {
      auto d = dst.clip_entity.value;
      if (src.clip_entity.value.new_timeline_clip.hasValue)
        d.new_timeline_clip = src.clip_entity.value.new_timeline_clip;
      if (src.clip_entity.value.new_session_clip.hasValue)
        d.new_session_clip = src.clip_entity.value.new_session_clip;
      dst.clip_entity.set(d);
    }
  }

  private ulong[] pathToRoot(ulong nodeId) const pure nothrow @safe {
    ulong[] path;
    ulong cur = nodeId;
    while (true) {
      path ~= cur;
      if (cur == rootNodeId_)
        break;
      ptrdiff_t idx = findNodeIndex(cur);
      if (idx < 0 || nodes_[idx].parent_id == cur)
        break;
      cur = nodes_[idx].parent_id;
    }
    return path;
  }

  private bool isDescendantOrSelf(ulong nodeId, ulong ancestorId) const pure nothrow @nogc @safe {
    ulong cur = nodeId;
    while (true) {
      if (cur == ancestorId)
        return true;
      ptrdiff_t idx = findNodeIndex(cur);
      if (idx < 0 || nodes_[idx].parent_id == cur)
        return false;
      cur = nodes_[idx].parent_id;
    }
  }

  private void enforceMaxHistory() pure nothrow @safe {
    if (maxHistory == 0)
      return;
    auto chain = pathToRoot(currentNodeId_);
    if (chain.length > maxHistory + 1) {
      rootNodeId_ = chain[maxHistory];
    }
  }

  /// Pushes or coalesces an UndoTransaction into the undo tree and returns the active node_id.
  ulong pushTransaction(UndoTransaction tx) pure nothrow @safe {
    if (maxHistory == 0)
      return currentNodeId_;
    ensureInitialized();

    ptrdiff_t curIdx = findNodeIndex(currentNodeId_);
    if (curIdx >= 0 && currentNodeId_ != rootNodeId_ &&
        nodes_[curIdx].children_ids.length == 0 &&
        tx.coalesce_key.length > 0 &&
        nodes_[curIdx].coalesce_key == tx.coalesce_key &&
        tx.timestamp_ms >= nodes_[curIdx].timestamp_ms &&
        (tx.timestamp_ms - nodes_[curIdx].timestamp_ms) <= coalesceWindowMs) {
      size_t nOps = nodes_[curIdx].ops.length < tx.ops.length ?
        nodes_[curIdx].ops.length : tx.ops.length;
      foreach (i; 0 .. nOps) {
        coalesceDeltaOp(nodes_[curIdx].ops[i], tx.ops[i]);
      }
      if (tx.ops.length > nOps) {
        nodes_[curIdx].ops ~= tx.ops[nOps .. $];
      }
      nodes_[curIdx].timestamp_ms = tx.timestamp_ms;
      if (tx.label.length > 0) {
        nodes_[curIdx].label = tx.label;
      }
      return currentNodeId_;
    }

    ulong newId = nextNodeId_++;
    tx.node_id = newId;
    tx.parent_id = currentNodeId_;
    tx.children_ids = null;

    if (curIdx >= 0) {
      nodes_[curIdx].children_ids ~= newId;
    }
    nodes_ ~= tx;
    currentNodeId_ = newId;

    enforceMaxHistory();
    return currentNodeId_;
  }

  /// Steps currentNodeId to its parent and outputs the undone transaction.
  bool undoTransaction(out UndoTransaction outTx) pure nothrow @safe {
    ensureInitialized();
    if (currentNodeId_ == rootNodeId_)
      return false;
    ptrdiff_t curIdx = findNodeIndex(currentNodeId_);
    if (curIdx < 0)
      return false;
    outTx = nodes_[curIdx];
    currentNodeId_ = outTx.parent_id;
    return true;
  }

  /// Steps currentNodeId to a child branch (`branchIndex < 0` picks latest child).
  bool redoTransaction(out UndoTransaction outTx, ptrdiff_t branchIndex = -1) pure nothrow @safe {
    ensureInitialized();
    ptrdiff_t curIdx = findNodeIndex(currentNodeId_);
    if (curIdx < 0 || nodes_[curIdx].children_ids.length == 0)
      return false;
    size_t childSlot = (branchIndex < 0) ? (nodes_[curIdx].children_ids.length - 1) : cast(
        size_t)branchIndex;
    if (childSlot >= nodes_[curIdx].children_ids.length)
      return false;
    ulong childId = nodes_[curIdx].children_ids[childSlot];
    ptrdiff_t childIdx = findNodeIndex(childId);
    if (childIdx < 0)
      return false;
    currentNodeId_ = childId;
    outTx = nodes_[childIdx];
    return true;
  }

  /// Computes the LCA transition path from currentNodeId to `targetNodeId` and switches currentNodeId.
  bool switchToNode(ulong targetNodeId, out UndoTransaction[] outUndoPath,
      out UndoTransaction[] outRedoPath) pure nothrow @safe {
    ensureInitialized();
    outUndoPath = null;
    outRedoPath = null;
    if (findNodeIndex(targetNodeId) < 0 || !isDescendantOrSelf(targetNodeId, rootNodeId_))
      return false;
    if (targetNodeId == currentNodeId_)
      return true;

    auto curPath = pathToRoot(currentNodeId_);
    auto dstPath = pathToRoot(targetNodeId);

    size_t curIdx = curPath.length;
    size_t dstIdx = dstPath.length;
    while (curIdx > 0 && dstIdx > 0 && curPath[curIdx - 1] == dstPath[dstIdx - 1]) {
      --curIdx;
      --dstIdx;
    }

    foreach (i; 0 .. curIdx) {
      ptrdiff_t nIdx = findNodeIndex(curPath[i]);
      if (nIdx >= 0)
        outUndoPath ~= nodes_[nIdx];
    }
    foreach_reverse (i; 0 .. dstIdx) {
      ptrdiff_t nIdx = findNodeIndex(dstPath[i]);
      if (nIdx >= 0)
        outRedoPath ~= nodes_[nIdx];
    }

    currentNodeId_ = targetNodeId;
    return true;
  }

  /// Pushes a binary snapshot onto the undo tree via `full_snapshot_fallback`.
  void pushState(const(ubyte)[] state, string label = "Snapshot",
      long timestampMs = 0, string coalesceKey = "") pure nothrow @safe {
    if (maxHistory == 0)
      return;
    ensureInitialized();
    ulong parentId = currentNodeId_;
    UndoTransaction tx;
    tx.label = label;
    tx.timestamp_ms = timestampMs;
    tx.coalesce_key = coalesceKey;
    DeltaOp op;
    ubyte[] copy = state.dup;
    op.full_snapshot_fallback.set(copy);
    tx.ops = [op];

    ulong prevHead = currentNodeId_;
    ulong newHead = pushTransaction(tx);
    if (newHead != prevHead) {
      nodeSnapshots_[parentId] = copy;
    }
  }

  /// Undoes one step in the undo tree, recording `currentState` at the departed node.
  bool undo(const(ubyte)[] currentState, out ubyte[] outState) pure nothrow @safe {
    ensureInitialized();
    if (currentNodeId_ == rootNodeId_)
      return false;
    nodeSnapshots_[currentNodeId_] = currentState.dup;
    UndoTransaction undone;
    if (!undoTransaction(undone))
      return false;
    if (auto p = currentNodeId_ in nodeSnapshots_) {
      outState = (*p).dup;
      return true;
    }
    if (undone.ops.length > 0 && undone.ops[0].full_snapshot_fallback.hasValue) {
      outState = undone.ops[0].full_snapshot_fallback.value.dup;
      return true;
    }
    return false;
  }

  /// Redoes one step along `branchIndex` (-1 = latest branch), recording `currentState`.
  bool redo(const(ubyte)[] currentState, out ubyte[] outState, ptrdiff_t branchIndex = -1) pure nothrow @safe {
    ensureInitialized();
    if (redoCount() == 0)
      return false;
    nodeSnapshots_[currentNodeId_] = currentState.dup;
    UndoTransaction redone;
    if (!redoTransaction(redone, branchIndex))
      return false;
    if (auto p = currentNodeId_ in nodeSnapshots_) {
      outState = (*p).dup;
      return true;
    }
    return false;
  }

  /// Switches directly to `targetNodeId` in the undo tree for snapshot-backed states.
  bool switchToNode(ulong targetNodeId, const(ubyte)[] currentState, out ubyte[] outState) pure nothrow @safe {
    ensureInitialized();
    nodeSnapshots_[currentNodeId_] = currentState.dup;
    UndoTransaction[] undoPath;
    UndoTransaction[] redoPath;
    if (!switchToNode(targetNodeId, undoPath, redoPath))
      return false;
    if (auto p = currentNodeId_ in nodeSnapshots_) {
      outState = (*p).dup;
      return true;
    }
    return false;
  }
}
