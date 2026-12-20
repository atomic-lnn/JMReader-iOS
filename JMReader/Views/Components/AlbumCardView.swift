import SwiftUI

struct AlbumCardView: View {
    @Environment(\.colorScheme) private var scheme

    let albumId: String
    let title: String
    var subtitle: String? = nil
    var badge: String? = nil
    var isAccentBadge: Bool = false
    /// 0.0 ~ 1.0：若有值则在封面底边内嵌细阅读进度条
    var progressRatio: Double? = nil
    var localCoverURL: URL? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack(alignment: .topLeading) {
                CoverImageView(albumId: albumId, localFileURL: localCoverURL)
                    .aspectRatio(3.0 / 4.0, contentMode: .fit)
                    .overlay(alignment: .bottom) {
                        if let ratio = progressRatio, ratio > 0 {
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule()
                                        .fill(Color.black.opacity(0.28))
                                    Capsule()
                                        .fill(Color.white.opacity(0.94))
                                        .frame(width: max(8, geo.size.width * min(1, max(0, ratio))))
                                }
                            }
                            .frame(height: 3.5)
                            .padding(.horizontal, 8)
                            .padding(.bottom, 7)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AppTheme.stroke(scheme), lineWidth: 0.6)
                    )
                    .background {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AppTheme.card(scheme))
                            .shadow(
                                color: Color.black.opacity(scheme == .dark ? 0.42 : 0.11),
                                radius: 10,
                                y: 5
                            )
                    }

                if let badge, !badge.isEmpty {
                    Text(badge)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(.ultraThinMaterial, in: Capsule())
                        .background(Color.black.opacity(isAccentBadge ? 0.58 : 0.42), in: Capsule())
                        .environment(\.colorScheme, .dark)
                        .padding(7)
                }
            }

            VStack(alignment: .leading, spacing: 2.5) {
                Text(title.isEmpty ? "未命名" : title)
                    .font(.subheadline.weight(.medium))
                    .foregroundColor(AppTheme.text(scheme))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: 38, alignment: .topLeading)

                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundColor(AppTheme.textDim(scheme))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
    }
}
