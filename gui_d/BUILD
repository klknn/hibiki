load("//tools/d_rules:defs.bzl", "d_binary", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

BUNDLED_UI_FONTS = [
    "@biz_ud_gothic//:BIZUDPGothic-Bold.ttf",
    "@biz_ud_gothic//:BIZUDPGothic-Regular.ttf",
]

d_library(
    name = "gui_model",
    srcs = [
        "icons.d",
        "ipc_client.d",
        "theme.d",
        "transport_model.d",
    ],
    string_imports = BUNDLED_UI_FONTS,
    deps = [
        "//dproto",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
        "@dlangui",
    ],
)

d_test(
    name = "gui_d_test",
    srcs = [
        "browser_panel.d",
        "channel_rack.d",
        "device_panels.d",
        "devices/common.d",
        "devices/input.d",
        "devices/layout.d",
        "devices/presets.d",
        "devices/render.d",
        "icons.d",
        "ipc_client.d",
        "mixer_view.d",
        "modals.d",
        "piano_roll.d",
        "plugin_window.d",
        "theme.d",
        "timeline_view.d",
        "toolbar.d",
        "transport_model.d",
        "workspace.d",
    ],
    string_imports = BUNDLED_UI_FONTS,
    deps = [
        "//dproto",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
        "@dlangui",
    ],
)

d_library(
    name = "gui_widgets",
    srcs = [
        "browser_panel.d",
        "channel_rack.d",
        "device_panels.d",
        "devices/common.d",
        "devices/input.d",
        "devices/layout.d",
        "devices/presets.d",
        "devices/render.d",
        "mixer_view.d",
        "modals.d",
        "piano_roll.d",
        "plugin_window.d",
        "timeline_view.d",
        "toolbar.d",
        "workspace.d",
    ],
    deps = [
        ":gui_model",
        "@dlangui",
    ],
)

d_binary(
    name = "hibiki_gui",
    srcs = ["main.d"],
    data = [
        "//engine:hbk-play",
        "//testdata",
        "@biz_ud_gothic//:fonts",
    ],
    linkopts = select({
        "@platforms//os:macos": [
            "-L/opt/homebrew/lib",
            "-framework",
            "Cocoa",
            "-framework",
            "OpenGL",
        ],
        "@platforms//os:windows": [],
        "//conditions:default": [
            "-ldl",
            "-lpthread",
        ],
    }),
    deps = [
        ":gui_model",
        ":gui_widgets",
        "@dlangui",
    ],
)

d_binary(
    name = "device_snapshots",
    srcs = ["device_snapshots.d"],
    deps = [
        ":gui_model",
        ":gui_widgets",
        "//dproto",
        "//pb:core_d_proto",
        "@dlangui",
    ],
)

d_test(
    name = "gui_headless_ui_test",
    size = "medium",
    srcs = ["headless_ui_test.d"],
    deps = [
        ":gui_model",
        ":gui_widgets",
        "@dlangui",
    ],
)

d_test(
    name = "gui_e2e_test",
    size = "medium",
    srcs = ["e2e_ipc_test.d"],
    data = [
        "//engine:hbk-play",
        "//testdata",
    ],
    deps = [
        ":gui_model",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
    ],
)
