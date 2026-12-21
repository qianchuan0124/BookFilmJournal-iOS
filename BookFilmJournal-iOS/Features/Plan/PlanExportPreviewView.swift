import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

struct PlanExportPreview: Identifiable {
    let id = UUID()
    let url: URL
    let dark: Bool
    var backLabel: String = L10n.Plan.planLabel
}

struct PlanExportPreviewView: View {
    let url: URL
    let dark: Bool
    var backLabel: String = L10n.Plan.planLabel

    @Environment(\.dismiss) private var dismiss
    @State private var image: UIImage?
    @State private var isSharing = false
    @State private var toast: String?

    private var background: Color { dark ? Theme.reportBG : Theme.reportLightBG }
    private var textColor: Color { dark ? Theme.reportText : Theme.reportLightText }
    private var goldColor: Color { dark ? Theme.reportGold : Theme.reportLightGold }
    private var mutedColor: Color { dark ? Theme.reportMuted : Theme.reportLightMuted }
    private var previewBackdrop: Color { dark ? Color(hex: 0x080A0E) : Color(hex: 0xE6DFD2) }
    private var previewFrameBorder: Color { dark ? Color.white.opacity(0.12) : Color.black.opacity(0.08) }

    var body: some View {
        VStack(spacing: 0) {
            NavHeader(
                title: "",
                backLabel: backLabel,
                trailing: AnyView(
                    Button {
                        prepareShare()
                    } label: {
                        if isSharing {
                            ProgressView().tint(goldColor)
                        } else {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(goldColor)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(isSharing || image == nil)
                ),
                textColor: textColor,
                accentColor: goldColor
            )
            .background(background)

            if let image {
                ScrollView {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .frame(maxWidth: .infinity)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(previewFrameBorder, lineWidth: 1)
                        )
                        .shadow(color: .black.opacity(dark ? 0.45 : 0.14), radius: 16, y: 6)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 20)
                }
                .scrollIndicators(.hidden)
                .background(previewBackdrop)
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(goldColor)
                    Text(L10n.Plan.exporting)
                        .font(.appCaption)
                        .foregroundStyle(mutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(background.ignoresSafeArea())
        .toast(message: $toast)
        .preferredColorScheme(dark ? .dark : .light)
        .task(id: url) {
            if let loaded = UIImage(contentsOfFile: url.path) {
                image = loaded
            } else {
                toast = L10n.Plan.exportPNGFailed
            }
        }
    }

    private func prepareShare() {
        guard !isSharing, image != nil else { return }
        #if canImport(UIKit)
        guard let presenter = topViewController() else {
            toast = L10n.Report.previewUnsupported
            return
        }
        isSharing = true
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        controller.completionWithItemsHandler = { _, completed, _, _ in
            DispatchQueue.main.async {
                isSharing = false
                if completed { toast = L10n.Report.exportSuccessToast }
            }
        }
        if let popover = controller.popoverPresentationController {
            popover.sourceView = presenter.view
            popover.sourceRect = CGRect(
                x: presenter.view.bounds.midX,
                y: presenter.view.bounds.midY,
                width: 1,
                height: 1
            )
            popover.permittedArrowDirections = []
        }
        presenter.present(controller, animated: true)
        #else
        toast = L10n.Report.previewUnsupported
        #endif
    }

    #if canImport(UIKit)
    private func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first,
              let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first else {
            return nil
        }
        var top = window.rootViewController
        while let presented = top?.presentedViewController {
            top = presented
        }
        if let navigation = top as? UINavigationController {
            return navigation.visibleViewController ?? navigation
        }
        if let tab = top as? UITabBarController {
            return tab.selectedViewController ?? tab
        }
        return top
    }
    #endif
}
