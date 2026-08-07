import SwiftUI

struct CountdownOverlayView: View {
    let value: Int

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.45))
                .frame(width: 160, height: 160)
                .overlay(
                    Circle()
                        .strokeBorder(AppTheme.accent.opacity(0.7), lineWidth: 3)
                )

            Text("\(value)")
                .font(.system(size: 72, weight: .bold, design: .rounded))
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
        .shadow(color: .black.opacity(0.35), radius: 24, y: 10)
    }
}
