//
//  GlanceHostApp.swift
//  GlanceHost
//

import SwiftUI

@main
struct GlanceHostApp: App {
    var body: some Scene {
        WindowGroup("Glance Host") {
            HostView()
                .frame(minWidth: 380, minHeight: 260)
        }
        .windowResizability(.contentSize)
    }
}
