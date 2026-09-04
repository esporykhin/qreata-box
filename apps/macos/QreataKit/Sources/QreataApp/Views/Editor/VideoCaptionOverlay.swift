import SwiftUI
import Transcription

struct VideoCaptionOverlay: View {
    let transcript: Transcript
    let sourceTime: Double

    var body: some View {
        GeometryReader { proxy in
            if let cue = CaptionCue.at(sourceTime, in: transcript) {
                Self.captionText(cue)
                    .font(.system(size: max(14, min(proxy.size.width, proxy.size.height) * 0.052),
                                  weight: .bold))
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .minimumScaleFactor(0.65)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.black.opacity(0.72), in: RoundedRectangle(cornerRadius: 10,
                                                                           style: .continuous))
                    .frame(maxWidth: proxy.size.width * 0.86)
                    .position(x: proxy.size.width / 2, y: proxy.size.height * 0.84)
            }
        }
        .allowsHitTesting(false)
    }

    static func captionText(_ cue: CaptionCue) -> Text {
        cue.words.enumerated().reduce(Text("")) { result, item in
            let (index, word) = item
            return result + Text(index == 0 ? word : " \(word)")
                .foregroundColor(index == cue.activeWordIndex ? Theme.accent : .white)
        }
    }
}
