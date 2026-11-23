load("@rules_cc//cc:defs.bzl", "cc_library", "cc_test")
load("//tools/d_rules:defs.bzl", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

cc_library(
    name = "iplugin",
    hdrs = ["iplugin.hpp"],
    includes = ["."],
)

d_library(
    name = "plugin_proxy_d",
    srcs = ["plugin_proxy_d.d"],
    deps = [
        "//dproto",
        "//pb:plugin_worker_d_proto",
    ],
)

d_test(
    name = "plugin_proxy_d_test",
    srcs = ["plugin_proxy_d.d"],
    deps = [
        "//dproto",
        "//pb:plugin_worker_d_proto",
    ],
)

cc_library(
    name = "plugin_proxy",
    srcs = ["plugin_proxy.cpp"] + select({
        "@platforms//os:windows": ["plugin_proxy_win32.cpp"],
        "//conditions:default": ["plugin_proxy_posix.cpp"],
    }),
    hdrs = ["plugin_proxy.hpp"],
    linkopts = select({
        "@platforms//os:windows": [],
        "@platforms//os:android": [],
        "//conditions:default": ["-lpthread"],
    }),
    deps = [
        ":iplugin",
        ":plugin_proxy_d",
        "//engine/ipc:worker_channel",
        "//engine/ipc:worker_channel_tcp",
    ],
)

cc_test(
    name = "plugin_proxy_test",
    srcs = ["plugin_proxy_test.cpp"],
    linkstatic = True,
    deps = [
        ":plugin_proxy",
        "//engine/ipc:worker_channel",
        "//pb:plugin_worker_cc_proto",
        "@googletest//:gtest_main",
    ],
)

cc_library(
    name = "mock_plugin",
    testonly = True,
    srcs = ["mock_plugin.cpp"],
    hdrs = ["mock_plugin.hpp"],
    deps = [
        ":iplugin",
    ],
)

cc_library(
    name = "plugin_scanner",
    srcs = ["plugin_scanner.cpp"],
    hdrs = ["plugin_scanner.hpp"],
    deps = [
        ":iplugin",
        "//engine/vst3:vst3_host",
        "@abseil-cpp//absl/log",
        "@abseil-cpp//absl/log:check",
    ],
)

cc_test(
    name = "plugin_scanner_test",
    size = "medium",
    srcs = ["plugin_scanner_test.cpp"],
    data = ["//testdata"],
    linkopts = select({
        "@platforms//os:windows": [],
        "//conditions:default": ["-lpthread"],
    }),
    linkstatic = True,
    deps = [
        ":plugin_scanner",
        "//engine/vst3:vst3_host",
        "//engine/vst3:vst3_host_stub",
        "@googletest//:gtest_main",
    ],
)
