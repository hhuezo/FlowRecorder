//
//  ContentView.swift
//  FlowRecorder
//

import SwiftUI

struct ContentView: View {
    @State private var session = AppSessionModel()

    var body: some View {
        MainRecordingView(session: session)
            .id(session.preferences.language)
            .background(
                WindowAccessor { window in
                    RecordingHUDController.shared.attachStudioWindow(window)
                    StudioWindowController.attach(window)
                }
            )
    }
}

#Preview {
    ContentView()
        .frame(width: AppTheme.windowWidth, height: AppTheme.windowHeight)
        .preferredColorScheme(.dark)
}
