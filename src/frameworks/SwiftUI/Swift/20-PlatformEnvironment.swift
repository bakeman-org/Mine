// SPDX-License-Identifier: MIT
package import MineSwiftUIHosting

// Use the same real Foundation locale query as Mine's NSApplication.
// Further platform providers are installed when their View/rendering source
// closure is available; custom keys continue to use their declared defaults.
package func configureMinePlatformEnvironment(_ environment: inout EnvironmentValues) {
    environment.layoutDirection = mine_swiftui_platform_layout_direction() != 0
        ? .rightToLeft : .leftToRight
}
