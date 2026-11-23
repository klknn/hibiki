#include "engine/core/history.hpp"

#include <gtest/gtest.h>

#include <vector>

namespace hibiki {

TEST(HistoryTest, BasicUndoRedo) {
  hibiki::HistoryManager history;
  std::vector<uint8_t> s1 = {1, 2, 3};
  std::vector<uint8_t> s2 = {4, 5, 6};
  std::vector<uint8_t> current = s2;
  std::vector<uint8_t> out;

  history.pushState(s1);

  // Undo
  EXPECT_TRUE(history.undo(current, out));
  EXPECT_EQ(out, s1);

  // Redo
  EXPECT_TRUE(history.redo(s1, out));
  EXPECT_EQ(out, s2);
}

TEST(HistoryTest, UndoLimit) {
  hibiki::HistoryManager history;
  const int limit = 50;
  for (int i = 0; i < limit + 10; ++i) {
    history.pushState({(uint8_t)i});
  }

  std::vector<uint8_t> current = {100};
  std::vector<uint8_t> out;

  int undo_count = 0;
  while (history.undo(current, out)) {
    current = out;
    undo_count++;
  }
  EXPECT_EQ(undo_count, limit);
}

TEST(HistoryTest, RedoStackClearedOnPush) {
  hibiki::HistoryManager history;
  std::vector<uint8_t> s1 = {1};
  std::vector<uint8_t> s2 = {2};
  std::vector<uint8_t> s3 = {3};
  std::vector<uint8_t> out;

  history.pushState(s1);

  // Undo once
  std::vector<uint8_t> current = s2;
  EXPECT_TRUE(history.undo(current, out));

  // Push new state
  history.pushState(s3);

  // At the new leaf branch, immediate redo has no children
  EXPECT_FALSE(history.redo(s3, out));
}

TEST(HistoryTest, UndoTreeBranchingAndSwitchToNode) {
  HistoryManager history;

  // Edit 1: Cutoff 0.2 -> 0.5 (creates node 1 under root 0)
  pb::history::UndoTransaction tx1;
  tx1.set_label("Cutoff 0.5");
  tx1.set_timestamp_ms(1000);
  auto* op1 = tx1.add_ops()->mutable_set_plugin_param();
  op1->set_track_index(0);
  op1->set_plugin_index(0);
  op1->set_param_id(1);
  op1->set_old_value(0.2f);
  op1->set_new_value(0.5f);
  uint64_t node1 = history.pushTransaction(tx1);
  EXPECT_EQ(node1, 1u);
  EXPECT_EQ(history.currentNodeId(), 1u);

  // Edit 2 on Branch A: Cutoff 0.5 -> 0.9 (creates node 2 under node 1)
  pb::history::UndoTransaction tx2;
  tx2.set_label("Cutoff 0.9 (Branch A)");
  tx2.set_timestamp_ms(2000);
  auto* op2 = tx2.add_ops()->mutable_set_plugin_param();
  op2->set_track_index(0);
  op2->set_plugin_index(0);
  op2->set_param_id(1);
  op2->set_old_value(0.5f);
  op2->set_new_value(0.9f);
  uint64_t node2 = history.pushTransaction(tx2);
  EXPECT_EQ(node2, 2u);

  // Undo back to node 1
  const auto* undone = history.undoTransaction();
  ASSERT_NE(undone, nullptr);
  EXPECT_EQ(undone->node_id(), node2);
  EXPECT_EQ(history.currentNodeId(), node1);

  // New Edit 3 on Branch B: Cutoff 0.5 -> 0.1 (creates sibling node 3 under
  // node 1 without losing Branch A node 2!)
  pb::history::UndoTransaction tx3;
  tx3.set_label("Cutoff 0.1 (Branch B)");
  tx3.set_timestamp_ms(3000);
  auto* op3 = tx3.add_ops()->mutable_set_plugin_param();
  op3->set_track_index(0);
  op3->set_plugin_index(0);
  op3->set_param_id(1);
  op3->set_old_value(0.5f);
  op3->set_new_value(0.1f);
  uint64_t node3 = history.pushTransaction(tx3);
  EXPECT_EQ(node3, 3u);
  EXPECT_EQ(history.currentNodeId(), 3u);

  // Verify node 1 has both child branches: [node2, node3]
  auto children = history.childrenIds(node1);
  ASSERT_EQ(children.size(), 2u);
  EXPECT_EQ(children[0], node2);
  EXPECT_EQ(children[1], node3);

  // Undo from node 3 to node 1, then redo branch 0 -> lands on node 2!
  ASSERT_NE(history.undoTransaction(), nullptr);
  EXPECT_EQ(history.currentNodeId(), node1);
  const auto* redoneA = history.redoTransaction(0);
  ASSERT_NE(redoneA, nullptr);
  EXPECT_EQ(redoneA->node_id(), node2);
  EXPECT_EQ(history.currentNodeId(), node2);

  // Directly switchToNode from Branch A (node 2) to Branch B (node 3) via LCA
  // (node 1)
  std::vector<pb::history::UndoTransaction> undo_path;
  std::vector<pb::history::UndoTransaction> redo_path;
  ASSERT_TRUE(history.switchToNode(node3, undo_path, redo_path));
  EXPECT_EQ(history.currentNodeId(), node3);
  ASSERT_EQ(undo_path.size(), 1u);
  EXPECT_EQ(undo_path[0].node_id(), node2);
  ASSERT_EQ(redo_path.size(), 1u);
  EXPECT_EQ(redo_path[0].node_id(), node3);
}

TEST(HistoryTest, Coalesces50RapidParamEventsIntoOneTransaction) {
  HistoryManager history;

  // Simulate 50 rapid knob drag events (10 ms apart, <= 400 ms window)
  // moving parameter 9 on track 100 plugin 0 from 0.10 to 0.85.
  const float initial_old = 0.10f;
  float prev = initial_old;
  uint64_t first_node_id = 0;

  for (int i = 1; i <= 50; ++i) {
    float next = initial_old + (0.75f * static_cast<float>(i) / 50.0f);
    pb::history::UndoTransaction tx;
    tx.set_label("Sylph Cutoff");
    tx.set_timestamp_ms(1000 + i * 10);
    tx.set_coalesce_key("param:100:0:9");
    auto* op = tx.add_ops()->mutable_set_plugin_param();
    op->set_track_index(100);
    op->set_plugin_index(0);
    op->set_param_id(9);
    op->set_old_value(prev);
    op->set_new_value(next);

    uint64_t nid = history.pushTransaction(tx);
    if (i == 1) {
      first_node_id = nid;
    } else {
      EXPECT_EQ(nid, first_node_id)
          << "Event " << i << " within 400ms must coalesce into node "
          << first_node_id;
    }
    prev = next;
  }

  // Only 1 transaction node (plus root node 0) should exist in the tree
  EXPECT_EQ(history.undoCount(), 1u);
  EXPECT_EQ(history.nodeCount(), 2u);

  const auto* coalesced = history.getNode(first_node_id);
  ASSERT_NE(coalesced, nullptr);
  ASSERT_EQ(coalesced->ops_size(), 1);
  ASSERT_TRUE(coalesced->ops(0).has_set_plugin_param());
  EXPECT_FLOAT_EQ(coalesced->ops(0).set_plugin_param().old_value(),
                  initial_old);
  EXPECT_FLOAT_EQ(coalesced->ops(0).set_plugin_param().new_value(), 0.85f);

  // Event arriving > 400 ms later must start a new UndoTransaction node
  pb::history::UndoTransaction later_tx;
  later_tx.set_label("Sylph Cutoff");
  later_tx.set_timestamp_ms(1500 + 450);  // 450 ms after last event at 1500
  later_tx.set_coalesce_key("param:100:0:9");
  auto* later_op = later_tx.add_ops()->mutable_set_plugin_param();
  later_op->set_track_index(100);
  later_op->set_plugin_index(0);
  later_op->set_param_id(9);
  later_op->set_old_value(0.85f);
  later_op->set_new_value(0.95f);

  uint64_t second_node_id = history.pushTransaction(later_tx);
  EXPECT_NE(second_node_id, first_node_id);
  EXPECT_EQ(history.undoCount(), 2u);
}

}  // namespace hibiki
