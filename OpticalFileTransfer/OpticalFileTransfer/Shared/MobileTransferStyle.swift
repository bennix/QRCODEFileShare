import SwiftUI

enum TransferPalette {
    static let canvas = Color(red: 245 / 255, green: 247 / 255, blue: 251 / 255)
    static let ink = Color(red: 23 / 255, green: 32 / 255, blue: 51 / 255)
    static let blue = Color(red: 23 / 255, green: 105 / 255, blue: 209 / 255)
    static let blueSoft = Color(red: 232 / 255, green: 241 / 255, blue: 255 / 255)
    static let success = Color(red: 8 / 255, green: 122 / 255, blue: 89 / 255)
    static let successSoft = Color(red: 223 / 255, green: 247 / 255, blue: 238 / 255)
    static let muted = Color(red: 92 / 255, green: 103 / 255, blue: 123 / 255)
}

enum TransferByteFormatter {
    static func string(from bytes: Int) -> String {
        guard bytes > 0 else { return "0 B" }
        let units = ["B", "KB", "MB", "GB"]
        var value = Double(bytes)
        var unitIndex = 0
        while value >= 1_024, unitIndex < units.count - 1 {
            value /= 1_024
            unitIndex += 1
        }
        let number = value.rounded() == value
            ? String(format: "%.0f", value)
            : String(format: "%.1f", value)
        return "\(number) \(units[unitIndex])"
    }
}

enum TransferBadgeTone {
    case neutral
    case active
    case success
    case failure

    var foreground: Color {
        switch self {
        case .neutral: .secondary
        case .active: TransferPalette.blue
        case .success: TransferPalette.success
        case .failure: .red
        }
    }

    var background: Color {
        switch self {
        case .neutral: Color.secondary.opacity(0.10)
        case .active: TransferPalette.blueSoft
        case .success: TransferPalette.successSoft
        case .failure: Color.red.opacity(0.10)
        }
    }
}

struct TransferStatusBadge: View {
    let title: String
    let tone: TransferBadgeTone

    var body: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(tone.foreground)
                .frame(width: 7, height: 7)
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .foregroundStyle(tone.foreground)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tone.background, in: Capsule())
    }
}

private struct TransferCardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(16)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(Color.black.opacity(0.045), lineWidth: 1)
            }
            .shadow(
                color: Color(red: 39 / 255, green: 73 / 255, blue: 125 / 255).opacity(0.08),
                radius: 18,
                y: 8
            )
    }
}

extension View {
    func transferCard() -> some View {
        modifier(TransferCardModifier())
    }
}

struct TransferStatusCard: View {
    let eyebrow: String
    let title: String
    let message: String
    let metadata: [String]
    let error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(eyebrow.uppercased())
                .font(.caption2.weight(.bold))
                .tracking(1.2)
                .foregroundStyle(TransferPalette.muted)
            Text(title)
                .font(.title3.weight(.bold))
                .foregroundStyle(TransferPalette.ink)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(TransferPalette.muted)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(metadata, id: \.self) { value in
                Text(value)
                    .font(.caption.monospaced())
                    .foregroundStyle(TransferPalette.muted)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color.red.opacity(0.08),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .transferCard()
    }
}

struct TransferProgressCard: View {
    let title: String
    let detail: String?
    let progress: Double

    var body: some View {
        VStack(spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                    if let detail {
                        Text(detail)
                            .font(.caption)
                            .foregroundStyle(TransferPalette.muted)
                            .lineLimit(1)
                    }
                }
                Spacer()
                Text(progress, format: .percent.precision(.fractionLength(0)))
                    .font(.title3.weight(.bold).monospacedDigit())
                    .foregroundStyle(TransferPalette.blue)
            }
            ProgressView(value: progress)
                .tint(TransferPalette.blue)
                .scaleEffect(x: 1, y: 1.6)
        }
        .transferCard()
    }
}
