import SwiftUI
import PsstCore

/// Time left until the next nudge (Settings > Countdown). Off by default. It
/// only redraws on the panel's 30-second tick, so nothing moves continuously
/// and Reduce Motion needs no special case.
struct CountdownIndicator: View {
    let countdown: Countdown
    let style: CountdownStyle

    private static let dotCount = 10
    private var lit: Int { countdown.litDots(of: Self.dotCount) }

    var body: some View {
        Group {
            switch style {
            case .off:
                EmptyView()
            case .bar:
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color.primary.opacity(0.08))
                        Rectangle()
                            .fill(Color.accentColor.opacity(0.7))
                            .frame(width: geometry.size.width * countdown.fractionRemaining)
                    }
                }
                .frame(height: 4)
            case .ring:
                HStack(spacing: 6) {
                    ZStack {
                        Circle().stroke(Color.primary.opacity(0.12), lineWidth: 3)
                        Circle()
                            .trim(from: 0, to: countdown.fractionRemaining)
                            .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    .frame(width: 14, height: 14)
                    Text(countdown.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            case .dots:
                HStack(spacing: 4) {
                    ForEach(0..<Self.dotCount, id: \.self) { index in
                        Circle()
                            .fill(index < lit ? Color.accentColor : Color.primary.opacity(0.12))
                            .frame(width: 6, height: 6)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            case .numeric:
                HStack {
                    Text(countdown.text)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(countdown.text)
    }
}
