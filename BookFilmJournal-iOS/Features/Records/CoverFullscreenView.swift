import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct CoverFullscreenView: View {
    @Environment(\.dismiss) private var dismiss
    let record: MediaRecord
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    #if canImport(UIKit)
    @State private var highResolutionImage: UIImage?
    #endif

    private var highResolutionURL: String? {
        guard record.localCover != true,
              record.coverSource != .link,
              record.coverSource != .builtin,
              let value = record.coverRemoteURL ?? record.coverURL,
              !value.isEmpty else { return nil }
        return CoverStore.highResolutionURL(from: value)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = min(proxy.size.width - 48, (proxy.size.height - 140) * 2 / 3)
            ZStack {
                Color.black.ignoresSafeArea()

                Group {
                    #if canImport(UIKit)
                    if let highResolutionImage {
                        Image(uiImage: highResolutionImage)
                            .resizable()
                            .scaledToFit()
                    } else {
                        PosterCover(record: record)
                    }
                    #else
                    PosterCover(record: record)
                    #endif
                }
                    .frame(width: max(120, width))
                    .aspectRatio(2 / 3, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .shadow(color: .black.opacity(0.55), radius: 28, y: 12)
                    .scaleEffect(scale)
                    .offset(offset)
                    .gesture(magnification)
                    .simultaneousGesture(drag)

                VStack {
                    HStack {
                        Spacer()
                        Button {
                            dismiss()
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 14, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 36, height: 36)
                                .background(.black.opacity(0.46))
                                .clipShape(Circle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(L10n.Common.close)
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 12)
                    Spacer()
                }
            }
        }
        .background(Color.black)
        .statusBarHidden(true)
        .task(id: record.coverURL) {
            #if canImport(UIKit)
            guard let highResolutionURL,
                  let image = await CoverStore.highResolutionImage(
                    urlString: highResolutionURL,
                    key: "\(record.mediaType.rawValue)-\(record.subjectID)"
                  ) else { return }
            highResolutionImage = image
            #endif
        }
        .onTapGesture {
            if scale == 1 { dismiss() }
        }
    }

    private var magnification: some Gesture {
        MagnificationGesture()
            .onChanged { value in
                scale = min(max(lastScale * value, 1), 4)
            }
            .onEnded { _ in
                lastScale = scale
                if scale == 1 {
                    offset = .zero
                    lastOffset = .zero
                }
            }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(
                    width: lastOffset.width + value.translation.width,
                    height: lastOffset.height + value.translation.height
                )
            }
            .onEnded { _ in
                lastOffset = offset
            }
    }
}
