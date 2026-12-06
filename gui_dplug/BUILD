load("//tools/d_rules:defs.bzl", "d_binary", "d_library", "d_test")

package(default_visibility = ["//visibility:public"])

BUNDLED_UI_FONTS = [
    "@biz_ud_gothic//:BIZUDPGothic-Bold.ttf",
    "@biz_ud_gothic//:BIZUDPGothic-Regular.ttf",
]

d_library(
    name = "dplug_ui",
    srcs = [
        "dplug_daw_view.d",
        "dplug_devices.d",
        "dplug_icons.d",
        "dplug_theme.d",
        "dplug_views.d",
        "dplug_widgets.d",
    ],
    string_imports = BUNDLED_UI_FONTS,
    deps = [
        "//dproto",
        "//gui_d:gui_model",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
        "@dplug//:dplug_canvas",
        "@dplug//:dplug_core",
        "@dplug//:dplug_graphics",
        "@dplug//:dplug_math",
    ],
)

d_binary(
    name = "hibiki_dplug",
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
        ],
        "@platforms//os:windows": [],
        "//conditions:default": [
            "-ldl",
            "-lpthread",
        ],
    }),
    deps = [
        ":dplug_ui",
        "//dproto",
        "//gui_d:gui_model",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
        "@bindbc_loader",
        "@bindbc_sdl",
        "@dplug//:dplug_canvas",
        "@dplug//:dplug_core",
        "@dplug//:dplug_graphics",
    ],
)

d_test(
    name = "gui_dplug_test",
    srcs = [
        "dplug_daw_view.d",
        "dplug_devices.d",
        "dplug_icons.d",
        "dplug_theme.d",
        "dplug_views.d",
        "dplug_widgets.d",
    ],
    string_imports = BUNDLED_UI_FONTS,
    deps = [
        "//dproto",
        "//gui_d:gui_model",
        "//pb:commands_d_proto",
        "//pb:core_d_proto",
        "//pb:notifications_d_proto",
        "@dplug//:dplug_canvas",
        "@dplug//:dplug_core",
        "@dplug//:dplug_graphics",
        "@dplug//:dplug_math",
    ],
)

d_binary(
    name = "gui_bench",
    srcs = ["gui_bench.d"],
    data = ["@biz_ud_gothic//:fonts"],
    linkopts = select({
        "@platforms//os:macos": [
            "-L/opt/homebrew/lib",
            "-framework",
            "Cocoa",
        ],
        "@platforms//os:windows": [],
        "//conditions:default": [
            "-ldl",
            "-lpthread",
        ],
    }),
    deps = [
        ":dplug_ui",
        "//gui_d:gui_model",
        "//gui_d:gui_widgets",
        "@dlangui",
        "@dplug//:dplug_graphics",
    ],
)
